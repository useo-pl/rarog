/**
 * A message Rarog has accepted never reaches a process outside Google Vertex when its conversation is from Vertex: the
 * driver asks the gate (`vertexSendGate`) again right before each key of a waiting message and right before a prompt
 * sent without the queue. The driver runs over the shared fakes; the facts are what the test says they are now.
 * The gate of `POST /messages` itself: `vertex-send.test.ts`.
 */
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { foreign } from '@rarog/shared/sentences';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { HerdrDriverDeps } from '../src/drivers/herdr-driver.ts';
import { PROMPT_QUEUE_FILENAME, createPromptQueueStore } from '../src/drivers/herdr/prompt-queue-store.ts';
import type { PromptQueueStore } from '../src/drivers/herdr/prompt-queue-store.ts';
import type { SendOptions } from '../src/drivers/types.ts';
import { HerdrStalledError } from '../src/herdr/types.ts';
import type { SendGate } from '../src/herdr/types.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { vertexSendGate } from '../src/sessions/vertex-gate.ts';
import type { VertexFacts } from '../src/sessions/vertex.ts';
import { writeCheckedSettings } from '../src/sessions/vertex-store.ts';
import {
  DIALOG_PERMISSION, PANE, base, commandOpts, composerPane, inTurn, makeDriver, pasteFlow, quiet, systemCodes,
  useDriverSandbox, userLine, waitFor,
} from './helpers/herdr-driver-atrapy.ts';
import type { ComposerPane, Fixture } from './helpers/herdr-driver-atrapy.ts';
import { FakeSupervisor } from './helpers/manager-herdr-atrapy.ts';
import { ACTIVE, WAITING, setup, takeBack } from './helpers/take-back-atrapy.ts';
import { promptLine, vertexAnswer } from './helpers/vertex-lines.ts';
import { CONVERSATION, prepareVertexRoot, startVertexServer, writeConversation } from './helpers/vertex-server.ts';

useDriverSandbox();

const ON_VERTEX: VertexFacts = { vertex: true, vertexProcess: true };
const ELSEWHERE: VertexFacts = { vertex: true, vertexProcess: false };
const NOT_READ: VertexFacts = { vertex: true, vertexProcess: undefined };

const stores: PromptQueueStore[] = [];
const newStore = (): PromptQueueStore => {
  const store = createPromptQueueStore({ dataDir: path.join(base, 'data') });
  stores.push(store);
  return store;
};
afterEach(async () => {
  await Promise.all(stores.splice(0).map((store) => store.close()));
});
const onDisk = (): (string | undefined)[] => (JSON.parse(
  readFileSync(path.join(base, 'data', PROMPT_QUEUE_FILENAME), 'utf8'),
) as { entries: { text?: string }[] }).entries.map((entry) => entry.text);

type Gate = SendGate | undefined;

interface VertexPane {
  readonly fx: Fixture;
  readonly pane: ComposerPane;
  readonly facts: { now: VertexFacts | null };
  readonly registry: { now: typeof ACTIVE };
  /** Runs at each read of the CLI registry: a fact that changes in the middle of an attempt. */
  readonly during: { registryRead: () => void };
  readonly logs: string[];
}

async function vertexPane(
  now: VertexFacts | null, status: 'working' | 'idle' = 'working', deps: Partial<HerdrDriverDeps> = {},
): Promise<VertexPane> {
  const facts = { now };
  const registry = { now: ACTIVE };
  const during = { registryRead: (): void => {} };
  const logs: string[] = [];
  const fx = await makeDriver({
    agent: { status },
    deps: {
      promptRetryMs: 5, promptFieldPollMs: 2, promptSubmitSettleMs: 20, stallSettleMs: 5,
      logger: (line) => logs.push(line),
      consentRegistryRead: () => { during.registryRead(); return Promise.resolve(registry.now); },
      sendGate: vertexSendGate(() => facts.now),
      ...deps,
    },
  });
  return { fx, pane: composerPane(fx), facts, registry, during, logs };
}

const say = (fx: Fixture, text: string, opts: SendOptions = {}): void => {
  fx.driver.send(text, undefined, undefined, { echo: `echo of ${text}`, ...opts });
};
/** Echoes given back; the driver may give one back twice, and the manager then skips the second. */
const refusedEchoes = (fx: Fixture): string[] => [...new Set(
  fx.events.flatMap((event) => (event.type === 'echo-refused' ? [event.token] : [])),
)];
const escapes = (fx: Fixture): number => fx.client.calls.filter((call) => call.method === 'send_keys').length;

describe('a message that waits in the queue', () => {
  it('is not pasted once the process no longer runs on Vertex, and goes exactly once when it does again', async () => {
    const { fx, pane, facts, registry, logs } = await vertexPane(ON_VERTEX);
    registry.now = WAITING;
    say(fx, 'go on');
    await quiet();
    facts.now = ELSEWHERE;
    registry.now = ACTIVE;
    await waitFor(() => logs.includes(`send: message for pane ${PANE} waits (registry)`), 'the message waits');
    await quiet();
    expect(pasteFlow(fx)).toEqual([]);

    facts.now = ON_VERTEX;
    await waitFor(() => pane.submitted.length === 1, 'the Enter');
    await quiet();
    expect(pasteFlow(fx)).toEqual(['paste:go on', 'enter']);
    expect(refusedEchoes(fx)).toEqual([]);
    expect(systemCodes(fx.events)).toEqual([]);
  });

  it('is not pasted when the process stops running on Vertex in the middle of the attempt', async () => {
    const { fx, pane, facts } = await vertexPane(ON_VERTEX);
    const getAgent = fx.client.getAgent;
    let asked = 0;
    fx.client.getAgent = () => {
      asked += 1;
      facts.now = ELSEWHERE;
      return getAgent();
    };
    say(fx, 'go on');
    await waitFor(() => asked === 1, 'the attempt');
    await quiet();
    expect(pasteFlow(fx)).toEqual([]);

    fx.client.getAgent = getAgent;
    facts.now = ON_VERTEX;
    await waitFor(() => pane.submitted.length === 1, 'the Enter');
    expect(pasteFlow(fx)).toEqual(['paste:go on', 'enter']);
  });

  it('gets no Enter when the process stops running on Vertex after the paste; later one Enter, no second paste',
    async () => {
      const { fx, pane, facts, logs } = await vertexPane(ON_VERTEX);
      const paste = fx.client.pasteText;
      fx.client.pasteText = async (paneId, text) => {
        await paste(paneId, text);
        facts.now = ELSEWHERE;
      };
      say(fx, 'go on');
      await waitFor(() => logs.some((line) => line.startsWith('send: vertex after paste')), 'the held Enter');
      await quiet();
      expect(pasteFlow(fx)).toEqual(['paste:go on']);
      expect(pane.field).toBe('go on');

      facts.now = ON_VERTEX;
      await waitFor(() => pane.submitted.length === 1, 'the Enter');
      await quiet();
      expect(pasteFlow(fx)).toEqual(['paste:go on', 'enter']);
      expect(pane.submitted).toEqual(['go on']);
    });

  it('is not pasted a second time when its text left the field while the Enter was held', async () => {
    const { fx, pane, facts, logs } = await vertexPane(ON_VERTEX);
    const paste = fx.client.pasteText;
    fx.client.pasteText = async (paneId, text) => {
      await paste(paneId, text);
      facts.now = ELSEWHERE;
    };
    say(fx, 'go on');
    await waitFor(() => logs.some((line) => line.startsWith('send: vertex after paste')), 'the held Enter');
    pane.field = '';
    pane.draw();
    facts.now = ON_VERTEX;
    await waitFor(() => logs.some((line) => line.includes('taken after paste')), 'the empty field');
    await quiet();
    expect(pasteFlow(fx)).toEqual(['paste:go on']);
  });

  it('clears no text Rarog left in the field while the process runs outside Vertex', async () => {
    const { fx, pane, facts, during } = await vertexPane(ON_VERTEX);
    const submit = fx.client.sendPromptSubmit;
    // A `UserPromptSubmit` hook blocks the first message: the CLI puts its text back into the field.
    fx.client.sendPromptSubmit = async (paneId) => {
      fx.client.sendPromptSubmit = submit;
      await submit(paneId);
      pane.field = 'first';
      pane.draw();
    };
    say(fx, 'first');
    await waitFor(() => pane.submitted.length === 1, 'the first Enter');
    await quiet();
    during.registryRead = () => { facts.now = ELSEWHERE; };
    say(fx, 'second');
    await waitFor(() => facts.now === ELSEWHERE, 'the attempt');
    await quiet();
    expect(escapes(fx)).toBe(0);
    expect(pane.field).toBe('first');

    during.registryRead = () => {};
    facts.now = ON_VERTEX;
    await waitFor(() => pane.submitted.length === 2, 'the second Enter');
    expect(pane.submitted).toEqual(['first', 'second']);
  });

  it('restored after a server restart waits the same way, still on disk, and goes exactly once', async () => {
    const before = newStore();
    const first = await vertexPane(ON_VERTEX, 'working', { promptStore: before });
    first.registry.now = WAITING;
    say(first.fx, 'go on');
    await first.fx.driver.queueSaved?.();
    void before.close();
    first.fx.driver.dispose();

    const { fx, pane, facts, logs } = await vertexPane(NOT_READ, 'working', { promptStore: newStore() });
    await waitFor(() => logs.includes(`send: message for pane ${PANE} waits (vertex)`), 'the restored message waits');
    await quiet();
    expect(pasteFlow(fx)).toEqual([]);
    expect(onDisk()).toEqual(['go on']);

    facts.now = ON_VERTEX;
    await waitFor(() => pane.submitted.length === 1, 'the Enter');
    await quiet();
    expect(pasteFlow(fx)).toEqual(['paste:go on', 'enter']);
  });

  it('is gone after a restart of herdr: nothing of it goes to the new process', async () => {
    const promptStore = newStore();
    const first = await vertexPane(ELSEWHERE, 'working', { promptStore });
    say(first.fx, 'go on');
    await first.fx.driver.queueSaved?.();
    expect(onDisk()).toEqual(['go on']);
    first.fx.driver.dispose(); // The pane is gone while the server runs on.

    const { fx } = await vertexPane(ON_VERTEX, 'working', { promptStore });
    await waitFor(() => onDisk().length === 0, 'the message leaves the disk');
    await quiet();
    expect(pasteFlow(fx)).toEqual([]);
  });

  it.each([
    ['not pasted yet', false],
    ['pasted, without its Enter', true],
  ])('can be taken back into the app while the gate holds it: %s', async (_name, pasted) => {
    const facts = { now: pasted ? ON_VERTEX : ELSEWHERE };
    const { fx, pane, logs } = await setup({
      transcript: userLine('start'), deps: { sendGate: vertexSendGate(() => facts.now) },
    });
    const paste = fx.client.pasteText;
    fx.client.pasteText = async (paneId, text) => {
      await paste(paneId, text);
      facts.now = ELSEWHERE;
    };
    say(fx, 'go on');
    await waitFor(() => logs.some((line) => /\(vertex\)|vertex after paste/.test(line)), 'the held message');

    expect(await takeBack(fx)).toMatchObject({ cli: [], rarog: [{ text: 'go on' }], fieldCleanup: 'done' });
    expect(pane.field.join('')).toBe('');
    facts.now = ON_VERTEX;
    await quiet();
    expect(pane.submitted).toEqual([]);
  });
});

describe('a message sent without the queue', () => {
  it.each([
    ['a message', 'go on', ELSEWHERE, 'session.vertex-not-running'],
    ['a message, the process not read yet', 'go on', NOT_READ, 'session.vertex-process-unknown'],
    ['a slash command', '/compact', ELSEWHERE, 'session.vertex-not-running'],
  ])('%s is refused with its echo and the reason; the next one goes when it may', async (_name, text, now, code) => {
    const { fx, facts } = await vertexPane(now, 'idle');
    say(fx, text, commandOpts(text));
    await waitFor(() => systemCodes(fx.events).length === 1, 'the refusal');
    expect(systemCodes(fx.events)).toEqual([code]);
    expect(refusedEchoes(fx)).toEqual([`echo of ${text}`]);
    await quiet();
    expect(pasteFlow(fx)).toEqual([]);

    facts.now = ON_VERTEX;
    say(fx, text, commandOpts(text));
    await waitFor(() => pasteFlow(fx).length === 1, 'the prompt');
    expect(pasteFlow(fx)).toEqual([`prompt:${text}`]);
  });

  it('is refused on a fact that changed while the driver looked at the pane', async () => {
    const { fx, facts, during } = await vertexPane(ON_VERTEX, 'idle');
    during.registryRead = () => { facts.now = ELSEWHERE; };
    say(fx, 'go on');
    await waitFor(() => refusedEchoes(fx).length === 1, 'the refusal');
    expect(pasteFlow(fx)).toEqual([]);
  });

  it('is not sent again after a stall once the process no longer runs on Vertex', async () => {
    const { fx, facts, pane } = await vertexPane(ON_VERTEX, 'idle');
    fx.client.promptErrors.push(new HerdrStalledError(foreign('agent_prompt_stalled')));
    pane.field = 'go on';
    pane.draw();
    // The driver finds the text in the field and clears it before the second prompt.
    const press = fx.client.sendKeys;
    fx.client.sendKeys = async (paneId, pressed) => {
      await press(paneId, pressed);
      facts.now = ELSEWHERE;
    };
    say(fx, 'go on');
    await waitFor(() => refusedEchoes(fx).length === 1, 'the refusal');
    await quiet();
    expect(pasteFlow(fx)).toEqual(['prompt:go on']);
    expect(systemCodes(fx.events)).toEqual(['session.vertex-not-running']);
    expect(pane.field).toBe('');
  });
});

describe('what the gate leaves alone', () => {
  it('`/exit`, an interrupt, a dialog answer and a control command go to a process outside Vertex', async () => {
    const { fx, pane } = await vertexPane(ELSEWHERE, 'idle');
    expect(await fx.driver.requestExit?.()).toBe(true);
    inTurn(fx);
    fx.driver.interrupt();
    await waitFor(() => escapes(fx) === 1, 'the interrupt');
    pane.dialog = DIALOG_PERMISSION;
    pane.draw();
    fx.driver.respondPermission('p-1', 'deny');
    await waitFor(() => escapes(fx) === 2, 'the answer');
    pane.dialog = null;
    pane.draw();
    fx.driver.sendCommands?.(['/effort high']);
    await waitFor(() => pasteFlow(fx).length === 2, 'the control command');
    expect(pasteFlow(fx)).toEqual(['prompt:/exit', 'prompt:/effort high']);
  });

  it.each([
    ['the protection off', null],
    ['a conversation not from Vertex', { vertex: false, vertexProcess: false }],
    ['a conversation nothing is known of yet', { vertex: undefined, vertexProcess: undefined }],
  ])('%s: a message goes through the queue and without it', async (_name, now) => {
    const queued = await vertexPane(now);
    say(queued.fx, 'go on');
    await waitFor(() => queued.pane.submitted.length === 1, 'the Enter');
    expect(pasteFlow(queued.fx)).toEqual(['paste:go on', 'enter']);

    const direct = await vertexPane(now, 'idle');
    say(direct.fx, 'go on');
    await waitFor(() => pasteFlow(direct.fx).length === 1, 'the prompt');
    expect(pasteFlow(direct.fx)).toEqual(['prompt:go on']);
    expect(refusedEchoes(direct.fx)).toEqual([]);
  });
});

describe('the gate the manager hands over with a pane', () => {
  const SHA = 'c'.repeat(64);
  const stops: (() => Promise<void>)[] = [];
  afterEach(async () => {
    for (const stop of stops.splice(0)) await stop();
    vi.restoreAllMocks();
  });

  /** The gates in the order of the attached panes; the first is a Vertex conversation resumed on the subscription. */
  async function attachedGates(protection: boolean): Promise<{ manager: Manager; root: string; gates: () => Gate[] }> {
    const root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-gate-')));
    stops.push(() => Promise.resolve(rmSync(root, { recursive: true, force: true })));
    const dataDir = path.join(root, 'data');
    mkdirSync(dataDir);
    prepareVertexRoot(root);
    if (protection) writeCheckedSettings(dataDir, { file: path.join(root, 'vertex.json'), sha256: SHA }).commit();
    writeConversation(root, promptLine(), vertexAnswer());
    const attach = vi.spyOn(FakeSupervisor.prototype, 'attach');
    const server = await startVertexServer({ root, dataDir, argv: ['claude', '--resume', CONVERSATION] });
    stops.unshift(server.stop);
    return {
      manager: server.manager, root,
      gates: () => (attach.mock.calls as unknown as [string, Gate][]).map(([, gate]) => gate),
    };
  }

  it('refuses for a found session by the facts of now, without a new attach', async () => {
    const { gates } = await attachedGates(true);
    await vi.waitFor(() => {
      expect(gates().map((gate) => gate?.()?.ref.code)).toEqual(['session.vertex-not-running']);
    }, { timeout: 5_000 });
  });

  it('lets a session Rarog has just started take messages', async () => {
    const { manager, root, gates } = await attachedGates(true);
    await manager.create({ cwd: path.join(root, 'atlas') });
    expect(gates()).toHaveLength(2);
    expect(gates()[1]?.()).toBeNull();
  });

  it('never refuses with the protection off', async () => {
    const { gates } = await attachedGates(false);
    expect(gates().map((gate) => gate?.())).toEqual([null]);
  });
});

it('the server start hands the gate to the driver', () => {
  // The dependency is optional for the many drivers of the tests, so neither they nor the types notice it missing.
  const main = readFileSync(new URL('../src/index.ts', import.meta.url), 'utf8');
  expect(main).toContain('sendGate: ctx.sendGate,');
});
