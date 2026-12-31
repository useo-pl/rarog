/**
 * The Vertex facts on their way to the devices: the two fields of a session summary, the `session-changed` frame that
 * follows a change of a fact, and the capability by which the app tells "not known yet" from a server without Vertex.
 * A real manager over a found pane; the test decides when the CLI registry is read and when herdr answers for the
 * process. How the facts themselves come to be: `vertex.test.ts` and `vertex-start.test.ts`.
 */
import { once } from 'node:events';
import { appendFileSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { PROTOCOL_VERSION } from '@rarog/shared';
import type { SessionSummary } from '@rarog/shared';
import { vertexConfig } from '../src/bootstrap/vertex.ts';
import { projectSlug } from '../src/cli-store.ts';
import type { CliVersionSnapshot } from '../src/cli-version.ts';
import { loadConfig } from '../src/config.ts';
import { createRouter } from '../src/router.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { writeCheckedSettings } from '../src/sessions/vertex-store.ts';
import { SseHub } from '../src/sse.ts';
import { FakeSupervisor, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';
import { TEST_DEVICE_ID, createTestDevice } from './helpers/urzadzenie.ts';
import { promptLine, subscriptionAnswer, vertexAnswer } from './helpers/vertex-lines.ts';

const CONVERSATION = '3f6b1d8a-2c47-4e95-8b30-7d1e5a9c4f62';
const PID = 5151;

let root = '';
let dataDir = '';
let conversationFile = '';
const stops: (() => Promise<void>)[] = [];

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-summary-')));
  dataDir = path.join(root, 'data');
  const store = path.join(root, 'store', projectSlug(path.join(root, 'atlas')));
  for (const dir of [dataDir, path.join(root, 'atlas'), store]) mkdirSync(dir, { recursive: true });
  conversationFile = path.join(store, `${CONVERSATION}.jsonl`);
});
afterEach(async () => {
  for (const stop of stops.splice(0)) await stop();
  rmSync(root, { recursive: true, force: true });
});

const SHA = 'a'.repeat(64);
const turnOn = (): void => {
  writeCheckedSettings(dataDir, { file: path.join(root, 'vertex.json'), sha256: SHA }).commit();
};
/** A process started with the server's own copy of the settings file. */
const onVertex = (): string[] => [
  'claude', '--settings', path.join(dataDir, 'vertex', 'settings', `${SHA}.json`), '--resume', CONVERSATION,
];
const onSubscription = ['claude', '--resume', CONVERSATION];

interface Subject {
  readonly manager: Manager;
  /** Card id of the found session. */
  readonly id: string;
  /** Every `session-changed` of the session on the global stream, in order. */
  readonly frames: SessionSummary[];
  /** One reading of the CLI process registry, with everything the manager does right after it. */
  readonly reading: () => Promise<void>;
  /** herdr answers for the process of the pane; until then its argv is not known. */
  readonly answerArgv: () => void;
}

/** A server that finds the conversation in a pane whose process has `argv`; no registry reading has come yet. */
async function start(argv: string[]): Promise<Subject> {
  const readings: ((snapshot: CliVersionSnapshot) => void)[] = [];
  let answerArgv = (): void => undefined;
  const argvAnswered = new Promise<void>((resolve) => { answerArgv = resolve; });
  const supervisor = new FakeSupervisor();
  const vertex = vertexConfig({ demo: false, dataDir }, {
    readProcesses: async () => { await argvAnswered; return [{ pid: PID, argv }]; },
    log: () => undefined,
  });
  const manager = await createManager({
    demo: false, dataDir, projects: [{ path: path.join(root, 'atlas'), name: 'atlas' }], projectRoots: [],
    gitStatus: null, maxPanes: 6, herdrSupervisor: supervisor, herdrRoots: [root], herdrSend: true,
    herdrDeps: makeDeps(), transcriptRoot: path.join(root, 'store'),
    cliVersionReader: () => new Promise((resolve) => { readings.push(resolve); }),
    cliWaiting: true, cliWaitingPollMs: 5,
    ...(vertex === null ? {} : { vertex: { ...vertex, storeRoot: path.join(root, 'store') } }),
  });
  const frames: SessionSummary[] = [];
  manager.onEvent((scope, _seq, event) => {
    if (scope === 'global' && event.type === 'session-changed') frames.push(event.session);
  });
  const reading = async (): Promise<void> => {
    await vi.waitFor(() => { if (readings.length === 0) throw new Error('the registry is not asked'); },
      { timeout: 5_000, interval: 2 });
    for (const answer of readings.splice(0)) {
      answer({
        installed: '2.1.357',
        registry: new Map([[CONVERSATION, [{ pid: PID, version: '2.1.357', status: 'idle', startedAt: 1 }]]]),
      });
    }
    await flush();
  };
  stops.push(async () => {
    answerArgv();
    const disposed = manager.dispose();
    for (const answer of readings.splice(0)) answer({ installed: null, registry: null });
    await disposed;
    supervisor.dispose();
  });
  await manager.ready;
  supervisor.appear(makeAgent({ agentSessionId: CONVERSATION, cwd: path.join(root, 'atlas') }));
  await vi.waitFor(() => { if (manager.list().length !== 1) throw new Error('the found session has no card yet'); });
  await flush();
  return { manager, id: manager.list()[0]?.id ?? '', frames, reading, answerArgv };
}

/** What a frame says of Vertex; a missing field stays missing. */
const factsIn = (frame: SessionSummary | undefined): Record<string, unknown> => Object.fromEntries(
  Object.entries(frame ?? {}).filter(([key]) => key === 'vertex' || key === 'vertexProcess'),
);

/** Waits until the server knows this much, which it does before any device hears of it. */
async function known(subject: Subject, facts: ReturnType<Manager['vertexOf']>): Promise<void> {
  await vi.waitFor(() => { expect(subject.manager.vertexOf(subject.id)).toEqual(facts); },
    { timeout: 5_000, interval: 2 });
}

/** A session on the subscription that the devices already know as not from Vertex; `frames` starts empty. */
async function ordinary(): Promise<Subject> {
  turnOn();
  writeFileSync(conversationFile, promptLine() + subscriptionAnswer());
  const subject = await start(onSubscription);
  subject.answerArgv();
  await subject.reading();
  await known(subject, { vertex: false, vertexProcess: false });
  await subject.reading();
  expect(factsIn(subject.frames.at(-1))).toEqual({ vertex: false, vertexProcess: false });
  // No read of the conversation file is left in flight, so a line the test appends waits for the next one.
  await subject.manager.settleVertex(subject.id);
  subject.frames.length = 0;
  return subject;
}

describe('the Vertex facts in the session summaries', () => {
  it('a session found just now carries neither field, and each fact that turns to "yes" goes out once', async () => {
    turnOn();
    writeFileSync(conversationFile, promptLine() + vertexAnswer());
    const subject = await start(onVertex());
    const { manager, id, frames, reading, answerArgv } = subject;
    expect(factsIn(manager.get(id))).toEqual({});
    expect(frames.map(factsIn).every((facts) => Object.keys(facts).length === 0)).toBe(true);

    await reading();
    await known(subject, { vertex: true, vertexProcess: undefined });
    frames.length = 0;
    await reading();
    expect(frames.map(factsIn)).toEqual([{ vertex: true }]);

    answerArgv();
    await known(subject, { vertex: true, vertexProcess: true });
    await flush();
    expect(frames.map(factsIn)).toEqual([{ vertex: true }, { vertex: true, vertexProcess: true }]);
    expect(factsIn(manager.get(id))).toEqual({ vertex: true, vertexProcess: true });

    await reading();
    await reading();
    expect(frames).toHaveLength(2);
  });

  it('an ordinary session that turns out to be from Vertex goes out once', async () => {
    const subject = await ordinary();
    const { frames, reading } = subject;

    appendFileSync(conversationFile, vertexAnswer());
    await reading();
    await known(subject, { vertex: true, vertexProcess: false });
    await reading();
    await reading();
    expect(frames.map(factsIn)).toEqual([{ vertex: true, vertexProcess: false }]);
  });

  it('nothing goes out while the facts stay the same', async () => {
    const { frames, reading } = await ordinary();
    appendFileSync(conversationFile, promptLine() + subscriptionAnswer());
    for (let i = 0; i < 4; i += 1) await reading();
    expect(frames).toEqual([]);
  });

  it('a fact that went out with another change of the card does not go out again', async () => {
    const subject = await ordinary();
    const { manager, id, frames, reading } = subject;
    appendFileSync(conversationFile, vertexAnswer());
    await reading();
    await known(subject, { vertex: true, vertexProcess: false });
    manager.markVisited(id);
    await reading();
    await reading();
    expect(frames.map(factsIn)).toEqual([{ vertex: true, vertexProcess: false }]);
  });

  it('a card hidden while herdr still answers for its process does not come back', async () => {
    turnOn();
    const { manager, id, frames, reading, answerArgv } = await start(onVertex());
    await reading();
    await manager.close(id);
    frames.length = 0;
    answerArgv();
    await flush();
    await reading();
    expect(manager.list()).toEqual([]);
    expect(frames).toEqual([]);
  });

  it('without the protection a Vertex conversation looks like any other, and no frame is added', async () => {
    writeFileSync(conversationFile, promptLine() + vertexAnswer());
    const { manager, id, frames, reading, answerArgv } = await start(onVertex());
    const before = frames.length;
    answerArgv();
    for (let i = 0; i < 4; i += 1) await reading();
    expect(frames).toHaveLength(before);
    expect(JSON.stringify([frames, manager.get(id)])).not.toContain('vertex');
  });
});

describe('the settled Vertex facts, for a decision that must not act on an older answer', () => {
  it('see an answer that no reading of the registry has brought in yet', async () => {
    const { manager, id } = await ordinary();
    appendFileSync(conversationFile, vertexAnswer());
    expect(manager.vertexOf(id)).toEqual({ vertex: false, vertexProcess: false });
    expect(await manager.settleVertex(id)).toEqual({ vertex: true, vertexProcess: false });
  });

  it('wait for the process of a session found just now', async () => {
    turnOn();
    const { manager, id, reading, answerArgv } = await start(onVertex());
    await reading();
    const settled = manager.settleVertex(id);
    answerArgv();
    expect(await settled).toEqual({ vertex: true, vertexProcess: true });
  });

  it('are none for an unknown session and without the protection', async () => {
    const off = await start(onVertex());
    expect(await off.manager.settleVertex(off.id)).toBeNull();
    turnOn();
    const on = await start(onVertex());
    expect(await on.manager.settleVertex('no-such-session')).toBeNull();
  });
});

/** The capabilities a device reads from the server of `manager`: when it pairs, and on every `GET /api/version`. */
async function announced(manager: Manager): Promise<{ paired: string[]; version: string[] }> {
  const config = loadConfig({ RAROG_DEMO: '1', RAROG_DATA_DIR: path.join(root, 'router') });
  const device = createTestDevice(config.dataDir, { epoch: config.epoch });
  const hub = new SseHub({ manager, serverStartId: 'start-1', protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0 });
  const server = http.createServer(createRouter({
    config, manager, hub, serverStartId: 'start-1', startedAtMs: Date.now(), devices: device.identity,
    logger: { info: () => undefined, error: () => undefined },
  }));
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  stops.push(async () => {
    server.closeAllConnections();
    await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
  });
  const base = `http://127.0.0.1:${String((server.address() as AddressInfo).port)}`;
  const pair = await fetch(`${base}/api/pair`, {
    method: 'POST', headers: { Origin: 'http://localhost:8930', 'Content-Type': 'application/json' },
    body: JSON.stringify({
      v: 1, code: device.identity.pairing.issue(TEST_DEVICE_ID).code, label: 'iPhone', build: '1700',
      pushFormats: [1, 2],
    }),
  });
  const version = await fetch(`${base}/api/version`, { headers: device.headers });
  expect([pair.status, version.status]).toEqual([200, 200]);
  return {
    paired: (await pair.json() as { server: { capabilities: string[] } }).server.capabilities,
    version: (await version.json() as { capabilities: string[] }).capabilities,
  };
}

describe('the `vertex-sessions` capability', () => {
  it('is announced while the protection is on, also before any fact is known', async () => {
    turnOn();
    const { manager, id } = await start(onVertex());
    const { paired, version } = await announced(manager);
    expect(factsIn(manager.get(id))).toEqual({});
    expect(version).toContain('vertex-sessions');
    expect(paired).toContain('vertex-sessions');
  });

  it('is not announced without the protection', async () => {
    const { manager } = await start(onVertex());
    const { paired, version } = await announced(manager);
    expect(version).not.toContain('vertex-sessions');
    expect(paired).not.toContain('vertex-sessions');
  });
});
