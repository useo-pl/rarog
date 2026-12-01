/**
 * Session restart of a session that runs in a Claude Code worktree: `/exit` raises "Exiting worktree session", and the
 * restart keeps the worktree with one key and resumes the conversation with `--worktree <name>` from the card's
 * directory.
 *
 * Three parts: the worktree of the conversation from the transcript tail (`worktreeFrom`), the check of that worktree
 * against the card's directory on disk (`keptWorktreeName`, real directories under the run's temporary directory), and
 * the manager path through `restart()` with a fake driver whose screen is a fixture capture. The fakes follow
 * `restart-zadania-wyjscia.test.ts`; here the process ends after the key and a new one starts.
 */
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { mkdir, mkdtemp, realpath, rm, symlink } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import type { HerdrMode, HerdrStatus } from '@rarog/shared';
import { createManager } from '../src/sessions/manager.ts';
import type { HerdrManagerDeps, Manager } from '../src/sessions/manager.ts';
import { RESTART_EXIT_ASKED_DETAIL } from '../src/sessions/state-sentences.ts';
import { keepWorktreeOnExit, keptWorktreeName } from '../src/sessions/restart-worktree.ts';
import { worktreeFrom } from '../src/herdr/jsonl-pending.ts';
import type { TranscriptWorktree } from '../src/herdr/jsonl-pending.ts';
import { worktreeKeepDigit } from '../src/herdr/dialogs/policy/worktree-exit.ts';
import { buildClaudeArgs } from '../src/herdr/argv.ts';
import type { RestartProbe, WorktreeKeepResult } from '../src/drivers/types.ts';
import type { HerdrAgent, HerdrLaunchHandle, HerdrLaunchRequest } from '../src/herdr/types.ts';
import type { CliRegistryEntry } from '../src/cli-version.ts';
import { AtrapaDrivera, AtrapaNadzorcy } from './helpers/atrapa-sesji.ts';

const FIXTURES = join(import.meta.dirname, 'fixtures/herdr');
const screen = (file: string): string => readFileSync(join(FIXTURES, file), 'utf8');

const NAMED = screen('restart/wyjscie-worktree-nazwana-2.1.333.txt');
const CHANGES = screen('restart/wyjscie-worktree-zmiany-2.1.333.txt');
const BACKGROUND = screen('kontrolny/wyjscie-tlo-2.1.322.txt');
const CONSENT = screen('dialog-permission.txt');
/** The named capture with a third option under the two (a case the test builds). */
const THIRD_OPTION = NAMED.replace(
  '    2. Remove worktree  Clean up the worktree directory.\n',
  '    2. Remove worktree  Clean up the worktree directory.\n    3. Stay              Go back to the session.\n',
);

const ENGINE_SESSION = '11111111-1111-4111-8111-111111111111';
const KEY = 'w9:p72';

const entry = (worktreeSession: unknown): string => JSON.stringify({ type: 'worktree-state', worktreeSession });
const line = (type: string, extra: Record<string, unknown> = {}): string => JSON.stringify({ type, ...extra });

describe('worktreeFrom: the worktree of the conversation from the transcript tail', () => {
  const state = { worktreeName: 'atlas', worktreePath: '/Users/u/project/.claude/worktrees/atlas', sessionId: 'x' };

  it('last worktree-state non-null → name and path', () => {
    expect(worktreeFrom([line('user'), entry(state), line('assistant')]))
      .toEqual({ name: 'atlas', path: '/Users/u/project/.claude/worktrees/atlas' });
  });

  it('the last worktree-state is null (the session left its worktree) → null', () => {
    expect(worktreeFrom([entry(state), line('assistant'), entry(null), line('cost-state')])).toBeNull();
  });

  it('null, then non-null again → the last one counts', () => {
    expect(worktreeFrom([entry(null), entry({ ...state, worktreeName: 'birch' })])?.name).toBe('birch');
  });

  it('no worktree-state, a cut first line, an entry without name or path → null', () => {
    expect(worktreeFrom([line('user'), line('assistant')])).toBeNull();
    expect(worktreeFrom(['{"type":"worktree-st'])).toBeNull();
    expect(worktreeFrom([entry({ worktreeName: 'atlas' })])).toBeNull();
    expect(worktreeFrom([entry({ worktreePath: '/x', worktreeName: 7 })])).toBeNull();
  });
});

describe('keptWorktreeName: the worktree checked against the card directory on disk', () => {
  let base: string;
  let project: string;

  beforeEach(async () => {
    base = await mkdtemp(join(tmpdir(), 'rarog-wt-'));
    project = join(base, 'atlas');
    await mkdir(join(project, '.claude', 'worktrees', 'atlas'), { recursive: true });
  });

  afterEach(async () => {
    await rm(base, { recursive: true, force: true });
  });

  const at = (name: string, path?: string): TranscriptWorktree => ({
    name, path: path ?? join(project, '.claude', 'worktrees', name),
  });

  it('a directory under <cwd>/.claude/worktrees/<name>, the transcript path equal to it → the name', async () => {
    await expect(keptWorktreeName(project, at('atlas'))).resolves.toBe('atlas');
  });

  it('the transcript path in its resolved form (`/private/var`) → the name', async () => {
    const real = await realpath(join(project, '.claude', 'worktrees', 'atlas'));
    await expect(keptWorktreeName(project, at('atlas', real))).resolves.toBe('atlas');
  });

  it.each([
    ['../x'], ['a/b'], ['-x'], ['.x'], ['a..b'], ['a'.repeat(65)], [''], ['a b'], ['a$b'],
  ])('name %j → null', async (name) => {
    await expect(keptWorktreeName(project, at(name))).resolves.toBeNull();
  });

  it('64 characters → the name, when the directory exists', async () => {
    const name = 'a'.repeat(64);
    await mkdir(join(project, '.claude', 'worktrees', name));
    await expect(keptWorktreeName(project, at(name))).resolves.toBe(name);
  });

  it('the transcript path is not <cwd>/.claude/worktrees/<name> → null', async () => {
    await mkdir(join(base, 'elsewhere', 'atlas'), { recursive: true });
    await expect(keptWorktreeName(project, at('atlas', join(base, 'elsewhere', 'atlas')))).resolves.toBeNull();
    await mkdir(join(project, '.claude', 'worktrees', 'birch'));
    await expect(keptWorktreeName(project, at('atlas', join(project, '.claude', 'worktrees', 'birch'))))
      .resolves.toBeNull();
  });

  it('the directory does not exist → null', async () => {
    await expect(keptWorktreeName(project, at('birch'))).resolves.toBeNull();
  });

  it('the worktree directory is a link out of the card directory → null', async () => {
    await mkdir(join(base, 'outside'));
    await symlink(join(base, 'outside'), join(project, '.claude', 'worktrees', 'cedar'));
    await expect(keptWorktreeName(project, at('cedar'))).resolves.toBeNull();
  });
});

describe('keepWorktreeOnExit: the time limit of the key call', () => {
  const worktree: TranscriptWorktree = { name: 'atlas', path: '/p/.claude/worktrees/atlas' };
  const disk = { realpath: (path: string) => Promise.resolve(path), isDirectory: () => Promise.resolve(true) };
  const port = {
    transcriptWorktree: () => Promise.resolve(worktree), gates: () => undefined, limitMs: 10, disk, valid: () => true,
  };
  const after = (ms: number): Promise<void> => new Promise((resolve) => { setTimeout(resolve, ms); });

  it('the call has not reached the key when the limit ends → null, and the late call sends no key', async () => {
    const holds: boolean[] = [];
    const driver = {
      readWorktreeExit: () => Promise.resolve(true),
      keepWorktreeOnExit: async (valid?: () => boolean): Promise<WorktreeKeepResult> => {
        await after(50);
        holds.push(valid?.() ?? true);
        return holds.at(-1) === true ? 'kept' : 'absent';
      },
    };
    await expect(keepWorktreeOnExit('/p', driver, port)).resolves.toBeNull();
    await after(80);
    expect(holds).toEqual([false]);
  });

  it('the key is on its way when the limit ends (a slow send) → the name, so no Esc follows', async () => {
    const driver = {
      readWorktreeExit: () => Promise.resolve(true),
      keepWorktreeOnExit: async (valid?: () => boolean): Promise<WorktreeKeepResult> => {
        if (valid?.() === false) return 'absent';
        await after(50);
        return 'kept';
      },
    };
    await expect(keepWorktreeOnExit('/p', driver, port)).resolves.toBe('atlas');
  });
});

// ---------------------------------------------------------------------------
// Manager: restart() through the worktree exit dialog
// ---------------------------------------------------------------------------

interface World {
  readonly registry: Map<string, CliRegistryEntry[]>;
  readonly cliLive: Set<string>;
}

class FakeDriver extends AtrapaDrivera {
  readonly probe: RestartProbe = {
    agent: { agentSessionId: ENGINE_SESSION, status: 'idle' }, composer: 'empty', mode: 'auto',
  };
  /** The screen both reads return after `/exit`. */
  exitScreen = NAMED;
  /** Order of the recognition read, the key and Esc. */
  readonly order: string[] = [];
  onExit: (() => void) | null = null;
  onKey: (() => void) | null = null;
  /** Time the fresh read inside the key call takes, before the key. */
  keyDelayMs = 0;
  /** What the send of the key reports. */
  keepOutcome: WorktreeKeepResult = 'kept';

  restartProbe(): Promise<RestartProbe> {
    return Promise.resolve(this.probe);
  }

  requestExit(): Promise<boolean> {
    this.onExit?.();
    return Promise.resolve(true);
  }

  readWorktreeExit(): Promise<boolean> {
    this.order.push('read');
    return Promise.resolve(worktreeKeepDigit(this.exitScreen) !== null);
  }

  async keepWorktreeOnExit(valid?: () => boolean): Promise<WorktreeKeepResult> {
    if (this.keyDelayMs > 0) await new Promise<void>((resolve) => { setTimeout(resolve, this.keyDelayMs); });
    const digit = worktreeKeepDigit(this.exitScreen);
    if (digit === null || valid?.() === false) return 'absent';
    this.order.push(`key:${digit}`);
    this.onKey?.();
    return this.keepOutcome;
  }

  override interrupt(): Promise<boolean> {
    this.order.push('esc');
    return super.interrupt();
  }
}

class FakeSupervisor extends AtrapaNadzorcy<FakeDriver> {
  readonly live = new Map<string, HerdrAgent>();
  readonly engineLive = new Set<string>();
  readonly launches: HerdrLaunchRequest[] = [];
  launchOk = true;
  /** The next `launch` rejects with this error (the recreate fails before a pane exists). */
  launchRejects: Error | null = null;
  /** The `ready` of the next launch rejects with this error (the pane exists, the process does not come up). */
  readyRejects: Error | null = null;
  #launchNo = 0;

  constructor(private readonly world: World) {
    super();
  }

  override status(): HerdrStatus {
    return { available: true, agentCount: 0, readOnly: false, canLaunch: true };
  }

  protected nowyDriver(key: string): FakeDriver {
    return new FakeDriver(key, { dziennik: this.log });
  }

  override attach(key: string): FakeDriver {
    const driver = super.attach(key);
    driver.queue.push({ type: 'agent-state', state: 'idle', seen: true });
    return driver;
  }

  override async ensureFreshMode(): Promise<HerdrMode> {
    return 'auto';
  }

  launchAvailable(): boolean {
    return this.launchOk;
  }

  agentFor(key: string): HerdrAgent | undefined {
    return this.live.get(key);
  }

  override async liveEngineSessions(): Promise<ReadonlySet<string>> {
    return new Set(this.engineLive);
  }

  override launch(req: HerdrLaunchRequest): Promise<HerdrLaunchHandle> {
    this.launches.push(req);
    const rejects = this.launchRejects;
    if (rejects !== null) {
      this.launchRejects = null;
      return Promise.reject(rejects);
    }
    this.#launchNo += 1;
    const key = `w9:pN${String(this.#launchNo)}`;
    const agentSessionId = req.resumeFrom ?? 'new';
    this.world.registry.set(agentSessionId, [{ pid: 9000 + this.#launchNo, version: '2.1.283', status: 'idle' }]);
    const readyRejects = this.readyRejects;
    this.readyRejects = null;
    const ready = readyRejects !== null ? Promise.reject(readyRejects) : Promise.resolve({
      key, paneId: key, tabId: 'w9:tN', agentSessionId, createdWorkspace: false, argv: [],
      status: 'idle' as const, interactiveReady: true,
    });
    // The manager awaits `ready` a moment later; marked as handled so the rejection does not count as unhandled.
    ready.catch(() => undefined);
    return Promise.resolve({ key, paneId: key, tabId: `w9:tN${String(this.#launchNo)}`, agentSessionId, ready });
  }

  appear(agent: HerdrAgent): void {
    this.live.set(agent.key, agent);
    this.engineLive.add(agent.agentSessionId);
    this.lifecycle.push({ type: 'appeared', agent });
  }

  gone(key: string): void {
    const agent = this.live.get(key);
    this.live.delete(key);
    if (agent !== undefined) this.engineLive.delete(agent.agentSessionId);
    this.lifecycle.push({ type: 'gone', key });
  }
}

async function flush(rounds = 4): Promise<void> {
  for (let i = 0; i < rounds; i += 1) {
    await new Promise<void>((resolve) => { setImmediate(resolve); });
  }
}

async function until(condition: () => boolean, ms = 2_000): Promise<void> {
  const deadline = Date.now() + ms;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error('condition not met in time');
    await new Promise<void>((resolve) => { setTimeout(resolve, 5); });
  }
}

describe('restart() meets the worktree exit dialog after /exit', () => {
  let dataDir: string;
  let project: string;
  let worktreeDir: string;
  const managers: Manager[] = [];
  const supervisors: FakeSupervisor[] = [];
  let logLines: string[];

  beforeEach(async () => {
    dataDir = await mkdtemp(join(tmpdir(), 'rarog-restart-wt-'));
    project = join(dataDir, 'atlas');
    worktreeDir = join(project, '.claude', 'worktrees', 'atlas');
    await mkdir(worktreeDir, { recursive: true });
    logLines = [];
  });

  afterEach(async () => {
    for (const manager of managers.splice(0)) await manager.dispose();
    for (const supervisor of supervisors.splice(0)) supervisor.dispose();
    await rm(dataDir, { recursive: true, force: true });
  });

  interface Built {
    manager: Manager; supervisor: FakeSupervisor; driver: FakeDriver; id: string; world: World;
  }

  /**
   * What the transcript reader gives for the conversation's worktree; `no-read` = the reader has no such read (not
   * `undefined`, which would take the default of `build`).
   */
  type Worktree = TranscriptWorktree | null | 'no-read';

  async function build(
    exitScreen: string, worktree: Worktree = { name: 'atlas', path: '' },
    restartTiming = { exitTimeoutMs: 1_000, pollMs: 5, dialogReadMs: 50 },
  ): Promise<Built> {
    const world: World = {
      registry: new Map([[ENGINE_SESSION, [{ pid: 4242, version: '2.1.280', status: 'idle' }]]]),
      cliLive: new Set([ENGINE_SESSION]),
    };
    const supervisor = new FakeSupervisor(world);
    supervisors.push(supervisor);
    const resolved = worktree === null || worktree === 'no-read' || worktree.path !== ''
      ? worktree : { ...worktree, path: worktreeDir };
    const aliases = new Map<string, string>();
    const deps: HerdrManagerDeps = {
      sessionIdFor: (key: string) => `herdr-${key.replace(/[^a-z0-9]/gi, '-')}`,
      aliasFor: (engine) => aliases.get(engine),
      rememberAlias: (engine, id) => { aliases.set(engine, id); },
      resumeSource: {
        locate: (_root, _cwd, uuid) => Promise.resolve(uuid === ENGINE_SESSION ? '/store/a.jsonl' : null),
        // After "Keep" the last `cwd` of the transcript is still the worktree under the card directory.
        cwdOf: () => Promise.resolve(worktreeDir),
        ...(resolved === 'no-read' ? {} : { worktreeOf: () => Promise.resolve(resolved) }),
      },
      assertSendable: (text) => ({ text: text.trim(), slash: null }),
      takeSendSlot: () => true,
      writeUploads: async () => [],
      writeUploadFiles: async () => [],
      sweepUploads: async () => undefined,
    };
    const manager = await createManager({
      demo: false,
      dataDir,
      projects: [{ path: project, name: 'atlas' }],
      projectRoots: [],
      gitStatus: null,
      maxPanes: 6,
      herdrSupervisor: supervisor,
      herdrDeps: deps,
      herdrRoots: [project],
      herdrSend: true,
      transcriptRoot: '/store',
      cliVersionReader: () => Promise.resolve({ installed: '2.1.283', registry: world.registry }),
      liveSessionsReader: () => Promise.resolve(new Set(world.cliLive)),
      restartTiming,
      launchThrottle: { minIntervalMs: 0 },
      logger: (text) => { logLines.push(text); },
    });
    managers.push(manager);
    await manager.ready;
    supervisor.appear({
      key: KEY, paneId: KEY, agentSessionId: ENGINE_SESSION, engine: 'claude', termId: null, cwd: project,
      status: 'idle', title: 'atlas', stateChangeSeq: 1, mode: 'auto', modeReadAt: 0, inScope: true, tabId: 'w9:t3',
      launchedByRarog: false, interactiveReady: true,
    });
    await flush();
    const id = manager.list().find((s) => s.paneId !== undefined)?.id ?? '';
    expect(id).not.toBe('');
    const driver = supervisor.driver(KEY);
    driver.exitScreen = exitScreen;
    // `/exit` raises the dialog instead of ending the process: herdr reports `blocked`.
    driver.onExit = (): void => { driver.queue.push({ type: 'agent-state', state: 'blocked' }); };
    // "Keep" ends the process: it leaves herdr, the CLI registry and `claude agents --json`.
    driver.onKey = (): void => { processEnds(supervisor, world); };
    return { manager, supervisor, driver, id, world };
  }

  function processEnds(supervisor: FakeSupervisor, world: World): void {
    world.registry.delete(ENGINE_SESSION);
    world.cliLive.delete(ENGINE_SESSION);
    supervisor.gone(KEY);
  }

  const notesOf = (built: Built): string[] => built.manager.transcript(built.id).messages
    .filter((m) => m.role === 'system')
    .flatMap((m) => m.blocks)
    .flatMap((b) => (b.type === 'text' ? [b.text] : []));

  /** The restart up to the new process: one launch request. */
  async function restartToLaunch(built: Built): Promise<HerdrLaunchRequest> {
    await built.manager.restart(built.id);
    await until(() => built.supervisor.launches.length === 1);
    await flush();
    const [request] = built.supervisor.launches;
    if (request === undefined) throw new Error('no launch');
    return request;
  }

  /** The restart up to the canceled note: one Esc. */
  async function restartToEsc(built: Built): Promise<void> {
    await built.manager.restart(built.id);
    await until(() => built.driver.interrupts === 1);
    await flush();
  }

  const expectKept = (built: Built, request: HerdrLaunchRequest): void => {
    expect(built.driver.order).toEqual(['read', 'key:1']);
    expect(built.driver.interrupts).toBe(0);
    expect(request.cwd).toBe(project);
    expect(request.worktree).toBe('atlas');
    expect(request.resumeFrom).toBe(ENGINE_SESSION);
    const argv = buildClaudeArgs(request, randomUUID());
    expect(argv.slice(0, 4)).toEqual(['--worktree', 'atlas', '--resume', ENGINE_SESSION]);
    expect(notesOf(built).some((note) => note.includes(RESTART_EXIT_ASKED_DETAIL.text))).toBe(false);
  };

  it('named session, valid worktree-state → one "1", no Esc, resume with --worktree from the card directory', async () => {
    const built = await build(NAMED);
    const request = await restartToLaunch(built);
    expectKept(built, request);
    const kept = logLines.filter((l) => l.includes('keeps the worktree'));
    expect(kept).toHaveLength(1);
    // The log line names neither the worktree nor a path.
    expect(kept[0]).not.toContain('atlas');
    expect(kept[0]).not.toContain(dataDir);
  });

  it('uncommitted file → the same', async () => {
    const built = await build(CHANGES);
    expectKept(built, await restartToLaunch(built));
  });

  it('the pane stays blocked on the dialog for several polls after the key → still one key, no Esc', async () => {
    const built = await build(NAMED);
    built.driver.onKey = (): void => {
      setTimeout(() => { processEnds(built.supervisor, built.world); }, 80);
    };
    const request = await restartToLaunch(built);
    expectKept(built, request);
  });

  const TODAY = `⚠ ${RESTART_EXIT_ASKED_DETAIL.text}`;

  const refused: [string, Worktree | ((dir: string) => Worktree)][] = [
    ['the reader has no worktree read', 'no-read'],
    ['no worktree-state, or the last one is null', null],
    ['name "../x"', { name: '../x', path: '' }],
    ['name "a/b"', { name: 'a/b', path: '' }],
    ['name "-x"', { name: '-x', path: '' }],
    ['a name of 65 characters', { name: 'a'.repeat(65), path: '' }],
    ['worktreePath outside <cwd>/.claude/worktrees/<name>', (dir) => ({ name: 'atlas', path: join(dir, 'atlas') })],
    ['the worktree directory is missing', { name: 'birch', path: '' }],
  ];

  it.each(refused)('%s → no key, Esc, restart.exit-asked', async (_case, worktree) => {
    const value = typeof worktree === 'function' ? worktree(dataDir) : worktree;
    const named = value !== null && value !== 'no-read' && value.path === '' && value.name !== 'atlas'
      ? { ...value, path: join(dataDir, 'atlas', '.claude', 'worktrees', value.name) } : value;
    const built = await build(NAMED, named);
    await restartToEsc(built);
    expect(built.driver.order.filter((step) => step.startsWith('key'))).toEqual([]);
    expect(built.driver.interrupts).toBe(1);
    expect(notesOf(built)).toContain(TODAY);
    expect(built.supervisor.launches).toEqual([]);
  });

  it('the launch switch goes off between /exit and the key → no key, Esc', async () => {
    const built = await build(NAMED);
    const exit = built.driver.onExit;
    built.driver.onExit = (): void => { built.supervisor.launchOk = false; exit?.(); };
    await restartToEsc(built);
    expect(built.driver.order).toEqual(['read', 'esc']);
    expect(built.supervisor.launches).toEqual([]);
  });

  it.each([
    ['the same title with a third option', THIRD_OPTION],
    ['a consent dialog', CONSENT],
  ])('%s → Esc, restart.exit-asked, no key', async (_case, exitScreen) => {
    const built = await build(exitScreen);
    await restartToEsc(built);
    expect(built.driver.order).toEqual(['read', 'esc']);
    expect(notesOf(built)).toContain(TODAY);
  });

  it('the background work dialog → no key, one Esc', async () => {
    const built = await build(BACKGROUND);
    await restartToEsc(built);
    expect(built.driver.order).toEqual(['read', 'esc']);
    expect(built.driver.interrupts).toBe(1);
  });

  /** The restart's recreate failed: the card is back as `resumable` with the reason of the failure. */
  const failedCard = (built: Built): boolean => {
    const card = built.manager.get(built.id);
    return card?.state === 'resumable' && (card.stateDetail ?? '').includes('agent_pane_busy');
  };

  it('the recreate fails after the key → resumable card, its next resume carries --worktree', async () => {
    const built = await build(NAMED);
    built.supervisor.launchRejects = new Error('agent_pane_busy');
    await built.manager.restart(built.id);
    await until(() => failedCard(built));
    expect(built.supervisor.launches).toHaveLength(1);
    expect(built.supervisor.launches[0]?.worktree).toBe('atlas');
    await built.manager.resume(built.id);
    expect(built.supervisor.launches).toHaveLength(2);
    const again = built.supervisor.launches[1];
    expect(again?.worktree).toBe('atlas');
    expect(again?.cwd).toBe(project);
    expect(again?.resumeFrom).toBe(ENGINE_SESSION);
  });

  it('the new process fails to come up after the key → resumable card, its next resume carries --worktree', async () => {
    const built = await build(NAMED);
    built.supervisor.readyRejects = new Error('agent_pane_busy');
    await built.manager.restart(built.id);
    await until(() => failedCard(built));
    expect(built.supervisor.launches).toHaveLength(1);
    expect(built.supervisor.launches[0]?.worktree).toBe('atlas');
    await built.manager.resume(built.id);
    expect(built.supervisor.launches).toHaveLength(2);
    expect(built.supervisor.launches[1]?.worktree).toBe('atlas');
    expect(built.supervisor.launches[1]?.cwd).toBe(project);
  });

  it('the new process comes up → its card keeps no name: after its pane is gone, Resume goes without --worktree',
    async () => {
      const built = await build(NAMED);
      await restartToLaunch(built);
      // The note after the restart comes once the reservation is gone.
      await until(() => notesOf(built).length > 0);
      built.supervisor.gone('w9:pN1');
      await until(() => built.manager.get(built.id)?.state === 'done');
      await built.manager.resume(built.id);
      expect(built.supervisor.launches).toHaveLength(2);
      expect(built.supervisor.launches[1]?.worktree).toBeUndefined();
    });

  it('the fresh read inside the key call ends after the restart gave up → no key at all', async () => {
    const built = await build(NAMED, undefined, { exitTimeoutMs: 100, pollMs: 5, dialogReadMs: 10 });
    built.driver.keyDelayMs = 250;
    await built.manager.restart(built.id);
    await new Promise<void>((resolve) => { setTimeout(resolve, 400); });
    expect(built.driver.order.filter((step) => step.startsWith('key'))).toEqual([]);
    expect(notesOf(built)).toContain(TODAY);
    expect(built.supervisor.launches).toEqual([]);
  });

  it('the send fails with the dialog still on screen → no second key and no Esc up to the timeout', async () => {
    const built = await build(NAMED, undefined, { exitTimeoutMs: 150, pollMs: 5, dialogReadMs: 50 });
    built.driver.keepOutcome = 'failed';
    built.driver.onKey = null;
    await built.manager.restart(built.id);
    await until(() => notesOf(built).length > 0);
    expect(built.driver.order).toEqual(['read', 'key:1']);
    expect(built.driver.interrupts).toBe(0);
    expect(notesOf(built)).not.toContain(TODAY);
    expect(built.supervisor.launches).toEqual([]);
  });

  it('resume of that card after its worktree directory was removed → refused, no launch', async () => {
    const built = await build(NAMED);
    built.supervisor.launchRejects = new Error('agent_pane_busy');
    await built.manager.restart(built.id);
    await until(() => failedCard(built));
    await rm(worktreeDir, { recursive: true });
    await expect(built.manager.resume(built.id)).rejects.toThrow();
    expect(built.supervisor.launches).toHaveLength(1);
  });
});
