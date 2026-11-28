/**
 * The branch diff of a coordinator's thread on real git. Each project is made in a temporary directory: a main
 * checkout on `main` and a thread worktree on its own branch under `.claude/worktrees/`. The production runner
 * (`spawnGitArgs`) reads them, so the merge base, the commits pinned per request, the path rule and `--relative` are
 * checked against git itself; a wrapped runner stands in for a git that does not answer.
 *
 * Git config is cut off from the Mac (`GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM`), as in
 * `git-diff-repo.test.ts`.
 */
import { execFileSync } from 'node:child_process';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { diffFilePatchSchema } from '@rarog/shared';
import type { DiffFilePatch } from '@rarog/shared';
import { branchDiffFileListSchema } from '@rarog/shared/rest';
import type { BranchDiffFileList } from '@rarog/shared/rest';
import {
  type BranchDiffAnswer, type BranchDiffTarget, collectBranchDiffFile, collectBranchDiffList,
} from '../src/git-branch-diff.ts';
import { DiffError } from '../src/git-diff.ts';
import { GIT_NUMSTAT_BUDGET_MS, gitReadEnv, spawnGitArgs } from '../src/git-status.ts';
import type { GitArgsResult, GitArgsRunner, GitCommand } from '../src/git-status.ts';

let root = '';

const env = (): NodeJS.ProcessEnv => gitReadEnv({
  PATH: process.env['PATH'] ?? '', HOME: root, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1',
});

/** Git that PREPARES a project (unsigned commits, a fixed identity). */
function git(cwd: string, ...args: string[]): string {
  return execFileSync('git', [
    '-c', 'user.name=Rarog', '-c', 'user.email=rarog@example.com', '-c', 'commit.gpgsign=false',
    '-c', 'init.defaultBranch=main', ...args,
  ], { cwd, env: env(), encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
}

async function write(dir: string, file: string, content: string | Buffer): Promise<void> {
  await mkdir(join(dir, file, '..'), { recursive: true });
  await writeFile(join(dir, file), content);
}

function commitAll(dir: string, message: string): void {
  git(dir, 'add', '-A');
  git(dir, 'commit', '-qm', message);
}

/** Long enough for git to see the move of `old-name.ts` as a rename. */
const MODULE_BODY = Array.from({ length: 12 }, (_, i) => `export const line${String(i)} = ${String(i)};\n`).join('');

interface Project {
  /** The main checkout, on `main`. */
  main: string;
  /** The thread worktree, on branch `fix`. */
  worktree: string;
}

/** A main checkout with one commit and a thread worktree branched from it. */
async function project(name: string): Promise<Project> {
  const main = join(root, name);
  await mkdir(main, { recursive: true });
  git(main, 'init', '-q');
  await write(main, 'keep.txt', 'stays\n');
  await write(main, 'edit.ts', 'one\ntwo\nthree\n');
  await write(main, 'gone.txt', 'bye\nbye\n');
  await write(main, 'old-name.ts', MODULE_BODY);
  commitAll(main, 'Start');
  const worktree = join(main, '.claude', 'worktrees', 'fix');
  git(main, 'worktree', 'add', '-q', '-b', 'fix', worktree);
  return { main, worktree };
}

/** Production runners, as the routes use them: lists and patch with the 5 s limit, line counts with their budget. */
const run = (): GitArgsRunner => spawnGitArgs(env());
const runNumstat = (): GitArgsRunner => spawnGitArgs(env(), GIT_NUMSTAT_BUDGET_MS);

/** The value of an answer, or a failed test naming the refusal. */
async function value<T>(answer: Promise<BranchDiffAnswer<T>>): Promise<T> {
  const settled = await answer;
  if (!settled.ok) throw new Error(`refused: ${settled.refusal}`);
  return settled.value;
}

const list = (target: BranchDiffTarget, extra: { maxFiles?: number; maxCommits?: number } = {}):
Promise<BranchDiffFileList> => value(collectBranchDiffList(target, { run: run(), runNumstat: runNumstat(), ...extra }));

const file = (target: BranchDiffTarget, path: string, maxPatchBytes?: number): Promise<DiffFilePatch> =>
  value(collectBranchDiffFile(target, path, { run: run(), ...(maxPatchBytes === undefined ? {} : { maxPatchBytes }) }));

/** The code of a refusal of the diff routes, or `null` when the promise settled. */
async function failure(promise: Promise<unknown>): Promise<string | null> {
  try {
    await promise;
    return null;
  } catch (error) {
    expect(error).toBeInstanceOf(DiffError);
    return (error as DiffError).code;
  }
}

/** A runner that counts its git processes and delegates to the production one. */
function counting(): { run: GitArgsRunner; calls: GitCommand[] } {
  const real = run();
  const calls: GitCommand[] = [];
  return { calls, run: (command, cwd) => { calls.push(command); return real(command, cwd); } };
}

/** A runner where the commands `hit` picks get `answer` instead of git; the rest run on real git. */
function stalled(hit: (command: GitCommand) => boolean, answer: GitArgsResult): GitArgsRunner {
  const real = run();
  return async (command, cwd) => (hit(command) ? answer : real(command, cwd));
}

const TIMED_OUT: GitArgsResult = { ok: false, stdout: '', timedOut: true };
const nameStatus = (command: GitCommand): boolean => command.rest.includes('--name-status');

beforeAll(async () => {
  root = await mkdtemp(join(tmpdir(), 'rarog-branch-diff-'));
});

afterAll(async () => {
  await rm(root, { recursive: true, force: true });
});

describe('a thread with three commits and six files', () => {
  let p: Project;
  let target: BranchDiffTarget;

  beforeAll(async () => {
    p = await project('thread');
    target = { cwd: p.worktree, projectRoot: p.main };
    await write(p.worktree, 'src/new.ts', 'a\nb\nc\n');
    await write(p.worktree, 'edit.ts', 'one\nTWO\nthree\nfour\n');
    commitAll(p.worktree, 'Add the writer');
    git(p.worktree, 'mv', 'old-name.ts', 'renamed.ts');
    git(p.worktree, 'rm', '-q', 'gone.txt');
    commitAll(p.worktree, 'Move the old module');
    await write(p.worktree, 'docs/note.md', 'note\n');
    await write(p.worktree, 'data.bin', Buffer.from([0, 1, 2, 0, 3]));
    commitAll(p.worktree, 'Add docs and data');
    // `main` moves on after the fork: none of it belongs to the branch.
    await write(p.main, 'keep.txt', 'changed on main\n');
    await write(p.main, 'main-only.txt', 'main\n');
    commitAll(p.main, 'Main moves on');
    // Work the thread has not committed: not part of the branch either.
    await write(p.worktree, 'edit.ts', 'one\nTWO\nthree\nfour\nuncommitted\n');
    await write(p.worktree, 'scratch.txt', 'untracked\n');
  });

  it('lists the six files and three commits past the merge base, with the head they show', async () => {
    const answer = await list(target);
    expect(branchDiffFileListSchema.parse(answer)).toEqual(answer);
    expect(answer.head).toBe(git(p.worktree, 'rev-parse', 'HEAD').trim());
    expect(answer.base).toEqual({ branch: 'main' });
    expect(answer.truncated).toBe(false);
    expect(answer.files).toHaveLength(6);
    expect(Object.fromEntries(answer.files.map((entry) => [entry.path, entry]))).toEqual({
      'data.bin': { path: 'data.bin', status: 'A', binary: true },
      'docs/note.md': { path: 'docs/note.md', status: 'A', linesAdded: 1, linesDeleted: 0 },
      'edit.ts': { path: 'edit.ts', status: 'M', linesAdded: 2, linesDeleted: 1 },
      'gone.txt': { path: 'gone.txt', status: 'D', linesAdded: 0, linesDeleted: 2 },
      'renamed.ts': { path: 'renamed.ts', status: 'M', linesAdded: 0, linesDeleted: 0 },
      'src/new.ts': { path: 'src/new.ts', status: 'A', linesAdded: 3, linesDeleted: 0 },
    });
    expect(answer.commits.map((commit) => commit.subject))
      .toEqual(['Add docs and data', 'Move the old module', 'Add the writer']);
    expect(answer.head.startsWith(answer.commits[0]?.hash ?? '-')).toBe(true);
  });

  it('cuts the list at the file cap with truncated, and the commits at the commit cap, newest first', async () => {
    const answer = await list(target, { maxFiles: 5, maxCommits: 2 });
    expect(answer.files).toHaveLength(5);
    expect(answer.truncated).toBe(true);
    expect(answer.commits.map((commit) => commit.subject)).toEqual(['Add docs and data', 'Move the old module']);
  });

  it('lists without line counts when no line count runner is given', async () => {
    const answer = await value(collectBranchDiffList(target, { run: run() }));
    expect(answer.files.find((entry) => entry.path === 'edit.ts')).toEqual({ path: 'edit.ts', status: 'M' });
  });

  it('gives the committed patch of a listed file, never the work the thread has not committed', async () => {
    const answer = await file(target, 'edit.ts');
    expect(diffFilePatchSchema.parse(answer)).toEqual(answer);
    expect(answer.path).toBe('edit.ts');
    expect(answer.truncated).toBe(false);
    expect(answer.patch).toContain('+TWO\n');
    expect(answer.patch).toContain('+four\n');
    expect(answer.patch).not.toContain('uncommitted');
  });

  it('gives a rename with its source, a deletion and a non-text file', async () => {
    expect((await file(target, 'renamed.ts')).patch).toMatch(/rename from old-name\.ts\nrename to renamed\.ts/u);
    expect((await file(target, 'gone.txt')).patch).toContain('deleted file mode');
    expect((await file(target, 'data.bin')).patch).toContain('Binary files');
  });

  it('cuts a patch over the cap at a line boundary, with truncated', async () => {
    const answer = await file(target, 'renamed.ts', 40);
    expect(answer.truncated).toBe(true);
    expect(Buffer.byteLength(answer.patch)).toBeLessThanOrEqual(40);
    expect(answer.patch.endsWith('\n')).toBe(true);
  });

  it.each([
    ['a file only main changed after the fork', 'keep.txt'],
    ['a file only main added', 'main-only.txt'],
    ['a file the thread has not committed', 'scratch.txt'],
    ['the source of a rename', 'old-name.ts'],
  ])('answers diff-file-not-found for a path off the list: %s', async (_label, path) => {
    expect(await failure(file(target, path))).toBe('diff-file-not-found');
  });

  it.each([
    ['empty', ''],
    ['outside the session directory', '../keep.txt'],
    ['absolute', '/etc/hosts'],
    ['a directory', 'docs/'],
    ['a dot segment', 'src/./new.ts'],
    ['a NUL byte', 'edit.ts\0x'],
  ])('answers bad-path for a path of a bad shape before any git runs: %s', async (_label, path) => {
    const spy = counting();
    expect(await failure(collectBranchDiffFile(target, path, { run: spy.run }))).toBe('bad-path');
    expect(spy.calls).toEqual([]);
  });

  it('keeps a session in a subdirectory of the worktree to that subdirectory', async () => {
    const nested: BranchDiffTarget = { cwd: join(p.worktree, 'src'), projectRoot: p.main };
    const answer = await list(nested);
    expect(answer.files).toEqual([{ path: 'new.ts', status: 'A', linesAdded: 3, linesDeleted: 0 }]);
    expect((await file(nested, 'new.ts')).patch).toContain('+a\n');
    expect(await failure(file(nested, 'edit.ts'))).toBe('diff-file-not-found');
  });

  it('refuses a session without a main checkout before any git runs', async () => {
    for (const bare of [{ cwd: p.worktree }, { cwd: p.worktree, projectRoot: '' }] satisfies BranchDiffTarget[]) {
      const spy = counting();
      expect(await collectBranchDiffList(bare, { run: spy.run, runNumstat: spy.run }))
        .toEqual({ ok: false, refusal: 'no-project-root' });
      expect(await collectBranchDiffFile(bare, 'edit.ts', { run: spy.run }))
        .toEqual({ ok: false, refusal: 'no-project-root' });
      expect(spy.calls).toEqual([]);
    }
  });

  it.each([
    ['the branch of the main checkout', (command: GitCommand) => command.rest.includes('--symbolic-full-name')],
    ['the head and the merge base', (command: GitCommand) => command.rest.some((arg) => arg.includes('...'))],
    ['the file list', nameStatus],
    ['the commits', (command: GitCommand) => command.sub === 'log'],
  ])('answers git-failed for a list when git does not answer: %s', async (_label, hit) => {
    expect(await failure(collectBranchDiffList(target, { run: stalled(hit, TIMED_OUT), runNumstat: runNumstat() })))
      .toBe('git-failed');
  });

  it('lists without line counts when only the line counts time out', async () => {
    const counts = stalled(() => true, TIMED_OUT);
    const answer = await value(collectBranchDiffList(target, { run: run(), runNumstat: counts }));
    expect(answer.files).toHaveLength(6);
    expect(answer.files.every((entry) => entry.linesAdded === undefined)).toBe(true);
  });

  it.each([
    ['the file list times out', stalled(nameStatus, TIMED_OUT)],
    ['the patch fails to start', stalled((command) => command.rest.includes('--'), {
      ok: false, stdout: '', spawnFailed: 'EAGAIN',
    })],
    ['the runner throws', ((): Promise<GitArgsResult> => { throw new Error('spawn'); }) satisfies GitArgsRunner],
  ])('answers git-failed for a file when %s', async (_label, runner) => {
    expect(await failure(collectBranchDiffFile(target, 'edit.ts', { run: runner }))).toBe('git-failed');
  });

  it('answers git-failed when git refuses the range, as for a base branch missing in that repository', async () => {
    const refused = stalled((command) => command.rest.some((arg) => arg.includes('...')), {
      ok: false, stdout: '', exitCode: 128,
    });
    expect(await failure(collectBranchDiffList(target, { run: refused }))).toBe('git-failed');
  });

  it('answers git-failed for a path missing from a list cut by the read cap', async () => {
    const real = run();
    const capped: GitArgsRunner = async (command, cwd) => {
      const result = await real(command, cwd);
      return nameStatus(command) ? { ...result, stdout: result.stdout.slice(0, 4), capped: true } : result;
    };
    expect(await failure(collectBranchDiffFile(target, 'src/new.ts', { run: capped }))).toBe('git-failed');
  });
});

const blocks = (patch: string): number => patch.split('\n').filter((line) => line.startsWith('diff --git ')).length;

describe('a patch holds the asked file only', () => {
  it('reads a path with pattern characters as a path, not a pattern', async () => {
    const p = await project('pattern');
    await write(p.worktree, '*.ts', 'star\n');
    await write(p.worktree, 'edit.ts', 'one\nTWO\nthree\n');
    commitAll(p.worktree, 'Add a star');
    const patch = (await file({ cwd: p.worktree, projectRoot: p.main }, '*.ts')).patch;
    expect(blocks(patch)).toBe(1);
    expect(patch).toContain('+star\n');
  });

  it('gives a file replaced by a directory without the files under the new directory', async () => {
    const p = await project('file-to-dir');
    git(p.worktree, 'rm', '-q', 'gone.txt');
    await write(p.worktree, 'gone.txt/inner.txt', 'nested\n');
    commitAll(p.worktree, 'A directory where the file was');
    const target = { cwd: p.worktree, projectRoot: p.main };
    const patch = (await file(target, 'gone.txt')).patch;
    expect(blocks(patch)).toBe(1);
    expect(patch).toContain('-bye\n');
    expect(patch).not.toContain('nested');
    const inner = (await file(target, 'gone.txt/inner.txt')).patch;
    expect(blocks(inner)).toBe(1);
    expect(inner).toContain('+nested\n');
  });

  it('gives a directory replaced by a file without the files that were under it', async () => {
    const p = await project('dir-to-file');
    await write(p.main, 'lib/inner.txt', 'nested\n');
    commitAll(p.main, 'A directory on main');
    git(p.worktree, 'merge', '-q', '--ff-only', 'main');
    git(p.worktree, 'rm', '-rq', 'lib');
    await write(p.worktree, 'lib', 'flat\n');
    commitAll(p.worktree, 'A file where the directory was');
    const target = { cwd: p.worktree, projectRoot: p.main };
    const patch = (await file(target, 'lib')).patch;
    expect(blocks(patch)).toBe(1);
    expect(patch).toContain('+flat\n');
    expect(patch).not.toContain('nested');
    const inner = (await file(target, 'lib/inner.txt')).patch;
    expect(blocks(inner)).toBe(1);
    expect(inner).toContain('-nested\n');
  });

  it('leaves out the source of a rename when another entry lies under it', async () => {
    const p = await project('clash');
    git(p.worktree, 'mv', 'old-name.ts', 'renamed.ts');
    await write(p.worktree, 'old-name.ts/extra.txt', 'extra\n');
    commitAll(p.worktree, 'Move and reuse the name');
    const patch = (await file({ cwd: p.worktree, projectRoot: p.main }, 'renamed.ts')).patch;
    expect(blocks(patch)).toBe(1);
    expect(patch).not.toContain('extra');
  });
});

describe('a thread with nothing to compare with', () => {
  it('refuses with no-base when the main checkout is on no branch', async () => {
    const p = await project('detached');
    git(p.main, 'checkout', '-q', '--detach');
    const target = { cwd: p.worktree, projectRoot: p.main };
    expect(await collectBranchDiffList(target, { run: run() })).toEqual({ ok: false, refusal: 'no-base' });
    expect(await collectBranchDiffFile(target, 'edit.ts', { run: run() })).toEqual({ ok: false, refusal: 'no-base' });
  });

  it('refuses with no-base when the branch shares no commit with the main checkout', async () => {
    const p = await project('orphan');
    git(p.worktree, 'checkout', '-q', '--orphan', 'lone');
    git(p.worktree, 'rm', '-rqf', '.');
    await write(p.worktree, 'alone.txt', 'alone\n');
    commitAll(p.worktree, 'Alone');
    const target = { cwd: p.worktree, projectRoot: p.main };
    expect(await collectBranchDiffList(target, { run: run() })).toEqual({ ok: false, refusal: 'no-base' });
  });

  it('lists nothing for a branch still at its merge base', async () => {
    const p = await project('fresh');
    const answer = await list({ cwd: p.worktree, projectRoot: p.main });
    expect(answer).toEqual({
      files: [], truncated: false, commits: [], base: { branch: 'main' }, head: git(p.main, 'rev-parse', 'HEAD').trim(),
    });
  });
});
