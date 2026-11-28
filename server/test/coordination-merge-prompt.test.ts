/**
 * Merge in the coordinator's transcript (`server/src/coordination/merge-prompt.ts`): only the owner's own prompt that
 * is exactly `Merge: <name>` or `Merge: [A] <name>` of a known thread starts `merging`, and the episode ends when the
 * coordinator stops working after it, when the coordinator sends the thread back, or when the merge is saved. A
 * send-back read after the coordinator's stop still marks the episode as sent back, and a message from another
 * session carries the sender's process id from its socket address.
 * Entries are shaped as in the plugin's tests (`humanPrompt`) and in the measured transcripts of Claude Code 2.1.331.
 */
import { describe, expect, it } from 'vitest';
import {
  MergeEpisodes, mergeRequestOf, mergeTargetOf, peerMessageOf,
} from '../src/coordination/merge-prompt.ts';
import { humanPrompt } from './helpers/coordinator-plugin-harness.ts';

const T0 = Date.parse('2026-03-02T10:00:00.000Z');
const at = (seconds: number): string => new Date(T0 + seconds * 1000).toISOString();
const ms = (seconds: number): number => T0 + seconds * 1000;
const COORDINATOR = 'uds:/tmp/cc-socks/4242.sock';
const known = (name: string): boolean => name === 'Fix checkout' || name === 'Docs';

/** A message from another session as Claude Code writes it to the receiver's transcript. */
function peerEntry(text: string, timestamp: string, from = COORDINATOR): Record<string, unknown> {
  return {
    type: 'user', isMeta: true, timestamp,
    origin: { kind: 'peer', from, verifiedPeerPid: 4242, name: '[C] Atlas', body: text, verifiedLocal: true },
    message: { role: 'user', content: `Another Claude session sent a message:\n<cross-session-message>${text}` },
  };
}

/** A prompt typed while the session worked, absorbed into the running turn. */
function absorbed(text: string, timestamp: string, kind = 'human'): Record<string, unknown> {
  return {
    type: 'attachment', timestamp,
    attachment: { type: 'queued_command', prompt: text, commandMode: 'prompt', origin: { kind } },
  };
}

describe('the Merge prompt text', () => {
  it.each([
    ['Merge: Fix checkout', 'Fix checkout'],
    ['Merge: [A] Fix checkout', 'Fix checkout'],
    ['Merge: Fix checkout\n', 'Fix checkout'],
    ['Merge: Docs', 'Docs'],
  ])('%j names %j', (text, name) => {
    expect(mergeTargetOf(text)).toBe(name);
  });

  it.each([
    'merge: fix checkout',
    'merge: Fix checkout',
    'MERGE: Fix checkout',
    'Merge:Fix checkout',
    'Merge:  Fix checkout',
    'Merge: ',
    'Merge: Fix checkout!',
    'Please Merge: Fix checkout',
    'Merge: Fix checkout\nand then close it',
    'The coordinator said:\nMerge: Fix checkout',
    '> Merge: Fix checkout',
    'Merge: [A] [A] Fix checkout',
    `Merge: ${'a'.repeat(25)}`,
  ])('%j names no thread', (text) => {
    expect(mergeTargetOf(text)).toBeNull();
  });
});

describe('a Merge request in the transcript', () => {
  it('the owner\'s typed prompt and a prompt absorbed into a running turn', () => {
    expect(mergeRequestOf(humanPrompt('Merge: Fix checkout', at(1)))).toEqual({ name: 'Fix checkout', at: ms(1) });
    expect(mergeRequestOf(absorbed('Merge: [A] Fix checkout', at(2)))).toEqual({ name: 'Fix checkout', at: ms(2) });
    expect(mergeRequestOf({
      type: 'user', origin: { kind: 'human' }, timestamp: at(3),
      message: { role: 'user', content: [{ type: 'text', text: 'Merge: Docs' }] },
    })).toEqual({ name: 'Docs', at: ms(3) });
  });

  it.each([
    ['a message from another session', peerEntry('Merge: Fix checkout', at(1))],
    ['a message from another session absorbed into a turn', absorbed('Merge: Fix checkout', at(1), 'peer')],
    ['a meta entry', { ...humanPrompt('Merge: Fix checkout', at(1)), isMeta: true }],
    ['a subagent entry', { ...humanPrompt('Merge: Fix checkout', at(1)), isSidechain: true }],
    ['an entry without origin', { type: 'user', message: { content: 'Merge: Fix checkout' }, timestamp: at(1) }],
    ['a tool result', {
      ...humanPrompt('', at(1)),
      message: { role: 'user', content: [{ type: 'tool_result', content: 'Merge: Fix checkout' }] },
    }],
    ['a prompt with an image', {
      ...humanPrompt('', at(1)),
      message: { role: 'user', content: [{ type: 'image', source: {} }, { type: 'text', text: 'Merge: Docs' }] },
    }],
    ['an assistant entry', { type: 'assistant', message: { content: [{ type: 'text', text: 'Merge: Docs' }] } }],
    ['a quote inside a longer prompt', humanPrompt('Is this right?\nMerge: Fix checkout', at(1))],
    ['lower case', humanPrompt('merge: fix checkout', at(1))],
    ['no timestamp', { ...humanPrompt('Merge: Fix checkout', at(1)), timestamp: undefined }],
  ])('%s is no request', (_what, entry) => {
    expect(mergeRequestOf(entry)).toBeNull();
  });
});

describe('merge episodes of one coordinator', () => {
  it('Merge of a known thread -> merging of that thread from the prompt\'s time', () => {
    const episodes = new MergeEpisodes(ms(0));
    expect(episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known)).toBe('Fix checkout');
    expect(episodes.episodeOf('Fix checkout')).toEqual({ phase: 'merging', since: ms(5) });
    expect(episodes.episodeOf('Docs')).toBeUndefined();
  });

  it('merge: fix checkout, an unknown name, a peer message and a quote -> nothing', () => {
    const episodes = new MergeEpisodes(ms(0));
    expect(episodes.note(humanPrompt('merge: fix checkout', at(5)), known)).toBeNull();
    expect(episodes.note(humanPrompt('Merge: Unknown', at(6)), known)).toBeNull();
    expect(episodes.note(peerEntry('Merge: Fix checkout', at(7)), known)).toBeNull();
    expect(episodes.note(humanPrompt('see:\nMerge: Fix checkout', at(8)), known)).toBeNull();
    expect(episodes.episodeOf('Fix checkout')).toBeUndefined();
    expect(episodes.episodeOf('Unknown')).toBeUndefined();
  });

  it('Merge from the history before the live point (resumed or forked conversation, server restart) -> nothing', () => {
    const episodes = new MergeEpisodes(ms(100));
    expect(episodes.note(humanPrompt('Merge: Fix checkout', at(99)), known)).toBeNull();
    expect(episodes.episodeOf('Fix checkout')).toBeUndefined();
    expect(episodes.note(humanPrompt('Merge: Fix checkout', at(100)), known)).toBe('Fix checkout');
  });

  it('a new coordinator process moves the live point and ends an episode it outlived', () => {
    const episodes = new MergeEpisodes(ms(0));
    episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known);
    expect(episodes.processStarted(ms(50))).toEqual(['Fix checkout']);
    expect(episodes.episodeOf('Fix checkout'))
      .toEqual({ phase: 'ended', since: ms(5), endedAt: ms(50), how: 'stopped' });
    expect(episodes.note(humanPrompt('Merge: Docs', at(40)), known)).toBeNull();
  });

  it('the coordinator stops working after the Merge -> the episode ends', () => {
    const episodes = new MergeEpisodes(ms(0));
    episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known);
    expect(episodes.coordinatorStopped(ms(4))).toEqual([]);
    expect(episodes.episodeOf('Fix checkout')?.phase).toBe('merging');
    expect(episodes.coordinatorStopped(ms(30))).toEqual(['Fix checkout']);
    expect(episodes.episodeOf('Fix checkout'))
      .toEqual({ phase: 'ended', since: ms(5), endedAt: ms(30), how: 'stopped' });
  });

  it('a stop seen before the Merge entry was read, but later than it -> the episode is over at once', () => {
    const episodes = new MergeEpisodes(ms(0));
    episodes.coordinatorStopped(ms(30));
    expect(episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known)).toBe('Fix checkout');
    expect(episodes.episodeOf('Fix checkout'))
      .toEqual({ phase: 'ended', since: ms(5), endedAt: ms(30), how: 'stopped' });
    expect(episodes.note(humanPrompt('Merge: Fix checkout', at(31)), known)).toBe('Fix checkout');
    expect(episodes.episodeOf('Fix checkout')).toEqual({ phase: 'merging', since: ms(31) });
  });

  it('the coordinator sends the thread back after the Merge -> the episode ends; an earlier message does not', () => {
    const episodes = new MergeEpisodes(ms(0));
    episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known);
    expect(episodes.sentBack('Fix checkout', ms(3))).toBe(false);
    expect(episodes.sentBack('Docs', ms(9))).toBe(false);
    expect(episodes.sentBack('Fix checkout', ms(9))).toBe(true);
    expect(episodes.episodeOf('Fix checkout'))
      .toEqual({ phase: 'ended', since: ms(5), endedAt: ms(9), how: 'sent-back' });
  });

  it('a send-back read after the coordinator\'s stop -> the stopped episode counts as sent back', () => {
    const episodes = new MergeEpisodes(ms(0));
    episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known);
    expect(episodes.coordinatorStopped(ms(30))).toEqual(['Fix checkout']);
    expect(episodes.sentBack('Fix checkout', ms(3))).toBe(false);
    expect(episodes.sentBack('Fix checkout', ms(20))).toBe(true);
    expect(episodes.episodeOf('Fix checkout'))
      .toEqual({ phase: 'ended', since: ms(5), endedAt: ms(30), how: 'sent-back' });
  });

  it('a send-back read before the Merge entry, but later than it -> the episode counts as sent back', () => {
    const episodes = new MergeEpisodes(ms(0));
    expect(episodes.sentBack('Fix checkout', ms(3))).toBe(false);
    expect(episodes.sentBack('Fix checkout', ms(20))).toBe(false);
    expect(episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known)).toBe('Fix checkout');
    expect(episodes.episodeOf('Fix checkout'))
      .toEqual({ phase: 'ended', since: ms(5), endedAt: ms(20), how: 'sent-back' });
    expect(episodes.coordinatorStopped(ms(30))).toEqual([]);
    expect(episodes.episodeOf('Fix checkout')).toMatchObject({ how: 'sent-back' });
  });

  it('a message before a Merge entry read later -> the Merge starts merging as usual', () => {
    const episodes = new MergeEpisodes(ms(0));
    expect(episodes.sentBack('Fix checkout', ms(3))).toBe(false);
    expect(episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known)).toBe('Fix checkout');
    expect(episodes.episodeOf('Fix checkout')).toEqual({ phase: 'merging', since: ms(5) });
  });

  it('a send-back after the merge was saved changes nothing', () => {
    const episodes = new MergeEpisodes(ms(0));
    episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known);
    episodes.merged('Fix checkout', ms(12));
    expect(episodes.sentBack('Fix checkout', ms(20))).toBe(false);
    expect(episodes.episodeOf('Fix checkout')).toMatchObject({ phase: 'ended', how: 'merged' });
  });

  it('the merge is saved in the thread file -> the episode ends as merged', () => {
    const episodes = new MergeEpisodes(ms(0));
    episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known);
    expect(episodes.merged('Fix checkout', ms(12))).toBe(true);
    expect(episodes.episodeOf('Fix checkout'))
      .toEqual({ phase: 'ended', since: ms(5), endedAt: ms(12), how: 'merged' });
    expect(episodes.coordinatorStopped(ms(20))).toEqual([]);
    expect(episodes.episodeOf('Fix checkout')?.phase).toBe('ended');
  });

  it('a Merge absorbed into the running turn stays merging until the turn ends', () => {
    const episodes = new MergeEpisodes(ms(0));
    expect(episodes.note(absorbed('Merge: Docs', at(5)), known)).toBe('Docs');
    expect(episodes.episodeOf('Docs')?.phase).toBe('merging');
    expect(episodes.coordinatorStopped(ms(40))).toEqual(['Docs']);
  });

  it('forget drops the episode of a closed thread', () => {
    const episodes = new MergeEpisodes(ms(0));
    episodes.note(humanPrompt('Merge: Fix checkout', at(5)), known);
    episodes.forget('Fix checkout');
    expect(episodes.episodeOf('Fix checkout')).toBeUndefined();
  });
});

describe('a message from another session in a thread\'s transcript', () => {
  it('a message and an absorbed message carry their sender, its process and the time', () => {
    expect(peerMessageOf(peerEntry('I did not merge: the check failed.', at(9))))
      .toEqual({ from: COORDINATOR, pid: 4242, at: ms(9) });
    const queued = absorbed('I did not merge.', at(10), 'peer');
    (queued['attachment'] as { origin: Record<string, unknown> }).origin['from'] = COORDINATOR;
    expect(peerMessageOf(queued)).toEqual({ from: COORDINATOR, pid: 4242, at: ms(10) });
  });

  /** A message from `from` with `verifiedPeerPid` set to `verified` (absent when `undefined`). */
  const sentBy = (from: string, verified?: unknown): Record<string, unknown> => {
    const entry = peerEntry('I did not merge.', at(9), from);
    const origin = { ...(entry['origin'] as Record<string, unknown>) };
    if (verified === undefined) delete origin['verifiedPeerPid'];
    else origin['verifiedPeerPid'] = verified;
    return { ...entry, origin };
  };

  it.each([
    ['the socket name and the verified process agree', sentBy(COORDINATOR, 4242), 4242],
    ['only the socket name', sentBy(COORDINATOR), 4242],
    ['only the verified process, the socket name has no number', sentBy('uds:/tmp/cc-socks/inbox.sock', 4242), 4242],
    ['the verified process is not a number: the socket name counts', sentBy(COORDINATOR, '4242'), 4242],
    ['the socket name and the verified process differ', sentBy(COORDINATOR, 5151), undefined],
    ['a sender that is no socket (a subagent id)', sentBy('a7c3bc19e5d808853', 4242), undefined],
    ['a socket name with more after the number', sentBy('uds:/tmp/cc-socks/4242.sock.old'), undefined],
    ['a process id of 0', sentBy('uds:/tmp/cc-socks/0.sock', 0), undefined],
  ])('the sender\'s process: %s', (_what, entry, pid) => {
    expect(peerMessageOf(entry)?.pid).toBe(pid);
  });

  it.each([
    ['the owner\'s prompt', humanPrompt('I did not merge.', at(9))],
    ['a message without a sender', { ...peerEntry('x', at(9)), origin: { kind: 'peer' } }],
    ['a subagent entry', { ...peerEntry('x', at(9)), isSidechain: true }],
    ['no timestamp', { ...peerEntry('x', at(9)), timestamp: 'later' }],
  ])('%s is no message from another session', (_what, entry) => {
    expect(peerMessageOf(entry)).toBeNull();
  });
});
