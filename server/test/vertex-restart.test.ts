/**
 * A live session of a Google Vertex conversation: a restart brings it back on Vertex or is refused before `/exit`, and
 * a model change does not reach the pane. A real manager with real conversation and settings files in a temporary
 * directory; herdr and the readings of the running processes are fakes. Starts of a new process on an ended
 * conversation: `vertex-launch.test.ts`.
 */
import { appendFileSync, chmodSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { vertexConfig } from '../src/bootstrap/vertex.ts';
import { projectSlug } from '../src/cli-store.ts';
import { buildClaudeArgs } from '../src/herdr/argv.ts';
import type { HerdrLaunchRequest } from '../src/herdr/types.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import type { VertexFacts } from '../src/sessions/vertex.ts';
import {
  ENGINE_SESSION, FakeSupervisor, KEY, PROJECT, makeAgent, makeDeps, makeWorld, snapshotOf,
} from './helpers/session-restart-atrapy.ts';
import type { FakeDriver, World } from './helpers/session-restart-atrapy.ts';
import { derivedFrom, promptLine, subscriptionAnswer, vertexAnswer } from './helpers/vertex-lines.ts';
import { copyIn, markersIn, passTrial, settingsFileIn, writeSettings } from './helpers/vertex-server.ts';

let root = '';
let dataDir = '';
const stops: (() => Promise<void>)[] = [];

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-vertex-restart-')));
  dataDir = path.join(root, 'data');
  mkdirSync(dataDir);
  mkdirSync(path.join(root, 'store', projectSlug(PROJECT)), { recursive: true });
});
afterEach(async () => {
  for (const stop of stops.splice(0)) await stop();
  rmSync(root, { recursive: true, force: true });
});

/** The conversation before the one of the session. */
const BEFORE = 'c7e2a914-3f60-4b8d-a1d5-6e9f0b2c4a17';

const conversationFile = (id = ENGINE_SESSION): string =>
  path.join(root, 'store', projectSlug(PROJECT), `${id}.jsonl`);
const write = (...lines: string[]): void => { writeFileSync(conversationFile(), lines.join('')); };
/** The protection is on, and the settings file passed its trial question; returns the copy a process gets. */
function turnOn(): string {
  const sha256 = writeSettings(root);
  passTrial(root, dataDir, sha256);
  return copyIn(dataDir, sha256);
}

interface Server {
  readonly manager: Manager;
  readonly id: string;
  readonly driver: FakeDriver;
  readonly supervisor: FakeSupervisor;
  /** The control commands (`/model`, `/effort`) that went to the pane. */
  readonly commands: string[];
}

/** A server with one idle session, whose process runs on the subscription, an older release than the installed one. */
async function start(opts: {
  world?: World;
  /** The process of the pane; `null` = herdr does not tell it. */
  argv?: string[] | null;
  agentsRead?: () => Promise<void>;
  /** The wait for a new settings copy. */
  settling?: Promise<void>;
} = {}): Promise<Server> {
  const {
    world = makeWorld(), argv = ['claude', '--resume', ENGINE_SESSION], agentsRead, settling = Promise.resolve(),
  } = opts;
  const supervisor = new FakeSupervisor(world);
  const vertex = vertexConfig({ demo: false, dataDir, vertexSettingsFile: settingsFileIn(root) }, {
    readProcesses: () => Promise.resolve([{ pid: 4242, argv }]),
    log: () => undefined,
    copyClock: { now: Date.now, sleep: () => settling },
  });
  const manager = await createManager({
    demo: false, dataDir, projects: [{ path: PROJECT, name: 'atlas' }], projectRoots: [], gitStatus: null,
    maxPanes: 6, herdrSupervisor: supervisor, herdrDeps: makeDeps(), herdrRoots: [PROJECT], herdrSend: true,
    cliVersionReader: () => Promise.resolve(snapshotOf(world)), cliWaiting: true, cliWaitingPollMs: 20,
    liveSessionsReader: async () => {
      await agentsRead?.();
      return world.cliLive === null ? null : new Set(world.cliLive);
    },
    restartTiming: { exitTimeoutMs: 300, pollMs: 5 }, launchThrottle: { minIntervalMs: 0 },
    ...(vertex === null ? {} : { vertex: { ...vertex, storeRoot: path.join(root, 'store') } }),
  });
  stops.push(async () => {
    await manager.dispose();
    supervisor.dispose();
  });
  await manager.ready;
  supervisor.appear(makeAgent());
  await vi.waitFor(() => { expect(manager.list()[0]?.state).toBe('waiting-input'); });
  const driver = supervisor.driver(KEY);
  // The process ends as a real one does: it leaves the registry, `claude agents` and herdr.
  driver.onExit = () => {
    world.registry?.delete(ENGINE_SESSION);
    world.cliLive?.delete(ENGINE_SESSION);
    supervisor.gone(KEY);
  };
  const commands: string[] = [];
  Object.assign(driver, { sendCommands: (sent: readonly string[]) => { commands.push(...sent); } });
  return { manager, id: manager.list()[0]?.id ?? '', driver, supervisor, commands };
}

async function known({ manager, id }: Server, vertex: VertexFacts['vertex']): Promise<void> {
  await vi.waitFor(() => { expect(manager.vertexOf(id)?.vertex).toBe(vertex); }, { timeout: 5_000, interval: 2 });
}

/** The code of the sentence a refusal carries; an action that went through fails the test. */
async function refusal(action: Promise<unknown>): Promise<string> {
  const error = await action.then(() => null, (reason: unknown) => reason);
  expect(error).toMatchObject({ code: 'bad-state' });
  return (error as { sentence: { ref: { code: string } } }).sentence.ref.code;
}

/** The restart went through: one `/exit`, then a new process on the same conversation. */
async function restarted({ manager, id, driver, supervisor }: Server): Promise<HerdrLaunchRequest> {
  expect(await manager.restart(id)).toEqual({ sessionId: id });
  expect(driver.exits).toBe(1);
  await vi.waitFor(() => { expect(supervisor.launches).toHaveLength(1); }, { timeout: 5_000, interval: 5 });
  const [request] = supervisor.launches;
  if (request === undefined) throw new Error('nothing was launched');
  return request;
}
const argvOf = (request: HerdrLaunchRequest): string[] => buildClaudeArgs(request, BEFORE);
/** The argv of a restart of the session, which runs in the `auto` mode. */
const onVertex = (copy: string): string[] =>
  ['--resume', ENGINE_SESSION, '--permission-mode', 'auto', '--strict-mcp-config', '--settings', copy];
const SAME_RELEASE = (): World => makeWorld('2.1.283', '2.1.283');

describe('a restart of a Vertex conversation', () => {
  it('goes to Vertex on an answer from there nothing has read yet, without a model', async () => {
    const copy = turnOn();
    write(promptLine(), subscriptionAnswer());
    const server = await start();
    await known(server, false);
    await server.manager.settleVertex(server.id);

    appendFileSync(conversationFile(), vertexAnswer());
    expect(argvOf(await restarted(server))).toEqual(onVertex(copy));
    expect(markersIn(dataDir)).toEqual([ENGINE_SESSION]);
    await vi.waitFor(() => {
      expect(server.manager.get(server.id)).toMatchObject({ vertex: true, vertexProcess: true });
    });
  });

  it('brings a process that left Vertex back there also without a newer Claude Code', async () => {
    const copy = turnOn();
    write(promptLine(), vertexAnswer());
    const server = await start({ world: SAME_RELEASE() });
    await vi.waitFor(() => {
      expect(server.manager.vertexOf(server.id)).toEqual({ vertex: true, vertexProcess: false });
    }, { timeout: 5_000, interval: 2 });
    expect(argvOf(await restarted(server))).toEqual(onVertex(copy));
  });

  it('has nothing to do for a process on Vertex without a newer Claude Code', async () => {
    const copy = turnOn();
    write(promptLine(), vertexAnswer());
    const server = await start({ world: SAME_RELEASE(), argv: ['claude', ...onVertex(copy)] });
    await vi.waitFor(() => {
      expect(server.manager.vertexOf(server.id)).toEqual({ vertex: true, vertexProcess: true });
    }, { timeout: 5_000, interval: 2 });
    expect(await refusal(server.manager.restart(server.id))).toBe('restart.no-update');
    expect(server.driver.exits).toBe(0);
  });

  it.each<[string, string, () => void]>([
    ['is gone', 'session.vertex-not-ready', () => { rmSync(settingsFileIn(root)); }],
    ['is broken', 'session.vertex-not-ready', () => { writeFileSync(settingsFileIn(root), '{'); }],
    ['changed after the trial question', 'session.vertex-check-needed', () => {
      writeSettings(root, { env: { ANTHROPIC_MODEL: 'claude-opus-5-6' } });
    }],
  ])('is refused before `/exit` when the settings file %s', async (_case, code, spoil) => {
    turnOn();
    write(promptLine(), vertexAnswer());
    const server = await start();
    await known(server, true);
    spoil();

    expect(await refusal(server.manager.restart(server.id))).toBe(code);
    expect(server.driver.exits).toBe(0);
    expect(server.supervisor.launches).toEqual([]);
    expect(server.manager.get(server.id)?.state).toBe('waiting-input');
  });

  it('is refused before `/exit` when the conversation cannot be marked', async () => {
    turnOn();
    write(promptLine(), vertexAnswer());
    const markers = path.join(dataDir, 'vertex', 'conversations');
    mkdirSync(markers, { mode: 0o500 });
    stops.push(() => { chmodSync(markers, 0o700); return Promise.resolve(); });
    const server = await start();
    expect(await refusal(server.manager.restart(server.id))).toBe('session.vertex-not-marked');
    expect(server.driver.exits).toBe(0);
  });

  it('starts with the settings it got before `/exit` when the file changes after it', async () => {
    const copy = turnOn();
    write(promptLine(), vertexAnswer());
    const server = await start();
    await known(server, true);
    const exit = server.driver.onExit;
    server.driver.onExit = () => { rmSync(settingsFileIn(root)); exit?.(); };
    expect(argvOf(await restarted(server))).toEqual(onVertex(copy));
  });

  it('sends `/exit` only once new settings are ready, on readings newer than them', async () => {
    turnOn();
    write(promptLine(), vertexAnswer());
    let ready = (): void => undefined;
    const server = await start({ settling: new Promise<void>((resolve) => { ready = resolve; }) });
    await known(server, true);

    const restart = refusal(server.manager.restart(server.id));
    await new Promise((resolve) => { setTimeout(resolve, 50); });
    expect(server.driver.exits).toBe(0);
    server.driver.probe = { ...server.driver.probe, composer: 'filled' };
    ready();
    expect(await restart).toMatch(/^restart\.unsent-prompt/);
    expect(server.driver.exits).toBe(0);
  });

  it('is refused before `/exit` when the panes ran out while new settings got ready', async () => {
    turnOn();
    write(promptLine(), vertexAnswer());
    let ready = (): void => undefined;
    const server = await start({ settling: new Promise<void>((resolve) => { ready = resolve; }) });
    await known(server, true);

    const restart = refusal(server.manager.restart(server.id));
    await new Promise((resolve) => { setTimeout(resolve, 50); });
    server.supervisor.paneCount = 6;
    ready();
    expect(await restart).toBe('herdr.pane-cap');
    expect(server.driver.exits).toBe(0);
  });

  it('is refused when the conversation turns out to be from Vertex during the last read before `/exit`', async () => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    let reading = false;
    let finishRead = (): void => undefined;
    const read = new Promise<void>((resolve) => { finishRead = resolve; });
    const server = await start({ agentsRead: () => { reading = true; return read; } });
    await known(server, false);

    const restart = refusal(server.manager.restart(server.id));
    await vi.waitFor(() => { expect(reading).toBe(true); }, { timeout: 5_000, interval: 2 });
    appendFileSync(conversationFile(), vertexAnswer());
    await known(server, true);
    finishRead();

    expect(await restart).toBe('session.vertex-start-unavailable');
    expect(server.driver.exits).toBe(0);
  });

  it('goes to Vertex when only the conversation before holds a Vertex answer', async () => {
    const copy = turnOn();
    writeFileSync(conversationFile(BEFORE), promptLine() + vertexAnswer());
    write(derivedFrom(BEFORE, 'compact'), promptLine());
    const server = await start();
    expect(argvOf(await restarted(server))).toEqual(onVertex(copy));
  });

  it('is refused before `/exit` when the conversation before cannot be read to its end', async () => {
    turnOn();
    writeFileSync(conversationFile(BEFORE), promptLine() + subscriptionAnswer().slice(0, 40));
    write(derivedFrom(BEFORE, 'compact'), promptLine());
    const server = await start();
    await server.manager.settleVertex(server.id);

    expect(await refusal(server.manager.restart(server.id))).toBe('session.vertex-start-unknown');
    expect(server.driver.exits).toBe(0);
    expect(server.manager.get(server.id)?.state).toBe('waiting-input');
  });

  it('is refused with another sentence when the conversation file cannot be read', async () => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    chmodSync(conversationFile(), 0o000);
    const server = await start();
    expect(await refusal(server.manager.restart(server.id))).toBe('session.vertex-start-unknown');
    expect(server.driver.exits).toBe(0);
  });
});

describe('a restart goes on as before', () => {
  const restarts = async (server: Server): Promise<void> => {
    expect(argvOf(await restarted(server))).toEqual(['--resume', ENGINE_SESSION, '--permission-mode', 'auto']);
  };

  it('for an ordinary conversation', async () => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    const server = await start();
    await known(server, false);
    await restarts(server);
  });

  it('for an ordinary conversation whose process nobody can read', async () => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    const server = await start({ argv: null });
    await restarts(server);
  });

  it('for a Vertex conversation without the protection', async () => {
    write(promptLine(), vertexAnswer());
    await restarts(await start());
  });
});

describe('a model change in a Vertex conversation', () => {
  it.each([[{ model: 'opus[1m]' }], [{ model: 'opus[1m]', effort: 'high' as const }]])(
    'is refused whole on an answer from Vertex nothing has read yet: %o', async (patch) => {
      turnOn();
      write(promptLine(), subscriptionAnswer());
      const server = await start();
      await known(server, false);
      await server.manager.settleVertex(server.id);

      appendFileSync(conversationFile(), vertexAnswer());
      expect(await refusal(server.manager.setModel(server.id, patch))).toBe('session.vertex-model');
      expect(server.commands).toEqual([]);
    },
  );

  it('is refused when the conversation turns out to be from Vertex right before the command', async () => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    const server = await start();
    await known(server, false);
    let finishRead = (): void => undefined;
    server.supervisor.modeGate = new Promise<void>((resolve) => { finishRead = resolve; });

    const change = refusal(server.manager.setModel(server.id, { model: 'opus[1m]' }));
    await server.manager.settleVertex(server.id);
    appendFileSync(conversationFile(), vertexAnswer());
    await known(server, true);
    finishRead();

    expect(await change).toBe('session.vertex-model');
    expect(server.commands).toEqual([]);
  });

  it('leaves the effort alone to change', async () => {
    turnOn();
    write(promptLine(), vertexAnswer());
    const server = await start();
    await known(server, true);
    await server.manager.setModel(server.id, { effort: 'high' });
    expect(server.commands).toEqual(['/effort high']);
  });
});

describe('a model change goes to the pane as before', () => {
  it('in an ordinary conversation', async () => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    const server = await start();
    await known(server, false);
    await server.manager.setModel(server.id, { model: 'opus[1m]' });
    expect(server.commands).toEqual(['/model opus[1m]']);
  });

  it('in a Vertex conversation without the protection', async () => {
    write(promptLine(), vertexAnswer());
    const server = await start();
    await server.manager.setModel(server.id, { model: 'opus[1m]' });
    expect(server.commands).toEqual(['/model opus[1m]']);
  });
});
