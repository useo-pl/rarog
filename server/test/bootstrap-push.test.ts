/**
 * Server start, push (`bootstrap/push.ts`): the ready-to-merge push behind the manager's stream. Every global
 * `session-changed` of a thread hands its facts and the `checked` commit of its thread file to the alert; a summary
 * without a thread role and another conversation in the session drop its memory.
 */
import type { ServerEvent, SessionSummary } from '@rarog/shared';
import { describe, expect, it } from 'vitest';
import { wireReadyToMerge } from '../src/bootstrap/push.ts';
import type { ReadyToMergeFacts } from '../src/notify/ready-to-merge.ts';

const CHECKED = '9e8d7c6b5a4f3e2d1c0b9a8f7e6d5c4b3a291807';

const summary = (over: Partial<SessionSummary> = {}): SessionSummary => ({
  id: 's-thread', cwd: '/Users/demo/Projects/atlas/.claude/worktrees/fix-checkout', title: 'fix-checkout',
  state: 'waiting-input', stateSince: '2026-11-27T08:00:00.000Z', createdAt: '2026-11-27T07:00:00.000Z',
  lastActivityAt: '2026-11-27T08:00:00.000Z', ...over,
} as SessionSummary);

function harness(): {
  emit: (scope: string, event: ServerEvent) => void; conversation: (id: string) => void;
  updates: ReadyToMergeFacts[]; forgotten: string[];
} {
  const listeners: ((scope: string, seq: number | null, event: ServerEvent) => void)[] = [];
  const conversationListeners: ((sessionId: string, agentSessionId: string) => void)[] = [];
  const updates: ReadyToMergeFacts[] = [];
  const forgotten: string[] = [];
  wireReadyToMerge({ update: (facts) => { updates.push(facts); }, forget: (id) => { forgotten.push(id); } }, {
    onEvent: (cb) => { listeners.push(cb); },
    onConversationChange: (cb) => { conversationListeners.push(cb); return () => undefined; },
  }, (id) => (id === 's-thread' ? CHECKED : undefined));
  return {
    emit: (scope, event) => { for (const cb of listeners) cb(scope, null, event); },
    conversation: (id) => { for (const cb of conversationListeners) cb(id, 'engine'); },
    updates, forgotten,
  };
}

describe('wireReadyToMerge', () => {
  it('a thread summary on the global stream: its facts with the checked commit of the thread file', () => {
    const { emit, updates } = harness();
    emit('global', { type: 'session-changed', session: summary({
      projectRoot: '/Users/demo/Projects/atlas',
      coordination: { role: 'thread', name: 'Fix checkout', coordinatorId: 's-coord',
        merge: { state: 'ready', commits: 3, files: 6, since: '2026-11-27T08:00:00.000Z' } },
    }) });
    expect(updates).toEqual([{
      sessionId: 's-thread', project: 'atlas', name: 'Fix checkout', merge: { state: 'ready', commits: 3 },
      checked: CHECKED,
    }]);
  });

  it('the same frame on a session stream is not handed twice', () => {
    const { emit, updates } = harness();
    emit('s-thread', { type: 'session-changed', session: summary({
      coordination: { role: 'thread', name: 'Fix checkout' },
    }) });
    expect(updates).toEqual([]);
  });

  it('a summary without a thread role, or another conversation, drops the session from the alert', () => {
    const { emit, conversation, updates, forgotten } = harness();
    emit('global', { type: 'session-changed', session: summary() });
    conversation('s-thread');
    expect(updates).toEqual([]);
    expect(forgotten).toEqual(['s-thread', 's-thread']);
  });
});
