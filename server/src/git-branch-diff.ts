/**
 * Branch diff of a coordinator's thread: the files and commits its branch adds past the merge base with the branch of
 * the project's main checkout, and one file's patch, read between two commits pinned once per request (boundary:
 * `docs/security-model.md`, "Git reads"). Collectors only: the session gate, the routes and the log line live
 * elsewhere, and nothing here reads the working tree.
 */
import { DIFF_BAD_PATH_ERROR, DIFF_FILE_NOT_FOUND_ERROR, DIFF_GIT_FAILED_ERROR } from '@rarog/shared';
import type { DiffFilePatch, DiffListEntry, GitCommit } from '@rarog/shared';
import type { BranchDiffFileList } from '@rarog/shared/rest';
import {
  DiffError, MAX_DIFF_FILE_PATCH_BYTES, MAX_DIFF_LIST_FILES, parseNameStatusZ, validateDiffPath,
} from './git-diff.ts';
import type { NameStatusEntry } from './git-diff.ts';
import { GIT_LOG_FORMAT, NO_EXT_DIFF, RELATIVE, clampPatch, parseGitLog, parseNumstatZ } from './git-status.ts';
import type { GitArgsResult, GitArgsRunner, GitCommand, NumstatCounts } from './git-status.ts';

/** Most commits a list carries, the newest ones; the list of files has its own cap (`MAX_DIFF_LIST_FILES`). */
export const MAX_BRANCH_DIFF_COMMITS = 500;

/** The session a branch diff reads: its directory and the main checkout of its worktree (no value = none known). */
export interface BranchDiffTarget {
  readonly cwd: string;
  readonly projectRoot?: string | undefined;
}

/**
 * Why a session has no branch diff, apart from the refusals the diff routes share ({@link DiffError}):
 * - `no-project-root`: no main checkout is known for the session, so it is not a thread of a project;
 * - `no-base`: the main checkout is on no branch (a detached `HEAD`), or the session's branch shares no commit with it.
 */
export type BranchDiffRefusal = 'no-project-root' | 'no-base';

/** A branch diff, or why the session has none. Git failures and bad paths throw {@link DiffError} instead. */
export type BranchDiffAnswer<T> =
  | { readonly ok: true; readonly value: T }
  | { readonly ok: false; readonly refusal: BranchDiffRefusal };

export interface CollectBranchDiffListOptions {
  /** Git runner, with the environment of the process. */
  run: GitArgsRunner;
  /** Runner of the line counts with their own time budget; none = a list without counts. */
  runNumstat?: GitArgsRunner | null;
  /** File cap (default `MAX_DIFF_LIST_FILES`), replaced in tests. */
  maxFiles?: number;
  /** Commit cap (default {@link MAX_BRANCH_DIFF_COMMITS}), replaced in tests. */
  maxCommits?: number;
}

export interface CollectBranchDiffFileOptions {
  /** Git runner, with the environment of the process. */
  run: GitArgsRunner;
  /** Patch cap (default `MAX_DIFF_FILE_PATCH_BYTES`), replaced in tests. */
  maxPatchBytes?: number;
}

/** The range of one request: the short name of the base branch and two full SHAs. */
interface BranchRange {
  readonly branch: string;
  readonly base: string;
  readonly head: string;
}

const BRANCH_REF = 'refs/heads/';
const FULL_SHA = /^[0-9a-f]{40}$/u;
const NO_PROJECT_ROOT: BranchDiffAnswer<never> = { ok: false, refusal: 'no-project-root' };
const NO_BASE: BranchDiffAnswer<never> = { ok: false, refusal: 'no-base' };

/** Run in the main checkout: the full name of the branch `HEAD` is on, or `HEAD` when it is detached. */
function baseBranchArgs(): GitCommand {
  return { sub: 'rev-parse', rest: ['--symbolic-full-name', 'HEAD'] };
}

/**
 * Run in the session directory: its head, then for `<base>...HEAD` the two tips and every merge base with a leading
 * `^`. No such line means the two share no commit.
 */
function rangeArgs(baseRef: string): GitCommand {
  return { sub: 'rev-parse', rest: ['HEAD^{commit}', `${baseRef}...HEAD`] };
}

function nameStatusArgs(range: BranchRange): GitCommand {
  return { sub: 'diff', rest: [NO_EXT_DIFF, RELATIVE, '--name-status', '-z', range.base, range.head] };
}

function numstatArgs(range: BranchRange): GitCommand {
  return { sub: 'diff', rest: [NO_EXT_DIFF, RELATIVE, '--numstat', '-z', range.base, range.head] };
}

function logArgs(range: BranchRange, max: number): GitCommand {
  return {
    sub: 'log', rest: [`--format=${GIT_LOG_FORMAT}`, `--max-count=${String(max)}`, `${range.base}..${range.head}`],
  };
}

/**
 * One path exactly, in both trees: `:(literal)` makes `docs/*.md` a path, not a pattern, and the excluded `<path>/`
 * keeps out the files under the same name when a file became a directory or a directory a file, which a pathspec
 * matches as well. The magic stands per pathspec, so the command has no global `--literal-pathspecs`, which would
 * turn it off.
 */
function exactPathspec(path: string): string[] {
  return [`:(literal)${path}`, `:(exclude,literal)${path}/`];
}

/** `origin` is the source of a rename. */
function patchArgs(range: BranchRange, path: string, origin: string | undefined): GitCommand {
  return {
    sub: 'diff',
    rest: [
      NO_EXT_DIFF, RELATIVE, range.base, range.head, '--',
      ...exactPathspec(path), ...(origin === undefined ? [] : exactPathspec(origin)),
    ],
  };
}

/** A runner that does not throw: an exception, also a synchronous one, is a process that did not start. */
async function runGit(run: GitArgsRunner, command: GitCommand, cwd: string): Promise<GitArgsResult> {
  try {
    return await run(command, cwd);
  } catch {
    return { ok: false, stdout: '', spawnFailed: 'UNKNOWN' };
  }
}

/**
 * The output of a command that must succeed. Every command here reads commits that exist (the range is pinned), so a
 * refusal is as much a failure as a timeout: an empty list would pass for a branch without changes.
 */
function answered(result: GitArgsResult): GitArgsResult {
  if (!result.ok) throw new DiffError(DIFF_GIT_FAILED_ERROR);
  return result;
}

/**
 * The range of this request, or why there is none. The branch comes from the main checkout, the head and the merge base
 * from the session directory. Several merge bases (criss-cross merges): the first one git prints, the one
 * `git diff <a>...<b>` takes.
 */
async function resolveRange(cwd: string, projectRoot: string, run: GitArgsRunner): Promise<BranchRange | 'no-base'> {
  const ref = answered(await runGit(run, baseBranchArgs(), projectRoot)).stdout.trim();
  const branch = ref.startsWith(BRANCH_REF) ? ref.slice(BRANCH_REF.length) : '';
  if (branch === '' || /\s/u.test(branch)) return 'no-base';
  const lines = answered(await runGit(run, rangeArgs(ref), cwd)).stdout.split('\n').filter((line) => line !== '');
  const [head, ...rest] = lines;
  const tips = rest.filter((line) => !line.startsWith('^'));
  const bases = rest.filter((line) => line.startsWith('^')).map((line) => line.slice(1));
  // Output of another shape (a SHA-256 repository, an unreadable line) cannot be pinned: no list rather than a guess.
  if (head === undefined || tips.length !== 2 || ![head, ...tips, ...bases].every((sha) => FULL_SHA.test(sha))) {
    throw new DiffError(DIFF_GIT_FAILED_ERROR);
  }
  const base = bases[0];
  return base === undefined ? 'no-base' : { branch, base, head };
}

/** Line counts, or none: past their budget or on a failure the list goes without them, as the session list does. */
async function readCounts(
  cwd: string, range: BranchRange, run: GitArgsRunner | null,
): Promise<Map<string, NumstatCounts>> {
  if (run === null) return new Map();
  const result = await runGit(run, numstatArgs(range), cwd);
  return result.ok ? parseNumstatZ(result.stdout) : new Map();
}

/** `git log` lines in `GIT_LOG_FORMAT`, newest first; a line cut by the read cap is dropped. */
function parseCommits(result: GitArgsResult): GitCommit[] {
  const lines = result.stdout.split('\n');
  if (result.capped === true) lines.pop();
  return lines.map((line) => (line === '' ? null : parseGitLog(line))).filter((commit) => commit !== null);
}

/**
 * The files and commits of the session's branch past its merge base with the branch of the main checkout, in git's
 * order, with the head they show. Only committed content: work the thread has not committed is in the session diff.
 *
 * @throws DiffError `git-failed` when git did not answer or refused a read.
 */
export async function collectBranchDiffList(
  target: BranchDiffTarget, opts: CollectBranchDiffListOptions,
): Promise<BranchDiffAnswer<BranchDiffFileList>> {
  const projectRoot = target.projectRoot;
  if (projectRoot === undefined || projectRoot === '') return NO_PROJECT_ROOT;
  const range = await resolveRange(target.cwd, projectRoot, opts.run);
  if (range === 'no-base') return NO_BASE;
  const [names, counts, log] = await Promise.all([
    runGit(opts.run, nameStatusArgs(range), target.cwd),
    readCounts(target.cwd, range, opts.runNumstat ?? null),
    runGit(opts.run, logArgs(range, opts.maxCommits ?? MAX_BRANCH_DIFF_COMMITS), target.cwd),
  ]);
  const listed = answered(names);
  const commits = parseCommits(answered(log));
  const max = opts.maxFiles ?? MAX_DIFF_LIST_FILES;
  const files: DiffListEntry[] = [];
  let truncated = listed.capped === true;
  for (const [path, entry] of parseNameStatusZ(listed.stdout)) {
    if (files.length >= max) { truncated = true; break; }
    files.push({ path, status: entry.status, ...counts.get(path) });
  }
  return { ok: true, value: { files, truncated, commits, base: { branch: range.branch }, head: range.head } };
}

/**
 * The source of a rename for the pathspec, or `undefined` when another entry of the list is that path, whose block the
 * patch would then carry, or lies under it, where the name became a directory on the branch. Without the source the
 * file shows as new in full.
 */
function originToInclude(
  path: string, entry: NameStatusEntry, listed: Map<string, NameStatusEntry>, partial: boolean,
): string | undefined {
  const origin = entry.origin;
  if (origin === undefined || partial) return undefined;
  const under = `${origin}/`;
  for (const other of listed.keys()) {
    if (other !== path && (other === origin || other.startsWith(under))) return undefined;
  }
  return origin;
}

/**
 * The patch of one file of the branch diff.
 *
 * Order: the shape check (`bad-path`), then the range and the list of this request, then the patch between the same two
 * commits.
 *
 * @throws DiffError `bad-path`: the path failed the shape check;
 *         `diff-file-not-found`: the path is not on the list of the current range (the branch moved, the file is not
 *         changed on the branch, only main or the working tree changed it);
 *         `git-failed`: git did not answer or refused, or a list cut by the read cap cannot tell the path is not on it.
 */
export async function collectBranchDiffFile(
  target: BranchDiffTarget, rawPath: string, opts: CollectBranchDiffFileOptions,
): Promise<BranchDiffAnswer<DiffFilePatch>> {
  const projectRoot = target.projectRoot;
  if (projectRoot === undefined || projectRoot === '') return NO_PROJECT_ROOT;
  const path = validateDiffPath(rawPath);
  if (path === null) throw new DiffError(DIFF_BAD_PATH_ERROR);
  const range = await resolveRange(target.cwd, projectRoot, opts.run);
  if (range === 'no-base') return NO_BASE;
  const names = answered(await runGit(opts.run, nameStatusArgs(range), target.cwd));
  const partial = names.capped === true;
  const listed = parseNameStatusZ(names.stdout);
  const entry = listed.get(path);
  if (entry === undefined) throw new DiffError(partial ? DIFF_GIT_FAILED_ERROR : DIFF_FILE_NOT_FOUND_ERROR);
  const result = answered(await runGit(
    opts.run, patchArgs(range, path, originToInclude(path, entry, listed, partial)), target.cwd,
  ));
  const capped = result.capped === true;
  // A prefix cut by the read cap ends in half a line, which goes, as in `clampPatch`.
  const cut = capped ? result.stdout.lastIndexOf('\n') : -1;
  const patch = cut === -1 ? result.stdout : result.stdout.slice(0, cut + 1);
  if (patch === '' && !capped) throw new DiffError(DIFF_FILE_NOT_FOUND_ERROR);
  const clamped = clampPatch(patch, opts.maxPatchBytes ?? MAX_DIFF_FILE_PATCH_BYTES);
  return { ok: true, value: { path, patch: clamped.patch, truncated: clamped.truncated || capped } };
}
