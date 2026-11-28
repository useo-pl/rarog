/**
 * Delivery of the ready-to-merge push (`notify/ready-to-merge.ts`): the window before the send, one push per checked
 * commit across summary refreshes, presence, and cleanup. The pure rules (which commit is due, the verdict after the
 * window) have their table in `notify-policy.test.ts`; the banner text in `notify-content.test.ts`. Here the clock and
 * timers are a fake.
 */
import { describe, expect, it } from 'vitest';
import type { SessionSummary, ThreadMergeState } from '@rarog/shared';
import type { PushContent, SendOutcome } from '../src/notify/content.ts';
import { PUSH_QUIET_LOG } from '../src/notify/index.ts';
import {
  READY_TO_MERGE_CHECK_MS, createReadyToMergeAlert, readyToMergeFactsOf,
} from '../src/notify/ready-to-merge.ts';
import type { ReadyToMergeFacts } from '../src/notify/ready-to-merge.ts';
import { makeSummary } from './fake-manager.ts';

const A = 'a'.repeat(40);
const B = 'b'.repeat(40);

const facts = (state: ThreadMergeState | undefined, checked: string | undefined = A, commits = 3): ReadyToMergeFacts => ({
  sessionId: 't1', project: 'atlas', name: 'Fix checkout', termId: '0123456789abcdef',
  ...(state === undefined ? {} : { merge: { state, commits } }),
  ...(checked === undefined ? {} : { checked }),
});

function rig(outcome: SendOutcome = 'delivered') {
  let now = 0;
  let nextId = 1;
  let present = false;
  let watching = false;
  const timers = new Map<number, { at: number; fn: () => void }>();
  const sent: PushContent[] = [];
  const logs: string[] = [];
  const alert = createReadyToMergeAlert({
    send: (content) => {
      sent.push(content);
      return Promise.resolve(outcome);
    },
    presence: { active: () => present, watching: () => watching },
    badge: () => 1,
    log: (line) => { logs.push(line); },
    scheduler: {
      setTimeout: (fn, ms) => {
        timers.set(nextId, { at: now + ms, fn });
        return nextId++;
      },
      clearTimeout: (handle) => { timers.delete(handle as number); },
    },
  });
  const settle = async (): Promise<void> => {
    for (let i = 0; i < 5; i += 1) await new Promise((resolve) => { setImmediate(resolve); });
  };
  const advance = async (ms: number): Promise<void> => {
    const until = now + ms;
    for (;;) {
      const due = [...timers].sort(([, a], [, b]) => a.at - b.at)[0];
      if (due === undefined || due[1].at > until) break;
      timers.delete(due[0]);
      now = due[1].at;
      due[1].fn();
      await settle();
    }
    now = until;
  };
  return {
    alert, sent, logs, advance,
    update: async (f: ReadyToMergeFacts): Promise<void> => {
      alert.update(f);
      await settle();
    },
    present: (value: boolean) => { present = value; },
    watching: (value: boolean) => { watching = value; },
    timers: () => timers.size,
  };
}

describe('ready-to-merge push: one push per checked commit', () => {
  it('ready through the window with nobody watching → one push about the thread, after the window', async () => {
    const r = rig();
    await r.update(facts('ready'));
    expect(r.logs).toEqual([`push: armed ready-to-merge for atlas (check in ${String(READY_TO_MERGE_CHECK_MS / 1000)} s)`]);
    await r.advance(READY_TO_MERGE_CHECK_MS - 1);
    expect(r.sent).toEqual([]);
    await r.advance(1);
    expect(r.sent).toHaveLength(1);
    expect(r.sent[0]).toMatchObject({
      kind: 'ready-to-merge', sessionId: 't1', termId: '0123456789abcdef', badge: 1,
      title: '🔀 Ready to merge · atlas', body: '3 commits, checks passed — Fix checkout',
    });
    expect(r.logs.at(-1)).toBe('push: ready-to-merge for atlas — APNs: SENT');
  });

  it('summary refreshes while ready neither restart the window nor send again', async () => {
    const r = rig();
    await r.update(facts('ready'));
    await r.advance(READY_TO_MERGE_CHECK_MS / 2);
    await r.update(facts('ready'));
    await r.advance(READY_TO_MERGE_CHECK_MS / 2);
    expect(r.sent).toHaveLength(1);
    await r.update(facts('ready'));
    await r.advance(10 * READY_TO_MERGE_CHECK_MS);
    expect(r.sent).toHaveLength(1);
  });

  it('a second ready for the same checked commit (Merge that did not merge) → no push; a new commit → a push', async () => {
    const r = rig();
    await r.update(facts('ready'));
    await r.advance(READY_TO_MERGE_CHECK_MS);
    await r.update(facts('merging'));
    await r.update(facts('ready'));
    await r.advance(READY_TO_MERGE_CHECK_MS);
    expect(r.sent).toHaveLength(1);
    await r.update(facts(undefined, A));
    await r.update(facts('ready', B, 4));
    await r.advance(READY_TO_MERGE_CHECK_MS);
    expect(r.sent).toHaveLength(2);
    expect(r.sent[1]?.body).toBe('4 commits, checks passed — Fix checkout');
  });

  it('merged or sent back within the window → no push', async () => {
    for (const next of [facts('merged'), facts(undefined)]) {
      const r = rig();
      await r.update(facts('ready'));
      await r.update(next);
      await r.advance(READY_TO_MERGE_CHECK_MS);
      expect(r.sent).toEqual([]);
      expect(r.logs.at(-1)).toBe(`${PUSH_QUIET_LOG} atlas (ready-to-merge, no longer ready on the checked commit)`);
    }
  });

  it('a thread that left ready within the window and comes back on the same commit still gets its one push', async () => {
    const r = rig();
    await r.update(facts('ready'));
    await r.update(facts(undefined));
    await r.advance(READY_TO_MERGE_CHECK_MS);
    await r.update(facts('ready'));
    await r.advance(READY_TO_MERGE_CHECK_MS);
    expect(r.sent).toHaveLength(1);
  });

  it('merged, merging or sent back without ready before → nothing armed', async () => {
    const r = rig();
    await r.update(facts('merged'));
    await r.update(facts('merging'));
    await r.update(facts(undefined));
    expect(r.timers()).toBe(0);
    expect(r.logs).toEqual([]);
  });

  it('the owner watching Rarog when the thread turns ready: no push, also after leaving, for that commit', async () => {
    const r = rig();
    r.present(true);
    await r.update(facts('ready'));
    expect(r.logs).toEqual([`${PUSH_QUIET_LOG} atlas (ready-to-merge, you are watching Rarog)`]);
    r.present(false);
    await r.update(facts('ready'));
    await r.advance(READY_TO_MERGE_CHECK_MS);
    expect(r.sent).toEqual([]);
  });

  it('the owner back in Rarog or the thread open when the window ends → no push', async () => {
    for (const set of [(r: ReturnType<typeof rig>) => { r.present(true); }, (r: ReturnType<typeof rig>) => { r.watching(true); }]) {
      const r = rig();
      await r.update(facts('ready'));
      set(r);
      await r.advance(READY_TO_MERGE_CHECK_MS);
      expect(r.sent).toEqual([]);
    }
  });

  it('forget and close stop the pending push', async () => {
    const r = rig();
    await r.update(facts('ready'));
    r.alert.forget('t1');
    await r.advance(READY_TO_MERGE_CHECK_MS);
    expect(r.sent).toEqual([]);
    await r.update(facts('ready'));
    await r.alert.close();
    await r.advance(READY_TO_MERGE_CHECK_MS);
    expect(r.sent).toEqual([]);
    expect(r.timers()).toBe(0);
  });

  it('a failed send is logged and not retried', async () => {
    const r = rig('failed');
    await r.update(facts('ready'));
    await r.advance(READY_TO_MERGE_CHECK_MS);
    await r.update(facts('ready'));
    await r.advance(READY_TO_MERGE_CHECK_MS);
    expect(r.sent).toHaveLength(1);
    expect(r.logs.at(-1)).toBe('push: ready-to-merge for atlas — APNs: FAILED');
  });
});

describe('readyToMergeFactsOf: the facts of a thread from its summary', () => {
  const merge = { state: 'ready', commits: 3, files: 6, since: '2026-11-26T11:50:00.000Z' } as const;
  const summary = (extra: Partial<SessionSummary>) => makeSummary({
    id: 't1', cwd: '/Users/x/Projects/atlas/.claude/worktrees/fix-checkout', title: 'fix-checkout', ...extra,
  });

  it('a thread: the project is the main checkout, the name from the thread file, the commit from the caller', () => {
    const thread = summary({
      projectRoot: '/Users/x/Projects/atlas', termId: '0123456789abcdef',
      coordination: { role: 'thread', name: 'Fix checkout', coordinatorId: 'c1', merge },
    });
    expect(readyToMergeFactsOf(thread, A)).toEqual({
      sessionId: 't1', project: 'atlas', name: 'Fix checkout', termId: '0123456789abcdef',
      merge: { state: 'ready', commits: 3 }, checked: A,
    });
  });

  it('no main checkout: the session title; no merge state or commit: those fields absent', () => {
    const thread = summary({ coordination: { role: 'thread', name: 'Fix checkout' } });
    expect(readyToMergeFactsOf(thread, undefined)).toEqual({ sessionId: 't1', project: 'fix-checkout', name: 'Fix checkout' });
  });

  it('a coordinator or an ordinary session: no facts', () => {
    expect(readyToMergeFactsOf(summary({ coordination: { role: 'coordinator', threads: 1 } }), A)).toBeUndefined();
    expect(readyToMergeFactsOf(summary({}), A)).toBeUndefined();
  });
});
