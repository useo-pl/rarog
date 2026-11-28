/**
 * The transcript follower every herdr pane gets with the coordination overlay (`bootstrap/coordination.ts`,
 * `coordinationFollower`): a message from another session is a prompt bubble only while the overlay says the followed
 * conversation is a coordinator's thread or a coordinator, asked at every line.
 *
 * - a thread: the coordinator's message is a bubble, also when a send from Rarog with the same text waits for its echo;
 * - another session: the same message gives no bubble;
 * - a session that becomes a thread while followed: the next message is a bubble;
 * - the history read of a thread carries the bubble too;
 * - live and in the history, the bubble carries the mark of a message from another session for the driver, which
 *   drops it before the manager (`herdr-driver-peer-bubble.test.ts`).
 */
import { readFileSync } from 'node:fs';
import { appendFile, mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { coordinationFollower } from '../src/bootstrap/coordination.ts';
import { projectSlug } from '../src/cli-store.ts';
import type { FollowEvent, JsonlFollower } from '../src/herdr/jsonl-follow.ts';

const CWD = '/Users/u/Projects/atlas/.claude/worktrees/fix-checkout';
const THREAD = '3c9e7a10-52d4-5f8b-a1e6-7b0d2c4f9e11';
const TIMING = { batchMs: 15, statTickMs: 8, missingFastMs: 8, missingWindowMs: 200, missingSlowMs: 16 };
const LINES = readFileSync(join(import.meta.dirname, 'fixtures/herdr/transcript-peer-2.1.331.jsonl'), 'utf8')
  .split('\n').filter((line) => line !== '');
/** The owner's brief, the thread's answer, and the coordinator's message to the idle thread. */
const [BRIEF_LINE, ANSWER_LINE, , , PEER_LINE] = LINES as [string, string, string, string, string];
const PEER_TEXT = 'The rounding lives in cart.ts. Fix it and run the cart tests.';

let root = '';
const followers: JsonlFollower[] = [];

beforeEach(async () => {
  root = await mkdtemp(join(tmpdir(), 'cfol-'));
  await mkdir(join(root, projectSlug(CWD)), { recursive: true });
});

afterEach(async () => {
  for (const follower of followers.splice(0)) follower.close();
  await rm(root, { recursive: true, force: true });
});

const file = (): string => join(root, projectSlug(CWD), `${THREAD}.jsonl`);

function follow(isThread: () => boolean): { follower: JsonlFollower; events: FollowEvent[] } {
  const make = coordinationFollower({
    crossSessionPrompts: (conversation) => conversation === THREAD && isThread(), transcriptEntry: () => undefined,
  }, { root, watch: false, timing: TIMING });
  const follower = make({ cwd: CWD, agentSessionId: THREAD });
  followers.push(follower);
  const events: FollowEvent[] = [];
  void (async () => {
    for await (const event of follower.events) events.push(event);
  })();
  return { follower, events };
}

async function waitFor(predicate: () => boolean, label: string): Promise<void> {
  const deadline = Date.now() + 10_000;
  while (!predicate()) {
    if (Date.now() > deadline) throw new Error(`timeout: ${label}`);
    await new Promise((resolve) => setTimeout(resolve, 4));
  }
}

/** Text of the blocks; text from the transcript is a foreign value (`{ text }`). */
const textOf = (blocks: readonly { type: string; text?: unknown }[]): string => blocks.map((block) => {
  const text = block.text;
  if (typeof text === 'string') return text;
  return typeof text === 'object' && text !== null ? String((text as { text?: unknown }).text ?? '') : '';
}).join('');
const userBubbles = (events: readonly FollowEvent[]): string[] => events.flatMap((event) => {
  if (event.type === 'message' && event.role === 'user') return [textOf(event.blocks)];
  if (event.type === 'history') return event.messages.filter((m) => m.role === 'user').map((m) => textOf(m.blocks));
  return [];
});
const primed = (events: readonly FollowEvent[]): boolean => events.some((event) => event.type === 'history');

describe('coordination follower', () => {
  it('a thread shows the coordinator\'s message, also when a send from Rarog with the same text waits', async () => {
    await writeFile(file(), `${BRIEF_LINE}\n${ANSWER_LINE}\n`);
    const { follower, events } = follow(() => true);
    await waitFor(() => primed(events), 'history');
    follower.dropEcho(PEER_TEXT);
    await appendFile(file(), `${PEER_LINE}\n`);
    await waitFor(() => userBubbles(events).includes(PEER_TEXT), 'peer bubble');
  });

  it('another session gives no bubble for the same message', async () => {
    await writeFile(file(), `${BRIEF_LINE}\n${ANSWER_LINE}\n`);
    const { events } = follow(() => false);
    await waitFor(() => primed(events), 'history');
    await appendFile(file(), `${PEER_LINE}\n`);
    await waitFor(() => events.some((event) => event.type === 'turn-input'), 'hidden turn input');
    expect(userBubbles(events)).not.toContain(PEER_TEXT);
  });

  it('a session that becomes a thread while followed shows the next message', async () => {
    await writeFile(file(), `${BRIEF_LINE}\n${ANSWER_LINE}\n`);
    let thread = false;
    const { events } = follow(() => thread);
    await waitFor(() => primed(events), 'history');
    thread = true;
    await appendFile(file(), `${PEER_LINE}\n`);
    await waitFor(() => userBubbles(events).includes(PEER_TEXT), 'peer bubble');
  });

  it('the history read of a thread carries the bubble', async () => {
    await writeFile(file(), `${BRIEF_LINE}\n${ANSWER_LINE}\n${PEER_LINE}\n`);
    const { events } = follow(() => true);
    await waitFor(() => primed(events), 'history');
    expect(userBubbles(events)).toContain(PEER_TEXT);
    // The mark goes to the driver with the bubble only, never with the owner's brief.
    const history = events.find((event) => event.type === 'history');
    const marked = history?.type === 'history' ? history.messages.filter((m) => m.peer === true) : [];
    expect(marked.map((m) => textOf(m.blocks))).toEqual([PEER_TEXT]);
  });

  it('a live bubble carries the mark of a message from another session', async () => {
    await writeFile(file(), `${BRIEF_LINE}\n${ANSWER_LINE}\n`);
    const { events } = follow(() => true);
    await waitFor(() => primed(events), 'history');
    await appendFile(file(), `${PEER_LINE}\n`);
    await waitFor(() => userBubbles(events).includes(PEER_TEXT), 'peer bubble');
    expect(events.filter((event) => event.type === 'message' && event.role === 'user'))
      .toMatchObject([{ peer: true }]);
  });
});
