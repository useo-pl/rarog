/**
 * What makes the server read a coordinated project again: the watcher of `<main checkout>/.rarog/`
 * (`server/src/coordination/watch.ts`) and the git facts of a thread (`server/src/coordination/thread-git.ts`), read
 * again on an event of the thread's session, because a write in the worktree that moves neither `HEAD` nor the index
 * is not seen by the git watcher.
 */
import { execFileSync } from 'node:child_process';
import type { FSWatcher, WatchListener } from 'node:fs';
import { mkdirSync, mkdtempSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { EventEmitter } from 'node:events';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { CoordinationWatcher, type CoordinationWatchFn } from '../src/coordination/watch.ts';
import { ThreadGitFacts, readThreadGit } from '../src/coordination/thread-git.ts';
import type { FolderGate, FolderState } from '../src/folder-gate/types.ts';
import { gitReadEnv, spawnGitArgs } from '../src/git-status.ts';

/** A stand-in for `fs.watch`: records the watched directories and lets a test fire events. */
class FakeWatch {
  readonly opened: {
    dir: string; recursive: boolean; listener: WatchListener<string>; closed: boolean; emitter: EventEmitter;
  }[] = [];

  readonly fn: CoordinationWatchFn = (dir, options, listener) => {
    const emitter = new EventEmitter() as EventEmitter & { close(): void };
    const entry = { dir, recursive: options.recursive, listener, closed: false, emitter };
    this.opened.push(entry);
    emitter.close = () => { entry.closed = true; };
    return emitter as unknown as FSWatcher;
  };

  live(dir: string): { listener: WatchListener<string>; emitter: EventEmitter } | undefined {
    return this.opened.find((one) => one.dir === dir && !one.closed);
  }

  fire(dir: string, name: string | null): void {
    const one = this.live(dir);
    if (one === undefined) throw new Error(`no live watcher on ${dir}`);
    one.listener('rename', name as string);
  }
}

/** A folder gate stand-in: `folder` is guarded and starts in `state`. */
class FakeGate implements FolderGate {
  readonly enabled = true;
  readonly #listeners = new Set<(folder: string, state: FolderState) => void>();
  readonly checks: string[] = [];

  constructor(readonly folder: string, public state: FolderState) {}

  stateOf(file: string): { folder: string; state: FolderState } | null {
    const inside = file === this.folder || file.startsWith(`${this.folder}/`);
    return inside ? { folder: this.folder, state: this.state } : null;
  }

  report(): void {}

  check(folder: string): Promise<FolderState> {
    this.checks.push(folder);
    return Promise.resolve(this.state);
  }

  blocked(): [] {
    return [];
  }

  onChange(listener: (folder: string, state: FolderState) => void): () => void {
    this.#listeners.add(listener);
    return () => { this.#listeners.delete(listener); };
  }

  set(state: FolderState): void {
    this.state = state;
    for (const listener of this.#listeners) listener(this.folder, state);
  }

  dispose(): void {}
}

const OFF_GATE: FolderGate = {
  enabled: false, stateOf: () => null, report: () => undefined, check: () => Promise.resolve('open'),
  blocked: () => [], onChange: () => () => undefined, dispose: () => undefined,
};

describe('watcher of the coordinator directory', () => {
  afterEach(() => { vi.useRealTimers(); });

  function setup(gate: FolderGate = OFF_GATE, main = '/work/atlas'): {
    fake: FakeWatch; changes: string[]; watcher: CoordinationWatcher; main: string;
  } {
    vi.useFakeTimers();
    const fake = new FakeWatch();
    const changes: string[] = [];
    const watcher = new CoordinationWatcher({
      onChange: (changed) => { changes.push(changed); }, watchFn: fake.fn, gate, debounceMs: 100,
      exists: (dir) => dir === path.join(main, '.rarog'),
    });
    return { fake, changes, watcher, main };
  }

  it('a change of a thread file alone -> one event for the project after the debounce', () => {
    const { fake, changes, watcher, main } = setup();
    watcher.watch(main);
    const data = path.join(main, '.rarog');
    expect(fake.live(data)).toMatchObject({ recursive: true });
    fake.fire(data, 'threads/fix-checkout.md');
    fake.fire(data, 'threads/fix-checkout.md');
    expect(changes).toEqual([]);
    vi.advanceTimersByTime(100);
    expect(changes).toEqual([main]);
    watcher.close();
  });

  it('the writer\'s temporary file, the marker, checks and an unnamed event of another file -> no event', () => {
    const { fake, changes, watcher, main } = setup();
    watcher.watch(main);
    const data = path.join(main, '.rarog');
    for (const name of ['threads/.fix-checkout.md.0a1b2c3d.tmp', 'coordinator.md', 'checks', 'merge-lock', 'init']) {
      fake.fire(data, name);
    }
    vi.advanceTimersByTime(1000);
    expect(changes).toEqual([]);
    fake.fire(data, null);
    vi.advanceTimersByTime(100);
    expect(changes).toEqual([main]);
    watcher.close();
  });

  it('a project without .rarog yet: the main checkout is watched, and .rarog appearing starts its watcher', () => {
    const fake = new FakeWatch();
    const changes: string[] = [];
    let present = false;
    vi.useFakeTimers();
    const watcher = new CoordinationWatcher({
      onChange: (changed) => { changes.push(changed); }, watchFn: fake.fn, gate: OFF_GATE, debounceMs: 100,
      exists: () => present,
    });
    watcher.watch('/work/atlas');
    expect(fake.live('/work/atlas/.rarog')).toBeUndefined();
    expect(fake.live('/work/atlas')).toMatchObject({ recursive: false });
    fake.fire('/work/atlas', 'README.md');
    vi.advanceTimersByTime(1000);
    expect(changes).toEqual([]);
    present = true;
    fake.fire('/work/atlas', '.rarog');
    expect(fake.live('/work/atlas/.rarog')).toBeDefined();
    vi.advanceTimersByTime(100);
    expect(changes).toEqual(['/work/atlas']);
    watcher.close();
  });

  it('an error of the .rarog watcher (directory removed) closes it; .rarog coming back starts it again', () => {
    const fake = new FakeWatch();
    const changes: string[] = [];
    let present = true;
    vi.useFakeTimers();
    const watcher = new CoordinationWatcher({
      onChange: (changed) => { changes.push(changed); }, watchFn: fake.fn, gate: OFF_GATE, debounceMs: 100,
      exists: () => present,
    });
    watcher.watch('/work/atlas');
    present = false;
    fake.live('/work/atlas/.rarog')?.emitter.emit('error', Object.assign(new Error('gone'), { code: 'ENOENT' }));
    expect(fake.live('/work/atlas/.rarog')).toBeUndefined();
    expect(fake.live('/work/atlas')).toBeDefined();
    vi.advanceTimersByTime(100);
    expect(changes).toEqual(['/work/atlas']);
    present = true;
    fake.fire('/work/atlas', '.rarog');
    expect(fake.live('/work/atlas/.rarog')).toBeDefined();
    expect(fake.live('/work/atlas')).toBeDefined();
    watcher.close();
  });

  it('.rarog removed and made again without an error: the parent event renews the watcher on the new directory', () => {
    const fake = new FakeWatch();
    const changes: string[] = [];
    let present = true;
    vi.useFakeTimers();
    const watcher = new CoordinationWatcher({
      onChange: (changed) => { changes.push(changed); }, watchFn: fake.fn, gate: OFF_GATE, debounceMs: 100,
      exists: () => present,
    });
    watcher.watch('/work/atlas');
    const first = fake.live('/work/atlas/.rarog');
    expect(first).toBeDefined();
    expect(fake.live('/work/atlas')).toMatchObject({ recursive: false });
    present = false;
    fake.fire('/work/atlas', '.rarog');
    expect(fake.live('/work/atlas/.rarog')).toBeUndefined();
    vi.advanceTimersByTime(100);
    expect(changes).toEqual(['/work/atlas']);
    present = true;
    fake.fire('/work/atlas', '.rarog');
    const second = fake.live('/work/atlas/.rarog');
    expect(second).toBeDefined();
    expect(second).not.toBe(first);
    vi.advanceTimersByTime(100);
    changes.length = 0;
    fake.fire('/work/atlas/.rarog', 'threads/fix-checkout.md');
    vi.advanceTimersByTime(100);
    expect(changes).toEqual(['/work/atlas']);
    watcher.close();
  });

  it('.rarog replaced in one parent event (moved away, another moved in): the old watcher goes', () => {
    const { fake, changes, watcher, main } = setup();
    watcher.watch(main);
    const data = path.join(main, '.rarog');
    const first = fake.live(data);
    fake.fire(main, '.rarog');
    expect(first).toMatchObject({ closed: true });
    expect(fake.live(data)).toBeDefined();
    expect(fake.live(data)).not.toBe(first);
    vi.advanceTimersByTime(100);
    expect(changes).toEqual([main]);
    watcher.close();
  });

  it('watch is counted: the project is released after the last unwatch', () => {
    const { fake, watcher, main } = setup();
    watcher.watch(main);
    watcher.watch(main);
    watcher.unwatch(main);
    expect(fake.live(path.join(main, '.rarog'))).toBeDefined();
    watcher.unwatch(main);
    expect(fake.live(path.join(main, '.rarog'))).toBeUndefined();
    expect(fake.live(main)).toBeUndefined();
  });

  it('a project in a guarded folder that is closed is not watched; open starts it with one event', () => {
    const gate = new FakeGate('/Users/x/Documents', 'denied');
    const { fake, changes, watcher } = setup(gate, '/Users/x/Documents/atlas');
    const main = '/Users/x/Documents/atlas';
    watcher.watch(main);
    expect(fake.opened).toEqual([]);
    gate.set('open');
    expect(fake.live(path.join(main, '.rarog'))).toBeDefined();
    vi.advanceTimersByTime(100);
    expect(changes).toEqual([main]);
    gate.set('denied');
    expect(fake.live(path.join(main, '.rarog'))).toBeUndefined();
    watcher.close();
  });

  it('an unknown guarded folder is checked first', () => {
    const gate = new FakeGate('/Users/x/Desktop', 'unknown');
    const { fake, watcher } = setup(gate, '/Users/x/Desktop/atlas');
    watcher.watch('/Users/x/Desktop/atlas');
    expect(fake.opened).toEqual([]);
    expect(gate.checks).toEqual(['/Users/x/Desktop']);
    watcher.close();
  });

  it('on the disk: .rarog removed and made again, then a change of its thread file -> an event', async () => {
    const main = realpathSync(mkdtempSync(path.join(tmpdir(), 'cw-')));
    const threads = path.join(main, '.rarog', 'threads');
    mkdirSync(threads, { recursive: true });
    const thread = path.join(threads, 'fix-checkout.md');
    const changes: string[] = [];
    const watcher = new CoordinationWatcher({
      onChange: (changed) => { changes.push(changed); }, gate: OFF_GATE, debounceMs: 50,
    });
    try {
      watcher.watch(main);
      // The watcher may start late on a loaded machine: the write repeats until an event arrives.
      await vi.waitFor(() => {
        writeFileSync(thread, '---\nformat: 1\n---\n');
        expect(changes).toContain(main);
      }, { timeout: 15_000, interval: 200 });
      rmSync(path.join(main, '.rarog'), { recursive: true });
      mkdirSync(threads, { recursive: true });
      writeFileSync(thread, '---\nformat: 1\n---\n');
      // The removal and the new directory report themselves; only a later change of the file counts.
      await new Promise((resolve) => setTimeout(resolve, 500));
      changes.length = 0;
      // Writes of other entries of `.rarog` are no `.rarog` entry event of the main checkout: nothing reports.
      for (const name of ['merge-lock', 'checks', 'coordinator.md']) {
        writeFileSync(path.join(main, '.rarog', name), 'x\n');
      }
      await new Promise((resolve) => setTimeout(resolve, 500));
      expect(changes).toEqual([]);
      let round = 0;
      await vi.waitFor(() => {
        round += 1;
        writeFileSync(thread, `---\nformat: 1\nround: ${String(round)}\n---\n`);
        expect(changes).toContain(main);
      }, { timeout: 15_000, interval: 200 });
    } finally {
      watcher.close();
      rmSync(main, { recursive: true, force: true });
    }
  });

  it('on the disk: a thread file written through a temporary file and a rename -> an event', async () => {
    const main = realpathSync(mkdtempSync(path.join(tmpdir(), 'cw-')));
    mkdirSync(path.join(main, '.rarog', 'threads'), { recursive: true });
    const changes: string[] = [];
    const watcher = new CoordinationWatcher({
      onChange: (changed) => { changes.push(changed); }, gate: OFF_GATE, debounceMs: 50,
    });
    watcher.watch(main);
    // The watcher may start late on a loaded machine: the write repeats until an event arrives.
    const tmp = path.join(main, '.rarog', 'threads', '.fix-checkout.md.0a1b2c3d.tmp');
    await vi.waitFor(() => {
      writeFileSync(tmp, '---\nformat: 1\n---\n');
      renameSync(tmp, path.join(main, '.rarog', 'threads', 'fix-checkout.md'));
      expect(changes).toContain(main);
    }, { timeout: 15_000, interval: 200 });
    watcher.close();
  });
});

describe('git facts of a thread', () => {
  let root = '';
  let main = '';
  let worktree = '';
  let first = '';
  let head = '';

  const env = (): NodeJS.ProcessEnv => gitReadEnv({
    PATH: process.env['PATH'] ?? '', HOME: root, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1',
  });
  const git = (cwd: string, ...args: string[]): string => execFileSync('git', [
    '-c', 'user.name=Rarog', '-c', 'user.email=rarog@example.com', '-c', 'commit.gpgsign=false',
    '-c', 'init.defaultBranch=main', ...args,
  ], { cwd, env: env(), encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim();
  const run = () => spawnGitArgs(env(), 30_000);
  const thread = { branch: 'fix-checkout', get worktree(): string { return worktree; } };

  beforeAll(() => {
    root = realpathSync(mkdtempSync(path.join(tmpdir(), 'cg-')));
    main = path.join(root, 'atlas');
    mkdirSync(main);
    git(main, 'init', '-q');
    writeFileSync(path.join(main, 'app.txt'), 'one\n');
    git(main, 'add', '-A');
    git(main, 'commit', '-qm', 'start');
    first = git(main, 'rev-parse', 'HEAD');
    worktree = path.join(main, '.claude', 'worktrees', 'fix-checkout');
    git(main, 'worktree', 'add', '-q', '-b', 'fix-checkout', worktree);
    writeFileSync(path.join(worktree, 'app.txt'), 'one\ntwo\n');
    writeFileSync(path.join(worktree, 'cart.txt'), 'cart\n');
    git(worktree, 'add', '-A');
    git(worktree, 'commit', '-qm', 'cart');
    writeFileSync(path.join(worktree, 'cart.txt'), 'cart\nsum\n');
    git(worktree, 'commit', '-qam', 'sum');
    head = git(worktree, 'rev-parse', 'HEAD');
  }, 60_000);

  it('a clean worktree: branch head, clean, commits and files against the main checkout\'s branch', async () => {
    expect(await readThreadGit(run(), main, thread)).toEqual({ head, clean: true, commits: 2, files: 2 });
    expect(head).not.toBe(first);
  }, 60_000);

  it('a write in the worktree without a commit -> read again on a thread session event: not clean', async () => {
    const facts = new ThreadGitFacts({ run: run() });
    const session = '0f8c2d1e-3b4a-4c5d-8e6f-7a8b9c0d1e2f';
    expect(await facts.refresh(session, main, thread)).toBe(true);
    expect(facts.get(session)?.clean).toBe(true);
    expect(await facts.refresh(session, main, thread)).toBe(false);
    writeFileSync(path.join(worktree, 'draft.txt'), 'draft\n');
    try {
      expect(await facts.refresh(session, main, thread)).toBe(true);
      expect(facts.get(session)).toEqual({ head, clean: false, commits: 2, files: 2 });
    } finally {
      rmSync(path.join(worktree, 'draft.txt'));
    }
    facts.forget(session);
    expect(facts.get(session)).toBeUndefined();
  }, 60_000);

  it('a worktree directory that is not the thread\'s worktree, or none: clean is unknown, the head stays', async () => {
    const gone = { branch: 'fix-checkout', worktree: path.join(main, '.claude', 'worktrees', 'gone') };
    expect(await readThreadGit(run(), main, gone)).toEqual({ head, clean: null, commits: 2, files: 2 });
    const plain = path.join(main, '.claude', 'worktrees', 'plain');
    mkdirSync(plain, { recursive: true });
    expect((await readThreadGit(run(), main, { branch: 'fix-checkout', worktree: plain })).clean).toBeNull();
  }, 60_000);

  it('a branch that does not exist: no head and no counts', async () => {
    expect(await readThreadGit(run(), main, { branch: 'no-such-branch', worktree }))
      .toEqual({ head: null, clean: null, commits: null, files: null });
  }, 60_000);

  it('a merged branch counts nothing against the main checkout\'s branch', async () => {
    const side = path.join(root, 'side');
    mkdirSync(side);
    git(side, 'init', '-q');
    writeFileSync(path.join(side, 'app.txt'), 'one\n');
    git(side, 'add', '-A');
    git(side, 'commit', '-qm', 'start');
    git(side, 'checkout', '-q', '-b', 'fix-checkout');
    writeFileSync(path.join(side, 'cart.txt'), 'cart\n');
    git(side, 'add', '-A');
    git(side, 'commit', '-qm', 'cart');
    const merged = git(side, 'rev-parse', 'HEAD');
    git(side, 'checkout', '-q', 'main');
    git(side, 'merge', '-q', '--ff-only', 'fix-checkout');
    const sideTree = { branch: 'fix-checkout', worktree: path.join(side, '.claude', 'worktrees', 'fix-checkout') };
    expect(await readThreadGit(run(), side, sideTree)).toEqual({ head: merged, clean: null, commits: 0, files: 0 });
  }, 60_000);
});
