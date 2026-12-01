/**
 * The closed threads of a project with the artifacts their conversations published, for
 * `GET /api/sessions/:id/closed-threads`. A thread is closed once its file names `merged` or `abandoned`; its
 * conversation file is read only at `<store>/<projectSlug(worktree)>/<session>.jsonl`, never searched for elsewhere in
 * the store, and its artifacts count only when the file proves it belongs to the thread: the first entry with a `cwd`
 * names the thread's worktree or a directory under it. Only that entry and the artifact lines are parsed. Results of
 * whole reads are kept per file until the file changes, one read of a file at a time; the committer time of a merged
 * commit is kept forever. It writes nothing and runs git only through the runner it is given.
 * Pull requests (`closed-thread-prs.ts`) and a kept archive (`closed-threads-archive.ts`) plug in through
 * {@link ClosedThreadsOptions}; pull request links are read only after a whole read proved the file, so they share that
 * proof, and the archive gets every fresh reading and answers with the one to serve. {@link ClosedThreads.archive}
 * feeds the archive from a read of the project's thread files, with no request, one project and one file at a time.
 * Without them the lists are empty and a thread without a conversation file has no history.
 */
import { open as openForRead, stat } from 'node:fs/promises';
import path from 'node:path';
import type { SessionArtifact, SessionPullRequest } from '@rarog/shared';
import { CLOSED_THREADS_MAX, type ClosedThread, type ClosedThreadsResponse } from '@rarog/shared/rest';
import { defaultStoreRoot, projectSlug } from '../cli-store.ts';
import { areaDiskOf, inExcludedOnDisk, inWorkAreaOnDisk } from '../config/work-area.ts';
import { DIRECT_DISK, type WorkAreaDisk } from '../folder-gate/disk.ts';
import type { GitArgsRunner } from '../git-status.ts';
import {
  type PullRequestLinks, type ScannedFile, createArtifactsTracker, emptyCarry, scanMainFileBefore, takeLines,
} from '../herdr/background/index.ts';
import { parseJsonlEntry } from '../herdr/jsonl-pending.ts';
import { ProjectRoots } from '../project-root.ts';
import { type ThreadFile, isClosed, readProjectThreads } from './thread-file.ts';

/** Longest store directory name read as is; Claude Code shortens a longer one and adds a hash we do not compute. */
export const STORE_SLUG_MAX = 200;
/** Conversation files whose whole-read result is kept; the oldest kept one goes first. */
const READS_KEPT_MAX = 400;
/** Git reads of merge times at once, on the first request for a project. */
const GIT_READS_AT_ONCE = 4;
/** How far into a conversation file the first entry with a `cwd` is looked for; past it the file proves nothing. */
export const CWD_PROOF_MAX_BYTES = 8 * 1024 * 1024;
/** One piece of the look for the `cwd`. */
const CWD_PROOF_CHUNK_BYTES = 64 * 1024;
/** Times a request waits for another read of the same file before it gives up with a `partial` answer. */
const READ_WAITS_MAX = 3;

/** Closed threads of one project the archive keeps at most: the newest closes. */
export const ARCHIVED_THREADS_MAX = 200;

/**
 * What a closed thread's conversation gave: its history, its artifacts and the pull request links of the file, absent
 * when they were not read (no pull request source, or a read that never proved the file).
 */
export interface ThreadReading {
  readonly history: ClosedThread['history'];
  readonly artifacts: readonly SessionArtifact[];
  readonly links?: PullRequestLinks;
}

/** A closed thread as the sources of its lists see it. */
export interface ClosedThreadSource {
  readonly main: string;
  readonly thread: ThreadFile;
  /** The exact path of its conversation file, or `null` when its store directory name cannot be known. */
  readonly transcript: string | null;
  /** The moment it closed, `null` when unknown. */
  readonly closedAt: string | null;
}

/** The pull request links of one conversation file, `complete` = the file was read to its end. */
export interface ClosedThreadLinksRead {
  readonly links: PullRequestLinks;
  readonly complete: boolean;
}

/** The visible pull requests of a thread's links; `pending` = one may still join the list once GitHub answers. */
export interface ClosedThreadPullRequestsShown {
  readonly pullRequests: readonly SessionPullRequest[];
  readonly pending: boolean;
}

/** The pull requests of a closed thread. */
export interface ClosedThreadPullRequests {
  /** The links of its conversation file; asked only for a file proven to be the thread's. Tells nobody. */
  links(source: ClosedThreadSource): Promise<ClosedThreadLinksRead>;
  /** The visible ones of `links` with their state; the PR status tracker hears the links under the thread's key. */
  present(source: ClosedThreadSource, links: PullRequestLinks): ClosedThreadPullRequestsShown;
}

/** A kept archive of closed threads: gets each fresh reading and answers with the reading to serve. */
export interface ClosedThreadsArchive {
  settle(source: ClosedThreadSource, fresh: ThreadReading): ThreadReading;
}

/** The conversation file calls: metadata and the open of the whole-file read. */
export interface TranscriptIo {
  /** Size and modification time of a regular file; `null` when there is none at the path. */
  stat(file: string): Promise<{ readonly size: number; readonly mtimeMs: number } | null>;
  /** Open for the read; `fs.open` for reading when absent. */
  readonly open?: (file: string) => Promise<ScannedFile>;
}

export interface ClosedThreadsOptions {
  /** The Claude Code conversation store; `~/.claude/projects` when absent. */
  readonly storeRoot?: string;
  readonly io?: TranscriptIo;
  /** Ceiling of a whole-file read; the scanner's own when absent. A larger file gives `partial`. */
  readonly scanMaxBytes?: number;
  readonly pullRequests?: ClosedThreadPullRequests;
  readonly archive?: ClosedThreadsArchive;
}

/** What a project read needs: the git runner for merge times and the work-area disk for the thread files. */
export interface ClosedThreadsProjectPort {
  readonly run: GitArgsRunner;
  readonly disk?: WorkAreaDisk;
}

/** What a session read needs from the manager; the branch diff port carries all of it. */
export interface ClosedThreadsSessionPort extends ClosedThreadsProjectPort {
  /** The session with this id; an unknown id throws the manager's 404. */
  require(id: string): { readonly cwd: string };
  readonly config: { readonly demo: boolean };
  /** The work area (`RAROG_HERDR_ROOTS`) and home: a main checkout outside it has no closed threads to show. */
  readonly roots: readonly string[];
  readonly home: string;
}

const FILE_IO: TranscriptIo = {
  async stat(file) {
    try {
      const found = await stat(file);
      return found.isFile() ? { size: found.size, mtimeMs: found.mtimeMs } : null;
    } catch {
      return null;
    }
  },
};

const EMPTY: ThreadReading = { history: 'none', artifacts: [] };
const CUT_SHORT: ThreadReading = { history: 'partial', artifacts: [] };

/** The conversation file of a thread at its exact address; `null` past {@link STORE_SLUG_MAX}. */
export function threadTranscriptPath(storeRoot: string, thread: Pick<ThreadFile, 'worktree' | 'session'>):
string | null {
  const slug = projectSlug(thread.worktree);
  return slug.length > STORE_SLUG_MAX ? null : path.join(storeRoot, slug, `${thread.session}.jsonl`);
}

/** The ISO moment of a committer date as git prints it (`%cI`), or `null`. */
function isoOf(text: string): string | null {
  const time = Date.parse(text.trim());
  return Number.isNaN(time) ? null : new Date(time).toISOString();
}

/** Newest close first; unknown times last; equal times by name, so the order does not depend on the directory. */
function newestClosedFirst(
  a: { readonly at: string | null; readonly thread: ThreadFile }, b: { readonly at: string | null; readonly thread: ThreadFile },
): number {
  const ta = a.at === null ? -Infinity : Date.parse(a.at);
  const tb = b.at === null ? -Infinity : Date.parse(b.at);
  if (ta !== tb) return tb > ta ? 1 : -1;
  return a.thread.name < b.thread.name ? -1 : a.thread.name > b.thread.name ? 1 : 0;
}

export class ClosedThreads {
  readonly #storeRoot: string;
  readonly #io: TranscriptIo;
  readonly #scanMaxBytes: number | undefined;
  readonly #pullRequests: ClosedThreadPullRequests | undefined;
  readonly #archive: ClosedThreadsArchive | undefined;
  /** Whole-read results by file, with the size and time of the file they read. */
  readonly #reads = new Map<string, KeptRead>();
  /** The read in flight per file: one at a time, and a request for the same file waits for it. */
  readonly #inFlight = new Map<string, Promise<KeptRead | null>>();
  /** Committer times of merged commits by main checkout and SHA. */
  readonly #mergedAt = new Map<string, string>();
  /** Projects waiting for an archive pass, with the thread files of their last read. */
  readonly #queued = new Map<string, { readonly threads: readonly ThreadFile[]; readonly run: GitArgsRunner }>();
  /** The archive pass in flight, `null` while the queue is empty. */
  #archiving: Promise<void> | null = null;

  constructor(opts: ClosedThreadsOptions = {}) {
    this.#storeRoot = opts.storeRoot ?? defaultStoreRoot();
    this.#io = opts.io ?? FILE_IO;
    this.#scanMaxBytes = opts.scanMaxBytes;
    this.#pullRequests = opts.pullRequests;
    this.#archive = opts.archive;
  }

  /**
   * The closed threads of the project session `id` belongs to: the project root of a worktree session, else the
   * session directory itself. The demo and a main checkout outside the work area have none; the demo reads no disk.
   */
  async forSession(id: string, port: ClosedThreadsSessionPort): Promise<ClosedThreadsResponse> {
    const session = port.require(id);
    if (port.config.demo) return { threads: [] };
    const disk = port.disk ?? DIRECT_DISK;
    const main = await mainCheckoutOf(session.cwd, port, disk);
    if (!inArea(main, port, disk)) return { threads: [] };
    return this.forProject(main, port);
  }

  /** The closed threads of the project in `main`, newest close first, at most {@link CLOSED_THREADS_MAX}. */
  async forProject(main: string, port: ClosedThreadsProjectPort): Promise<ClosedThreadsResponse> {
    const read = await readProjectThreads(main, port.disk ?? DIRECT_DISK);
    if (!read.ok) return { threads: [] };
    const closed = read.threads.filter(isClosed);
    const timed = await this.#closedTimes(main, closed, port.run);
    const shown = timed.sort(newestClosedFirst).slice(0, CLOSED_THREADS_MAX);
    let pending = false;
    const threads = await Promise.all(shown.map(async ({ thread, at }): Promise<ClosedThread> => {
      const source = this.#sourceOf(main, thread, at);
      const reading = await this.#settled(source);
      // Links reach the tracker only from a whole read that proved the file, or from an archive entry written by one.
      const prs = this.#pullRequests !== undefined && reading.links !== undefined
        ? this.#pullRequests.present(source, reading.links) : null;
      if (prs?.pending === true) pending = true;
      return {
        name: thread.name,
        state: thread.merged !== null ? 'merged' : 'abandoned',
        ...(at === null ? {} : { closedAt: at }),
        history: reading.history,
        artifacts: [...reading.artifacts],
        pullRequests: [...(prs?.pullRequests ?? [])],
      };
    }));
    return pending ? { threads, pullRequestsPending: true } : { threads };
  }

  /**
   * Feeds the archive from a read of the project's thread files, with no request: every closed thread among the
   * newest {@link ARCHIVED_THREADS_MAX} closes is read and settled, its pull request links read but shown to nobody.
   * Projects wait in a queue and go one at a time, their threads one after another; a project read again while it
   * waits takes the newer thread files. Without an archive it does nothing.
   */
  archive(main: string, threads: readonly ThreadFile[], run: GitArgsRunner): void {
    if (this.#archive === undefined) return;
    this.#queued.delete(main);
    this.#queued.set(main, { threads, run });
    this.#archiving ??= this.#drainQueue().finally(() => { this.#archiving = null; });
  }

  async #drainQueue(): Promise<void> {
    for (let next = this.#queued.entries().next(); next.done !== true; next = this.#queued.entries().next()) {
      const [main, { threads, run }] = next.value;
      this.#queued.delete(main);
      try {
        const closed = threads.filter(isClosed);
        const timed = await this.#closedTimes(main, closed, run);
        for (const { thread, at } of timed.sort(newestClosedFirst).slice(0, ARCHIVED_THREADS_MAX)) await this.#settled(this.#sourceOf(main, thread, at));
      } catch {
        // The project stays as the archive had it; its next read tries again.
      }
    }
  }

  #sourceOf(main: string, thread: ThreadFile, closedAt: string | null): ClosedThreadSource {
    return { main, thread, transcript: threadTranscriptPath(this.#storeRoot, thread), closedAt };
  }

  /** The fresh reading of a thread settled with the archive: what the route serves. */
  async #settled(source: ClosedThreadSource): Promise<ThreadReading> {
    const fresh = await this.#fresh(source);
    return this.#archive?.settle(source, fresh) ?? fresh;
  }

  /**
   * The artifacts of the thread's file and, once a whole read proved the file, its pull request links. Links not read
   * to the end, also of a file gone before the PR reader opened it, make the reading `partial`, so the archive never
   * keeps them as a whole history.
   */
  async #fresh(source: ClosedThreadSource): Promise<ThreadReading> {
    const scanned = source.transcript === null ? EMPTY : await this.#reading(source.transcript, source.thread.worktree);
    if (scanned.history !== 'full' || this.#pullRequests === undefined) return scanned;
    const { links, complete } = await this.#pullRequests.links(source);
    return { history: complete ? 'full' : 'partial', artifacts: scanned.artifacts, links };
  }

  /** Each closed thread with the moment it closed, `null` when unknown; git runs a few at a time. */
  async #closedTimes(
    main: string, closed: readonly ThreadFile[], run: GitArgsRunner,
  ): Promise<{ thread: ThreadFile; at: string | null }[]> {
    const out: { thread: ThreadFile; at: string | null }[] = [];
    let next = 0;
    const worker = async (): Promise<void> => {
      while (next < closed.length) {
        const thread = closed[next];
        next += 1;
        if (thread === undefined) continue;
        out.push({ thread, at: thread.merged !== null ? await this.#mergeTime(main, thread.merged, run) : thread.abandoned });
      }
    };
    await Promise.all(Array.from({ length: Math.min(GIT_READS_AT_ONCE, closed.length) }, worker));
    return out;
  }

  /** The committer time of a merged commit, read once per SHA; a failed read is not kept. */
  async #mergeTime(main: string, sha: string, run: GitArgsRunner): Promise<string | null> {
    const key = `${main}\0${sha}`;
    const known = this.#mergedAt.get(key);
    if (known !== undefined) return known;
    let at: string | null = null;
    try {
      const result = await run({ sub: 'log', rest: ['-1', '--format=%cI', sha, '--'] }, main);
      at = result.ok && result.capped !== true ? isoOf(result.stdout) : null;
    } catch {
      at = null;
    }
    if (at !== null) this.#mergedAt.set(key, at);
    return at;
  }

  /**
   * The artifacts of one conversation file for the thread in `worktree`: the kept result while the file is unchanged,
   * else one read. A read of the same file in flight is waited for and the file looked at again, so two reads of one
   * file never run at once and an older read never replaces a newer one.
   */
  async #reading(file: string, worktree: string): Promise<ThreadReading> {
    for (let waits = 0; ; waits += 1) {
      const meta = await this.#io.stat(file);
      if (meta === null) return EMPTY;
      const signature = `${String(meta.size)}:${String(meta.mtimeMs)}`;
      const kept = this.#reads.get(file);
      if (kept?.signature === signature && (kept.artifacts !== null || !belongsTo(kept.cwd, worktree))) {
        return readingOf(kept, worktree);
      }
      const running = this.#inFlight.get(file);
      if (running !== undefined) {
        if (waits >= READ_WAITS_MAX) return CUT_SHORT;
        await running;
        continue;
      }
      const read = this.#read(file, meta.size, signature, worktree);
      this.#inFlight.set(file, read);
      let result: KeptRead | null;
      try {
        result = await read;
      } finally {
        this.#inFlight.delete(file);
      }
      if (result === null) return CUT_SHORT;
      this.#keep(file, result);
      return readingOf(result, worktree);
    }
  }

  /**
   * One read of a file: the `cwd` of its first entry that has one, then, when that proves the thread's worktree, the
   * artifact lines of the whole file through the same descriptor. `null` = the read was cut short.
   */
  async #read(file: string, size: number, signature: string, worktree: string): Promise<KeptRead | null> {
    let handle: ScannedFile;
    try {
      handle = await (this.#io.open ?? ((path: string) => openForRead(path, 'r')))(file);
    } catch {
      return null;
    }
    let cwd: string | null;
    try {
      cwd = await firstCwd(handle, size);
    } catch {
      await handle.close().catch(() => undefined);
      return null;
    }
    if (!belongsTo(cwd, worktree)) {
      await handle.close().catch(() => undefined);
      return { signature, cwd, artifacts: null };
    }
    const artifacts = createArtifactsTracker();
    // The scanner closes the file it opened; one it never opened (over its ceiling) is closed here.
    let taken = false;
    const result = await scanMainFileBefore({
      path: file, windowStart: size, windowEnd: size, artifacts,
      open: () => { taken = true; return Promise.resolve(handle); },
      ...(this.#scanMaxBytes === undefined ? {} : { maxBytes: this.#scanMaxBytes }),
    });
    if (!taken) await handle.close().catch(() => undefined);
    return result.outcome === 'done' ? { signature, cwd, artifacts: artifacts.artifacts } : null;
  }

  #keep(file: string, read: KeptRead): void {
    this.#reads.delete(file);
    this.#reads.set(file, read);
    if (this.#reads.size > READS_KEPT_MAX) {
      const [oldest] = this.#reads.keys();
      if (oldest !== undefined) this.#reads.delete(oldest);
    }
  }
}

/**
 * A whole read of a conversation file: the size and time it read, the `cwd` of its first entry with one (`null` =
 * none), and its artifacts, `null` when the read stopped at a `cwd` that proved another thread's worktree.
 */
interface KeptRead {
  readonly signature: string;
  readonly cwd: string | null;
  readonly artifacts: readonly SessionArtifact[] | null;
}

/** A transcript belongs to a thread when its `cwd` is the thread's worktree or a directory under it. */
function belongsTo(cwd: string | null, worktree: string): boolean {
  return cwd !== null && (cwd === worktree || cwd.startsWith(`${worktree}${path.sep}`));
}

/** What a kept read gives the thread in `worktree`: its artifacts, or no history when it is not the thread's file. */
function readingOf(read: KeptRead, worktree: string): ThreadReading {
  return read.artifacts !== null && belongsTo(read.cwd, worktree)
    ? { history: 'full', artifacts: read.artifacts } : EMPTY;
}

/**
 * The `cwd` of the first entry that has one, within the first {@link CWD_PROOF_MAX_BYTES} of the file; only lines
 * that carry the field name are parsed. `null` when no such entry stands there.
 */
async function firstCwd(handle: ScannedFile, size: number): Promise<string | null> {
  const end = Math.min(size, CWD_PROOF_MAX_BYTES);
  const carry = emptyCarry();
  const buffer = Buffer.allocUnsafe(Math.max(1, Math.min(CWD_PROOF_CHUNK_BYTES, end)));
  for (let from = 0; from < end;) {
    const { bytesRead } = await handle.read(buffer, 0, Math.min(buffer.length, end - from), from);
    if (bytesRead === 0) return null;
    from += bytesRead;
    for (const line of takeLines(carry, buffer.subarray(0, bytesRead), CWD_PROOF_MAX_BYTES)) {
      if (!line.toString('latin1').includes('"cwd"')) continue;
      const entry = parseJsonlEntry(line.toString('utf8'));
      if (typeof entry !== 'object' || entry === null || Array.isArray(entry)) continue;
      const cwd = (entry as Record<string, unknown>)['cwd'];
      if (typeof cwd === 'string' && cwd !== '') return cwd;
    }
  }
  return null;
}

/**
 * The main checkout a session in `cwd` counts for, read now: the project root of a worktree session, else the real
 * path of `cwd` (a coordinator sits in the main checkout itself), as the coordination summaries count it.
 */
async function mainCheckoutOf(cwd: string, port: ClosedThreadsSessionPort, disk: WorkAreaDisk): Promise<string> {
  const root = await new ProjectRoots({ roots: port.roots, home: port.home, disk, changed: () => {} }).read(cwd);
  if (root !== undefined) return root;
  try {
    return disk.sync('realpath', { path: cwd });
  } catch {
    return path.resolve(cwd);
  }
}

function inArea(main: string, port: ClosedThreadsSessionPort, disk: WorkAreaDisk): boolean {
  try {
    const area = areaDiskOf(disk);
    return !inExcludedOnDisk(main, port.roots, port.home, area) && inWorkAreaOnDisk(main, port.roots, port.home, area);
  } catch {
    return false;
  }
}
