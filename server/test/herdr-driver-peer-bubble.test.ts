/**
 * A message from another session shown as a prompt bubble (a coordinator's thread, `crossSessionPrompts`) through the
 * herdr driver (`drivers/herdr-driver.ts`, the follower's `message` and `history`), with the shared fakes and a real
 * follower over the conversation file. The bubble is no prompt of this pane's field: Rarog did not type it and the
 * owner did not either.
 *
 * - the prompt Esc hands back stays the turn's own prompt, live and from the history;
 * - the field held by a prompt a hook blocked stays held;
 * - the field held by a prompt the CLI handed back after a turn stays held, even when the bubble has its text;
 * - the bubble still reaches the manager once, as one `message` without the mark, and adds no `turn-input`.
 */
import { appendFile } from 'node:fs/promises';
import { describe, expect, it } from 'vitest';
import type { DriverEvent } from '../src/drivers/types.ts';
import type { HerdrDriverDeps } from '../src/drivers/herdr-driver.ts';
import { createJsonlFollower } from '../src/herdr/jsonl-follow.ts';
import {
  EMPTY_FIELD, SESSION, TIMING, blockedLine, fieldScreen, inTurn, makeDriver, quiet, root, useDriverSandbox, userLine,
  waitFor,
} from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';

useDriverSandbox();

const PROMPT = 'Refactor the parser and keep the tests green';
const COORDINATOR_SOCKET = 'uds:/tmp/cc-socks/41001.sock';

/** The pane is a coordinator's thread: messages from other sessions are bubbles. */
const THREAD_FOLLOW: Partial<HerdrDriverDeps> = {
  follow: (o) => createJsonlFollower({ ...o, root, watch: false, timing: TIMING, crossSessionPrompts: () => true }),
  returnedPromptWaitMs: 150, promptFieldPollMs: 5, interruptProbeDelaysMs: [],
};

/**
 * A message from the coordinator as Claude Code 2.1.331 writes it: a meta `user` entry when the receiver is idle, a
 * queue attachment when it is absorbed into a running turn.
 */
function peerLine(text: string, carrier: 'idle' | 'absorbed' = 'idle'): string {
  const origin = {
    kind: 'peer', from: COORDINATOR_SOCKET, verifiedPeerPid: 41001, name: '[C] Atlas', body: text,
    verifiedLocal: true,
  };
  const envelope = `<cross-session-message from="${COORDINATOR_SOCKET}" from-name="[C] Atlas">\n${text}\n`
    + '</cross-session-message>';
  const common = { isSidechain: false, timestamp: new Date().toISOString(), sessionId: SESSION };
  const entry = carrier === 'idle'
    ? { ...common, type: 'user', isMeta: true, origin, message: { role: 'user', content: envelope } }
    : {
      ...common, type: 'attachment',
      attachment: { type: 'queued_command', prompt: envelope, commandMode: 'prompt', origin, isMeta: true },
    };
  return `${JSON.stringify(entry)}\n`;
}

const userMessages = (events: readonly DriverEvent[]): Extract<DriverEvent, { type: 'message' }>[] =>
  events.filter((e): e is Extract<DriverEvent, { type: 'message' }> => e.type === 'message' && e.role === 'user');

/** Appends the bubble and waits until the driver passed it to the manager. */
async function bubble(fx: Fixture, text: string, carrier: 'idle' | 'absorbed' = 'idle'): Promise<void> {
  const before = userMessages(fx.events).length;
  await appendFile(fx.transcript, peerLine(text, carrier));
  await waitFor(() => userMessages(fx.events).length > before, 'bubble from the coordinator');
}

/** The screen each read after the `escape` gets. */
function afterEscape(fx: Fixture, screen: string): void {
  const raw = fx.client.sendKeys;
  fx.client.sendKeys = (paneId, keys) => {
    if (keys.length === 1 && keys[0] === 'escape') fx.client.screenText = screen;
    return raw(paneId, keys);
  };
}

/** The field shows `text`; an Esc pair empties it. */
function field(fx: Fixture, text: string): void {
  fx.client.screenText = fieldScreen(text);
  const raw = fx.client.sendKeys;
  fx.client.sendKeys = (paneId, keys) => {
    if (keys.length === 2) fx.client.screenText = EMPTY_FIELD;
    return raw(paneId, keys);
  };
}

const escPairs = (fx: Fixture): number => fx.client.calls
  .filter((c) => c.method === 'send_keys' && c.keys?.length === 2).length;

describe('herdr driver: a bubble from another session is no prompt of the field', () => {
  it('a bubble absorbed into the turn: Esc still hands back the turn\'s own prompt', async () => {
    const fx = await makeDriver({ deps: THREAD_FOLLOW });
    fx.client.screenText = EMPTY_FIELD;
    fx.driver.send(PROMPT);
    await waitFor(() => fx.client.calls.some((c) => c.method === 'prompt'), 'prompt sent');
    await quiet();
    inTurn(fx);
    await bubble(fx, 'Keep the old rounding for refunds.', 'absorbed');
    afterEscape(fx, fieldScreen(PROMPT));
    expect(await fx.driver.interrupt()).toBe(true);
    expect(await fx.driver.returnedPrompt?.()).toBe(PROMPT);
  });

  it('a bubble after the owner\'s prompt in the history: Esc hands back the owner\'s prompt', async () => {
    const fx = await makeDriver({
      deps: THREAD_FOLLOW, transcript: `${userLine(PROMPT)}${peerLine('The rounding lives in cart.ts.')}`,
    });
    await waitFor(() => fx.events.some((e) => e.type === 'history'), 'history');
    fx.client.screenText = EMPTY_FIELD;
    inTurn(fx);
    afterEscape(fx, fieldScreen(PROMPT));
    expect(await fx.driver.interrupt()).toBe(true);
    expect(await fx.driver.returnedPrompt?.()).toBe(PROMPT);
  });

  it('a prompt a hook blocked stays in the field after a bubble', async () => {
    const marked: string[] = [];
    const fx = await makeDriver({ deps: { ...THREAD_FOLLOW, markSent: (key) => marked.push(key) } });
    const leftover = (): boolean => (fx.driver as unknown as { blockedLeftover: boolean }).blockedLeftover;
    fx.driver.send('blocked prompt');
    await waitFor(() => marked.length === 1, 'prompt sent');
    await appendFile(fx.transcript, blockedLine('blocked prompt'));
    await waitFor(() => fx.events.some((e) => e.type === 'prompt-blocked'), 'block entry');
    expect(leftover()).toBe(true);
    await bubble(fx, 'Run the cart tests.');
    expect(leftover()).toBe(true);
  });

  it('a prompt handed back after the turn stays in the field after a bubble with its text', async () => {
    const fx = await makeDriver({ deps: THREAD_FOLLOW, transcript: userLine('start') });
    await waitFor(() => fx.driver.defersEcho?.('held in the turn', null) === true, 'conversation file found');
    field(fx, 'held in the turn');
    const verdicts = await fx.driver.checkHeldLeftover?.([{ token: 't1', text: 'held in the turn' }], () => true);
    expect(verdicts?.get('t1')).toBe('not-taken');
    await bubble(fx, 'held in the turn');
    const before = escPairs(fx);
    fx.driver.send('next message');
    await waitFor(() => fx.client.calls.filter((c) => c.method === 'prompt').length === 1, 'next send');
    expect(escPairs(fx) - before).toBe(1);
  });

  it('the bubble reaches the manager once, without the mark, and adds no turn input; so does one in the history',
    async () => {
      const fx = await makeDriver({
        deps: THREAD_FOLLOW, transcript: `${userLine('start')}${peerLine('Start with the cart.')}`,
      });
      await waitFor(() => fx.events.some((e) => e.type === 'history'), 'history');
      const history = fx.events.find((e): e is Extract<DriverEvent, { type: 'history' }> => e.type === 'history');
      expect(history?.messages.filter((m) => m.role === 'user')).toHaveLength(2);
      await bubble(fx, 'The rounding lives in cart.ts.');
      await quiet();
      expect(userMessages(fx.events)).toHaveLength(1);
      expect(fx.events.filter((e) => e.type === 'turn-input')).toEqual([]);
      expect(JSON.stringify(fx.events)).not.toContain('"peer"');
    });
});
