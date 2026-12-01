/**
 * The pull requests of closed threads for `GET /api/sessions/:id/closed-threads`. `closed-threads.ts` asks for the
 * links only of a conversation file it has proven to be the thread's. The file is read by the session PR reader,
 * always at the exact address given and never searched for, in portions up to its end within
 * {@link CLOSED_THREAD_PR_READS_MAX} reads per call; the reader is kept per file, so a later call reads only what was
 * appended, and a call during a read shares it. Reading the links tells nobody. Showing them (`present`, also for the
 * links an archive entry kept) tells the PR status tracker under `closed:<session>`: every linked URL to verify, only
 * the owner's PRs (`visiblePullRequests`) to keep fresh; a key not shown for {@link CLOSED_THREAD_PRS_IDLE_MS} leaves
 * the tracker. Each shown PR carries the tracker's state and review at the time of the request. It opens no file
 * itself and starts no process.
 */
import type { SessionPullRequest } from '@rarog/shared';
import type { Scheduler, TimerHandle } from '../drivers/runtime.ts';
import { createPullRequestFilesReader } from '../herdr/background/index.ts';
import type {
  PullRequestFilesReader, PullRequestFilesReaderOptions, PullRequestLinks,
} from '../herdr/background/index.ts';
import type { PrStatusTracker } from '../pr-status/index.ts';
import { visiblePullRequests } from '../sessions/pr-status-link.ts';
import type {
  ClosedThreadLinksRead, ClosedThreadPullRequests, ClosedThreadPullRequestsShown, ClosedThreadSource,
} from './closed-threads.ts';

/** How long the tracker keeps the links of a closed thread after the last request about it. */
export const CLOSED_THREAD_PRS_IDLE_MS = 10 * 60_000;
/** Reader reads of one file per request: four reader budgets of 256 MiB, the artifact scanner's ceiling. */
export const CLOSED_THREAD_PR_READS_MAX = 4;
/** Readers kept; the one asked about longest ago goes first, unless it is reading. */
const READERS_KEPT_MAX = 400;

/** What this module needs from the PR status tracker. */
export type ClosedThreadPrTracker = Pick<PrStatusTracker, 'stateOf' | 'reviewOf' | 'factsOf' | 'viewerLogin'
  | 'setSessionLinks' | 'setSessionUrls' | 'dropSession' | 'awaitsFirstAnswer'>;

export interface ClosedThreadPullRequestsOptions {
  readonly tracker: ClosedThreadPrTracker;
  /** Timers of the idle drop; real timers that do not hold the process when absent. */
  readonly scheduler?: Scheduler;
  /** Reader reads per request; {@link CLOSED_THREAD_PR_READS_MAX} when absent. */
  readonly readsMax?: number;
  /** Reader ceilings; tests shrink them to bytes. */
  readonly reader?: Pick<PullRequestFilesReaderOptions, 'budgetBytes' | 'chunkBytes' | 'lineMaxBytes' | 'logger'>;
  /** The reader factory; the session PR reader when absent. */
  readonly createReader?: (opts: PullRequestFilesReaderOptions) => PullRequestFilesReader;
}

export interface ClosedThreadPullRequestsSource extends ClosedThreadPullRequests {
  /** Stops the idle timers and closes the readers; later calls answer with no links and no PRs. */
  close(): void;
}

interface KeptReader {
  readonly reader: PullRequestFilesReader;
  running: Promise<ClosedThreadLinksRead> | null;
}

const NO_LINKS: PullRequestLinks = { linked: [], windowStart: null };
/** No read (closed, or no path to read): never complete, so an archive entry keeps its links. */
const NOT_READ: ClosedThreadLinksRead = { links: NO_LINKS, complete: false };
const NONE: ClosedThreadPullRequestsShown = { pullRequests: [], pending: false };

const unrefScheduler: Scheduler = {
  setTimeout: (fn, ms) => {
    const handle = setTimeout(fn, ms);
    handle.unref();
    return handle;
  },
  clearTimeout: (handle) => { clearTimeout(handle as ReturnType<typeof setTimeout>); },
  now: () => Date.now(),
};

export function createClosedThreadPullRequests(opts: ClosedThreadPullRequestsOptions): ClosedThreadPullRequestsSource {
  const { tracker } = opts;
  const scheduler = opts.scheduler ?? unrefScheduler;
  const readsMax = Math.max(1, opts.readsMax ?? CLOSED_THREAD_PR_READS_MAX);
  const createReader = opts.createReader ?? createPullRequestFilesReader;
  const readers = new Map<string, KeptReader>();
  const idle = new Map<string, TimerHandle>();
  let closed = false;

  /**
   * Reads on until the reader has no backlog, at most `readsMax` times. A failed read leaves the result incomplete, and
   * so does a file gone since the proof: its links are not a whole read, and an archive entry keeps its own.
   */
  const readThrough = async (reader: PullRequestFilesReader): Promise<ClosedThreadLinksRead> => {
    let links = NO_LINKS;
    for (let i = 0; i < readsMax; i += 1) {
      const read = await reader.read();
      if (read === null) return { links, complete: false };
      links = read.links;
      if (read.failed === true || read.missing === true) return { links, complete: false };
      if (!read.backlog) return { links, complete: true };
    }
    return { links, complete: false };
  };

  const trim = (): void => {
    for (const [file, kept] of readers) {
      if (readers.size <= READERS_KEPT_MAX) return;
      if (kept.running !== null) continue;
      kept.reader.close();
      readers.delete(file);
    }
  };

  const linksOf = (file: string, source: ClosedThreadSource): Promise<ClosedThreadLinksRead> => {
    let kept = readers.get(file);
    if (kept === undefined) {
      kept = {
        reader: createReader({
          cwd: source.thread.worktree, agentSessionId: source.thread.session, locate: () => file, ...opts.reader,
        }),
        running: null,
      };
    }
    readers.delete(file);
    readers.set(file, kept);
    trim();
    if (kept.running !== null) return kept.running;
    const entry = kept;
    const running = readThrough(entry.reader).finally(() => { entry.running = null; });
    entry.running = running;
    return running;
  };

  /** Restarts the idle timer of a key; when it fires, the tracker forgets the key's links and list. */
  const touch = (key: string): void => {
    const before = idle.get(key);
    if (before !== undefined) scheduler.clearTimeout(before);
    idle.set(key, scheduler.setTimeout(() => {
      idle.delete(key);
      tracker.dropSession(key);
    }, CLOSED_THREAD_PRS_IDLE_MS));
  };

  return {
    async links(source) {
      const file = source.transcript;
      if (closed || file === null) return NOT_READ;
      const read = await linksOf(file, source);
      return closed ? NOT_READ : read;
    },
    present(source, links) {
      if (closed) return NONE;
      const key = `closed:${source.thread.session}`;
      touch(key);
      tracker.setSessionLinks(key, links.linked.map((pr) => pr.url));
      const visible = visiblePullRequests({
        linked: links.linked, windowStart: links.windowStart, viewer: tracker.viewerLogin(),
        factsOf: (url) => tracker.factsOf(url),
      });
      tracker.setSessionUrls(key, visible.map((pr) => pr.url));
      const pullRequests = visible.map((pr): SessionPullRequest => {
        const state = tracker.stateOf(pr.url);
        const review = tracker.reviewOf(pr.url);
        return { ...pr, ...(state === undefined ? {} : { state }), ...(review === undefined ? {} : { review }) };
      });
      const pending = links.linked.some((pr) => tracker.awaitsFirstAnswer(pr.url));
      return { pullRequests, pending };
    },
    close() {
      if (closed) return;
      closed = true;
      for (const handle of idle.values()) scheduler.clearTimeout(handle);
      idle.clear();
      for (const kept of readers.values()) kept.reader.close();
      readers.clear();
    },
  };
}
