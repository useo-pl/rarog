/**
 * Git facts of a thread, read with the server's git runner (`git-status.ts`): the head of the thread branch, whether
 * the thread's worktree is clean, and the commits and files of the branch against the branch of the main checkout.
 * {@link ThreadGitFacts} keeps the last facts per thread session and reads them again when asked: at the build of a
 * summary and on an event of the thread's session, because a write in the worktree that moves neither `HEAD` nor the
 * index is not seen by the git watcher. It runs no git command that writes.
 */
import path from 'node:path';
import { DIRECT_DISK } from '../folder-gate/disk.ts';
import { type GitArgsResult, type GitArgsRunner, parseGitStatusV2 } from '../git-status.ts';
import type { ThreadDisk, ThreadFile } from './thread-file.ts';

/**
 * `head`: the full SHA of `refs/heads/<branch>`. `clean`: the worktree has no uncommitted or untracked change.
 * `commits` and `files`: the branch past the main checkout's `HEAD`, and the files it changes against their merge
 * base (both 0 once the branch is on that branch). `null` is "unknown" (no branch, no worktree, a failed read), and
 * an unknown worktree is never taken for a clean one.
 */
export interface ThreadGit {
  readonly head: string | null;
  readonly clean: boolean | null;
  readonly commits: number | null;
  readonly files: number | null;
}

/** What the facts need of a thread file. */
export type ThreadGitTarget = Pick<ThreadFile, 'branch' | 'worktree'>;

const SHA_LINE = /^[0-9a-f]{40}$/;

const output = (result: GitArgsResult): string | null => (result.ok && result.capped !== true ? result.stdout : null);

async function branchHead(run: GitArgsRunner, main: string, branch: string): Promise<string | null> {
  const command = { sub: 'rev-parse', rest: ['--verify', '--quiet', `refs/heads/${branch}^{commit}`] } as const;
  const out = output(await run(command, main));
  const sha = out?.trim() ?? '';
  return SHA_LINE.test(sha) ? sha : null;
}

/**
 * Whether the thread's worktree is clean. The runner binds a read to the nearest directory up with `.git`, so a
 * worktree directory without its own `.git` file would report the main checkout: the worktree must have a `.git`
 * file and stand on the thread branch, otherwise the answer is unknown.
 */
async function worktreeClean(
  run: GitArgsRunner, disk: ThreadDisk, thread: ThreadGitTarget,
): Promise<boolean | null> {
  try {
    if (!(await disk.call('lstat', { path: path.join(thread.worktree, '.git') })).isFile()) return null;
  } catch {
    return null;
  }
  const command = { sub: 'status', rest: ['--porcelain=v2', '--branch', '--untracked-files=all'] } as const;
  const out = output(await run(command, thread.worktree));
  if (out === null) return null;
  const status = parseGitStatusV2(out);
  return status.branch === thread.branch ? status.dirtyCount === 0 : null;
}

async function counts(
  run: GitArgsRunner, main: string, head: string,
): Promise<{ commits: number | null; files: number | null }> {
  const [log, diff] = await Promise.all([
    run({ sub: 'log', rest: ['--format=%H', `HEAD..${head}`, '--'] }, main),
    run({ sub: 'diff', rest: ['--name-only', '-z', `HEAD...${head}`, '--'] }, main),
  ]);
  const commits = output(log)?.split('\n').filter((line) => SHA_LINE.test(line)).length ?? null;
  const files = output(diff)?.split('\0').filter(Boolean).length ?? null;
  return { commits, files };
}

/** The facts of one thread of the project in `main` (its main checkout). */
export async function readThreadGit(
  run: GitArgsRunner, main: string, thread: ThreadGitTarget, disk: ThreadDisk = DIRECT_DISK,
): Promise<ThreadGit> {
  const [head, clean] = await Promise.all([branchHead(run, main, thread.branch), worktreeClean(run, disk, thread)]);
  if (head === null) return { head: null, clean, commits: null, files: null };
  return { head, clean, ...(await counts(run, main, head)) };
}

const same = (a: ThreadGit | undefined, b: ThreadGit): boolean =>
  a !== undefined && a.head === b.head && a.clean === b.clean && a.commits === b.commits && a.files === b.files;

interface RunningRead {
  done: Promise<boolean>;
  again: boolean;
  main: string;
  thread: ThreadGitTarget;
}

/**
 * The last facts per thread session. A refresh asked while one runs is run once more after it, on the newest target,
 * since the write that caused it may have come after the running read began. `forget` drops a running read too: its
 * late result writes nothing, so a pane that moved to another conversation never keeps the previous thread's facts.
 */
export class ThreadGitFacts {
  readonly #run: GitArgsRunner;
  readonly #disk: ThreadDisk;
  readonly #facts = new Map<string, ThreadGit>();
  readonly #running = new Map<string, RunningRead>();

  constructor(opts: { readonly run: GitArgsRunner; readonly disk?: ThreadDisk }) {
    this.#run = opts.run;
    this.#disk = opts.disk ?? DIRECT_DISK;
  }

  /** The last facts read for the thread session, without reading. */
  get(session: string): ThreadGit | undefined {
    return this.#facts.get(session);
  }

  /** Reads the facts of the thread session again; true when they changed. */
  refresh(session: string, main: string, thread: ThreadGitTarget): Promise<boolean> {
    const running = this.#running.get(session);
    if (running !== undefined) {
      running.again = true;
      running.main = main;
      running.thread = thread;
      return running.done;
    }
    const entry: RunningRead = { done: Promise.resolve(false), again: false, main, thread };
    entry.done = (async () => {
      let changed = false;
      try {
        do {
          entry.again = false;
          const facts = await readThreadGit(this.#run, entry.main, entry.thread, this.#disk);
          if (this.#running.get(session) !== entry) return false;
          if (!same(this.#facts.get(session), facts)) changed = true;
          this.#facts.set(session, facts);
        } while (entry.again);
      } finally {
        if (this.#running.get(session) === entry) this.#running.delete(session);
      }
      return changed;
    })();
    this.#running.set(session, entry);
    return entry.done;
  }

  forget(session: string): void {
    this.#facts.delete(session);
    this.#running.delete(session);
  }
}
