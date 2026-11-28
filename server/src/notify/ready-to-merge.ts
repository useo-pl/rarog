/**
 * Ready-to-merge push: one `ready-to-merge` push per checked commit of a coordinator's thread that stays `ready`
 * through a short window while nobody looks at Rarog. The caller hands in the thread's facts on every summary change
 * ({@link readyToMergeFactsOf}); which commit is due and the verdict after the window are pure rules in `policy.ts`.
 * It sends straight through the APNs sink, next to the banner scheduler (`notify/index.ts`) and never through it,
 * because a thread turning ready is no state transition of its session. It never reads thread files or git; memory
 * lives in the process. No retry after a failed send. Never throws.
 */
import { basename } from 'node:path';
import type { SessionSummary, ThreadMergeState } from '@rarog/shared';
import { buildReadyToMergeContent } from './content.ts';
import type { PushContent, SendOutcome } from './content.ts';
import { PUSH_QUIET_LOG } from './index.ts';
import { FIRST_CHECK_MS, READY_TO_MERGE_CLASS, decideReadyToMerge, readyToMergeDue } from './policy.ts';
import type { ThreadMergeFacts } from './policy.ts';
import type { Presence } from './presence.ts';

/** The window between a thread turning ready and the check before the send: the window of its class. */
export const READY_TO_MERGE_CHECK_MS = FIRST_CHECK_MS[READY_TO_MERGE_CLASS];

/** A thread's facts for the push, current at each call. */
export interface ReadyToMergeFacts {
  readonly sessionId: string;
  /** The project in the title: the main checkout's directory name. */
  readonly project: string;
  /** The thread's exact name from its thread file. */
  readonly name: string;
  readonly termId?: string;
  /** `coordination.merge` of the summary: absent when no merge state wins. */
  readonly merge?: { readonly state: ThreadMergeState; readonly commits: number };
  /** The commit the checks passed on (`checked` of the thread file); the summary does not carry it. */
  readonly checked?: string;
}

/** Timers; the default is the process timers, unref'd. */
export interface ReadyToMergeScheduler {
  setTimeout(fn: () => void, ms: number): unknown;
  clearTimeout(handle: unknown): void;
}

export interface ReadyToMergeAlertOptions {
  /** Push to the devices (`ApnsSink.send`). */
  readonly send: (content: PushContent) => Promise<SendOutcome>;
  readonly presence: Pick<Presence, 'active' | 'watching'>;
  /** Icon badge at send time, the same count as the scheduler's banners. */
  readonly badge?: () => number;
  readonly log: (line: string) => void;
  readonly scheduler?: ReadyToMergeScheduler;
}

export interface ReadyToMergeAlert {
  /** Called on every summary change of a thread; arms the push when a new checked commit turns ready. */
  update(facts: ReadyToMergeFacts): void;
  /** The session is gone or changed its conversation: its pending push and its memory are dropped. */
  forget(sessionId: string): void;
  /** Stops every timer; a send in flight finishes without effect on the memory. */
  close(): Promise<void>;
}

/**
 * The thread's facts from its summary, or `undefined` for a coordinator and an ordinary session. The project is the
 * directory name of the main checkout (`projectRoot`), because a thread's own working directory is its worktree;
 * without `projectRoot` the session title.
 */
export function readyToMergeFactsOf(summary: SessionSummary, checked: string | undefined): ReadyToMergeFacts | undefined {
  const role = summary.coordination;
  if (role?.role !== 'thread') return undefined;
  const root = summary.projectRoot === undefined ? '' : basename(summary.projectRoot);
  return {
    sessionId: summary.id,
    project: root === '' ? summary.title : root,
    name: role.name,
    ...(summary.termId === undefined ? {} : { termId: summary.termId }),
    ...(role.merge === undefined ? {} : { merge: { state: role.merge.state, commits: role.merge.commits } }),
    ...(checked === undefined ? {} : { checked }),
  };
}

interface Entry {
  facts: ReadyToMergeFacts;
  /** The last commit pushed, or seen ready by the owner in Rarog: never announced again. */
  announced: string | undefined;
  /** The commit whose window runs now. */
  pending: string | undefined;
  timer: unknown;
}

const defaultScheduler: ReadyToMergeScheduler = {
  setTimeout: (fn, ms) => setTimeout(fn, ms).unref(),
  clearTimeout: (handle) => { clearTimeout(handle as NodeJS.Timeout); },
};

const mergeFacts = (facts: ReadyToMergeFacts): ThreadMergeFacts => ({
  ...(facts.merge === undefined ? {} : { state: facts.merge.state }),
  ...(facts.checked === undefined ? {} : { checked: facts.checked }),
});

const OUTCOME_LABEL: Readonly<Record<SendOutcome, string>> = {
  delivered: 'SENT',
  failed: 'FAILED',
  'no-receiver': 'NO RECEIVER',
};

export function createReadyToMergeAlert(options: ReadyToMergeAlertOptions): ReadyToMergeAlert {
  const scheduler = options.scheduler ?? defaultScheduler;
  const threads = new Map<string, Entry>();
  let closed = false;

  const quiet = (facts: ReadyToMergeFacts, why: string): void => {
    options.log(`${PUSH_QUIET_LOG} ${facts.project} (ready-to-merge, ${why})`);
  };

  const disarm = (entry: Entry): void => {
    if (entry.timer !== undefined) scheduler.clearTimeout(entry.timer);
    entry.timer = undefined;
    entry.pending = undefined;
  };

  const check = async (sessionId: string, armed: string): Promise<void> => {
    const entry = threads.get(sessionId);
    if (closed || entry === undefined) return;
    entry.timer = undefined;
    entry.pending = undefined;
    const { facts } = entry;
    const verdict = decideReadyToMerge({
      armed,
      now: mergeFacts(facts),
      presentNow: options.presence.active(),
      seen: options.presence.watching(sessionId),
    });
    if (verdict === 'drop') {
      const ready = facts.merge?.state === 'ready' && facts.checked === armed;
      // Seen while ready: the commit is announced. Left ready in the window: a later ready on it is still due.
      if (ready) entry.announced = armed;
      quiet(facts, ready ? 'you are watching Rarog' : 'no longer ready on the checked commit');
      return;
    }
    entry.announced = armed;
    const badge = options.badge?.();
    const content = buildReadyToMergeContent({
      project: facts.project, name: facts.name, commits: facts.merge?.commits ?? 0, sessionId,
      ...(facts.termId === undefined ? {} : { termId: facts.termId }),
      ...(badge === undefined ? {} : { badge }),
    });
    let outcome: SendOutcome;
    try {
      outcome = await options.send(content);
    } catch {
      outcome = 'failed';
    }
    options.log(`push: ready-to-merge for ${facts.project} — APNs: ${OUTCOME_LABEL[outcome]}`);
  };

  const update = (facts: ReadyToMergeFacts): void => {
    const known = threads.get(facts.sessionId);
    const due = readyToMergeDue(mergeFacts(facts), known?.announced);
    if (known !== undefined) known.facts = facts;
    // A refresh while the window runs for this commit does not restart it.
    if (due === undefined || due === known?.pending) return;
    const entry = known ?? { facts, announced: undefined, pending: undefined, timer: undefined };
    threads.set(facts.sessionId, entry);
    // A newer checked commit supersedes a pending push about an older one.
    disarm(entry);
    if (options.presence.active()) {
      entry.announced = due;
      quiet(facts, 'you are watching Rarog');
      return;
    }
    entry.pending = due;
    options.log(`push: armed ready-to-merge for ${facts.project} (check in ${String(READY_TO_MERGE_CHECK_MS / 1000)} s)`);
    entry.timer = scheduler.setTimeout(() => {
      check(facts.sessionId, due).catch((err: unknown) => {
        options.log(`push: ready-to-merge — internal error ${(err as Error).message}`);
      });
    }, READY_TO_MERGE_CHECK_MS);
  };

  return {
    update(facts) {
      if (closed) return;
      try {
        update(facts);
      } catch (err) {
        options.log(`push: ready-to-merge — internal error ${(err as Error).message}`);
      }
    },
    forget(sessionId) {
      const entry = threads.get(sessionId);
      if (entry === undefined) return;
      disarm(entry);
      threads.delete(sessionId);
    },
    close() {
      closed = true;
      for (const entry of threads.values()) disarm(entry);
      threads.clear();
      return Promise.resolve();
    },
  };
}
