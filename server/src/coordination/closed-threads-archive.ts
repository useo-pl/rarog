/**
 * The kept archive of closed coordinator threads, `<dataDir>/closed-threads.json`: per project and conversation, what
 * the last whole read of a thread's proven conversation file gave (name, how and when it closed, its artifacts and its
 * pull request links), so the thread keeps its lists once Claude Code deletes the conversation file. It gets every
 * fresh reading of `closed-threads.ts` and answers with the reading to serve: only a `full` reading writes an entry,
 * and a `partial` or `none` one never changes it. No conversation text and no login go in. The file is read once at
 * start; writes are atomic, coalesced and run one after another, and a file deleted meanwhile, also during a write,
 * empties the archive. It reads no conversation file and runs no git.
 */
import { randomBytes } from 'node:crypto';
import { lstatSync } from 'node:fs';
import { mkdir, rename, unlink, writeFile } from 'node:fs/promises';
import { isAbsolute, join } from 'node:path';
import type { SessionArtifact, SessionPullRequest } from '@rarog/shared';
import {
  ARTIFACTS_MAX, LINKED_PULL_REQUESTS_MAX, isArtifactUrl, parsePullRequestUrl,
} from '../herdr/background/index.ts';
import type { PullRequestLinks } from '../herdr/background/index.ts';
import { readRegularFileSync } from '../safe-read.ts';
import { ARCHIVED_THREADS_MAX } from './closed-threads.ts';
import type { ClosedThreadSource, ClosedThreadsArchive, ThreadReading } from './closed-threads.ts';
import { isThreadName } from './thread-file.ts';

/** Archive file name in `dataDir`. */
export const CLOSED_THREADS_ARCHIVE_FILENAME = 'closed-threads.json';

/** File format version; another value reads as an empty archive, which the next write replaces. */
export const CLOSED_THREADS_ARCHIVE_FORMAT = 1;

/**
 * Read cap of the file. A write never goes over it (it drops the oldest closes of all projects until the text fits),
 * so a file the archive wrote always reads back. A project at {@link ARCHIVED_THREADS_MAX} with full lists is a few
 * MiB.
 */
export const CLOSED_THREADS_ARCHIVE_MAX_BYTES = 32 * 1024 * 1024;

/** Longest project path an entry may hold; macOS `PATH_MAX` is 1024, Linux 4096. */
const MAX_PATH_CHARS = 4096;
/** Longest artifact title the session list sends (`ARTIFACT_TITLE_MAX`, in UTF-16 units). */
const TITLE_MAX = 120;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PREFIX = 'closed threads:';
/** Bytes of the file around the projects. */
const HEAD_BYTES = Buffer.byteLength(`{"format":${String(CLOSED_THREADS_ARCHIVE_FORMAT)},"projects":[]}\n`, 'utf8');
/** Bytes of one project around its threads, with its separator. */
const projectBytes = (main: string): number => Buffer.byteLength(`${JSON.stringify({ main })},"threads":[]},`, 'utf8');

/** One kept thread: what its last whole read gave. `links` is `null` while its pull requests were never read. */
export interface ArchivedThread {
  readonly session: string;
  readonly name: string;
  readonly state: 'merged' | 'abandoned';
  readonly closedAt: string | null;
  readonly artifacts: readonly SessionArtifact[];
  readonly links: PullRequestLinks | null;
}

export interface ClosedThreadsArchiveOptions {
  /** Server data directory (`config.dataDir`). */
  readonly dataDir: string;
  /** One line per unreadable file or failed write; no path, no content. */
  readonly log: (line: string) => void;
  /** Read and write cap; {@link CLOSED_THREADS_ARCHIVE_MAX_BYTES} when absent. Tests shrink it. */
  readonly maxBytes?: number;
}

const isTime = (value: unknown): value is string => typeof value === 'string' && !Number.isNaN(Date.parse(value));

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function artifactOf(raw: unknown): SessionArtifact | null {
  if (!isRecord(raw)) return null;
  const { url, title, publishedAt, gone } = raw;
  if (typeof url !== 'string' || !isArtifactUrl(url) || typeof title !== 'string' || title.length > TITLE_MAX) {
    return null;
  }
  if (!isTime(publishedAt) || (gone !== undefined && gone !== true)) return null;
  return gone === true ? { url, title, publishedAt, gone } : { url, title, publishedAt };
}

/** A linked PR as the reader gives it: the address in GitHub's grammar, its parts, and the first link time. */
function linkOf(raw: unknown): SessionPullRequest | null {
  if (!isRecord(raw)) return null;
  const { url, repo, number, createdAt } = raw;
  const parsed = typeof url === 'string' ? parsePullRequestUrl(url) : null;
  if (parsed === null || parsed.repo !== repo || parsed.number !== number || !isTime(createdAt)) return null;
  return { ...parsed, createdAt };
}

function linksOf(raw: unknown): PullRequestLinks | null | undefined {
  if (raw === undefined) return null;
  if (!isRecord(raw) || !Array.isArray(raw['linked']) || raw['linked'].length > LINKED_PULL_REQUESTS_MAX) {
    return undefined;
  }
  const windowStart = raw['windowStart'];
  if (windowStart !== null && !isTime(windowStart)) return undefined;
  const linked: SessionPullRequest[] = [];
  for (const item of raw['linked']) {
    const pr = linkOf(item);
    if (pr === null) return undefined;
    linked.push(pr);
  }
  return { linked, windowStart };
}

/** One thread of the file, or `null` when any field is off (the thread is skipped, the rest of the file stays). */
function threadOf(raw: unknown): ArchivedThread | null {
  if (!isRecord(raw)) return null;
  const { session, name, state, closedAt } = raw;
  if (typeof session !== 'string' || !UUID_RE.test(session) || typeof name !== 'string' || !isThreadName(name)) {
    return null;
  }
  if ((state !== 'merged' && state !== 'abandoned') || (closedAt !== undefined && !isTime(closedAt))) return null;
  const rawArtifacts = raw['artifacts'];
  if (!Array.isArray(rawArtifacts) || rawArtifacts.length > ARTIFACTS_MAX) return null;
  const artifacts: SessionArtifact[] = [];
  for (const item of rawArtifacts) {
    const artifact = artifactOf(item);
    if (artifact === null) return null;
    artifacts.push(artifact);
  }
  const links = linksOf(raw['pullRequestLinks']);
  if (links === undefined) return null;
  return { session, name, state, closedAt: closedAt ?? null, artifacts, links };
}

/** An absolute path without NUL, as a main checkout is stored. */
function isProject(main: unknown): main is string {
  return typeof main === 'string' && main.length <= MAX_PATH_CHARS && isAbsolute(main) && !main.includes('\0');
}

/** File text → projects; `null` = not the archive's file (unparsable, another format, another shape). */
function parseArchive(text: string): Map<string, Map<string, ArchivedThread>> | null {
  let value: unknown;
  try {
    value = JSON.parse(text) as unknown;
  } catch {
    return null;
  }
  if (!isRecord(value) || value['format'] !== CLOSED_THREADS_ARCHIVE_FORMAT || !Array.isArray(value['projects'])) {
    return null;
  }
  const projects = new Map<string, Map<string, ArchivedThread>>();
  for (const item of value['projects']) {
    if (!isRecord(item) || !isProject(item['main']) || !Array.isArray(item['threads'])) continue;
    const threads = projects.get(item['main']) ?? new Map<string, ArchivedThread>();
    for (const raw of item['threads']) {
      const thread = threadOf(raw);
      if (thread !== null && !threads.has(thread.session)) threads.set(thread.session, thread);
    }
    if (threads.size > 0) projects.set(item['main'], capped(threads));
  }
  return projects;
}

/** Newest close first, unknown times last, equal times by name: the order of the route and of the cap. */
function newestFirst(a: ArchivedThread, b: ArchivedThread): number {
  const ta = a.closedAt === null ? -Infinity : Date.parse(a.closedAt);
  const tb = b.closedAt === null ? -Infinity : Date.parse(b.closedAt);
  if (ta !== tb) return tb > ta ? 1 : -1;
  return a.name < b.name ? -1 : a.name > b.name ? 1 : a.session < b.session ? -1 : 1;
}

/** The threads of one project, at most {@link ARCHIVED_THREADS_MAX}, the newest closes. */
function capped(threads: Map<string, ArchivedThread>): Map<string, ArchivedThread> {
  if (threads.size <= ARCHIVED_THREADS_MAX) return threads;
  const kept = [...threads.values()].sort(newestFirst).slice(0, ARCHIVED_THREADS_MAX);
  return new Map(kept.map((thread) => [thread.session, thread]));
}

/** The file form of one thread; `pullRequestLinks` only once they were read. */
function threadJson(thread: ArchivedThread): string {
  return JSON.stringify({
    session: thread.session, name: thread.name, state: thread.state,
    ...(thread.closedAt === null ? {} : { closedAt: thread.closedAt }),
    artifacts: thread.artifacts.map((a) => (a.gone === true
      ? { url: a.url, title: a.title, publishedAt: a.publishedAt, gone: true }
      : { url: a.url, title: a.title, publishedAt: a.publishedAt })),
    ...(thread.links === null ? {} : {
      pullRequestLinks: {
        windowStart: thread.links.windowStart,
        linked: thread.links.linked.map((pr) => ({
          url: pr.url, repo: pr.repo, number: pr.number, createdAt: pr.createdAt,
        })),
      },
    }),
  });
}

/** File system error code for a log line (no path, no content). */
function codeOf(err: unknown): string {
  const code = (err as NodeJS.ErrnoException | undefined)?.code;
  return typeof code === 'string' ? code : 'error';
}

/** What a kept thread gives the route, with the history it is served under. */
function servedOf(thread: ArchivedThread, history: ThreadReading['history']): ThreadReading {
  return {
    history, artifacts: thread.artifacts, ...(thread.links === null ? {} : { links: thread.links }),
  };
}

export class ClosedThreadsArchiveFile implements ClosedThreadsArchive {
  readonly #dataDir: string;
  readonly #file: string;
  readonly #log: (line: string) => void;
  readonly #maxBytes: number;
  /** Main checkout → conversation → kept thread; what the file holds once the queued write lands. */
  readonly #projects: Map<string, Map<string, ArchivedThread>>;
  /** One chain for every write, so a slow write cannot land after a newer one. */
  #chain: Promise<void> = Promise.resolve();
  /** A write waits on the chain and has not started yet; it writes the threads as they are when it starts. */
  #writeQueued = false;
  /** The threads in memory are not on disk yet (a change, or a write that failed). */
  #dirty = false;
  /** The last write failed; a failure is logged once until a write lands again. */
  #failing = false;
  /** The file holds what the archive read at start or last wrote, so a missing file was deleted since. */
  #onDisk = false;
  /** Grows each time a deletion is noticed; a write started before it holds threads the user deleted. */
  #resets = 0;

  constructor(opts: ClosedThreadsArchiveOptions) {
    this.#dataDir = opts.dataDir;
    this.#file = join(opts.dataDir, CLOSED_THREADS_ARCHIVE_FILENAME);
    this.#log = opts.log;
    this.#maxBytes = opts.maxBytes ?? CLOSED_THREADS_ARCHIVE_MAX_BYTES;
    this.#projects = this.#load();
  }

  /**
   * A `full` reading (a whole read of a file proven to be the thread's, its pull request links read to the end or not
   * read at all) becomes the thread's entry, keeping the links of the entry when it read none; a `partial` reading
   * serves the entry's lists, still `partial`; a `none` reading serves them as `full`. Without an entry the fresh
   * reading is served as it is.
   */
  settle(source: ClosedThreadSource, fresh: ThreadReading): ThreadReading {
    this.#noticeDeletion();
    const kept = this.#projects.get(source.main)?.get(source.thread.session);
    let served: ThreadReading;
    if (fresh.history === 'full') {
      const entry: ArchivedThread = {
        session: source.thread.session, name: source.thread.name,
        state: source.thread.merged !== null ? 'merged' : 'abandoned',
        // A merge time that failed to read this time keeps the one read before.
        closedAt: source.closedAt ?? kept?.closedAt ?? null,
        artifacts: fresh.artifacts, links: fresh.links ?? kept?.links ?? null,
      };
      this.#put(source.main, entry, kept);
      served = servedOf(entry, 'full');
    } else {
      served = kept === undefined ? fresh : servedOf(kept, fresh.history === 'partial' ? 'partial' : 'full');
    }
    // Threads a failed write left off the disk go with the next write, also when nothing changed since.
    if (this.#dirty) this.#schedule();
    return served;
  }

  /** The main checkouts the archive holds threads of. */
  projects(): string[] {
    return [...this.#projects.keys()];
  }

  /** Resolves when every write scheduled so far has ended. */
  idle(): Promise<void> {
    return this.#chain;
  }

  /** The file was deleted since the archive read or wrote it: the archive is empty from now on, as after a restart. */
  #noticeDeletion(): void {
    if (!this.#onDisk) return;
    try {
      lstatSync(this.#file);
    } catch (err) {
      if (codeOf(err) !== 'ENOENT') return;
      this.#projects.clear();
      this.#onDisk = false;
      this.#dirty = false;
      this.#resets += 1;
    }
  }

  /** Stores `entry` when it differs from what is kept; a new thread past the cap that would go at once is no change. */
  #put(main: string, entry: ArchivedThread, kept: ArchivedThread | undefined): void {
    if (kept !== undefined && threadJson(kept) === threadJson(entry)) return;
    const threads = new Map(this.#projects.get(main));
    threads.set(entry.session, entry);
    const next = capped(threads);
    if (kept === undefined && !next.has(entry.session)) return;
    this.#projects.set(main, next);
    this.#dirty = true;
  }

  #schedule(): void {
    if (this.#writeQueued) return;
    this.#writeQueued = true;
    this.#chain = this.#chain.then(() => {
      this.#writeQueued = false;
      return this.#write();
    });
  }

  /**
   * The threads as file text, projects in insertion order; while the text would be over the read cap, the oldest
   * close of all projects leaves memory and the text. Sizes are counted with a little room to spare.
   */
  #body(): string {
    const texts = new Map<ArchivedThread, string>();
    let size = HEAD_BYTES;
    for (const [main, threads] of this.#projects) {
      size += projectBytes(main);
      for (const thread of threads.values()) {
        const text = threadJson(thread);
        texts.set(thread, text);
        size += Buffer.byteLength(text, 'utf8') + 1;
      }
    }
    if (size > this.#maxBytes) {
      const oldestFirst = [...this.#projects]
        .flatMap(([main, threads]) => [...threads.values()].map((thread) => ({ main, thread })))
        .sort((a, b) => newestFirst(b.thread, a.thread));
      for (const { main, thread } of oldestFirst) {
        if (size <= this.#maxBytes) break;
        size -= Buffer.byteLength(texts.get(thread) ?? '', 'utf8') + 1;
        const threads = this.#projects.get(main);
        threads?.delete(thread.session);
        if (threads?.size === 0) {
          this.#projects.delete(main);
          size -= projectBytes(main);
        }
      }
    }
    const projects = [...this.#projects].map(([main, threads]) => {
      const list = [...threads.values()].map((thread) => texts.get(thread) ?? threadJson(thread)).join(',');
      return `${JSON.stringify({ main }).slice(0, -1)},"threads":[${list}]}`;
    });
    return `{"format":${String(CLOSED_THREADS_ARCHIVE_FORMAT)},"projects":[${projects.join(',')}]}\n`;
  }

  /**
   * Atomic write of the current threads (temporary file, then `rename`); `0600` in a `0700` directory. A deletion
   * noticed while the write is under way makes its body stale: before the `rename` it leaves only its temporary file
   * to remove, during it the file it renamed goes again. The threads of a reading after the deletion stay dirty for
   * the write queued behind this one.
   */
  async #write(): Promise<void> {
    // A file deleted while this write waited is not brought back from memory.
    this.#noticeDeletion();
    if (!this.#dirty) return;
    this.#dirty = false;
    const resets = this.#resets;
    const body = this.#body();
    const tmp = join(this.#dataDir, `.${CLOSED_THREADS_ARCHIVE_FILENAME}.${randomBytes(6).toString('hex')}.tmp`);
    try {
      await mkdir(this.#dataDir, { recursive: true, mode: 0o700 });
      await writeFile(tmp, body, { encoding: 'utf8', mode: 0o600, flag: 'wx' });
      // No await between this check and the `rename` call: a deletion noticed later is handled after it.
      this.#noticeDeletion();
      if (this.#resets !== resets) {
        await unlink(tmp).catch(() => undefined);
        return;
      }
      await rename(tmp, this.#file);
      if (this.#resets !== resets) {
        await unlink(this.#file).catch(() => undefined);
        return;
      }
      this.#failing = false;
      this.#onDisk = true;
    } catch (err) {
      await unlink(tmp).catch(() => undefined);
      // After a deletion the threads in memory are newer than this body; their own write carries them.
      if (this.#resets !== resets) return;
      this.#dirty = true;
      if (!this.#failing) this.#log(`${PREFIX} ${CLOSED_THREADS_ARCHIVE_FILENAME} not written (${codeOf(err)})`);
      this.#failing = true;
    }
  }

  /** The file at start; missing = an empty archive, unreadable = one log line and an empty archive. */
  #load(): Map<string, Map<string, ArchivedThread>> {
    let text: string | null;
    try {
      // Regular files only: a FIFO, a device or a symlink under this name is an unreadable archive.
      const read = readRegularFileSync(this.#file, { maxBytes: this.#maxBytes, followSymlink: false });
      text = read === null || read.truncated ? null : read.bytes.toString('utf8');
    } catch (err) {
      if (codeOf(err) !== 'ENOENT') this.#unreadable();
      return new Map();
    }
    const projects = text === null ? null : parseArchive(text);
    if (projects === null) {
      this.#unreadable();
      return new Map();
    }
    this.#onDisk = true;
    return projects;
  }

  #unreadable(): void {
    this.#log(`${PREFIX} ${CLOSED_THREADS_ARCHIVE_FILENAME} unreadable, starting with an empty archive; `
      + 'the next write replaces it');
  }
}
