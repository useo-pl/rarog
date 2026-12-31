/**
 * Start of a project coordinator (`server/src/sessions/coordinator-start.ts`), first as a module on a real registry,
 * then through the manager with the overlay, the registry and the decision built by the same `bootstrap/` functions
 * `index.ts` calls, the real send guard and the command catalog of a real plugin copy:
 *
 * - a Launch with the switch in a project without a coordinator → `--plugin-dir` of the copy, `/rarog:coordinator`
 *   before the user's prompt, and the coordinator role once the process is ready;
 * - a second Launch while the first starts or lives, a folder that is not the top of a main checkout, a failed or
 *   rejected plugin copy → a refusal with its sentence;
 * - every failed start (launch slot, prompt guard, `launch`, readiness, a card gone before ready) frees the project;
 * - a resume of the coordinator from the list → the flag and the first prompt again, also without an alias; an
 *   ordinary resume and a fork of the coordinator → no flag; the switch next to `resumeFrom` stores nothing.
 */
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
  existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { MAX_HERDR_PROMPT_BYTES } from '@rarog/shared';
import { say } from '@rarog/shared/sentences';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { createCoordination, wireCoordination } from '../src/bootstrap/coordination.ts';
import {
  createCoordinatorStart, openCoordinators, pluginFact, pluginRecoveryConfig,
} from '../src/bootstrap/coordinator-start.ts';
import { vertexConfig } from '../src/bootstrap/vertex.ts';
import type { CliVersionSnapshot } from '../src/cli-version.ts';
import { COORDINATOR_REGISTRY_FILENAME, openCoordinatorRegistry } from '../src/coordination/registry.ts';
import type { CoordinatorRegistry } from '../src/coordination/registry.ts';
import type { BlockedLeftoverClear, RestartProbe } from '../src/drivers/types.ts';
import { gitReadEnv, spawnGitArgs } from '../src/git-status.ts';
import { createCommandCatalogs } from '../src/herdr/commands/catalog.ts';
import { assertSendable } from '../src/herdr/commands/guard.ts';
import { echoKey } from '../src/herdr/jsonl-follow.ts';
import type { PluginCopyResult } from '../src/herdr/plugin-copy.ts';
import { ensurePluginCopy } from '../src/herdr/plugin-copy.ts';
import type { HerdrLaunchHandle, HerdrLaunchRequest } from '../src/herdr/types.ts';
import {
  COORDINATOR_SKILL_COMMAND, CoordinatorStart, coordinatorLabel, coordinatorPrompt, pluginCopiesInUse,
} from '../src/sessions/coordinator-start.ts';
import type { CoordinatorStartPort } from '../src/sessions/coordinator-start.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager, ManagerConfig } from '../src/sessions/manager.ts';
import type { PaneProcessesRead } from '../src/sessions/pane-process.ts';
import { writeCheckedSettings } from '../src/sessions/vertex-store.ts';
import {
  FakeHerdrDriver, FakeSupervisor, flush, makeAgent, makeDeps, type FakeDeps,
} from './helpers/manager-herdr-atrapy.ts';
import { vertexSettings } from './helpers/vertex-settings-file.ts';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
/** A stored coordinator conversation and an ordinary one. */
const STORED = 'c0c0c0c0-0000-4000-8000-000000000001';
const OTHER = 'b2b2b2b2-0000-4000-8000-000000000003';

let root = '';
let main = '';
let dataDir = '';

const env = (): NodeJS.ProcessEnv => gitReadEnv({
  PATH: process.env['PATH'] ?? '', HOME: root, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1',
});

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'cst-')));
  main = path.join(root, 'atlas');
  mkdirSync(main);
  execFileSync('git', ['-c', 'init.defaultBranch=main', 'init', '-q'], { cwd: main, env: env(), stdio: 'ignore' });
  dataDir = realpathSync(mkdtempSync(path.join(tmpdir(), 'cst-data-')));
});

afterEach(() => {
  rmSync(root, { recursive: true, force: true });
  rmSync(dataDir, { recursive: true, force: true });
});

const ok = (dir = path.join(dataDir, 'plugins', 'coordinator', '9.9.9')): PluginCopyResult =>
  ({ ok: true, dir, version: '9.9.9', written: false });

function moduleUnderTest(opts: { registry?: CoordinatorRegistry; copy?: (inUse: ReadonlySet<string> | null) =>
PluginCopyResult; changed?: string[] } = {}): { start: CoordinatorStart; registry: CoordinatorRegistry } {
  const registry = opts.registry ?? openCoordinatorRegistry({ dataDir, log: () => undefined });
  const start = new CoordinatorStart({
    registry, pluginCopy: opts.copy ?? (() => ok()), log: () => undefined,
    roleChanged: (id) => { opts.changed?.push(id); },
  });
  return { start, registry };
}

const noSessions: CoordinatorStartPort = { aliasFor: () => undefined, sessions: () => [], cliPids: () => null };

/** A ready promise the test settles. */
function deferred(): { promise: Promise<void>; resolve: () => void; reject: (err: Error) => void } {
  let resolve = (): void => undefined;
  let reject = (_err: Error): void => undefined;
  const promise = new Promise<void>((res, rej) => { resolve = res; reject = rej; });
  return { promise, resolve, reject };
}

describe('coordinator start: the first prompt and the label', () => {
  it('the skill command goes before the user prompt, alone for no prompt, and once for a prompt that has it', () => {
    expect(coordinatorPrompt(undefined)).toBe(COORDINATOR_SKILL_COMMAND);
    expect(coordinatorPrompt('  ')).toBe(COORDINATOR_SKILL_COMMAND);
    expect(coordinatorPrompt('Plan the release')).toBe('/rarog:coordinator Plan the release');
    expect(coordinatorPrompt('/rarog:coordinator Plan it')).toBe('/rarog:coordinator Plan it');
    expect(coordinatorPrompt('/review the diff')).toBe('/rarog:coordinator /review the diff');
  });

  it('the label takes the words after the command; the command alone gives no label', () => {
    expect(coordinatorLabel('/rarog:coordinator Plan the release')).toBe('Plan the release');
    expect(coordinatorLabel('/rarog:coordinator')).toBeNull();
  });
});

describe('coordinator start: plugin copies in use', () => {
  it('live copies stay, gone processes count for nothing, and an unknown live process keeps every copy', () => {
    expect(pluginCopiesInUse([
      { state: 'running', pluginDir: '/d/plugins/coordinator/1.0.0' }, { state: 'waiting-input', pluginDir: null },
      { state: 'done', pluginDir: undefined }, { state: 'resumable', pluginDir: undefined },
    ])).toEqual(new Set(['/d/plugins/coordinator/1.0.0']));
    // A pane found after a server restart (an update restarts the server) may run a coordinator on an older copy.
    expect(pluginCopiesInUse([{ state: 'running', pluginDir: undefined }])).toBeNull();
  });

  it('a Launch next to a found live pane removes no older copy; without one the older copy goes', () => {
    const older = path.join(dataDir, 'plugins', 'coordinator', '0.0.1');
    mkdirSync(older, { recursive: true, mode: 0o700 });
    writeFileSync(path.join(older, 'plugin.json'), '{}');
    const copy = (inUse: ReadonlySet<string> | null): PluginCopyResult =>
      ensurePluginCopy({ dataDir, installRoot: REPO, inUse });
    const { start, registry } = moduleUnderTest({ copy });
    const ticket = start.admit({ cwd: main, coordinator: true }, {
      ...noSessions, sessions: () => [{ state: 'running', pluginDir: undefined }],
    });
    expect(ticket?.pluginDir).toMatch(/\/plugins\/coordinator\/[^/]+$/);
    expect(existsSync(older)).toBe(true);
    ticket?.release();
    expect(moduleUnderTest({ registry, copy }).start.admit({ cwd: main, coordinator: true }, noSessions))
      .not.toBeNull();
    expect(existsSync(older)).toBe(false);
  });
});

describe('coordinator start: the decision', () => {
  it('a Launch with the switch in the top folder of a main checkout reserves the project until it settles', () => {
    const { start } = moduleUnderTest();
    const ticket = start.admit({ cwd: main, coordinator: true }, noSessions);
    expect(ticket?.pluginDir).toBe(path.join(dataDir, 'plugins', 'coordinator', '9.9.9'));
    expect(() => start.admit({ cwd: main, coordinator: true }, noSessions))
      .toThrow(say('session.coordinator-starting').text);
    ticket?.release();
    ticket?.release();
    expect(start.admit({ cwd: main, coordinator: true }, noSessions)).not.toBeNull();
  });

  it('a folder without git, a subdirectory and a linked worktree are refused with the folder in the sentence', () => {
    const { start } = moduleUnderTest();
    const plain = path.join(root, 'plain');
    const sub = path.join(main, 'native');
    const linked = path.join(root, 'linked');
    for (const dir of [plain, sub, linked]) mkdirSync(dir);
    writeFileSync(path.join(linked, '.git'), `gitdir: ${path.join(main, '.git', 'worktrees', 'linked')}\n`);
    for (const cwd of [plain, sub, linked, path.join(root, 'missing')]) {
      expect(() => start.admit({ cwd, coordinator: true }, noSessions), cwd)
        .toThrow(say('session.coordinator-not-project', { cwd }).text);
    }
  });

  it('a failed copy releases the project and names its code; a path the argv rule rejects has its own sentence', () => {
    const lines: string[] = [];
    const registry = openCoordinatorRegistry({ dataDir, log: () => undefined });
    const failing = new CoordinatorStart({
      registry, roleChanged: () => undefined, log: (line) => { lines.push(line); },
      pluginCopy: () => ({ ok: false, code: 'source', reason: 'plugin/rarog: ENOENT' }),
    });
    expect(() => failing.admit({ cwd: main, coordinator: true }, noSessions))
      .toThrow(say('session.coordinator-plugin-missing', { reason: 'source' }).text);
    expect(lines).toEqual(['coordinator: plugin copy failed (source): plugin/rarog: ENOENT']);
    const rejected = new CoordinatorStart({
      registry, roleChanged: () => undefined, log: () => undefined,
      pluginCopy: () => ({ ok: false, code: 'path', reason: 'the path fails the --plugin-dir rule' }),
    });
    expect(() => rejected.admit({ cwd: main, coordinator: true }, noSessions))
      .toThrow(say('session.coordinator-plugin-path').text);
    expect(registry.reserveLaunch(realpathSync(main)).ok).toBe(true);
  });

  it('a fork, an ordinary start and a resume of another conversation get no ticket; the switch with a resume '
    + 'stores nothing', async () => {
    const changed: string[] = [];
    const { start, registry } = moduleUnderTest({ changed });
    expect(start.admit({ cwd: main }, noSessions)).toBeNull();
    expect(start.admit({ cwd: main, coordinator: true, resumeFrom: OTHER, fork: true }, noSessions)).toBeNull();
    expect(start.admit({ cwd: main, coordinator: true, resumeFrom: OTHER }, noSessions)).toBeNull();
    await registry.idle();
    expect(existsSync(path.join(dataDir, COORDINATOR_REGISTRY_FILENAME))).toBe(false);
  });

  it('a ticket settles once: ready with the card standing confirms, a card gone or a failed start releases', async () => {
    const changed: string[] = [];
    const { start, registry } = moduleUnderTest({ changed });
    const project = realpathSync(main);

    const gone = start.admit({ cwd: main, coordinator: true }, noSessions);
    const goneReady = deferred();
    gone?.started({ id: 's1', conversation: STORED, ready: goneReady.promise, current: () => false });
    goneReady.resolve();
    await flush();
    expect(registry.coordinatorOf(project)).toBeUndefined();

    const failed = start.admit({ cwd: main, coordinator: true }, noSessions);
    const failedReady = deferred();
    failed?.started({ id: 's2', conversation: STORED, ready: failedReady.promise, current: () => true });
    failedReady.reject(new Error('the process did not start'));
    await flush();
    expect(registry.coordinatorOf(project)).toBeUndefined();

    const good = start.admit({ cwd: main, coordinator: true }, noSessions);
    const goodReady = deferred();
    good?.started({ id: 's3', conversation: STORED, ready: goodReady.promise, current: () => true });
    good?.release();
    goodReady.resolve();
    await flush();
    // `release` after `started` and before ready ends the ticket: the start counts as failed.
    expect(registry.coordinatorOf(project)).toBeUndefined();

    const confirmed = start.admit({ cwd: main, coordinator: true }, noSessions);
    const ready = deferred();
    confirmed?.started({ id: 's4', conversation: STORED, ready: ready.promise, current: () => true });
    ready.resolve();
    await flush();
    expect(registry.coordinatorOf(project)).toBe('s4');
    expect(changed).toEqual(['s4']);
    expect(() => start.admit({ cwd: main, coordinator: true }, noSessions))
      .toThrow(say('session.coordinator-live').text);
  });

  it('a resume of the stored conversation gets a ticket for its card or its alias, or a new card', async () => {
    const { start, registry } = moduleUnderTest();
    const launch = start.admit({ cwd: main, coordinator: true }, noSessions);
    const ready = deferred();
    launch?.started({ id: 's1', conversation: STORED, ready: ready.promise, current: () => true });
    ready.resolve();
    await flush();
    registry.ended('s1');
    const port: CoordinatorStartPort = { ...noSessions, aliasFor: (id) => (id === STORED ? 's1' : undefined) };
    const viaAlias = start.admit({ cwd: main, resumeFrom: STORED }, port);
    expect(viaAlias).not.toBeNull();
    viaAlias?.release();
    expect(start.admit({ cwd: main, resumeFrom: STORED }, noSessions)).not.toBeNull();
  });

  it('a Launch while the stored conversation has a live process is refused and reserves nothing; '
    + 'an unknown reading admits', async () => {
    const first = moduleUnderTest();
    const launch = first.start.admit({ cwd: main, coordinator: true }, noSessions);
    const ready = deferred();
    launch?.started({ id: 's1', conversation: STORED, ready: ready.promise, current: () => true });
    ready.resolve();
    await flush();
    await first.registry.idle();
    // A new registry over the same file, as after a server restart: no holder, the stored conversation only.
    const { start, registry } = moduleUnderTest({
      registry: openCoordinatorRegistry({ dataDir, log: () => undefined }),
    });
    const alive: CoordinatorStartPort = { ...noSessions, cliPids: (id) => (id === STORED ? [4242] : null) };
    expect(() => start.admit({ cwd: main, coordinator: true }, alive)).toThrow(say('session.coordinator-live').text);
    const ticket = start.admit({ cwd: main, coordinator: true }, noSessions);
    expect(ticket).not.toBeNull();
    ticket?.release();
    expect(registry.reserveResume(realpathSync(main), STORED, undefined)).not.toBeNull();
  });
});

/**
 * The real launcher resumes the conversation it was given; a fork gets a new one. `fresh` is the conversation of a new
 * start, so a second server's Launch does not repeat the first server's conversation id.
 */
class ResumingSupervisor extends FakeSupervisor {
  constructor(private readonly fresh?: string) {
    super();
  }

  override async launch(req: HerdrLaunchRequest): Promise<HerdrLaunchHandle> {
    const handle = await super.launch(req);
    if (req.resumeFrom !== undefined && req.fork !== true) return { ...handle, agentSessionId: req.resumeFrom };
    return this.fresh === undefined ? handle : { ...handle, agentSessionId: this.fresh };
  }
}

/** A driver that answers the restart probe and `/exit` the way a live idle process does. */
class RestartableDriver extends FakeHerdrDriver {
  probe: RestartProbe = { agent: null, composer: 'empty', mode: 'auto' };
  exits = 0;
  /** The driver's consent to clear the field holding a prompt a hook blocked. */
  blockedLeftover = false;

  restartProbe(): Promise<RestartProbe> {
    return Promise.resolve(this.probe);
  }

  requestExit(): Promise<boolean> {
    this.exits += 1;
    return Promise.resolve(true);
  }

  clearBlockedLeftover(): Promise<BlockedLeftoverClear> {
    this.blockedLeftover = false;
    this.probe = { ...this.probe, composer: 'empty' };
    return Promise.resolve('empty');
  }
}

class RestartingSupervisor extends ResumingSupervisor {
  protected override nowyDriver(key: string): FakeHerdrDriver {
    return new RestartableDriver(key, { dziennik: this.log });
  }

  restartable(key: string): RestartableDriver {
    const driver = this.driver(key);
    if (!(driver instanceof RestartableDriver)) throw new Error(`no restartable driver for ${key}`);
    return driver;
  }
}

interface Harness {
  manager: Manager;
  supervisor: ResumingSupervisor;
  deps: FakeDeps;
  registry: CoordinatorRegistry;
  /** The projects the overlay's watcher was asked to watch, in order. */
  watched: string[];
  /** The projects the overlay's watcher was asked to stop watching, in order. */
  unwatched: string[];
  /** Stops this server (the overlay, the manager, the supervisor); once. */
  stop: () => Promise<void>;
}

const managers: (() => Promise<void>)[] = [];

afterEach(async () => {
  for (const stop of managers.splice(0)) await stop();
});

/** The manager with the overlay, the one registry and the decision as `index.ts` assembles them. */
async function startManager(opts: {
  supervisor?: ResumingSupervisor; overrides?: Partial<ManagerConfig>;
  /** herdr `pane.process_info` of a found pane; by default no foreground process, so nothing is recovered. */
  readProcesses?: PaneProcessesRead;
} = {}): Promise<Harness> {
  const log = (): void => undefined;
  let managerRef: Manager | null = null;
  const watched: string[] = [];
  const unwatched: string[] = [];
  const config = { demo: false, dataDir, herdrRoots: [root], gitEnvBase: {} };
  const registry = openCoordinators(config, log);
  if (registry === null) throw new Error('no registry outside the demo');
  const coordination = createCoordination(config, {
    log, home: root,
    options: {
      registry, pluginOf: pluginFact(() => managerRef), run: spawnGitArgs(env(), 30_000),
      watcher: () => ({
        watch: (dir) => { watched.push(dir); }, unwatch: (dir) => { unwatched.push(dir); }, close: () => undefined,
      }),
    },
  });
  if (coordination === null) throw new Error('no coordination outside the demo');
  const supervisor = opts.supervisor ?? new ResumingSupervisor();
  const deps = makeDeps();
  const catalogs = createCommandCatalogs({ home: root, roots: [root] });
  const manager = await createManager({
    demo: false, dataDir, projects: [{ path: main, name: 'atlas' }], projectRoots: [], gitStatus: null,
    maxPanes: 6, herdrSupervisor: supervisor, herdrRoots: [root], herdrSend: true, coordination,
    launchThrottle: { minIntervalMs: 0, hourlyCap: 100 },
    herdrDeps: {
      ...deps, assertSendable,
      commandCatalog: (cwd, cliVersion, pluginDirs) => catalogs.get(cwd, cliVersion, pluginDirs),
    },
    coordinatorStart: createCoordinatorStart(config, { registry, coordination, log, installRoot: REPO }),
    pluginRecovery: pluginRecoveryConfig(config, {
      coordination, readProcesses: opts.readProcesses ?? ((): Promise<[]> => Promise.resolve([])),
    }),
    ...opts.overrides,
  });
  managerRef = manager;
  wireCoordination(coordination, manager);
  let stopped = false;
  const stop = async (): Promise<void> => {
    if (stopped) return;
    stopped = true;
    coordination.close();
    await manager.dispose();
    supervisor.dispose();
  };
  managers.push(stop);
  await manager.ready;
  return { manager, supervisor, deps, registry, watched, unwatched, stop };
}

/** The conversation `coordinators.json` stores for the project. */
function storedConversation(): string | undefined {
  const file = JSON.parse(readFileSync(path.join(dataDir, COORDINATOR_REGISTRY_FILENAME), 'utf8')) as {
    coordinators: { project: string; conversation: string }[];
  };
  return file.coordinators.find((entry) => entry.project === main)?.conversation;
}

/** One idle Claude Code process of each conversation, as the CLI process registry reports it. */
function cliReading(conversations: readonly string[]): CliVersionSnapshot {
  return {
    installed: '2.1.283',
    registry: new Map(conversations.map((id, n) => [id, [{ pid: 4242 + n, version: '2.1.283', status: 'idle' }]])),
  };
}

const COPY_DIR = /\/plugins\/coordinator\/[0-9A-Za-z.+-]+$/;

describe('coordinator start through the manager', () => {
  it('Launch with the switch: the plugin copy in argv, the skill command first, and the role once ready', async () => {
    const { manager, supervisor } = await startManager();
    const { sessionId } = await manager.create({ cwd: main, coordinator: true, prompt: 'Plan the release' });
    const request = supervisor.launches[0];
    expect(request?.pluginDir).toMatch(COPY_DIR);
    expect(request?.pluginDir?.startsWith(path.join(dataDir, 'plugins', 'coordinator'))).toBe(true);
    expect(existsSync(request?.pluginDir ?? '')).toBe(true);
    expect(manager.pluginDirOf(sessionId)).toBe(request?.pluginDir);
    expect(manager.get(sessionId)?.coordination).toBeUndefined();

    supervisor.settleLaunch();
    await vi.waitFor(() => {
      expect(manager.get(sessionId)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
    }, { timeout: 5_000, interval: 10 });
    expect(supervisor.driver('w0:new1').sent).toEqual(['/rarog:coordinator Plan the release']);
    // The guard classified the joined text as the plugin's skill with arguments, from the copy's catalog.
    expect(supervisor.driver('w0:new1').sendOpts[0]?.command?.slash?.name).toBe('rarog:coordinator');
    expect(manager.get(sessionId)?.label).toBe('Plan the release');
  });

  it('a second Launch while the first starts or lives is refused with a sentence', async () => {
    const { manager, supervisor } = await startManager();
    await manager.create({ cwd: main, coordinator: true });
    await expect(manager.create({ cwd: main, coordinator: true }))
      .rejects.toThrow(say('session.coordinator-starting').text);
    supervisor.settleLaunch();
    await flush(8);
    await expect(manager.create({ cwd: main, coordinator: true })).rejects.toThrow(say('session.coordinator-live').text);
    // An ordinary session in the same project still starts, without the plugin.
    await manager.create({ cwd: main, prompt: 'Fix the cart' });
    expect(supervisor.launches.map((request) => request.pluginDir)).toEqual([expect.stringMatching(COPY_DIR), undefined]);
    expect(supervisor.driver('w0:new1').sent).toEqual(['/rarog:coordinator']);
  });

  it('a failed launch, a failed readiness and a refused start prompt free the project', async () => {
    const { manager, supervisor } = await startManager();
    supervisor.launchFails = new Error('herdr refused the tab');
    await expect(manager.create({ cwd: main, coordinator: true })).rejects.toThrow('herdr refused the tab');
    supervisor.launchFails = null;

    await manager.create({ cwd: main, coordinator: true });
    supervisor.settleLaunch(new Error('No conversation found'));
    await flush(8);

    // The byte ceiling counts the joined text: a prompt that fits alone does not fit after the command.
    const bytes = Buffer.byteLength(`${COORDINATOR_SKILL_COMMAND} `) + MAX_HERDR_PROMPT_BYTES - 5;
    await expect(manager.create({
      cwd: main, coordinator: true, prompt: 'a'.repeat(MAX_HERDR_PROMPT_BYTES - 5),
    })).rejects.toThrow(say('commands.too-large', { bytes, limitKb: Math.round(MAX_HERDR_PROMPT_BYTES / 1024) }).text);
    expect(supervisor.launches).toHaveLength(1);

    const { sessionId } = await manager.create({ cwd: main, coordinator: true });
    supervisor.settleLaunch();
    await vi.waitFor(() => {
      expect(manager.get(sessionId)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
    }, { timeout: 5_000, interval: 10 });
  });

  it('a card closed before its process is ready frees the project', async () => {
    const { manager, supervisor } = await startManager();
    const { sessionId } = await manager.create({ cwd: main, coordinator: true });
    await manager.close(sessionId);
    supervisor.settleLaunch();
    await flush(8);
    await manager.create({ cwd: main, coordinator: true });
    expect(supervisor.launches).toHaveLength(2);
  });

  it('the coordinator resumed from the list without an alias gets the flag, the skill command and the role', async () => {
    const { manager, supervisor, deps } = await startManager();
    const first = await manager.create({ cwd: main, coordinator: true });
    supervisor.settleLaunch();
    await flush(8);
    const conversation = supervisor.launches.length === 1 ? 'aaaaaaaa-aaaa-4aaa-8aaa-000000000001' : '';
    await manager.close(first.sessionId, { closePanel: true });
    await flush(8);
    deps.aliases.clear();
    deps.transcripts.set(conversation, '/store/coordinator.jsonl');
    deps.cwdByFile.set('/store/coordinator.jsonl', main);

    const { sessionId } = await manager.create({ cwd: main, resumeFrom: conversation, prompt: 'Carry on' });
    expect(sessionId).not.toBe(first.sessionId);
    expect(supervisor.launches[1]).toMatchObject({ resumeFrom: conversation, pluginDir: expect.stringMatching(COPY_DIR) });
    supervisor.settleLaunch();
    await vi.waitFor(() => {
      expect(manager.get(sessionId)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
    }, { timeout: 5_000, interval: 10 });
    expect(supervisor.driver('w0:new2').sent).toEqual(['/rarog:coordinator Carry on']);
  });

  it('"Resume" of the coordinator card whose pane is gone: the flag, the skill command and the role on that card',
    async () => {
      const { manager, supervisor, deps } = await startManager();
      const { sessionId } = await manager.create({ cwd: main, coordinator: true });
      supervisor.settleLaunch();
      await vi.waitFor(() => {
        expect(manager.get(sessionId)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
      }, { timeout: 5_000, interval: 10 });
      const conversation = 'aaaaaaaa-aaaa-4aaa-8aaa-000000000001';
      deps.transcripts.set(conversation, '/store/coordinator.jsonl');
      deps.cwdByFile.set('/store/coordinator.jsonl', main);
      supervisor.emit({ type: 'gone', key: 'w0:new1' });
      await flush(8);

      const resumed = await manager.resume(sessionId);
      expect(resumed.id).toBe(sessionId);
      expect(supervisor.launches[1]).toMatchObject({ resumeFrom: conversation, pluginDir: expect.stringMatching(COPY_DIR) });
      supervisor.settleLaunch();
      await vi.waitFor(() => {
        expect(manager.get(sessionId)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
      }, { timeout: 5_000, interval: 10 });
      expect(supervisor.driver('w0:new2').sent).toEqual(['/rarog:coordinator']);
    });

  it('an ordinary resume, a fork of the coordinator and the switch next to `resumeFrom` get no flag', async () => {
    const { manager, supervisor, deps } = await startManager();
    await manager.create({ cwd: main, coordinator: true });
    supervisor.settleLaunch();
    await flush(8);
    const coordinator = 'aaaaaaaa-aaaa-4aaa-8aaa-000000000001';
    for (const id of [coordinator, OTHER]) {
      deps.transcripts.set(id, `/store/${id}.jsonl`);
      deps.cwdByFile.set(`/store/${id}.jsonl`, main);
    }
    await manager.create({ cwd: main, resumeFrom: coordinator, fork: true });
    await manager.create({ cwd: main, resumeFrom: OTHER, coordinator: true, prompt: 'Look' });
    expect(supervisor.launches.slice(1).map((request) => request.pluginDir)).toEqual([undefined, undefined]);
    supervisor.settleLaunch();
    supervisor.settleLaunch();
    await flush(8);
    expect(supervisor.driver('w0:new3').sent).toEqual(['Look']);
    // The switch did not make the resumed conversation the coordinator: the stored one is still the first Launch's.
    const registry = openCoordinatorRegistry({ dataDir, log: () => undefined });
    expect(registry.reserveResume(realpathSync(main), OTHER, undefined)).toBeNull();
    expect(registry.reserveResume(realpathSync(main), coordinator, undefined)).not.toBeNull();
  });

  it('after a server restart, a Launch while the stored coordinator process lives is refused; the file keeps it',
    async () => {
      const first = await startManager();
      const launched = await first.manager.create({ cwd: main, coordinator: true });
      first.supervisor.settleLaunch();
      await vi.waitFor(() => {
        expect(first.manager.get(launched.sessionId)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
      }, { timeout: 5_000, interval: 10 });
      const conversation = 'aaaaaaaa-aaaa-4aaa-8aaa-000000000001';
      await first.registry.idle();
      expect(storedConversation()).toBe(conversation);
      await first.stop();

      // The next server finds the process in its pane and in the CLI process registry, without the plugin fact.
      let reads = 0;
      const second = await startManager({
        supervisor: new ResumingSupervisor(OTHER),
        overrides: { cliVersionReader: () => { reads += 1; return Promise.resolve(cliReading([conversation])); } },
      });
      second.supervisor.appear(makeAgent({ agentSessionId: conversation, cwd: main }));
      await vi.waitFor(() => { expect(reads).toBeGreaterThan(0); }, { timeout: 5_000, interval: 10 });
      await flush(8);
      expect(second.manager.list().some((session) => session.paneId === 'w9:p72')).toBe(true);
      expect(second.registry.coordinatorOf(main)).toBeUndefined();

      await expect(second.manager.create({ cwd: main, coordinator: true }))
        .rejects.toThrow(say('session.coordinator-live').text);
      expect(second.supervisor.launches).toEqual([]);
      await second.registry.idle();
      expect(storedConversation()).toBe(conversation);
    });

  /** A coordinator launched and confirmed by a first server, which then stops: its conversation and plugin copy. */
  async function coordinatorOfStoppedServer(): Promise<{ conversation: string; copy: string }> {
    const first = await startManager();
    const launched = await first.manager.create({ cwd: main, coordinator: true });
    const copy = first.supervisor.launches[0]?.pluginDir ?? '';
    first.supervisor.settleLaunch();
    await vi.waitFor(() => {
      expect(first.manager.get(launched.sessionId)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
    }, { timeout: 5_000, interval: 10 });
    await first.registry.idle();
    const conversation = storedConversation() ?? '';
    await first.stop();
    return { conversation, copy };
  }

  /**
   * The next server, which finds the conversation's process in its pane `w9:p72` and in the CLI process registry
   * (`reading`, by default one process of the conversation; the fast tick reads it every 20 ms).
   */
  async function serverFinding(
    conversation: string, readProcesses: PaneProcessesRead,
    reading: () => CliVersionSnapshot = () => cliReading([conversation]),
  ): Promise<Harness> {
    const second = await startManager({
      supervisor: new ResumingSupervisor(OTHER), readProcesses,
      overrides: {
        cliVersionReader: () => Promise.resolve(reading()), cliWaiting: true, cliWaitingPollMs: 20,
      },
    });
    second.supervisor.appear(makeAgent({ agentSessionId: conversation, cwd: main }));
    return second;
  }

  const foundCard = (harness: Harness): string | undefined =>
    harness.manager.list().find((session) => session.paneId === 'w9:p72')?.id;

  /** The pane's foreground processes: a child process of the CLI without argv, and the CLI process `pid`. */
  const paneWith = (pid: number, argv: readonly string[]): ReturnType<PaneProcessesRead> =>
    Promise.resolve([{ pid: 9001, argv: null }, { pid, argv }]);

  /** One process of `conversation` per pid, as the CLI process registry reports it. */
  const processes = (conversation: string, pids: readonly number[]): CliVersionSnapshot => ({
    installed: '2.1.283',
    registry: new Map([[conversation, pids.map((pid) => ({ pid, version: '2.1.283', status: 'idle' as const }))]]),
  });

  it('after a server restart, the found pane of the stored conversation whose process runs from a plugin copy of an '
    + 'older version holds the role again: the project is watched and the copy\'s skills are in its catalog',
  async () => {
    const { conversation, copy } = await coordinatorOfStoppedServer();
    const older = path.join(dataDir, 'plugins', 'coordinator', '1.1.2-beta.4');
    renameSync(copy, older);
    const asked: string[] = [];
    const second = await serverFinding(conversation, (paneId) => {
      asked.push(paneId);
      return paneWith(4242, [
        'claude', '--resume', conversation, '--effort', 'high', '--permission-mode', 'auto', '--plugin-dir', older,
      ]);
    });

    await vi.waitFor(() => {
      expect(second.manager.list().find((session) => session.paneId === 'w9:p72')?.coordination)
        .toEqual({ role: 'coordinator', threads: 0 });
    }, { timeout: 5_000, interval: 10 });
    const id = foundCard(second) ?? '';
    expect(second.registry.coordinatorOf(main)).toBe(id);
    expect(second.watched).toEqual([main]);
    expect(second.manager.pluginDirOf(id)).toBe(older);
    expect(second.manager.commands(id).commands.map((command) => command.name)).toContain('rarog:coordinator');
    // One read of the pane for its one process of the conversation, however many summaries and ticks went by.
    await flush(8);
    expect(asked).toEqual(['w9:p72']);
    // The recovery writes no registry entry.
    await second.registry.idle();
    expect(storedConversation()).toBe(conversation);
  });

  it('the same plugin argv on a conversation other than the stored one gives no role', async () => {
    const { copy } = await coordinatorOfStoppedServer();
    let read = false;
    const second = await serverFinding(OTHER, () => {
      read = true;
      return paneWith(4242, ['claude', '--resume', OTHER, '--plugin-dir', copy]);
    });
    await vi.waitFor(() => { expect(read).toBe(true); }, { timeout: 5_000, interval: 10 });
    await flush(8);
    const id = foundCard(second) ?? '';
    expect(second.manager.pluginDirOf(id)).toBe(copy);
    expect(second.manager.get(id)?.coordination).toBeUndefined();
    expect(second.registry.coordinatorOf(main)).toBeUndefined();
    expect(second.watched).toEqual([]);
  });

  it('a herdr error on the pane read leaves the found pane an ordinary session', async () => {
    const { conversation } = await coordinatorOfStoppedServer();
    let read = false;
    const second = await serverFinding(conversation, () => {
      read = true;
      return Promise.reject(new Error('herdr does not answer'));
    });
    await vi.waitFor(() => { expect(read).toBe(true); }, { timeout: 5_000, interval: 10 });
    await flush(8);
    const id = foundCard(second) ?? '';
    expect(second.manager.pluginDirOf(id)).toBeNull();
    expect(second.manager.get(id)?.coordination).toBeUndefined();
    expect(second.registry.coordinatorOf(main)).toBeUndefined();
    expect(second.watched).toEqual([]);
  });

  it('a found coordinator whose process the registry no longer lists loses the role and its project is unwatched',
    async () => {
      const { conversation, copy } = await coordinatorOfStoppedServer();
      let pids: readonly number[] = [4242];
      const second = await serverFinding(conversation, () => (pids.includes(4242)
        ? paneWith(4242, ['claude', '--resume', conversation, '--plugin-dir', copy])
        : paneWith(4243, ['claude', '--resume', conversation])), () => processes(conversation, pids));
      await vi.waitFor(() => {
        expect(second.manager.list().find((session) => session.paneId === 'w9:p72')?.coordination)
          .toEqual({ role: 'coordinator', threads: 0 });
      }, { timeout: 5_000, interval: 10 });
      const id = foundCard(second) ?? '';

      // No summary is asked meanwhile: the loss itself rebuilds it, and the overlay lets the project go.
      pids = [4243, 4244];
      await vi.waitFor(() => { expect(second.unwatched).toEqual([main]); }, { timeout: 5_000, interval: 10 });
      pids = [4243];
      await flush(8);
      expect(second.manager.pluginDirOf(id)).toBeNull();
      expect(second.manager.get(id)?.coordination).toBeUndefined();
      expect(second.registry.coordinatorOf(main)).toBeUndefined();
    });

  it('a coordinator restart that resends a blocked prompt checks the joined start prompt before `/exit`', async () => {
    const conversation = 'aaaaaaaa-aaaa-4aaa-8aaa-000000000001';
    const supervisor = new RestartingSupervisor();
    const { manager, deps } = await startManager({
      supervisor,
      overrides: {
        transcriptRoot: '/store',
        cliVersionReader: () => Promise.resolve(cliReading([conversation])),
        liveSessionsReader: () => Promise.resolve(new Set([conversation])),
        restartTiming: { exitTimeoutMs: 300, pollMs: 5 },
      },
    });
    const { sessionId } = await manager.create({ cwd: main, coordinator: true });
    supervisor.settleLaunch();
    await vi.waitFor(() => {
      expect(manager.get(sessionId)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
    }, { timeout: 5_000, interval: 10 });
    deps.transcripts.set(conversation, '/store/coordinator.jsonl');
    deps.cwdByFile.set('/store/coordinator.jsonl', main);

    // The start prompt's turn ends; then a prompt that fits the byte ceiling alone, not after the skill command, is
    // blocked by a hook. Words, not one long token: the send path is slow on a single token of half a megabyte.
    const driver = supervisor.restartable('w0:new1');
    driver.queue.push({ type: 'turn-input' });
    driver.queue.push({ type: 'agent-state', state: 'idle', seen: true });
    await flush(8);
    const size = MAX_HERDR_PROMPT_BYTES - 5;
    const text = `${'word '.repeat(Math.ceil(size / 5)).slice(0, size - 1)}x`;
    await manager.sendMessage(sessionId, text);
    await flush();
    driver.queue.push({
      type: 'prompt-blocked', reason: 'A hook blocked the prompt.', promptKept: false, echoed: true, decided: true,
      key: echoKey(text),
    });
    await flush();
    driver.blockedLeftover = true;
    driver.probe = { agent: { agentSessionId: conversation, status: 'idle' }, composer: 'filled', mode: 'auto' };
    const blocked = manager.get(sessionId)?.promptBlocked;
    if (blocked === undefined) throw new Error('the block gave no resend button');

    const bytes = Buffer.byteLength(`${COORDINATOR_SKILL_COMMAND} `) + size;
    await expect(manager.restart(sessionId, { resend: blocked }))
      .rejects.toThrow(say('commands.too-large', { bytes, limitKb: Math.round(MAX_HERDR_PROMPT_BYTES / 1024) }).text);
    expect(driver.exits).toBe(0);
    expect(supervisor.launches).toHaveLength(1);
    expect(manager.get(sessionId)?.promptBlocked).toEqual(blocked);
  });

  it('a restart of a coordinator conversation from Vertex checks the prompt without the plugin before `/exit`', async () => {
    const conversation = 'aaaaaaaa-aaaa-4aaa-8aaa-000000000001';
    const settingsFile = path.join(root, 'vertex.json');
    const text = JSON.stringify(vertexSettings());
    writeFileSync(settingsFile, text, { mode: 0o600 });
    const sha256 = createHash('sha256').update(text).digest('hex');
    writeCheckedSettings(dataDir, { file: settingsFile, sha256 }).commit();
    const vertex = vertexConfig({ demo: false, dataDir, vertexSettingsFile: settingsFile }, {
      readProcesses: () => Promise.resolve([]), log: () => undefined,
      copyClock: { now: Date.now, sleep: () => Promise.resolve() },
    });
    if (vertex === null) throw new Error('the protection is off');
    const supervisor = new RestartingSupervisor();
    const { manager, deps } = await startManager({
      supervisor,
      overrides: {
        transcriptRoot: '/store',
        cliVersionReader: () => Promise.resolve(cliReading([conversation])),
        liveSessionsReader: () => Promise.resolve(new Set([conversation])),
        restartTiming: { exitTimeoutMs: 300, pollMs: 5 },
        vertex: { ...vertex, storeRoot: path.join(root, 'store') },
      },
    });
    const { sessionId } = await manager.create({ cwd: main, coordinator: true });
    supervisor.settleLaunch();
    await vi.waitFor(() => {
      expect(manager.get(sessionId)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
    }, { timeout: 5_000, interval: 10 });
    deps.transcripts.set(conversation, '/store/coordinator.jsonl');
    deps.cwdByFile.set('/store/coordinator.jsonl', main);

    const driver = supervisor.restartable('w0:new1');
    driver.queue.push({ type: 'turn-input' });
    driver.queue.push({ type: 'agent-state', state: 'idle', seen: true });
    await flush(8);
    const command = `${COORDINATOR_SKILL_COMMAND} Plan the release`;
    await manager.sendMessage(sessionId, command);
    await flush();
    driver.queue.push({
      type: 'prompt-blocked', reason: 'A hook blocked the prompt.', promptKept: false, echoed: true, decided: true,
      key: echoKey(command),
    });
    await flush();
    driver.blockedLeftover = true;
    driver.probe = { agent: { agentSessionId: conversation, status: 'idle' }, composer: 'filled', mode: 'auto' };
    const blocked = manager.get(sessionId)?.promptBlocked;
    if (blocked === undefined) throw new Error('the block gave no resend button');

    vertex.markers.mark(conversation);
    await expect(manager.restart(sessionId, { resend: blocked })).rejects.toMatchObject({ code: 'bad-request' });
    expect(driver.exits).toBe(0);
    expect(manager.get(sessionId)?.promptBlocked).toEqual(blocked);
  });

  it('a launch slot refused after the coordinator reservation frees the project for the next Launch', async () => {
    let clock = 1_000_000;
    const { manager, supervisor } = await startManager({
      overrides: { now: () => clock, launchThrottle: { minIntervalMs: 60_000, hourlyCap: 100 } },
    });
    await manager.create({ cwd: main, prompt: 'Fix the cart' });
    await expect(manager.create({ cwd: main, coordinator: true })).rejects.toThrow(/Too many sessions too fast/);
    clock += 60_000;
    await manager.create({ cwd: main, coordinator: true });
    expect(supervisor.launches.map((request) => request.pluginDir)).toEqual([undefined, expect.stringMatching(COPY_DIR)]);
  });
});
