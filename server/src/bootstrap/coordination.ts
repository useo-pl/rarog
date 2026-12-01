/**
 * Server start: the coordination fields of the session summaries (`coordination/summary.ts`). It opens the
 * coordinator registry from the data directory once, builds the overlay the manager gets in its configuration, and
 * feeds it the manager's event stream. The demo gets none: its seeds carry fixed fields and it reads no disk.
 * It also builds the reader of closed threads the router serves, with their pull requests when the PR status runs and
 * the kept archive of their lists in the data directory outside the demo, and feeds that archive from the overlay's
 * reads of project thread files.
 */
import { homedir } from 'node:os';
import type { RarogConfig } from '../config.ts';
import { createClosedThreadPullRequests } from '../coordination/closed-thread-prs.ts';
import type { ClosedThreadPullRequestsOptions } from '../coordination/closed-thread-prs.ts';
import { ClosedThreadsArchiveFile } from '../coordination/closed-threads-archive.ts';
import type { ClosedThreadsArchiveOptions } from '../coordination/closed-threads-archive.ts';
import { ClosedThreads } from '../coordination/closed-threads.ts';
import type { ClosedThreadsOptions } from '../coordination/closed-threads.ts';
import { openCoordinatorRegistry } from '../coordination/registry.ts';
import { SessionCoordination } from '../coordination/summary.ts';
import type { SessionCoordinationOptions } from '../coordination/summary.ts';
import type { FollowerFactory } from '../drivers/herdr/transcript.ts';
import { type GitArgsRunner, gitReadEnv, spawnGitArgs } from '../git-status.ts';
import { createJsonlFollower, type JsonlFollowOptions } from '../herdr/jsonl-follow.ts';
import type { ManagerApi } from '../sessions/manager-api.ts';
import type { PrStatusLink } from './pr-status.ts';

export interface CoordinationDeps {
  readonly log: (line: string) => void;
  readonly home?: string;
  /** Tests: the plugin fact, the watcher and the git runner. */
  readonly options?: Partial<Pick<SessionCoordinationOptions, 'pluginOf' | 'watcher' | 'run' | 'registry'>>;
}

/** The overlay of this start, or `null` in the demo. */
export function createCoordination(
  config: Pick<RarogConfig, 'demo' | 'dataDir' | 'herdrRoots' | 'gitEnvBase'>, deps: CoordinationDeps,
): SessionCoordination | null {
  if (config.demo) return null;
  return new SessionCoordination({
    registry: deps.options?.registry ?? openCoordinatorRegistry({ dataDir: config.dataDir, log: deps.log }),
    roots: config.herdrRoots,
    home: deps.home ?? homedir(),
    run: deps.options?.run ?? spawnGitArgs(gitReadEnv(config.gitEnvBase)),
    ...(deps.options?.pluginOf === undefined ? {} : { pluginOf: deps.options.pluginOf }),
    ...(deps.options?.watcher === undefined ? {} : { watcher: deps.options.watcher }),
  });
}

/**
 * The closed threads reader of this start, its archive (`null` without one), the stop of its timers at shutdown and
 * the wait for the archive writes already scheduled, which shutdown hands to its exit fuse.
 */
export interface ClosedThreadsAssembly {
  readonly closedThreads: ClosedThreads;
  readonly archive: ClosedThreadsArchiveFile | null;
  close(): void;
  flush(): Promise<void>;
}

/**
 * The reader of `GET /api/sessions/:id/closed-threads`: with the pull requests of each thread through the PR status
 * tracker, or without any when the PR status is off (`prStatus` `null`, `RAROG_PR_STATUS=0`), and with the archive in
 * `archive.dataDir` when it is given (never in the demo, which reads no disk for closed threads).
 */
export function createClosedThreads(
  prStatus: Pick<PrStatusLink, 'tracker'> | null,
  opts: {
    readonly archive?: ClosedThreadsArchiveOptions;
    readonly closedThreads?: Omit<ClosedThreadsOptions, 'pullRequests' | 'archive'>;
    readonly pullRequests?: Omit<ClosedThreadPullRequestsOptions, 'tracker'>;
  } = {},
): ClosedThreadsAssembly {
  const pullRequests = prStatus === null
    ? null
    : createClosedThreadPullRequests({ tracker: prStatus.tracker, ...opts.pullRequests });
  const archive = opts.archive === undefined ? null : new ClosedThreadsArchiveFile(opts.archive);
  return {
    closedThreads: new ClosedThreads({
      ...opts.closedThreads,
      ...(pullRequests === null ? {} : { pullRequests }),
      ...(archive === null ? {} : { archive }),
    }),
    archive,
    close: () => { pullRequests?.close(); },
    flush: () => archive?.idle() ?? Promise.resolve(),
  };
}

/**
 * The archive follows the overlay's reads of project thread files: every read the overlay's listener hears feeds it
 * (`SessionCoordination.onProjectRead`: all successful reads but a fallback read that found the same threads), with
 * no request from an app; wire it before the manager builds its first summary. The returned start pass reads once
 * each project it is given (those with a stored coordinator) and each the archive holds threads of, so threads closed
 * while the server was down, and projects no session runs in, get their entries at start; call it once the manager
 * is ready.
 * Merge times come through the server's git runner (`run`: tests only). Without an archive nothing is wired.
 */
export function wireClosedThreadsArchive(
  coordination: Pick<SessionCoordination, 'onProjectRead' | 'readProject'>,
  closed: Pick<ClosedThreadsAssembly, 'closedThreads' | 'archive'>,
  deps: { readonly config: Pick<RarogConfig, 'gitEnvBase'>; readonly run?: GitArgsRunner },
): (projects: Iterable<string>) => void {
  const { archive } = closed;
  if (archive === null) return () => undefined;
  const run = deps.run ?? spawnGitArgs(gitReadEnv(deps.config.gitEnvBase));
  coordination.onProjectRead((main, threads) => { closed.closedThreads.archive(main, threads, run); });
  return (projects) => {
    for (const main of new Set([...projects, ...archive.projects()])) coordination.readProject(main);
  };
}

/**
 * State and git events of the sessions move roles and merge states, which `state` frames do not carry; so does a new
 * conversation in a pane, which changes no other field.
 */
export function wireCoordination(
  coordination: SessionCoordination, manager: Pick<ManagerApi, 'onEvent' | 'onConversationChange'>,
): void {
  // A `state` frame goes to the global and the session stream, a `git-status` frame to the session stream: one each.
  manager.onEvent((scope, _seq, event) => {
    if (scope === 'global' ? event.type === 'state' : event.type === 'git-status') coordination.noteEvent(event);
  });
  manager.onConversationChange((sessionId) => { coordination.conversationChanged(sessionId); });
}

/**
 * The transcript follower of every herdr pane: a message from another session is a prompt bubble only while the
 * conversation is a coordinator's thread or a coordinator (`SessionCoordination.crossSessionPrompts`), asked at every
 * line, and every entry of the live tail goes to the overlay for the Merge events. `base`: tests only (store root, no
 * `fs.watch`).
 */
export function coordinationFollower(
  coordination: Pick<SessionCoordination, 'crossSessionPrompts' | 'transcriptEntry'>,
  base: Partial<JsonlFollowOptions> = {},
): FollowerFactory {
  return (opts) => createJsonlFollower({
    ...base, ...opts,
    crossSessionPrompts: (conversation) => coordination.crossSessionPrompts(conversation),
    // A live coordinator's Merge prompts and turn ends (`SessionCoordination.transcriptEntry`).
    onEntry: (conversation, entry) => { coordination.transcriptEntry(conversation, entry); },
  });
}
