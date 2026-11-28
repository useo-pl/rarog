/**
 * Thread state rule (`server/src/coordination/state.ts`): which merge state a coordinator's thread shows.
 *
 * The rule is a pure function of facts, so every case builds facts by hand: the thread file's `checked` and `merged`,
 * the thread session, the branch head and cleanliness, the live coordinator and the Merge events of the thread.
 * Unless a case says otherwise, the branch head is the checked commit, the worktree is clean, the thread is idle and
 * a live coordinator waits for input: the facts of a thread that is ready to merge.
 */
import { describe, expect, it } from 'vitest';
import type { SessionState, ThreadMerge } from '@rarog/shared';
import { threadCoordination, type MergeEvent, type ThreadFacts } from '../src/coordination/state.ts';

const CHECKED = 'a'.repeat(40);
const OTHER = 'b'.repeat(40);
const MAIN_AFTER = 'c'.repeat(40);
const NOW = '2026-01-02T10:00:00.000Z';
const MERGE_AT = '2026-01-02T09:58:00.000Z';
const NAME = 'Fix checkout';
const COORDINATOR = 'coordinator-1';

function facts(over: Partial<ThreadFacts> = {}): ThreadFacts {
  return {
    file: { checked: CHECKED },
    session: { state: 'waiting-input', backgroundWork: false },
    git: { head: CHECKED, clean: true, commits: 3, files: 6 },
    coordinator: { id: COORDINATOR, state: 'waiting-input' },
    events: [],
    ...over,
  };
}

const delivered = (checked: string | undefined = CHECKED): MergeEvent =>
  ({ kind: 'merge-delivered', at: MERGE_AT, checked });
const stopped: MergeEvent = { kind: 'coordinator-stopped', at: NOW };
const peer = (from: 'coordinator' | 'other'): MergeEvent => ({ kind: 'peer-message', at: NOW, from });

const mergeOf = (f: ThreadFacts, previous?: ThreadMerge): ThreadMerge | undefined =>
  threadCoordination(NAME, f, NOW, previous).merge;

describe('thread state rule', () => {
  it('carries the exact name from the thread file and the live coordinator id', () => {
    expect(threadCoordination(NAME, facts(), NOW)).toEqual({
      role: 'thread',
      name: NAME,
      coordinatorId: COORDINATOR,
      merge: { state: 'ready', commits: 3, files: 6, since: NOW },
    });
  });

  it('a thread on a dialog keeps its session state and shows no merge state', () => {
    for (const state of ['waiting-permission', 'waiting-question', 'interrupted'] as const) {
      expect(mergeOf(facts({ session: { state, backgroundWork: false } })), state).toBeUndefined();
    }
  });

  it('a dialog in the thread wins over a running Merge', () => {
    const f = facts({ session: { state: 'waiting-permission', backgroundWork: false }, events: [delivered()] });
    expect(mergeOf(f)).toBeUndefined();
  });

  it('Merge delivered while the coordinator works → merging since the delivery', () => {
    const f = facts({ coordinator: { id: COORDINATOR, state: 'running' }, events: [delivered()] });
    expect(mergeOf(f)).toEqual({ state: 'merging', commits: 3, files: 6, since: MERGE_AT });
  });

  it('a coordinator standing on a dialog has not stopped: the thread stays merging', () => {
    const f = facts({ coordinator: { id: COORDINATOR, state: 'waiting-permission' }, events: [delivered()] });
    expect(mergeOf(f)?.state).toBe('merging');
  });

  it('merging wins over a thread that works', () => {
    const f = facts({ session: { state: 'running', backgroundWork: false }, events: [delivered()] });
    expect(mergeOf(f)?.state).toBe('merging');
  });

  it('a thread that works or has a background task running shows no merge state', () => {
    for (const state of ['starting', 'running'] as const) {
      expect(mergeOf(facts({ session: { state, backgroundWork: false } })), state).toBeUndefined();
    }
    expect(mergeOf(facts({ session: { state: 'waiting-input', backgroundWork: true } }))).toBeUndefined();
  });

  it('merged in the file and the head on checked → merged, not ready', () => {
    const f = facts({ file: { checked: CHECKED, merged: MAIN_AFTER } });
    expect(mergeOf(f)).toEqual({ state: 'merged', commits: 3, files: 6, since: NOW });
  });

  it('a recorded merge ends merging', () => {
    const f = facts({
      file: { checked: CHECKED, merged: MAIN_AFTER },
      coordinator: { id: COORDINATOR, state: 'running' },
      events: [delivered()],
    });
    expect(mergeOf(f)?.state).toBe('merged');
  });

  it('idle, clean thread with the head on checked and a live or interrupted coordinator → ready', () => {
    for (const state of ['waiting-input', 'interrupted', 'running'] as const) {
      expect(mergeOf(facts({ coordinator: { id: COORDINATOR, state } }))?.state, state).toBe('ready');
    }
  });

  it('only a thread that waits for input is ready: a failed, closed or gone thread is not', () => {
    expect(mergeOf(facts({ session: { state: 'waiting-input', backgroundWork: false } }))?.state).toBe('ready');
    for (const state of ['done', 'error', 'limit-reached', 'resumable'] as const) {
      expect(mergeOf(facts({ session: { state, backgroundWork: false } })), state).toBeUndefined();
    }
  });

  it('a failed, closed or gone thread keeps merged and shows no merging', () => {
    for (const state of ['done', 'error', 'limit-reached', 'resumable'] as const) {
      const session = { state, backgroundWork: false };
      const recorded = facts({ session, file: { checked: CHECKED, merged: MAIN_AFTER } });
      expect(mergeOf(recorded)?.state, state).toBe('merged');
      const running = facts({ session, coordinator: { id: COORDINATOR, state: 'running' }, events: [delivered()] });
      expect(mergeOf(running), state).toBeUndefined();
    }
  });

  it('uncommitted changes or an unknown cleanliness → no merge state', () => {
    expect(mergeOf(facts({ git: { head: CHECKED, clean: false, commits: 3, files: 6 } }))).toBeUndefined();
    expect(mergeOf(facts({ git: { head: CHECKED, clean: undefined, commits: 3, files: 6 } }))).toBeUndefined();
  });

  it('the branch head away from checked, or no checked at all → no merge state', () => {
    expect(mergeOf(facts({ git: { head: OTHER, clean: true, commits: 4, files: 6 } }))).toBeUndefined();
    expect(mergeOf(facts({ git: { head: undefined, clean: true, commits: 3, files: 6 } }))).toBeUndefined();
    expect(mergeOf(facts({ file: {}, git: { head: CHECKED, clean: true, commits: 3, files: 6 } }))).toBeUndefined();
  });

  it('no coordinator → no coordinatorId and no merge state', () => {
    const f = facts({ coordinator: undefined });
    expect(threadCoordination(NAME, f, NOW)).toEqual({ role: 'thread', name: NAME });
  });

  it('a coordinator that is closed or whose process is gone counts as none', () => {
    for (const state of ['done', 'resumable'] as const satisfies readonly SessionState[]) {
      expect(threadCoordination(NAME, facts({ coordinator: { id: COORDINATOR, state } }), NOW), state)
        .toEqual({ role: 'thread', name: NAME });
    }
  });

  it('merged stays without a coordinator, after the worktree is gone and with no memory of earlier states', () => {
    const f = facts({
      file: { checked: CHECKED, merged: MAIN_AFTER },
      session: { state: 'done', backgroundWork: false },
      git: { head: undefined, clean: undefined, commits: 3, files: 6 },
      coordinator: undefined,
    });
    expect(threadCoordination(NAME, f, NOW)).toEqual({
      role: 'thread',
      name: NAME,
      merge: { state: 'merged', commits: 3, files: 6, since: NOW },
    });
  });

  it('closing the coordinator during a Merge ends merging', () => {
    expect(mergeOf(facts({ coordinator: undefined, events: [delivered()] }))).toBeUndefined();
  });

  it('the coordinator turn ends after Merge with the branch on checked → ready, not merged', () => {
    const f = facts({ events: [delivered(), stopped] });
    expect(mergeOf(f)).toEqual({ state: 'ready', commits: 3, files: 6, since: NOW, outcome: 'not-merged' });
  });

  it('a stop before the Merge does not end it', () => {
    const f = facts({ coordinator: { id: COORDINATOR, state: 'running' }, events: [stopped, delivered()] });
    expect(mergeOf(f)?.state).toBe('merging');
  });

  it('the outcome belongs to the checked commit of the Merge: a new checked is a fresh ready', () => {
    const f = facts({
      file: { checked: OTHER },
      git: { head: OTHER, clean: true, commits: 4, files: 7 },
      events: [delivered(CHECKED), stopped],
    });
    expect(mergeOf(f)).toEqual({ state: 'ready', commits: 4, files: 7, since: NOW });
  });

  it('a peer message from the coordinator after Merge sends the thread back: no merge state', () => {
    expect(mergeOf(facts({ events: [delivered(), peer('coordinator')] }))).toBeUndefined();
    expect(mergeOf(facts({ events: [delivered(), peer('coordinator'), stopped] }))).toBeUndefined();
  });

  it('a send-back after the stop also takes ready back from the commit of the Merge', () => {
    expect(mergeOf(facts({ events: [delivered(), stopped, peer('coordinator')] }))).toBeUndefined();
  });

  it('a send-back holds only for the checked commit of its Merge', () => {
    const f = facts({
      file: { checked: OTHER },
      git: { head: OTHER, clean: true, commits: 4, files: 7 },
      events: [delivered(CHECKED), peer('coordinator')],
    });
    expect(mergeOf(f)?.state).toBe('ready');
  });

  it('a peer message from the coordinator before the Merge is no send-back', () => {
    const f = facts({ coordinator: { id: COORDINATOR, state: 'running' }, events: [peer('coordinator'), delivered()] });
    expect(mergeOf(f)?.state).toBe('merging');
  });

  it('a peer message from a subagent or another session changes nothing', () => {
    const working = facts({ coordinator: { id: COORDINATOR, state: 'running' }, events: [delivered(), peer('other')] });
    expect(mergeOf(working)?.state).toBe('merging');
    const after = facts({ events: [delivered(), peer('other'), stopped] });
    expect(mergeOf(after)).toEqual({ state: 'ready', commits: 3, files: 6, since: NOW, outcome: 'not-merged' });
    expect(mergeOf(facts({ events: [peer('other')] }))?.state).toBe('ready');
  });

  it('a new Merge after a send-back starts merging again', () => {
    const f = facts({
      coordinator: { id: COORDINATOR, state: 'running' },
      events: [delivered(), peer('coordinator'), delivered()],
    });
    expect(mergeOf(f)?.state).toBe('merging');
  });

  it('since stays while the state stays and moves when it changes', () => {
    const earlier: ThreadMerge = { state: 'ready', commits: 3, files: 6, since: '2026-01-02T09:00:00.000Z' };
    expect(mergeOf(facts(), earlier)?.since).toBe(earlier.since);
    const merging = facts({ coordinator: { id: COORDINATOR, state: 'running' }, events: [delivered()] });
    expect(mergeOf(merging, earlier)?.since).toBe(MERGE_AT);
    const notMerged = mergeOf(facts({ events: [delivered(), stopped] }), { ...earlier, state: 'merging' });
    expect(notMerged?.since).toBe(NOW);
  });
});
