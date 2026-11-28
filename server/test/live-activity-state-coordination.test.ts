/*
 * Live Activity counters for a coordinator's threads. A thread's merge state (`coordination.merge`) replaces its
 * session state in the counters: `ready` waits for the owner's Merge, so it counts as waiting and never as finished;
 * `merging` counts as working, because the coordinator works on it; `merged` counts nowhere. Each thread counts
 * once. A coordinator and a thread without a merge state count by their session state, as before.
 */
import { describe, expect, it } from 'vitest';
import type { SessionState, SessionSummary, ThreadMergeState } from '@rarog/shared';
import { aggregateState } from '../src/notify/live-activity-state.ts';
import { makeSummary } from './fake-manager.ts';

const NOW = Date.parse('2026-11-26T12:00:00.000Z');

const thread = (id: string, state: SessionState, merge?: ThreadMergeState, extra: Partial<SessionSummary> = {}) =>
  makeSummary({
    id, state, stateSince: new Date(NOW - 600_000).toISOString(),
    coordination: {
      role: 'thread', name: `Thread ${id}`, coordinatorId: 'coord',
      ...(merge === undefined ? {} : { merge: { state: merge, commits: 3, files: 6, since: '2026-11-26T11:50:00.000Z' } }),
    },
    ...extra,
  });

const counts = (sessions: SessionSummary[]) => {
  const { waiting, working, finished } = aggregateState(sessions, NOW);
  return { waiting, working, finished };
};

describe('Live Activity: threads count by their merge state', () => {
  it.each([
    { name: '`ready`, result unread', session: thread('t', 'waiting-input', 'ready'), waiting: 1, working: 0 },
    { name: '`ready`, result read', session: thread('t', 'waiting-input', 'ready', { seen: true }), waiting: 1, working: 0 },
    { name: '`merging`, thread idle', session: thread('t', 'waiting-input', 'merging'), waiting: 0, working: 1 },
    { name: '`merging`, thread running', session: thread('t', 'running', 'merging'), waiting: 0, working: 1 },
    { name: '`merged`, result unread', session: thread('t', 'waiting-input', 'merged'), waiting: 0, working: 0 },
    { name: '`merged`, session done', session: thread('t', 'done', 'merged'), waiting: 0, working: 0 },
  ])('$name → waiting $waiting, working $working, finished 0', ({ session, waiting, working }) => {
    expect(counts([session])).toEqual({ waiting, working, finished: 0 });
  });

  it('a thread without a merge state and the coordinator count by their session state', () => {
    const coordinator = makeSummary({ id: 'coord', state: 'running', coordination: { role: 'coordinator', threads: 2 } });
    expect(counts([coordinator, thread('a', 'waiting-input'), thread('b', 'waiting-permission')]))
      .toEqual({ waiting: 1, working: 1, finished: 1 });
  });

  it('threads in every merge state next to ordinary sessions: each session counts once', () => {
    const list = [
      thread('r', 'waiting-input', 'ready'),
      thread('m', 'running', 'merging'),
      thread('d', 'waiting-input', 'merged'),
      makeSummary({ id: 'q', state: 'waiting-question' }),
      makeSummary({ id: 'w', state: 'running' }),
      makeSummary({ id: 'f', state: 'waiting-input' }),
    ];
    expect(counts(list)).toEqual({ waiting: 2, working: 2, finished: 1 });
  });
});
