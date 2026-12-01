/**
 * The main checkout a session summary groups a worktree session under (`ProjectRoots`). Repositories and worktrees
 * come from real git in a scratch directory, so the `.git` file and `commondir` have the layout git writes. Reads go
 * through a recording wrapper of the work-area disk port; the guarded folder case routes the real port through a
 * stand-in gate whose state the test sets, under a scratch home, so no real home folder is touched.
 */
import { execFileSync } from 'node:child_process';
import { lstatSync, mkdirSync, mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { DIRECT_DISK, type WorkAreaDisk, routeWorkAreaDisk, runDisk, runDiskSync } from '../src/folder-gate/disk.ts';
import { gatedFolderOf } from '../src/folder-gate/folders.ts';
import type {
  DiskArgs, DiskOp, DiskValue, FolderBlock, FolderClient, FolderGate, FolderState, HelperAnswer, SyncDiskOp,
} from '../src/folder-gate/types.ts';
import { ProjectRoots } from '../src/project-root.ts';

let scratch = '';
const cleanups: (() => void)[] = [];

beforeEach(() => {
  scratch = realpathSync(mkdtempSync(join(tmpdir(), 'proot-')));
  const made = scratch;
  cleanups.push(() => { rmSync(made, { recursive: true, force: true }); });
});

afterEach(() => {
  for (const cleanup of cleanups.splice(0).reverse()) cleanup();
});

/** Git cut off from the machine's configuration, with a fixed identity and local submodules allowed. */
function git(cwd: string, ...args: string[]): string {
  return execFileSync('git', [
    '-c', 'user.name=Rarog', '-c', 'user.email=rarog@example.com', '-c', 'commit.gpgsign=false',
    '-c', 'init.defaultBranch=main', '-c', 'protocol.file.allow=always', ...args,
  ], {
    cwd,
    env: { PATH: process.env['PATH'] ?? '', HOME: scratch, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1' },
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'pipe'],
  });
}

/** A repository at `dir` with one commit. */
function repo(dir: string): string {
  mkdirSync(dir, { recursive: true });
  git(dir, 'init', '-q');
  writeFileSync(join(dir, 'a.txt'), 'a\n');
  git(dir, 'add', '-A');
  git(dir, 'commit', '-qm', 'first');
  return dir;
}

/** The port with every call recorded as `<op> <path>`; calls run on the real port, so a routed gate sees them. */
function recordingDisk(fail?: (op: DiskOp, file: string) => Error | null): WorkAreaDisk & { calls: string[] } {
  const calls: string[] = [];
  return {
    calls,
    sync(op, args) {
      calls.push(`${op} ${(args as { path: string }).path}`);
      return DIRECT_DISK.sync(op, args);
    },
    async call(op, args) {
      const file = (args as { path: string }).path;
      calls.push(`${op} ${file}`);
      const error = fail?.(op, file) ?? null;
      if (error !== null) throw error;
      return DIRECT_DISK.call(op, args);
    },
  };
}

const reads = (disk: { calls: string[] }): string[] => disk.calls.filter((call) => call.startsWith('readHead '));

/** A `ProjectRoots` over `roots` with the scratch directory as home, and the directories it reported as changed. */
function projectRoots(roots: readonly string[], disk: WorkAreaDisk = recordingDisk(), home = scratch): {
  roots: ProjectRoots; changed: string[];
} {
  const changed: string[] = [];
  return { roots: new ProjectRoots({ roots, home, disk, changed: (cwd) => { changed.push(cwd); } }), changed };
}

describe('the main checkout of a session directory', () => {
  it('a session in the main checkout has no project root', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.read(main)).toBeUndefined();
    expect(roots.peek(main)).toBeUndefined();
  });

  it('a worktree beside the main checkout belongs to it', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const tree = join(scratch, 'area', 'fix-checkout');
    git(main, 'worktree', 'add', '-q', '-b', 'fix-checkout', tree);
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.read(tree)).toBe(main);
  });

  it('a worktree under .claude/worktrees of the main checkout belongs to it', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const tree = join(main, '.claude', 'worktrees', 'x');
    git(main, 'worktree', 'add', '-q', '-b', 'x', tree);
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.read(tree)).toBe(main);
  });

  it('a subdirectory of a worktree belongs to the main checkout', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const tree = join(scratch, 'area', 'wt');
    git(main, 'worktree', 'add', '-q', '-b', 'wt', tree);
    const sub = join(tree, 'native', 'Rarog');
    mkdirSync(sub, { recursive: true });
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.read(sub)).toBe(main);
  });

  it('a main checkout outside the work area gives no project root, so no group action reaches it', async () => {
    const main = repo(join(scratch, 'outside', 'main'));
    const tree = join(scratch, 'area', 'wt');
    git(main, 'worktree', 'add', '-q', '-b', 'wt', tree);
    const { roots, changed } = projectRoots([join(scratch, 'area')]);
    expect(await roots.read(tree)).toBeUndefined();
    expect(roots.peek(tree)).toBeUndefined();
    expect(changed).toEqual([]);
  });

  it('a submodule gives no project root', async () => {
    const lib = repo(join(scratch, 'lib'));
    const main = repo(join(scratch, 'area', 'main'));
    git(main, 'submodule', '-q', 'add', lib, 'vendor/lib');
    const module = join(main, 'vendor', 'lib');
    expect(lstatSync(join(module, '.git')).isFile()).toBe(true);
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.read(module)).toBeUndefined();
  });

  it('a directory without a repository gives no project root', async () => {
    const plain = join(scratch, 'area', 'plain');
    mkdirSync(plain, { recursive: true });
    for (let dir = plain; dir !== dirname(dir); dir = dirname(dir)) {
      expect(() => lstatSync(join(dir, '.git')), `precondition: no .git in ${dir}`).toThrow();
    }
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.read(plain)).toBeUndefined();
  });

  it('a .git that is a symlink gives no project root, also when its target is a worktree pointer', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const tree = join(scratch, 'area', 'wt');
    git(main, 'worktree', 'add', '-q', '-b', 'wt', tree);
    const linked = join(scratch, 'area', 'linked');
    mkdirSync(linked);
    symlinkSync(join(tree, '.git'), join(linked, '.git'));
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.read(tree)).toBe(main);
    expect(await roots.read(linked)).toBeUndefined();
  });
});

describe('the project of a directory, in three states', () => {
  it('a worktree resolves to its main checkout, the main checkout and a plain directory to themselves', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const tree = join(scratch, 'area', 'wt');
    git(main, 'worktree', 'add', '-q', '-b', 'wt', tree);
    const plain = join(scratch, 'area', 'plain');
    mkdirSync(plain);
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.resolve(tree)).toEqual({ kind: 'root', root: main });
    expect(await roots.resolve(main)).toEqual({ kind: 'none', real: main });
    expect(await roots.resolve(plain)).toEqual({ kind: 'none', real: plain });
  });

  it('another spelling of a directory resolves to the same real path', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const link = join(scratch, 'area', 'link');
    symlinkSync(main, link);
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.resolve(`${main}/`)).toEqual({ kind: 'none', real: main });
    expect(await roots.resolve(link)).toEqual({ kind: 'none', real: main });
  });

  it('a main checkout outside the work area is refused, not a project of its own', async () => {
    const main = repo(join(scratch, 'outside', 'main'));
    const tree = join(scratch, 'area', 'wt');
    git(main, 'worktree', 'add', '-q', '-b', 'wt', tree);
    const { roots } = projectRoots([join(scratch, 'area')]);
    expect(await roots.resolve(tree)).toEqual({ kind: 'refused' });
    expect(await roots.read(tree)).toBeUndefined();
  });
});

describe('remembered answers', () => {
  it('a found main checkout is remembered by the real path of the directory and read once', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const tree = join(scratch, 'area', 'wt');
    git(main, 'worktree', 'add', '-q', '-b', 'wt', tree);
    const alias = join(scratch, 'area', 'alias');
    symlinkSync(tree, alias);
    const disk = recordingDisk();
    const { roots, changed } = projectRoots([join(scratch, 'area')], disk);

    expect(roots.peek(tree)).toBeUndefined();
    expect(await roots.read(tree)).toBe(main);
    expect(changed).toEqual([tree]);
    const once = reads(disk);
    expect(once).toContain(`readHead ${join(tree, '.git')}`);

    expect(roots.peek(tree)).toBe(main);
    expect(roots.peek(alias)).toBe(main);
    expect(await roots.read(alias)).toBe(main);
    expect(reads(disk)).toEqual(once);
    expect(changed).toEqual([tree]);
  });

  it('a git watcher event reads again, keeping the old answer until the new one arrives', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const tree = join(scratch, 'area', 'wt');
    git(main, 'worktree', 'add', '-q', '-b', 'wt', tree);
    const disk = recordingDisk();
    const { roots, changed } = projectRoots([join(scratch, 'area')], disk);
    expect(await roots.read(tree)).toBe(main);
    changed.length = 0;

    const before = reads(disk).length;
    roots.forget([tree]);
    expect(roots.peek(tree)).toBe(main);
    expect(await roots.read(tree)).toBe(main);
    expect(reads(disk).length).toBeGreaterThan(before);
    expect(changed).toEqual([]);

    git(main, 'worktree', 'remove', '--force', tree);
    roots.forget([tree]);
    expect(roots.peek(tree)).toBe(main);
    expect(await roots.read(tree)).toBeUndefined();
    expect(roots.peek(tree)).toBeUndefined();
    expect(changed).toEqual([tree]);
  });

  it('an event for a directory nothing was read for reads nothing', () => {
    const main = repo(join(scratch, 'area', 'main'));
    const disk = recordingDisk();
    const { roots } = projectRoots([join(scratch, 'area')], disk);
    roots.forget([main]);
    expect(reads(disk)).toEqual([]);
  });

  it('a failed read is not remembered: the next summary reads again and gets the main checkout', async () => {
    const main = repo(join(scratch, 'area', 'main'));
    const tree = join(scratch, 'area', 'wt');
    git(main, 'worktree', 'add', '-q', '-b', 'wt', tree);
    let broken = true;
    const disk = recordingDisk((op) => (broken && op === 'readHead'
      ? Object.assign(new Error('EIO: i/o error'), { code: 'EIO' })
      : null));
    const { roots, changed } = projectRoots([join(scratch, 'area')], disk);

    expect(roots.peek(tree)).toBeUndefined();
    expect(await roots.read(tree)).toBeUndefined();
    const failed = reads(disk).length;
    expect(roots.peek(tree)).toBeUndefined();
    expect(await roots.read(tree)).toBeUndefined();
    expect(reads(disk).length).toBeGreaterThan(failed);
    expect(changed).toEqual([]);

    broken = false;
    expect(roots.peek(tree)).toBeUndefined();
    expect(await roots.read(tree)).toBe(main);
    expect(roots.peek(tree)).toBe(main);
    expect(changed).toEqual([tree]);
  });
});

/** A gate whose folder states the test sets; `set` tells the listeners as the real gate does. */
class StubGate implements FolderGate {
  readonly enabled = true;
  readonly #states = new Map<string, FolderState>();
  readonly #listeners = new Set<(folder: string, state: FolderState) => void>();

  constructor(readonly home: string) {}

  stateOf(candidate: string): { folder: string; state: FolderState } | null {
    const folder = gatedFolderOf(candidate, this.home);
    return folder === null ? null : { folder, state: this.#states.get(folder) ?? 'unknown' };
  }

  report(): void {}

  check(folder: string): Promise<FolderState> {
    return Promise.resolve(this.#states.get(folder) ?? 'unknown');
  }

  blocked(): FolderBlock[] {
    return [];
  }

  onChange(listener: (folder: string, state: FolderState) => void): () => void {
    this.#listeners.add(listener);
    return () => { this.#listeners.delete(listener); };
  }

  set(folder: string, state: FolderState): void {
    this.#states.set(folder, state);
    for (const listener of [...this.#listeners]) listener(folder, state);
  }

  dispose(): void {}
}

/** A helper client that serves every call in this process and records it as `<op> <folder>`. */
class InProcessClient implements FolderClient {
  readonly calls: string[] = [];

  callSync<K extends SyncDiskOp>(folder: string, op: K, args: DiskArgs[K]): HelperAnswer<DiskValue[K]> {
    this.calls.push(`${op} ${folder}`);
    try {
      return { kind: 'ok', value: runDiskSync(op, args) };
    } catch (error) {
      return { kind: 'fs-error', error: error as NodeJS.ErrnoException };
    }
  }

  async call<K extends DiskOp>(folder: string, op: K, args: DiskArgs[K]): Promise<HelperAnswer<DiskValue[K]>> {
    this.calls.push(`${op} ${folder}`);
    try {
      return { kind: 'ok', value: await runDisk(op, args) };
    } catch (error) {
      return { kind: 'fs-error', error: error as NodeJS.ErrnoException };
    }
  }

  restart(): number {
    return 1;
  }

  generationOf(): number {
    return 1;
  }

  onLate(): () => void {
    return () => undefined;
  }

  dispose(): void {}
}

describe('a worktree in a guarded folder', () => {
  it('closed: no project root and no read in the folder; opened: the main checkout at the next summary', async () => {
    const documents = join(scratch, 'Documents');
    const area = join(documents, 'Projects');
    const main = repo(join(area, 'main'));
    const tree = join(area, 'wt');
    git(main, 'worktree', 'add', '-q', '-b', 'wt', tree);
    const gate = new StubGate(scratch);
    gate.set(documents, 'waiting');
    const client = new InProcessClient();
    cleanups.push(routeWorkAreaDisk({ gate, client, home: scratch }));
    const { roots, changed } = projectRoots([area], DIRECT_DISK);

    expect(roots.peek(tree)).toBeUndefined();
    expect(await roots.read(tree)).toBeUndefined();
    expect(roots.peek(tree)).toBeUndefined();
    expect(await roots.read(tree)).toBeUndefined();
    expect(await roots.resolve(tree)).toEqual({ kind: 'refused' });
    expect(await roots.resolve(main)).toEqual({ kind: 'refused' });
    expect(client.calls).toEqual([]);
    expect(changed).toEqual([]);

    gate.set(documents, 'open');
    expect(roots.peek(tree)).toBeUndefined();
    expect(await roots.read(tree)).toBe(main);
    expect(roots.peek(tree)).toBe(main);
    expect(client.calls).toContain(`readHead ${documents}`);
    expect(changed).toEqual([tree]);
  });
});
