/**
 * Thread state rule: the `coordination` field of a thread session's summary, computed once on the server from facts
 * the caller holds (thread file, thread session, branch, live coordinator, Merge events); the app never derives it.
 * Pure: it reads no files, git or transcripts and has no clock. Reading those facts and recognising a Merge prompt or
 * a send-back belong to the other coordination modules (`docs/coordinator.md`, "Protocol contract").
 */
import type { SessionCoordination, SessionState, ThreadMerge, ThreadMergeState } from '@rarog/shared';

/**
 * What happened around a Merge of one thread, oldest first. The caller recognises the events; this module only
 * orders them. `merge-delivered`: the owner's Merge prompt for this thread reached the coordinator, with the thread
 * file's `checked` at that moment (absent = none was set). `coordinator-stopped`: the coordinator's turn ended, was
 * stopped or interrupted. `peer-message`: a peer message reached the thread session; `from: 'coordinator'` only when
 * its sender is a live process of the coordinator's conversation, a subagent or another session is `other`.
 */
export type MergeEvent =
  | { kind: 'merge-delivered'; at: string; checked?: string }
  | { kind: 'coordinator-stopped'; at: string }
  | { kind: 'peer-message'; at: string; from: 'coordinator' | 'other' };

export interface ThreadFacts {
  /** The thread file's `checked` and `merged` commits; absent = the key is empty. */
  readonly file: { readonly checked?: string; readonly merged?: string };
  /** The thread session's state and whether a background task of it is running. */
  readonly session: { readonly state: SessionState; readonly backgroundWork: boolean };
  /**
   * The thread branch: its head (absent = unknown, e.g. the worktree is gone), whether the worktree has no
   * uncommitted changes (absent = unknown), commits and files against its base.
   */
  readonly git: { readonly head?: string; readonly clean?: boolean; readonly commits: number; readonly files: number };
  /** The project's registered coordinator session; absent = none. */
  readonly coordinator?: { readonly id: string; readonly state: SessionState };
  readonly events: readonly MergeEvent[];
}

type ThreadCoordination = Extract<SessionCoordination, { role: 'thread' }>;

const DIALOG: ReadonlySet<SessionState> = new Set(['waiting-permission', 'waiting-question', 'interrupted']);
const WORKING: ReadonlySet<SessionState> = new Set(['starting', 'running']);
/**
 * A thread that failed, was closed or whose process is gone: no Merge can be offered on it (the Inbox gives it a
 * failed card or none), so only a recorded merge shows.
 */
const ENDED: ReadonlySet<SessionState> = new Set(['error', 'limit-reached', 'done', 'resumable']);
/** A closed coordinator, or one whose process is gone, is no live coordinator. */
const NOT_LIVE: ReadonlySet<SessionState> = new Set(['done', 'resumable']);

/** How the last Merge of the thread stands: still running, ended by a stop, or ended by a send-back. */
type LastMerge =
  | { phase: 'running'; at: string; checked?: string }
  | { phase: 'stopped'; checked?: string }
  | { phase: 'sent-back'; checked?: string };

function lastMerge(events: readonly MergeEvent[]): LastMerge | undefined {
  let last: LastMerge | undefined;
  for (const event of events) {
    if (event.kind === 'merge-delivered') {
      last = { phase: 'running', at: event.at, checked: event.checked };
    } else if (last === undefined) {
      continue;
    } else if (event.kind === 'peer-message') {
      if (event.from === 'coordinator') last = { phase: 'sent-back', checked: last.checked };
    } else if (last.phase === 'running') {
      last = { phase: 'stopped', checked: last.checked };
    }
  }
  return last;
}

/**
 * The thread role of a session with its merge state. `name` is the exact name from the thread file; `previous` is the
 * merge state the last summary carried, so `since` stays while the state stays; `now` stamps a state entered now.
 */
export function threadCoordination(
  name: string,
  facts: ThreadFacts,
  now: string,
  previous?: ThreadMerge,
): ThreadCoordination {
  const coordinator = facts.coordinator !== undefined && !NOT_LIVE.has(facts.coordinator.state)
    ? facts.coordinator
    : undefined;
  const result: ThreadCoordination = { role: 'thread', name };
  if (coordinator !== undefined) result.coordinatorId = coordinator.id;

  const merge = mergeOf(facts, coordinator !== undefined);
  if (merge === undefined) return result;
  const since = previous?.state === merge.state ? previous.since : (merge.since ?? now);
  result.merge = { state: merge.state, commits: facts.git.commits, files: facts.git.files, since };
  if (merge.notMerged) result.merge.outcome = 'not-merged';
  return result;
}

interface MergeOutcome {
  state: ThreadMergeState;
  /** When the state began, if the facts say; otherwise the caller's `now`. */
  since?: string;
  notMerged?: true;
}

/**
 * The merge state that wins over the session state, first match wins:
 * 1. a dialog or an interrupt in the thread session: none, the session state speaks;
 * 2. the thread session failed, was closed or its process is gone: `merged` when the thread file records the merge,
 *    otherwise none;
 * 3. the coordinator works on a Merge of this thread: `merging`;
 * 4. the thread session works or has a background task running: none;
 * 5. the thread file records the merge: `merged` (needs no coordinator, so it survives the coordinator's end, the
 *    worktree's removal and a server restart);
 * 6. the thread session waits for input, checks passed on the branch head, the worktree is clean and a coordinator
 *    is live: `ready`;
 * 7. otherwise none.
 *
 * `merging` lasts from the delivery of the Merge prompt to the first of: the merge recorded in the thread file, a peer
 * message from the coordinator to the thread (a send-back), the coordinator stopping (end of turn, Stop, interrupt,
 * close). A coordinator standing on a dialog has not stopped. After a stop the thread is `ready` again with
 * `outcome: 'not-merged'` while its checked commit is still the one the Merge was for. A send-back after the Merge,
 * before or after the stop, keeps the thread from `ready` on that commit, because the coordinator sent the work back
 * instead of merging it; a new checked commit or a new Merge lifts it.
 */
function mergeOf(facts: ThreadFacts, coordinatorLive: boolean): MergeOutcome | undefined {
  const { file, session, git } = facts;
  if (DIALOG.has(session.state)) return undefined;
  const recorded = file.merged !== undefined;
  if (ENDED.has(session.state)) return recorded ? { state: 'merged' } : undefined;

  const last = lastMerge(facts.events);
  if (last?.phase === 'running' && coordinatorLive && !recorded) return { state: 'merging', since: last.at };

  if (WORKING.has(session.state) || session.backgroundWork) return undefined;
  if (recorded) return { state: 'merged' };

  const checked = file.checked;
  if (session.state !== 'waiting-input' || !coordinatorLive || checked === undefined) return undefined;
  if (git.head !== checked || git.clean !== true) return undefined;
  const sameCommit = last !== undefined && last.checked === checked;
  if (sameCommit && last.phase === 'sent-back') return undefined;
  if (sameCommit && last.phase === 'stopped') return { state: 'ready', notMerged: true };
  return { state: 'ready' };
}
