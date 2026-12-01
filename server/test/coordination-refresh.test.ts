/**
 * The coordination fields on the manager's stream (`coordination/summary.ts`, `bootstrap/coordination.ts`): a real
 * repository with a thread worktree, the registry file, the thread file and the watcher, with the panes from the
 * herdr stand-in. What the stream carries is what the SSE hub sends, so a frame here is a frame on a connected
 * stream that never reconnects.
 *
 * - a change of the thread file alone (`checked`) → the idle thread gets `ready` in a `session-changed`;
 * - closing the coordinator → its threads lose `coordinatorId` and the bubbles of other sessions;
 * - a new conversation in a pane (`/clear`, `/resume`) → the session and its dependants get the roles of the new one;
 * - a merged thread whose branch is gone has unknown counts → `merged` with 0 commits and 0 files;
 * - a Merge prompt in the live coordinator's transcript → the thread is `merging`; the end of the coordinator's turn
 *   without a merge → the thread is `ready` again with `outcome: 'not-merged'`;
 * - a message from a live process of the coordinator's conversation (the process registry the session manager reads)
 *   in the merging thread's transcript → the thread is sent back: no `merge` then, and none at the end of the
 *   coordinator's turn; a message from another process → no send-back;
 * - a project outside the work area → its thread files are never read;
 * - a coordinator of a project outside the work area → no watcher and no read of its `.rarog`;
 * - a worktree session carries its main checkout as `projectRoot`, the coordinator none;
 * - an abandoned thread is not open for its coordinator and has no merge state;
 * - the pane of a merged thread is gone → its card leaves the list with one `sessions-snapshot`, also with no
 *   coordinator in the registry; a pane gone before the merge is written → the card leaves on the watcher event;
 * - over a watcher that reports nothing, a thread file is still linked on a `state` event of a session in the project,
 *   on the timer tick and on a new conversation in a pane of it; such reads of one project are spaced by 1.5 s;
 * - a failed read keeps the threads, also one where a single thread file cannot be read for a reason outside the file
 *   (EMFILE), while a thread file found gone (ENOENT) unlinks its thread; a fallback read with unchanged thread files
 *   does not feed the archive.
 */
import { execFileSync } from 'node:child_process';
import { EventEmitter } from 'node:events';
import type { FSWatcher } from 'node:fs';
import { appendFileSync, mkdirSync, mkdtempSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import type { ServerEvent, SessionSummary } from '@rarog/shared';
import type { CliVersionSnapshot } from '../src/cli-version.ts';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { coordinationFollower, createCoordination, wireCoordination } from '../src/bootstrap/coordination.ts';
import { projectSlug } from '../src/cli-store.ts';
import { COORDINATOR_REGISTRY_FILENAME } from '../src/coordination/registry.ts';
import { openCoordinatorRegistry } from '../src/coordination/registry.ts';
import { type CoordinatedSession, SessionCoordination } from '../src/coordination/summary.ts';
import type { ThreadFile } from '../src/coordination/thread-file.ts';
import { CoordinationWatcher, type CoordinationWatchFn } from '../src/coordination/watch.ts';
import { DIRECT_DISK, type WorkAreaDisk } from '../src/folder-gate/disk.ts';
import type { FolderGate } from '../src/folder-gate/types.ts';
import { gitReadEnv, spawnGitArgs } from '../src/git-status.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { FakeSupervisor, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';

const COORDINATOR = 'c0c0c0c0-0000-4000-8000-000000000001';
const THREAD = 'a1a1a1a1-0000-4000-8000-000000000002';
const OTHER = 'b2b2b2b2-0000-4000-8000-000000000003';
const BASE = '0123456789abcdef0123456789abcdef01234567';

let root = '';
let main = '';
let worktree = '';
let head = '';
let dataDir = '';
const cleanups: (() => Promise<void> | void)[] = [];

const env = (): NodeJS.ProcessEnv => gitReadEnv({
  PATH: process.env['PATH'] ?? '', HOME: root, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1',
});
const git = (cwd: string, ...args: string[]): string => execFileSync('git', [
  '-c', 'user.name=Rarog', '-c', 'user.email=rarog@example.com', '-c', 'commit.gpgsign=false',
  '-c', 'init.defaultBranch=main', ...args,
], { cwd, env: env(), encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim();

/** The thread file as the plugin writes it: a temporary file, then a rename. */
function writeThread(over: { checked?: string; merged?: string; abandoned?: string; branch?: string } = {}): void {
  const slug = over.branch ?? 'fix-checkout';
  const dir = path.join(main, '.rarog', 'threads');
  mkdirSync(dir, { recursive: true });
  const text = ['---', 'format: 1', 'name: Fix checkout', `session: ${THREAD}`, `branch: ${slug}`,
    `worktree: ${path.join(main, '.claude', 'worktrees', slug)}`, `base: ${BASE}`,
    over.checked === undefined ? 'checked:' : `checked: ${over.checked}`,
    over.merged === undefined ? 'merged:' : `merged: ${over.merged}`,
    ...(over.abandoned === undefined ? [] : [`abandoned: ${over.abandoned}`]), '---', 'Goal: fix it.', ''];
  const tmp = path.join(dir, `.${slug}.md.tmp`);
  writeFileSync(tmp, text.join('\n'));
  renameSync(tmp, path.join(dir, `${slug}.md`));
}

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'crf-')));
  main = path.join(root, 'atlas');
  mkdirSync(main);
  git(main, 'init', '-q');
  writeFileSync(path.join(main, 'app.txt'), 'one\n');
  git(main, 'add', '-A');
  git(main, 'commit', '-qm', 'start');
  worktree = path.join(main, '.claude', 'worktrees', 'fix-checkout');
  git(main, 'worktree', 'add', '-q', '-b', 'fix-checkout', worktree);
  writeFileSync(path.join(worktree, 'cart.txt'), 'cart\n');
  git(worktree, 'add', '-A');
  git(worktree, 'commit', '-qm', 'cart');
  head = git(worktree, 'rev-parse', 'HEAD');
  dataDir = realpathSync(mkdtempSync(path.join(tmpdir(), 'crf-data-')));
  // A coordinator launched before this start: the registry file names its conversation for the project.
  writeFileSync(path.join(dataDir, COORDINATOR_REGISTRY_FILENAME), JSON.stringify({
    format: 1, coordinators: [{ project: main, conversation: COORDINATOR, since: '2026-11-27T08:00:00.000Z' }],
  }));
  cleanups.push(() => { rmSync(root, { recursive: true, force: true }); rmSync(dataDir, { recursive: true, force: true }); });
}, 60_000);

afterEach(async () => {
  for (const cleanup of cleanups.splice(0).reverse()) await cleanup();
});

interface Harness {
  manager: Manager;
  supervisor: FakeSupervisor;
  coordination: SessionCoordination;
  frames: SessionSummary[];
  /** The session ids of every `sessions-snapshot` on the global stream, in order. */
  snapshots: string[][];
  ids: { coordinator: string; thread: string };
}

/**
 * `coordinatorPids`: the live processes the CLI process registry lists for the coordinator's conversation;
 * `noCoordinator`: the registry names no coordinator, as after a server restart that lost the role.
 */
async function start(opts: { coordinatorPids?: readonly number[]; noCoordinator?: boolean } = {}): Promise<Harness> {
  if (opts.noCoordinator === true) {
    writeFileSync(path.join(dataDir, COORDINATOR_REGISTRY_FILENAME), JSON.stringify({ format: 1, coordinators: [] }));
  }
  const coordination = createCoordination({ demo: false, dataDir, herdrRoots: [root], gitEnvBase: {} }, {
    log: () => undefined,
    home: root,
    options: {
      // The process of every pane was started with the plugin; the registry still gives the role to one only.
      pluginOf: () => true,
      run: spawnGitArgs(env(), 30_000),
      watcher: (onChange) => new CoordinationWatcher({ onChange, debounceMs: 20 }),
    },
  });
  if (coordination === null) throw new Error('no coordination outside the demo');
  const supervisor = new FakeSupervisor();
  const pids = opts.coordinatorPids;
  const manager = await createManager({
    demo: false, dataDir, projects: [], projectRoots: [], gitStatus: null, maxPanes: 6,
    herdrSupervisor: supervisor, herdrDeps: makeDeps(), herdrRoots: [root], herdrSend: true, coordination,
    ...(pids === undefined ? {} : {
      cliVersionReader: (): Promise<CliVersionSnapshot> => Promise.resolve({
        installed: '2.1.331',
        registry: new Map([[COORDINATOR, pids.map((pid) => ({ pid, version: '2.1.331', status: 'busy' }))]]),
      }),
    }),
  });
  wireCoordination(coordination, manager);
  cleanups.push(async () => { coordination.close(); await manager.dispose(); supervisor.dispose(); });
  await manager.ready;
  const frames: SessionSummary[] = [];
  const snapshots: string[][] = [];
  manager.onEvent((scope, _seq, event: ServerEvent) => {
    if (scope === 'global' && event.type === 'session-changed') frames.push(event.session);
    if (scope === 'global' && event.type === 'sessions-snapshot') snapshots.push(event.sessions.map((s) => s.id));
  });
  const ids = { coordinator: '', thread: '' };
  for (const [key, engine, cwd] of [['w9:p1', COORDINATOR, main], ['w9:p2', THREAD, worktree]] as const) {
    supervisor.appear(makeAgent({ key, paneId: key, agentSessionId: engine, cwd, status: 'idle' }));
    await flush();
    supervisor.driver(key).queue.push({ type: 'init', engineSessionId: engine, model: 'claude-opus-5' });
    await flush();
    const id = manager.list().find((s) => s.paneId === key)?.id ?? '';
    expect(id).not.toBe('');
    if (engine === COORDINATOR) ids.coordinator = id;
    else ids.thread = id;
  }
  return { manager, supervisor, coordination, frames, snapshots, ids };
}

const lastOf = (frames: readonly SessionSummary[], id: string): SessionSummary | undefined =>
  frames.filter((frame) => frame.id === id).at(-1);

const entryLine = (conversation: string, entry: Record<string, unknown>): string => `${JSON.stringify({
  isSidechain: false, sessionId: conversation, uuid: `u-${String(Math.random()).slice(2)}`, ...entry,
})}\n`;
const promptLine = (conversation: string, text: string, at: string): string => entryLine(conversation, {
  type: 'user', origin: { kind: 'human' }, message: { role: 'user', content: text }, timestamp: at,
});
const turnEndLine = (): string => entryLine(COORDINATOR, {
  type: 'system', subtype: 'turn_duration', timestamp: new Date().toISOString(),
});
/** A message from the process `pid` to the thread, as Claude Code 2.1.331 writes it to an idle receiver. */
const peerLine = (pid: number, text: string): string => entryLine(THREAD, {
  type: 'user', isMeta: true, timestamp: new Date().toISOString(),
  origin: {
    kind: 'peer', from: `uds:/tmp/cc-socks/${String(pid)}.sock`, verifiedPeerPid: pid, name: '[C] Atlas', body: text,
    verifiedLocal: true,
  },
  message: { role: 'user', content: `Another Claude session sent a message:\n<cross-session-message>${text}` },
});

/** The coordinator's and the thread's transcripts, followed the way every herdr pane is. */
interface Followed {
  coordinatorFile: string;
  threadFile: string;
  /** Every entry the followers passed to the overlay, in order. */
  seen: unknown[];
}

async function followTranscripts(coordination: SessionCoordination): Promise<Followed> {
  const store = realpathSync(mkdtempSync(path.join(tmpdir(), 'crf-store-')));
  cleanups.push(() => { rmSync(store, { recursive: true, force: true }); });
  const seen: unknown[] = [];
  const make = coordinationFollower({
    crossSessionPrompts: (conversation) => coordination.crossSessionPrompts(conversation),
    transcriptEntry: (conversation, entry) => {
      coordination.transcriptEntry(conversation, entry);
      seen.push(entry);
    },
  }, {
    root: store, watch: false,
    timing: { batchMs: 15, statTickMs: 8, missingFastMs: 8, missingWindowMs: 200, missingSlowMs: 16 },
  });
  const files: string[] = [];
  for (const [cwd, conversation, first] of [
    [main, COORDINATOR, 'Start the threads.'], [worktree, THREAD, 'Goal: fix it.'],
  ] as const) {
    const file = path.join(store, projectSlug(cwd), `${conversation}.jsonl`);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(file, promptLine(conversation, first, '2026-11-27T08:00:00.000Z'));
    const follower = make({ cwd, agentSessionId: conversation });
    cleanups.push(() => { follower.close(); });
    let primed = false;
    void (async () => {
      for await (const event of follower.events) if (event.type === 'history') primed = true;
    })();
    await vi.waitFor(() => { expect(primed).toBe(true); }, { timeout: 10_000, interval: 10 });
    files.push(file);
  }
  return { coordinatorFile: files[0] ?? '', threadFile: files[1] ?? '', seen };
}

/** Appends a line and waits until the follower passed it to the overlay and the summaries it touched went out. */
async function appendSeen(followed: Followed, file: string, line: string): Promise<void> {
  const before = followed.seen.length;
  appendFileSync(file, line);
  await vi.waitFor(() => { expect(followed.seen.length).toBeGreaterThan(before); }, { timeout: 10_000, interval: 10 });
  await new Promise((resolve) => { setTimeout(resolve, 50); });
}

describe('coordination on the stream', () => {
  it('a change of the thread file alone (checked) gives the idle thread `ready` without a new connection', async () => {
    writeThread();
    const { manager, coordination, frames, ids } = await start();
    await vi.waitFor(() => {
      expect(manager.get(ids.coordinator)?.coordination).toEqual({ role: 'coordinator', threads: 1 });
      const thread = manager.get(ids.thread);
      expect(thread?.state).toBe('waiting-input');
      expect(thread?.coordination).toEqual({ role: 'thread', name: 'Fix checkout', coordinatorId: ids.coordinator });
      expect(thread?.projectRoot).toBe(main);
    }, { timeout: 10_000, interval: 25 });
    expect(manager.get(ids.coordinator)?.projectRoot).toBeUndefined();

    const before = frames.length;
    // The watcher may start late on a loaded machine: the write repeats until the frame arrives.
    await vi.waitFor(() => {
      writeThread({ checked: head });
      const frame = lastOf(frames.slice(before), ids.thread);
      expect(frame?.coordination).toMatchObject({
        role: 'thread', name: 'Fix checkout', coordinatorId: ids.coordinator,
        merge: { state: 'ready', commits: 1, files: 1 },
      });
    }, { timeout: 15_000, interval: 200 });
    // The Inbox and the push read the checked commit from the same memory, without a read of their own.
    expect(coordination.checkedOf(ids.thread)).toBe(head);
    expect(coordination.checkedOf(ids.coordinator)).toBeUndefined();
  }, 30_000);

  it('closing the coordinator takes `coordinatorId` from its threads and their bubbles of other sessions', async () => {
    writeThread({ checked: head });
    const { manager, coordination, frames, ids } = await start();
    await vi.waitFor(() => {
      expect(manager.get(ids.thread)?.coordination).toMatchObject({ coordinatorId: ids.coordinator });
    }, { timeout: 10_000, interval: 25 });
    // Messages from other sessions are bubbles in the thread and in the live coordinator, nowhere else.
    expect(coordination.crossSessionPrompts(THREAD)).toBe(true);
    expect(coordination.crossSessionPrompts(COORDINATOR)).toBe(true);
    expect(coordination.crossSessionPrompts(OTHER)).toBe(false);

    const before = frames.length;
    await manager.close(ids.coordinator);
    await vi.waitFor(() => {
      const frame = lastOf(frames.slice(before), ids.thread);
      expect(frame?.coordination).toEqual({ role: 'thread', name: 'Fix checkout' });
    }, { timeout: 10_000, interval: 25 });
    expect(coordination.crossSessionPrompts(THREAD)).toBe(false);
    expect(coordination.crossSessionPrompts(COORDINATOR)).toBe(false);
  }, 30_000);

  it('a new conversation in a merged thread\'s pane drops the thread role on the stream', async () => {
    writeThread({ checked: head, merged: head });
    const { supervisor, frames, ids } = await start();
    await vi.waitFor(() => {
      expect(lastOf(frames, ids.thread)?.coordination).toMatchObject({ merge: { state: 'merged' } });
    }, { timeout: 10_000, interval: 25 });
    const before = frames.length;
    // `/clear` in the pane: only the conversation changes, with the same model.
    supervisor.driver('w9:p2').queue.push({ type: 'init', engineSessionId: OTHER, model: 'claude-opus-5' });
    await vi.waitFor(() => {
      const frame = lastOf(frames.slice(before), ids.thread);
      expect(frame).toBeDefined();
      expect(frame?.coordination).toBeUndefined();
    }, { timeout: 10_000, interval: 25 });
  }, 30_000);

  it('a new conversation in the coordinator\'s pane takes `coordinatorId` from its threads', async () => {
    writeThread({ checked: head });
    const { supervisor, frames, ids } = await start();
    await vi.waitFor(() => {
      expect(lastOf(frames, ids.thread)?.coordination).toMatchObject({ coordinatorId: ids.coordinator });
    }, { timeout: 10_000, interval: 25 });
    const before = frames.length;
    supervisor.driver('w9:p1').queue.push({ type: 'init', engineSessionId: OTHER, model: 'claude-opus-5' });
    await vi.waitFor(() => {
      expect(lastOf(frames.slice(before), ids.coordinator)?.coordination).toBeUndefined();
      expect(lastOf(frames.slice(before), ids.coordinator)).toBeDefined();
      expect(lastOf(frames.slice(before), ids.thread)?.coordination).toEqual({ role: 'thread', name: 'Fix checkout' });
    }, { timeout: 10_000, interval: 25 });
  }, 30_000);

  /** A ready thread whose Merge the coordinator works on, with both transcripts followed. */
  async function merging(opts: { coordinatorPids?: readonly number[] } = {}): Promise<Harness & Followed> {
    writeThread({ checked: head });
    const harness = await start(opts);
    const { frames, ids } = harness;
    await vi.waitFor(() => {
      expect(lastOf(frames, ids.thread)?.coordination).toMatchObject({ merge: { state: 'ready' } });
    }, { timeout: 15_000, interval: 25 });
    const followed = await followTranscripts(harness.coordination);
    const before = frames.length;
    appendFileSync(followed.coordinatorFile, promptLine(COORDINATOR, 'Merge: Fix checkout', new Date().toISOString()));
    await vi.waitFor(() => {
      expect(lastOf(frames.slice(before), ids.thread)?.coordination).toMatchObject({
        coordinatorId: ids.coordinator, merge: { state: 'merging', commits: 1, files: 1 },
      });
    }, { timeout: 10_000, interval: 25 });
    return { ...harness, ...followed };
  }

  it('a Merge in the live coordinator\'s transcript makes the thread merging; a turn end without a merge, not-merged',
    async () => {
      const { frames, ids, coordinatorFile } = await merging();
      const before = frames.length;
      appendFileSync(coordinatorFile, turnEndLine());
      await vi.waitFor(() => {
        expect(lastOf(frames.slice(before), ids.thread)?.coordination).toMatchObject({
          merge: { state: 'ready', outcome: 'not-merged' },
        });
      }, { timeout: 10_000, interval: 25 });
    }, 40_000);

  it('a message from the coordinator\'s process to the merging thread sends it back: no `ready` at the turn end',
    async () => {
      const followed = await merging({ coordinatorPids: [41001] });
      const { manager, frames, ids } = followed;
      const sentBack = { role: 'thread', name: 'Fix checkout', coordinatorId: ids.coordinator };
      let before = frames.length;
      appendFileSync(followed.threadFile, peerLine(41001, 'I did not merge: the check `pnpm test` failed.'));
      await vi.waitFor(() => {
        expect(lastOf(frames.slice(before), ids.thread)?.coordination).toEqual(sentBack);
      }, { timeout: 10_000, interval: 25 });

      before = frames.length;
      await appendSeen(followed, followed.coordinatorFile, turnEndLine());
      const offered = frames.slice(before).filter((frame) => frame.id === ids.thread
        && frame.coordination?.role === 'thread' && frame.coordination.merge !== undefined);
      expect(offered).toEqual([]);
      expect(manager.get(ids.thread)?.coordination).toEqual(sentBack);
    }, 40_000);

  it('a message from a process outside the coordinator\'s conversation is no send-back', async () => {
    const followed = await merging({ coordinatorPids: [41001] });
    const { manager, frames, ids } = followed;
    await appendSeen(followed, followed.threadFile, peerLine(41002, 'I did not merge.'));
    expect(manager.get(ids.thread)?.coordination).toMatchObject({ merge: { state: 'merging' } });

    const before = frames.length;
    appendFileSync(followed.coordinatorFile, turnEndLine());
    await vi.waitFor(() => {
      expect(lastOf(frames.slice(before), ids.thread)?.coordination).toMatchObject({
        merge: { state: 'ready', outcome: 'not-merged' },
      });
    }, { timeout: 10_000, interval: 25 });
  }, 40_000);


  it('a project outside the work area is never read: its thread file gives no role', async () => {
    const outside = realpathSync(mkdtempSync(path.join(tmpdir(), 'crf-out-')));
    cleanups.push(() => { rmSync(outside, { recursive: true, force: true }); });
    const saved = main;
    main = outside;
    writeThread();
    main = saved;
    const coordination = createCoordination({ demo: false, dataDir, herdrRoots: [root], gitEnvBase: {} }, {
      log: () => undefined, home: root, options: { watcher: () => ({ watch: () => undefined, unwatch: () => undefined,
        close: () => undefined }) },
    });
    if (coordination === null) throw new Error('no coordination outside the demo');
    cleanups.push(() => { coordination.close(); });
    const session = { id: 's-out', cwd: outside, state: 'waiting-input' as const, engineSessionId: THREAD,
      backgroundTasks: undefined };
    coordination.bind({
      session: () => session, sessions: () => [session], emit: () => undefined, cliPids: () => null,
      cardReleased: () => false, forgetCards: () => undefined,
    });
    const look = (): SessionSummary => {
      const summary = { id: session.id } as SessionSummary;
      coordination.overlay(summary, session);
      return summary;
    };
    look();
    await new Promise((resolve) => { setTimeout(resolve, 300); });
    expect(look().coordination).toBeUndefined();
  });

  it('a coordinator of a project outside the work area starts no watcher and reads nothing of its `.rarog`', async () => {
    const outside = realpathSync(mkdtempSync(path.join(tmpdir(), 'crf-out-')));
    cleanups.push(() => { rmSync(outside, { recursive: true, force: true }); });
    const saved = main;
    main = outside;
    writeThread();
    main = saved;
    // The registry names the outside project's coordinator conversation, and the process has the plugin.
    writeFileSync(path.join(dataDir, COORDINATOR_REGISTRY_FILENAME), JSON.stringify({
      format: 1, coordinators: [{ project: outside, conversation: COORDINATOR, since: '2026-11-27T08:00:00.000Z' }],
    }));
    const touched: string[] = [];
    const disk: WorkAreaDisk = {
      sync: (op, args) => DIRECT_DISK.sync(op, args),
      call: (op, args) => {
        const target = (args as { path?: unknown }).path;
        if (typeof target === 'string' && target.includes('.rarog')) touched.push(`${op} ${target}`);
        return DIRECT_DISK.call(op, args);
      },
    };
    const watched: string[] = [];
    const coordination = new SessionCoordination({
      registry: openCoordinatorRegistry({ dataDir, log: () => undefined }),
      roots: [root], home: root, run: spawnGitArgs(env(), 30_000), disk, pluginOf: () => true,
      watcher: () => ({ watch: (dir) => { watched.push(dir); }, unwatch: () => undefined, close: () => undefined }),
    });
    cleanups.push(() => { coordination.close(); });
    const session = { id: 's-out', cwd: outside, state: 'waiting-input' as const, engineSessionId: COORDINATOR,
      backgroundTasks: undefined };
    coordination.bind({
      session: () => session, sessions: () => [session], emit: () => undefined, cliPids: () => null,
      cardReleased: () => false, forgetCards: () => undefined,
    });
    coordination.overlay({ id: session.id } as SessionSummary, session);
    await new Promise((resolve) => { setTimeout(resolve, 300); });
    expect(watched).toEqual([]);
    expect(touched).toEqual([]);
  });

  it('a merged thread whose branch is gone has unknown counts: merged with 0 commits and 0 files', async () => {
    // A merged thread whose branch was deleted: the merge is recorded, its commits and files are unknown. A merged
    // branch has no commits over the main branch, so 0 is what the counts were.
    writeThread({ checked: head, merged: head, branch: 'gone-branch' });
    const { manager, ids } = await start();
    await vi.waitFor(() => {
      expect(manager.get(ids.coordinator)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
    }, { timeout: 10_000, interval: 25 });
    await vi.waitFor(() => {
      expect(manager.get(ids.thread)?.coordination).toMatchObject({
        role: 'thread', merge: { state: 'merged', commits: 0, files: 0 },
      });
    }, { timeout: 10_000, interval: 50 });
  }, 30_000);

  it('an abandoned thread is not open for its coordinator and has no merge state', async () => {
    writeThread({ checked: head, abandoned: '2026-11-28T10:00:00.000Z' });
    const { manager, coordination, frames, ids } = await start();
    // The thread file is read once `checked` is known.
    await vi.waitFor(() => { expect(coordination.checkedOf(ids.thread)).toBe(head); }, { timeout: 10_000, interval: 25 });
    expect(manager.get(ids.coordinator)?.coordination).toEqual({ role: 'coordinator', threads: 0 });
    // Time for the git facts of the thread, which would make an open thread `ready` on this checked commit.
    await new Promise((resolve) => { setTimeout(resolve, 1_500); });
    expect(manager.get(ids.thread)?.coordination).toEqual({
      role: 'thread', name: 'Fix checkout', coordinatorId: ids.coordinator,
    });
    const offered = frames.filter((frame) => frame.id === ids.thread
      && frame.coordination?.role === 'thread' && frame.coordination.merge !== undefined);
    expect(offered).toEqual([]);
  }, 30_000);

  /** The thread's pane closes in the terminal. */
  const closePane = (supervisor: FakeSupervisor): void => {
    supervisor.live.delete('w9:p2');
    supervisor.emit({ type: 'gone', key: 'w9:p2' });
  };

  it.each([[false], [true]])('a merged thread whose pane is gone leaves the list with one sessions-snapshot '
    + '(no coordinator in the registry: %s)', async (noCoordinator) => {
    writeThread({ checked: head, merged: head });
    const { manager, supervisor, snapshots, ids } = await start({ noCoordinator });
    await vi.waitFor(() => {
      expect(manager.get(ids.thread)?.coordination).toMatchObject({ merge: { state: 'merged' } });
    }, { timeout: 10_000, interval: 25 });
    const before = snapshots.length;
    closePane(supervisor);
    await vi.waitFor(() => {
      expect(manager.list().map((s) => s.id)).not.toContain(ids.thread);
    }, { timeout: 10_000, interval: 25 });
    await new Promise((resolve) => { setTimeout(resolve, 200); });
    const after = snapshots.slice(before);
    expect(after).toHaveLength(1);
    expect(after[0]).not.toContain(ids.thread);
    expect(after[0]).toContain(ids.coordinator);
  }, 30_000);

  it('a thread whose pane is gone before the merge is written leaves the list on the watcher event', async () => {
    writeThread({ checked: head });
    const { manager, supervisor, ids } = await start();
    await vi.waitFor(() => {
      expect(manager.get(ids.thread)?.coordination).toMatchObject({ merge: { state: 'ready' } });
    }, { timeout: 15_000, interval: 25 });
    closePane(supervisor);
    await vi.waitFor(() => { expect(manager.get(ids.thread)?.state).toBe('done'); }, { timeout: 10_000, interval: 25 });
    // The read the gone pane started finds an open thread: the card stays.
    await new Promise((resolve) => { setTimeout(resolve, 300); });
    expect(manager.get(ids.thread)).toBeDefined();
    // The watcher may start late on a loaded machine: the write repeats until the card is gone.
    await vi.waitFor(() => {
      writeThread({ checked: head, merged: head });
      expect(manager.list().map((s) => s.id)).not.toContain(ids.thread);
    }, { timeout: 15_000, interval: 200 });
  }, 40_000);
});

describe('reads of the thread files besides the watcher', () => {
  const OFF_GATE: FolderGate = {
    enabled: false, stateOf: () => null, report: () => undefined, check: () => Promise.resolve('open'),
    blocked: () => [], onChange: () => () => undefined, dispose: () => undefined,
  };
  /** An `fs.watch` that opens and never reports, as when the events of the `.rarog` watcher are lost. */
  const deaf: CoordinationWatchFn = () => {
    const emitter = new EventEmitter() as EventEmitter & { close(): void };
    emitter.close = () => undefined;
    return emitter as unknown as FSWatcher;
  };

  interface Stand {
    coordination: SessionCoordination;
    /** Reads of the project started so far: each begins with an `lstat` of `.rarog`. */
    reads: () => number;
    /** The threads every call of the `onProjectRead` listener carried. */
    heard: (readonly ThreadFile[])[];
    clock: { now: number };
    /** A `state` event of the session on the manager's stream. */
    state: (sessionId: string) => void;
    watcherEvent: () => void;
    /** An error code the next `readHead` calls of the thread file throw, or `null` for the real disk. */
    fault: { readHead: string | null };
  }

  /** The coordinator in the main checkout and its thread, over a watcher that hears nothing; the first read done. */
  async function stand(): Promise<Stand> {
    let reads = 0;
    const fault: Stand['fault'] = { readHead: null };
    const threadFile = path.join(main, '.rarog', 'threads', 'fix-checkout.md');
    const disk: WorkAreaDisk = {
      sync: (op, args) => DIRECT_DISK.sync(op, args),
      call: (op, args) => {
        const target = (args as { path?: unknown }).path;
        if (op === 'lstat' && target === path.join(main, '.rarog')) reads += 1;
        if (op === 'readHead' && target === threadFile && fault.readHead !== null) {
          return Promise.reject(Object.assign(new Error(fault.readHead), { code: fault.readHead }));
        }
        return DIRECT_DISK.call(op, args);
      },
    };
    const clock = { now: Date.parse('2026-11-30T08:00:00.000Z') };
    let onChange: (project: string) => void = () => undefined;
    const coordination = new SessionCoordination({
      registry: openCoordinatorRegistry({ dataDir, log: () => undefined }),
      roots: [root], home: root, run: () => Promise.reject(new Error('no git in this case')), disk,
      pluginOf: () => true, now: () => clock.now,
      watcher: (change) => {
        onChange = change;
        return new CoordinationWatcher({ onChange: change, watchFn: deaf, gate: OFF_GATE, exists: () => true });
      },
    });
    cleanups.push(() => { coordination.close(); });
    const sessions: CoordinatedSession[] = [
      { id: 's-coordinator', cwd: main, state: 'running', engineSessionId: COORDINATOR, backgroundTasks: undefined },
      { id: 's-thread', cwd: worktree, state: 'running', engineSessionId: THREAD, backgroundTasks: undefined },
    ];
    coordination.bind({
      session: (id) => sessions.find((s) => s.id === id), sessions: () => sessions, emit: () => undefined,
      cliPids: () => null, cardReleased: () => false, forgetCards: () => undefined,
    });
    const heard: (readonly ThreadFile[])[] = [];
    coordination.onProjectRead((project, threads) => { if (project === main) heard.push(threads); });
    // The coordinator's first summary gives it the role: the project is watched and read.
    const [coordinator] = sessions;
    if (coordinator === undefined) throw new Error('no coordinator session');
    coordination.overlay({ id: coordinator.id } as SessionSummary, coordinator);
    await vi.waitFor(() => { expect(heard.length).toBeGreaterThan(0); }, { timeout: 5_000, interval: 10 });
    await settle();
    return {
      coordination, reads: () => reads, heard, clock,
      state: (sessionId) => {
        const since = new Date(clock.now).toISOString();
        coordination.noteEvent({ type: 'state', sessionId, state: 'waiting-input', since });
      },
      watcherEvent: () => { onChange(main); },
      fault,
    };
  }

  const settle = (): Promise<void> => new Promise((resolve) => { setTimeout(resolve, 150); });
  /** Waits until the thread session is linked to its thread file, which records `checked`. */
  const linked = (coordination: SessionCoordination): Promise<void> => vi.waitFor(() => {
    expect(coordination.checkedOf('s-thread')).toBe(head);
  }, { timeout: 5_000, interval: 10 });

  it('a thread file the watcher never reports is linked on a state event of a session in the project', async () => {
    const { coordination, state } = await stand();
    writeThread({ checked: head });
    await settle();
    expect(coordination.checkedOf('s-thread')).toBeUndefined();
    state('s-coordinator');
    await linked(coordination);
  });

  it('a thread file the watcher never reports is linked on the timer tick', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    cleanups.push(() => { vi.useRealTimers(); });
    const { coordination } = await stand();
    writeThread({ checked: head });
    await settle();
    expect(coordination.checkedOf('s-thread')).toBeUndefined();
    await vi.advanceTimersByTimeAsync(45_000);
    await linked(coordination);
  });

  it('a new conversation in a pane of the project reads it once', async () => {
    const { coordination, reads } = await stand();
    writeThread({ checked: head });
    const before = reads();
    coordination.conversationChanged('s-coordinator');
    await linked(coordination);
    expect(reads()).toBe(before + 1);
  });

  it('state events of the project within 1.5 s give one read; the next one after it reads again', async () => {
    const { reads, state, clock } = await stand();
    const before = reads();
    for (let i = 0; i < 5; i += 1) {
      state(i % 2 === 0 ? 's-coordinator' : 's-thread');
      clock.now += 250;
    }
    await settle();
    expect(reads()).toBe(before + 1);
    clock.now += 1_500;
    state('s-coordinator');
    await settle();
    expect(reads()).toBe(before + 2);
  });

  it('a failed read after a good one keeps the threads', async () => {
    writeThread({ checked: head });
    const { coordination, reads, watcherEvent } = await stand();
    expect(coordination.checkedOf('s-thread')).toBe(head);
    const threads = path.join(main, '.rarog', 'threads');
    renameSync(threads, `${threads}-away`);
    writeFileSync(threads, 'not a directory\n');
    const before = reads();
    watcherEvent();
    await vi.waitFor(() => { expect(reads()).toBe(before + 1); }, { timeout: 5_000, interval: 10 });
    await settle();
    expect(coordination.checkedOf('s-thread')).toBe(head);
  });

  it('a fallback read whose thread file read fails with EMFILE keeps the thread; a later good read keeps it', async () => {
    writeThread({ checked: head });
    const { coordination, reads, state, clock, fault } = await stand();
    expect(coordination.checkedOf('s-thread')).toBe(head);
    fault.readHead = 'EMFILE';
    const before = reads();
    clock.now += 1_500;
    state('s-coordinator');
    await vi.waitFor(() => { expect(reads()).toBe(before + 1); }, { timeout: 5_000, interval: 10 });
    await settle();
    expect(coordination.checkedOf('s-thread')).toBe(head);
    fault.readHead = null;
    clock.now += 1_500;
    state('s-coordinator');
    await vi.waitFor(() => { expect(reads()).toBe(before + 2); }, { timeout: 5_000, interval: 10 });
    await settle();
    expect(coordination.checkedOf('s-thread')).toBe(head);
  });

  it('a fallback read that finds the thread file gone (ENOENT) unlinks the thread', async () => {
    writeThread({ checked: head });
    const { coordination, reads, state, clock, fault } = await stand();
    expect(coordination.checkedOf('s-thread')).toBe(head);
    fault.readHead = 'ENOENT';
    const before = reads();
    clock.now += 1_500;
    state('s-coordinator');
    await vi.waitFor(() => { expect(reads()).toBe(before + 1); }, { timeout: 5_000, interval: 10 });
    await settle();
    expect(coordination.checkedOf('s-thread')).toBeUndefined();
  });

  it('a state-event read with unchanged thread files does not feed the archive; a changed one does', async () => {
    writeThread();
    const { reads, heard, state, clock } = await stand();
    const fed = heard.length;
    const before = reads();
    state('s-coordinator');
    await vi.waitFor(() => { expect(reads()).toBe(before + 1); }, { timeout: 5_000, interval: 10 });
    await settle();
    expect(heard).toHaveLength(fed);
    writeThread({ checked: head });
    clock.now += 1_500;
    state('s-coordinator');
    await vi.waitFor(() => { expect(heard).toHaveLength(fed + 1); }, { timeout: 5_000, interval: 10 });
    expect(heard.at(-1)?.[0]?.checked).toBe(head);
  });
});
