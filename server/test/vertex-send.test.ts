/**
 * A message to a Vertex conversation goes only to a process that runs on Vertex; anything else is refused before the
 * prompt reaches the pane. A real manager over a found pane; what went to the pane is what the driver was told.
 * How the facts themselves come to be: `vertex.test.ts`.
 */
import { appendFileSync, mkdirSync, mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { projectSlug } from '../src/cli-store.ts';
import { BadStateError } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { writeCheckedSettings } from '../src/sessions/vertex-store.ts';
import { VertexSessions } from '../src/sessions/vertex.ts';
import { makeDeps } from './helpers/manager-herdr-atrapy.ts';
import type { FakeDeps } from './helpers/manager-herdr-atrapy.ts';
import { promptLine, subscriptionAnswer, vertexAnswer } from './helpers/vertex-lines.ts';
import { CONVERSATION, prepareVertexRoot, startVertexServer, writeConversation } from './helpers/vertex-server.ts';
import type { VertexServer } from './helpers/vertex-server.ts';

const SHA = 'c'.repeat(64);
const PNG = 'data:image/png;base64,iVBORw0KGgo=';
const NOTES = { name: 'notes.txt', dataUrl: 'data:text/plain;base64,aGVsbG8=' };

let root = '';
let dataDir = '';
const stops: (() => Promise<void>)[] = [];

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-send-')));
  dataDir = path.join(root, 'data');
  mkdirSync(dataDir);
  prepareVertexRoot(root);
});
afterEach(async () => {
  for (const stop of stops.splice(0)) await stop();
  rmSync(root, { recursive: true, force: true });
});

const turnOn = (): void => {
  writeCheckedSettings(dataDir, { file: path.join(root, 'vertex.json'), sha256: SHA }).commit();
};
const onVertex = (): string[] => [
  'claude', '--settings', path.join(dataDir, 'vertex', 'settings', `${SHA}.json`), '--resume', CONVERSATION,
];
const onSubscription = ['claude', '--resume', CONVERSATION];

async function start(argv: string[] | null, herdrDeps: FakeDeps = makeDeps()): Promise<VertexServer> {
  const server = await startVertexServer({ root, dataDir, argv, herdrDeps });
  stops.push(server.stop);
  return server;
}

async function known({ manager, id }: VertexServer, facts: ReturnType<Manager['vertexOf']>): Promise<void> {
  await vi.waitFor(() => { expect(manager.vertexOf(id)).toEqual(facts); }, { timeout: 5_000, interval: 2 });
}

/** The prompts that went to the pane. */
const sent = ({ supervisor }: VertexServer): unknown[] => supervisor.log.calls
  .flatMap((call) => (call.method === 'send' ? [call.text] : []));

/** The sentence a refused send answers with; a send that went through fails the test. */
async function refusal(sending: Promise<unknown>): Promise<string> {
  const error = await sending.then(() => null, (reason: unknown) => reason);
  expect(error).toBeInstanceOf(BadStateError);
  const { sentence } = error as BadStateError;
  return sentence.ref.code;
}

const WAYS: readonly [string, (server: VertexServer) => Promise<unknown>][] = [
  ['a message', ({ manager, id }) => manager.sendMessage(id, 'go on')],
  ['a message with a client id', ({ manager, id }) => manager.sendMessage(id, 'go on', undefined, undefined, 'client-1')],
  ['a slash command', ({ manager, id }) => manager.sendMessage(id, '/compact')],
  ['an image', ({ manager, id }) => manager.sendMessage(id, 'look', [PNG])],
  ['a file', ({ manager, id }) => manager.sendMessage(id, 'look', undefined, [NOTES])],
];

describe('a message to a Vertex conversation', () => {
  it.each(WAYS)('%s is refused while the process runs on the subscription', async (_name, send) => {
    turnOn();
    writeConversation(root, promptLine(), vertexAnswer());
    const server = await start(onSubscription);
    await known(server, { vertex: true, vertexProcess: false });

    expect(await refusal(send(server))).toBe('session.vertex-not-running');
    expect(sent(server)).toEqual([]);
    expect(server.manager.get(server.id)?.state).toBe('waiting-input');
  });

  it.each(WAYS)('%s is refused while nobody can tell what the process runs on', async (_name, send) => {
    turnOn();
    writeConversation(root, promptLine(), vertexAnswer());
    const server = await start(null);
    await known(server, { vertex: true, vertexProcess: undefined });

    expect(await refusal(send(server))).toBe('session.vertex-process-unknown');
    expect(sent(server)).toEqual([]);
  });

  it.each(WAYS)('%s goes to a process on Vertex', async (_name, send) => {
    turnOn();
    writeConversation(root, promptLine(), vertexAnswer());
    const server = await start(onVertex());
    await known(server, { vertex: true, vertexProcess: true });

    await send(server);
    expect(sent(server)).toHaveLength(1);
  });

  it('is refused on an answer from Vertex that no reading of the registry has brought in yet', async () => {
    turnOn();
    writeConversation(root, promptLine(), subscriptionAnswer());
    const server = await start(onSubscription);
    await known(server, { vertex: false, vertexProcess: false });
    await server.manager.settleVertex(server.id);

    appendFileSync(
      path.join(root, 'store', projectSlug(path.join(root, 'atlas')), `${CONVERSATION}.jsonl`), vertexAnswer(),
    );
    expect(await refusal(server.manager.sendMessage(server.id, 'go on'))).toBe('session.vertex-not-running');
    expect(sent(server)).toEqual([]);
  });

  it('is refused when it turns out to be from Vertex while its attachment is being saved', async () => {
    turnOn();
    writeConversation(root, promptLine(), subscriptionAnswer());
    const deps = makeDeps();
    let saving = false;
    let finishSaving = (): void => undefined;
    const saved = new Promise<void>((resolve) => { finishSaving = resolve; });
    const server = await start(onSubscription, {
      ...deps,
      writeUploads: async (cwd, images) => { saving = true; await saved; return deps.writeUploads(cwd, images); },
    });
    await known(server, { vertex: false, vertexProcess: false });

    const sending = refusal(server.manager.sendMessage(server.id, 'look', [PNG]));
    await vi.waitFor(() => { expect(saving).toBe(true); }, { timeout: 5_000, interval: 2 });
    writeConversation(root, promptLine(), subscriptionAnswer(), vertexAnswer());
    await known(server, { vertex: true, vertexProcess: false });
    finishSaving();

    expect(await sending).toBe('session.vertex-not-running');
    expect(sent(server)).toEqual([]);
  });

  it('is refused when the pane moves to another conversation, off Vertex, while its attachment is being saved', async () => {
    turnOn();
    writeConversation(root, promptLine(), vertexAnswer());
    const deps = makeDeps();
    let saving = false;
    let finishSaving = (): void => undefined;
    const saved = new Promise<void>((resolve) => { finishSaving = resolve; });
    const server = await start(onVertex(), {
      ...deps,
      writeUploads: async (cwd, images) => { saving = true; await saved; return deps.writeUploads(cwd, images); },
    });
    await known(server, { vertex: true, vertexProcess: true });

    const sending = refusal(server.manager.sendMessage(server.id, 'look', [PNG]));
    await vi.waitFor(() => { expect(saving).toBe(true); }, { timeout: 5_000, interval: 2 });
    const facts = vi.spyOn(VertexSessions.prototype, 'factsOf').mockReturnValue({ vertex: false, vertexProcess: false });
    finishSaving();

    expect(await sending).toBe('session.vertex-not-running');
    expect(sent(server)).toEqual([]);
    facts.mockRestore();
  });

  it('a refusal takes no slot of the hourly cap', async () => {
    turnOn();
    writeConversation(root, promptLine(), vertexAnswer());
    const deps = makeDeps();
    deps.refuseSlots(true);
    const server = await start(onSubscription, deps);
    await known(server, { vertex: true, vertexProcess: false });
    // With the cap used up the answer is still the one about Vertex, so the cap was not asked.
    expect(await refusal(server.manager.sendMessage(server.id, 'go on'))).toBe('session.vertex-not-running');
  });
});

describe('a message that has nothing to do with Vertex goes out as before', () => {
  it.each(WAYS)('%s to an ordinary conversation on the subscription', async (_name, send) => {
    turnOn();
    writeConversation(root, promptLine(), subscriptionAnswer());
    const server = await start(onSubscription);
    await known(server, { vertex: false, vertexProcess: false });
    await send(server);
    expect(sent(server)).toHaveLength(1);
  });

  it('to a conversation whose file does not exist yet', async () => {
    turnOn();
    const server = await start(null);
    await server.manager.sendMessage(server.id, 'go on');
    expect(server.manager.vertexOf(server.id)?.vertex).toBeUndefined();
    expect(sent(server)).toEqual(['go on']);
  });

  it.each(WAYS)('%s to a Vertex conversation on the subscription without the protection', async (_name, send) => {
    writeConversation(root, promptLine(), vertexAnswer());
    const server = await start(onSubscription);
    expect(server.manager.vertexProtection()).toBe(false);
    await send(server);
    expect(sent(server)).toHaveLength(1);
  });
});
