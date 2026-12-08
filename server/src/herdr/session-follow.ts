/**
 * Session follow: a Claude Code pane whose process moved to a conversation herdr did not learn (herdr still holds R;
 * `/branch` and the copy of a session onto another account, measured on Claude Code 2.1.337) gets that conversation X
 * reported to herdr, so the card, the send queue and a herdr restart all follow X. It reports only on proof: the
 * pane's one foreground process names X in the CLI process registry (read again right before the write), and the head
 * of X's transcript holds a record of X forked from R. It never reads a pane outside the work area, never writes with
 * `RAROG_HERDR_SEND=0`, and never touches the card itself: the supervisor's own read switches it.
 */
import { ENGINE_SESSION_ID_PATTERN, defaultStoreRoot } from '../cli-store.ts';
import type { CliRegistry, CliVersionSnapshot } from '../cli-version.ts';
import { readRegularFile } from '../safe-read.ts';
import type { HerdrAuditEvent, HerdrAuditLog } from './audit.ts';
import { reportAgentSession } from './client.ts';
import type { HerdrRequester, HerdrSessionReport } from './client.ts';
import { sessionIdFor } from './identity.ts';
import { locateTranscript } from './transcript-path.ts';
import type { HerdrAgent, HerdrAgentInfo, HerdrClient, HerdrLaunchClient } from './types.ts';

/** Reports herdr did not apply (or that failed) for one pane and target before the follow gives up on that pair. */
export const SESSION_FOLLOW_MAX_ATTEMPTS = 3;

/**
 * How much of X's transcript head the proof reads. The first record forked from R ends at about 23.9 KB after
 * `/branch` and at about 10.6 KB after the copy of a session onto another account (measured on Claude Code 2.1.337).
 */
export const SESSION_FOLLOW_HEAD_BYTES = 64 * 1024;

/** One reading of the CLI process registry (`cli-version.ts`); `registry: null` = "don't know". */
export type SessionFollowRegistry = Pick<CliVersionSnapshot, 'registry' | 'unlistedSessions'>;

/** Where the follow reads from and whether it may write. */
export interface SessionFollowSource {
  /** `RAROG_HERDR_SEND`: `false` = no reads and no report. */
  readonly sendEnabled: boolean;
  /** The CLI transcript store (`~/.claude/projects`). */
  readonly projectsRoot: string;
  /** Milliseconds of the epoch; the report's `seq` is this in nanoseconds. */
  readonly now?: () => number;
  readRegistry(): Promise<SessionFollowRegistry>;
}

/** What the follow needs from the supervisor. */
export interface SessionFollowPort {
  /** A fresh `agent.get` of the pane. */
  getAgent(paneId: string): Promise<HerdrAgentInfo>;
  /** The pids of the pane's foreground processes (`pane.process_info`). */
  panePids(paneId: string): Promise<readonly number[]>;
  /** `pane.report_agent_session` (`reportAgentSession`). */
  report(report: HerdrSessionReport): Promise<void>;
  /** Whether a fresh read of the pane is in the work area. */
  inScope(fresh: HerdrAgentInfo): boolean;
  /** herdr holds X for the pane: the supervisor refreshes it, which switches the card. */
  confirmed(paneId: string): void;
  readonly audit: HerdrAuditLog;
  log(line: string): void;
}

/** One pane as the pass found it: values copied at the start, so a supervisor update during the pass changes none. */
interface Candidate {
  readonly key: string;
  readonly paneId: string;
  readonly from: string;
  readonly cwd: string;
  readonly mode: HerdrAgent['mode'];
}

/** Progress of one report: pane P from R to X. */
interface Pair {
  readonly from: string;
  readonly to: string;
  attempts: number;
  state: 'open' | 'closed' | 'gave-up';
  missingLogged: boolean;
}

/** X's transcript head that held no proof, at `path`, `size` bytes long when it was read. */
interface SettledHead {
  readonly to: string;
  readonly path: string;
  readonly size: number;
}

/** Nothing to do for pane P while herdr holds `from` and the registry's pid → session pairs stay `registry`. */
interface Settled {
  readonly from: string;
  readonly registry: string;
  /** Set when X's head held no proof: each pass reads it again, and a head of another size is looked at again. */
  readonly head?: SettledHead;
}

/** The one session the pane's foreground processes run, with their pids; `unclear`: not one; `unread`: no answer. */
type Target = { readonly to: string; readonly pids: ReadonlySet<number> } | 'unclear' | 'unread';

/** A transcript head as read: its text and its size in bytes; `size: -1` when there was nothing to read. */
interface Head {
  readonly text: string;
  readonly size: number;
}

/** The registry's pid → session pairs, sorted: `status` changes every turn and does not count. */
function registryPrint(registry: CliRegistry): string {
  const pairs: string[] = [];
  for (const [sessionId, entries] of registry) {
    for (const entry of entries) pairs.push(`${String(entry.pid)}:${sessionId}`);
  }
  return pairs.sort().join(',');
}

/** The sessions the registry names for `pids`, one per registry entry of those pids. */
function sessionsOf(registry: CliRegistry, pids: ReadonlySet<number>): string[] {
  const named: string[] = [];
  for (const [sessionId, entries] of registry) {
    for (const entry of entries) if (pids.has(entry.pid)) named.push(sessionId);
  }
  return named;
}

/**
 * The first {@link SESSION_FOLLOW_HEAD_BYTES} of `path`. A file that is not a regular file (a symlink included) or
 * one that cannot be read gives no text and `size: -1`.
 */
async function readHead(path: string): Promise<Head> {
  try {
    const read = await readRegularFile(path, { maxBytes: SESSION_FOLLOW_HEAD_BYTES, followSymlink: false });
    if (read !== null) return { text: read.bytes.toString('utf8'), size: read.bytes.length };
  } catch {
    // Unreadable is no proof, the same as not a regular file.
  }
  return { text: '', size: -1 };
}

/**
 * Whether `head` holds a record of conversation `to` forked from `from`. Only lines that end with a newline count:
 * the last line of a cut head is half a record.
 */
function forkedFrom(head: Head, to: string, from: string): boolean {
  const { text } = head;
  for (const line of text.slice(0, text.lastIndexOf('\n') + 1).split('\n')) {
    if (!line.includes(from)) continue;
    let record: unknown;
    try {
      record = JSON.parse(line) as unknown;
    } catch {
      continue;
    }
    if (typeof record !== 'object' || record === null) continue;
    const { sessionId, forkedFrom: fork } = record as { sessionId?: unknown; forkedFrom?: unknown };
    if (sessionId !== to || typeof fork !== 'object' || fork === null) continue;
    if ((fork as { sessionId?: unknown }).sessionId === from) return true;
  }
  return false;
}

export class SessionFollow {
  readonly #source: SessionFollowSource;
  readonly #port: SessionFollowPort;
  readonly #pairs = new Map<string, Pair>();
  readonly #settled = new Map<string, Settled>();
  #running = false;
  #offLogged = false;

  constructor(source: SessionFollowSource, port: SessionFollowPort) {
    this.#source = source;
    this.#port = port;
  }

  /** One pass over the supervisor's agents; a call while a pass runs does nothing. Never rejects. */
  async check(agents: readonly HerdrAgent[]): Promise<void> {
    if (this.#running) return;
    const candidates: Candidate[] = agents
      .filter((agent) => agent.engine === 'claude' && agent.inScope
        && ENGINE_SESSION_ID_PATTERN.test(agent.agentSessionId))
      .map((agent) => ({
        key: agent.key, paneId: agent.paneId, from: agent.agentSessionId, cwd: agent.cwd, mode: agent.mode,
      }));
    const panes = new Set(candidates.map((candidate) => candidate.paneId));
    for (const map of [this.#pairs, this.#settled]) {
      for (const paneId of map.keys()) if (!panes.has(paneId)) map.delete(paneId);
    }
    if (candidates.length === 0) return;
    if (!this.#source.sendEnabled) {
      if (!this.#offLogged) this.#port.log('herdr: session follow is off (RAROG_HERDR_SEND=0)');
      this.#offLogged = true;
      return;
    }
    this.#running = true;
    try {
      await this.#pass(candidates);
    } catch (err) {
      this.#port.log(`herdr: session follow pass threw an error — ${(err as Error).message}`);
    } finally {
      this.#running = false;
    }
  }

  async #pass(candidates: readonly Candidate[]): Promise<void> {
    let reading: SessionFollowRegistry;
    try {
      reading = await this.#source.readRegistry();
    } catch {
      return;
    }
    const { registry } = reading;
    if (registry === null) return;
    const print = registryPrint(registry);
    for (const candidate of candidates) {
      const live = (registry.get(candidate.from)?.length ?? 0) > 0
        || reading.unlistedSessions?.has(candidate.from) === true;
      await this.#follow(candidate, registry, print, live);
    }
  }

  async #follow(c: Candidate, registry: CliRegistry, print: string, live: boolean): Promise<void> {
    const { paneId, from } = c;
    const known = this.#pairs.get(paneId);
    if (known !== undefined && known.from !== from) this.#pairs.delete(paneId);
    else if (known?.state === 'closed') return;
    // A live process of R: herdr holds the session the pane runs (or R is open elsewhere); nothing to ask.
    if (live) return;
    const settled = this.#settled.get(paneId);
    // The X whose missing proof is already logged for R: a head that changes and still holds none logs nothing more.
    const quietTo = settled?.from === from ? settled.head?.to : undefined;
    if (settled !== undefined && settled.from === from && settled.registry === print) {
      if (settled.head === undefined) return;
      // Append-only: a head of the same size holds the same records, so only a new size is worth the process read.
      if ((await readHead(settled.head.path)).size === settled.head.size) return;
    }
    const settle = (head?: SettledHead): void => { this.#settled.set(paneId, { from, registry: print, head }); };

    const target = await this.#target(paneId, registry);
    // A failed process read is asked again at the next pass; an answer that names not one session is kept.
    if (target === 'unread') return;
    this.#settled.delete(paneId);
    if (target === 'unclear') {
      settle();
      return;
    }
    const { to, pids } = target;
    let pair = this.#pairs.get(paneId);
    if (pair === undefined || pair.to !== to) {
      pair = { from, to, attempts: 0, state: 'open', missingLogged: false };
      this.#pairs.set(paneId, pair);
    }
    if (pair.state === 'gave-up') {
      settle();
      return;
    }
    const path = await locateTranscript(this.#source.projectsRoot, c.cwd, to);
    if (path === null) {
      // Asked again at the next pass: the file of a new conversation may appear after the registry names it.
      if (!pair.missingLogged) this.#port.log(`herdr: session follow found no transcript of ${to} for ${paneId}`);
      pair.missingLogged = true;
      return;
    }
    const head = await readHead(path);
    if (!forkedFrom(head, to, from)) {
      if (quietTo !== to) {
        this.#port.log(`herdr: session follow has no proof for ${paneId}: ${to} is not forked from ${from}`);
      }
      this.#pairs.delete(paneId);
      settle({ to, path, size: head.size });
      return;
    }
    await this.#report(c, pair, path, pids, settle);
  }

  /** What the pane's foreground processes run per the registry ({@link Target}). */
  async #target(paneId: string, registry: CliRegistry): Promise<Target> {
    let pids: ReadonlySet<number>;
    try {
      pids = new Set(await this.#port.panePids(paneId));
    } catch (err) {
      this.#port.log(`herdr: session follow could not read the processes of ${paneId} — ${(err as Error).message}`);
      return 'unread';
    }
    const [to, ...rest] = sessionsOf(registry, pids);
    return to !== undefined && rest.length === 0 ? { to, pids } : 'unclear';
  }

  /** Whether a registry reading taken now names exactly `to` for `pids`; `null` = "don't know". */
  async #stillRuns(pids: ReadonlySet<number>, to: string): Promise<boolean | null> {
    let reading: SessionFollowRegistry;
    try {
      reading = await this.#source.readRegistry();
    } catch {
      return null;
    }
    if (reading.registry === null) return null;
    const [named, ...rest] = sessionsOf(reading.registry, pids);
    return named === to && rest.length === 0;
  }

  async #report(
    c: Candidate, pair: Pair, path: string, pids: ReadonlySet<number>, settle: () => void,
  ): Promise<void> {
    const { paneId, from } = c;
    const { to } = pair;
    let fresh: HerdrAgentInfo;
    try {
      fresh = await this.#port.getAgent(paneId);
    } catch (err) {
      this.#port.log(`herdr: session follow could not read ${paneId} — ${(err as Error).message}`);
      return;
    }
    if (fresh.agentSessionId === to) {
      pair.state = 'closed';
      this.#port.confirmed(paneId);
      return;
    }
    if (fresh.agentSessionId !== from) {
      this.#pairs.delete(paneId);
      return;
    }
    // The pane left the work area (`cd`) or the engine changed since the supervisor's read: no write.
    if (fresh.engine !== 'claude' || !this.#port.inScope(fresh)) return;
    // herdr still shows R also when the process went back to R (`/resume R`) since the pass read the registry, so the
    // pane's pids have to name X in a reading taken now. `seq` is the moment of that reading: a hook herdr gets after
    // it carries a later one.
    const now = this.#source.now ?? Date.now;
    const seq = Math.trunc(now()) * 1_000_000;
    const runs = await this.#stillRuns(pids, to);
    if (runs === null) return;
    if (!runs) {
      this.#pairs.delete(paneId);
      this.#port.log(`herdr: session follow did not report ${to} for ${paneId}: the registry no longer names it`);
      return;
    }
    const entry: HerdrAuditEvent = {
      sessionId: sessionIdFor(c.key), key: c.key, paneId, cwd: fresh.cwd, method: 'report_session', mode: c.mode,
      engineSessionId: to, fromSessionId: from,
    };
    try {
      await this.#port.report({ paneId, sessionId: to, path, seq });
      this.#port.audit.log(entry);
    } catch (err) {
      // The audit gets the attempt, not the success: herdr may have applied a report whose answer never came.
      this.#port.audit.log(entry);
      this.#attempt(pair, paneId, settle, `herdr: session follow report of ${to} for ${paneId} failed — `
        + (err as Error).message);
      return;
    }
    // herdr answers `ok` also when it skips a report (herdr 0.9.5), so only a fresh read tells.
    const after = await this.#port.getAgent(paneId).catch(() => null);
    if (after?.agentSessionId === to) {
      pair.state = 'closed';
      this.#port.log(`herdr: session follow reported ${to} for ${paneId} (herdr held ${from})`);
      this.#port.confirmed(paneId);
      return;
    }
    this.#attempt(pair, paneId, settle, `herdr: ${paneId} still holds ${from} after the report of ${to}`);
  }

  #attempt(pair: Pair, paneId: string, settle: () => void, line: string): void {
    pair.attempts += 1;
    this.#port.log(line);
    if (pair.attempts < SESSION_FOLLOW_MAX_ATTEMPTS) return;
    pair.state = 'gave-up';
    settle();
    this.#port.log(`herdr: session follow gave up on ${paneId} after ${String(pair.attempts)} attempts; `
      + `the pane stays on ${pair.from}`);
  }
}

/** What the supervisor passes in (`HerdrSupervisorDeps.sessionFollow`); without it there is no follow. */
export interface SessionFollowDeps {
  readRegistry(): Promise<SessionFollowRegistry>;
  /** `~/.claude/projects` when absent. */
  readonly projectsRoot?: string;
  /** Where the report goes; the supervisor's socket when absent. */
  readonly requester?: HerdrRequester;
}

/** The supervisor's facades and steps the follow is built on ({@link sessionFollowFor}). */
export interface SupervisorFollowParts {
  readonly sendEnabled: boolean;
  readonly now: () => number;
  readonly client: Pick<HerdrClient, 'getAgent'>;
  readonly launchClient: Pick<HerdrLaunchClient, 'readPaneProcess'> | null;
  /** The supervisor's own socket; `null` when it was given stand-ins instead. */
  readonly socket: HerdrRequester | null;
  readonly audit: HerdrAuditLog;
  readonly log: (line: string) => void;
  inScope(info: HerdrAgentInfo): boolean;
  refresh(paneId: string): Promise<void>;
}

/** The supervisor's follow, or `null` without the registry reading, a requester or the process read. */
export function sessionFollowFor(
  deps: SessionFollowDeps | undefined, parts: SupervisorFollowParts,
): SessionFollow | null {
  const requester = deps?.requester ?? parts.socket;
  const { launchClient, log } = parts;
  if (deps === undefined || requester === null || launchClient === null) return null;
  return new SessionFollow({
    sendEnabled: parts.sendEnabled,
    projectsRoot: deps.projectsRoot ?? defaultStoreRoot(),
    now: parts.now,
    readRegistry: () => deps.readRegistry(),
  }, {
    getAgent: (paneId) => parts.client.getAgent(paneId),
    // Only the pids leave this step; the facade already narrows the answer to pid, name and argv0.
    panePids: async (paneId) => (await launchClient.readPaneProcess(paneId)).processes.map((proc) => proc.pid),
    report: (report) => reportAgentSession(requester, report),
    inScope: (info) => parts.inScope(info),
    confirmed: (paneId) => {
      parts.refresh(paneId).catch((err: unknown) => {
        log(`herdr: session follow refresh of ${paneId} threw an error — ${(err as Error).message}`);
      });
    },
    audit: parts.audit,
    log,
  });
}
