/**
 * The owner's turn of a session summary (`server/src/sessions/owner-turn.ts`): after the owner's last message of the
 * current engine conversation stands an agent message with a question block. The rule table at the level of the
 * function, over a real `Session`; every clearing case starts from a proven `true`. The full path from a conversation
 * file line to the summary frame is in `owner-turn-follow.test.ts`.
 */
import { describe, expect, it } from 'vitest';
import { foreign } from '@rarog/shared/sentences';
import type { TranscriptNotice } from '@rarog/shared';
import { ownerTurn } from '../src/sessions/owner-turn.ts';
import { Session } from '../src/sessions/session.ts';
import type { MessageExtra } from '../src/sessions/session.ts';
import type { InternalBlock } from '../src/drivers/types.ts';
import { historyWithoutEcho } from '../src/herdr/history-steps.ts';
import { parseImportLine, parseTranscriptTail } from '../src/transcript-import.ts';
import { agentLine, userLine } from './helpers/plik-rozmowy.ts';

const AT = '2026-11-20T10:00:00.000Z';
const QUESTION = 'The layout is done.\n\n**To you:** move the lists to the grid now, or keep the old layout?';
const NOTICE: TranscriptNotice = { kind: 'command', outcome: 'done', name: 'pnpm test' };

function session(): Session {
  return new Session({
    id: 's1', cwd: '/Users/demo/Projects/atlas', title: 'atlas', state: 'waiting-input', stateSince: AT,
    createdAt: AT, lastActivityAt: AT,
  });
}

const text = (value: string): InternalBlock[] => [{ type: 'text', text: foreign(value) }];

function user(s: Session, value = 'go on', extra: MessageExtra = {}): void {
  s.appendMessage('user', text(value), AT, undefined, extra);
}
function agent(s: Session, value = QUESTION): void {
  s.appendMessage('assistant', text(value), AT);
}
function system(s: Session, value: string, extra: MessageExtra = {}): void {
  s.appendMessage('system', text(value), AT, undefined, extra);
}

/** A session whose last message asks the owner. */
function asked(): Session {
  const s = session();
  user(s, 'rewrite the panel');
  agent(s);
  return s;
}

describe('owner turn: an agent question after the owner\'s last message', () => {
  it('no message, or messages without a question: false', () => {
    expect(ownerTurn(session())).toBe(false);
    const s = session();
    user(s);
    agent(s, 'Done, the tests pass.');
    expect(ownerTurn(s)).toBe(false);
  });

  it('a question after the owner\'s prompt: true, also with later agent messages without one', () => {
    const s = asked();
    expect(ownerTurn(s)).toBe(true);
    agent(s, 'One more note: the build is green.');
    expect(ownerTurn(s)).toBe(true);
  });

  it('a question block inside a code block or a list does not count', () => {
    const s = session();
    user(s);
    agent(s, '```\n**To you:** not a question\n```');
    agent(s, '- **To you:** not a question either');
    expect(ownerTurn(s)).toBe(false);
  });

  it.each<[string, (s: Session) => void]>([
    ['a prompt (from the app, from the terminal, a prompt-type command, an interrupted prompt)', (s) => user(s)],
    ['a prompt blocked by a hook, after a restart (a note with `promptBlocked`)', (s) => {
      system(s, 'Prompt blocked by a hook', { promptBlocked: { reason: 'policy says no', prompt: 'go on' } });
    }],
  ])('the owner answers with %s: true, then false', (_label, answer) => {
    const s = asked();
    expect(ownerTurn(s)).toBe(true);
    answer(s);
    expect(ownerTurn(s)).toBe(false);
  });

  it('a prompt sent from the app during a turn and held as a deferred echo: true, then false from the send', () => {
    const s = asked();
    expect(ownerTurn(s)).toBe(true);
    s.heldEchoes.push({ token: 't1', blocks: text('go on'), text: 'go on', clientMessageId: 'c1', heldAtMs: 0 });
    expect(ownerTurn(s)).toBe(false);
  });

  it.each<[string, (s: Session) => void]>([
    ['the app\'s echo of a local command (`/rename`), with the mark', (s) => {
      user(s, '/rename demo', { notFromOwner: true });
    }],
    ['a local command note (from the terminal, or the app\'s after a restart)', (s) => system(s, '/rename demo')],
    ['a background task notice', (s) => user(s, 'Background command "pnpm test" completed', { notice: NOTICE })],
    ['a message from another session, with the mark', (s) => user(s, 'merge done', { notFromOwner: true })],
  ])('%s does not clear the turn', (_label, input) => {
    const s = asked();
    input(s);
    expect(ownerTurn(s)).toBe(true);
  });

  it('only the current engine conversation counts (`conversationStartSeq`)', () => {
    const s = asked();
    expect(ownerTurn(s)).toBe(true);
    // `/clear`: the question belongs to the previous conversation.
    s.conversationStartSeq = s.ring.lastSeq;
    expect(ownerTurn(s)).toBe(false);
    // A question of the new conversation counts without a prompt in it: the owner's prompt before the move does not.
    agent(s);
    expect(ownerTurn(s)).toBe(true);
    // The boundary is exclusive: the question at `conversationStartSeq` itself is the previous conversation's.
    s.conversationStartSeq = s.ring.lastSeq;
    expect(ownerTurn(s)).toBe(false);
  });

  it('the mark stays on the server: the transcript message does not carry it', () => {
    const s = asked();
    user(s, 'merge done', { notFromOwner: true });
    expect(ownerTurn(s)).toBe(true);
    expect(s.recentMessages().at(-1)).not.toHaveProperty('notFromOwner');
  });

  it('a long turn ends with the question: true live and after a history import that merges it over the size cap', () => {
    // Two long agent entries and the question: the history merges them into one message cut at the message cap.
    const file = userLine('rewrite the panel', 0) + agentLine('a'.repeat(140_000), 1) + agentLine('b'.repeat(140_000), 2)
      + agentLine(QUESTION, 3);
    const live = session();
    for (const line of file.split('\n')) {
      const entry = parseImportLine(line);
      if (entry?.message === null || entry?.message === undefined) continue;
      live.appendMessage(entry.message.role, entry.message.blocks, entry.message.at);
    }
    expect(live.messageCount).toBe(4);
    expect(ownerTurn(live)).toBe(true);
    const restored = session();
    for (const m of historyWithoutEcho(parseTranscriptTail(file, { dropFirstLine: false }).messages)) {
      restored.appendMessage(m.role, m.blocks, m.at);
    }
    expect(restored.messageCount).toBe(2);
    expect(ownerTurn(restored)).toBe(true);
  });
});
