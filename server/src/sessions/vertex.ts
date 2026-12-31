/**
 * Which sessions belong to Google Vertex. Two facts, each `true`, `false` or `undefined` for "not known yet":
 *
 * - `vertex`: the CONVERSATION is from Vertex. It is marked for good (`VertexMarkers`) once an answer in its file has
 *   the Vertex id, a process that writes it was started with the owner's Vertex settings file, or it continues a
 *   Vertex conversation: content of one stands in it (`vertex-origins.ts`: a fork, a copy, a compaction), or the same
 *   process moved to it (`/clear`).
 * - `vertexProcess`: the PROCESS that runs the conversation now sends it to Vertex. Its argv names a settings file that
 *   is good, and no answer from elsewhere came since it started. `claude --resume` without the file runs on the
 *   subscription, so a Vertex conversation in a new process starts from "not known" again. A process the server started
 *   there itself counts as on Vertex from the start on, until its argv or an answer says otherwise.
 *
 * "Not from Vertex" is a promise that others act on (the voice agent may read the session), so it takes a proof: no
 * marker, the conversation file and the files its content came from read to their ends, and the argv of a process the
 * registry lists now. Once the process ended or moved to another conversation, its file counts as read only by a read
 * that began after that. Whatever cannot be read leaves `undefined`, never `false`.
 *
 * The module exists only when `rarog vertex set` turned the protection on (`bootstrap/vertex.ts`). It answers from
 * memory; {@link VertexSessions.sweep} and {@link VertexSessions.settle} read.
 */
import { realpath } from 'node:fs/promises';
import path from 'node:path';
import type { SessionState } from '@rarog/shared';
import { isStateOnlyEngine } from '../herdr/engines.ts';
import type { StateOnlyEngine } from '../herdr/engines.ts';
import { forkedConversation, vertexSettingsArgument } from '../herdr/vertex-cli.ts';
import { checkVertexSettings } from '../herdr/vertex-settings.ts';
import { VertexTranscript } from '../herdr/vertex-transcript.ts';
import { GONE } from './coordinator-start.ts';
import { instanceOf } from './pane-process.ts';
import type {
  CliProcess, PaneProcessPort, PaneProcessReader, PaneProcessSession, PaneProcessesRead,
} from './pane-process.ts';
import { VertexOrigins } from './vertex-origins.ts';
import type { VertexMarkers } from './vertex-store.ts';

/** `undefined` = not known yet. */
export interface VertexFacts {
  /** The conversation is from Vertex. */
  readonly vertex: boolean | undefined;
  /** The session's current process runs on Vertex; `false` also without a process. */
  readonly vertexProcess: boolean | undefined;
}

/** What the module reads of a session (`Session`). */
export interface VertexSession extends PaneProcessSession {
  readonly state: SessionState;
  readonly cwd: string;
  readonly engine: StateOnlyEngine | undefined;
  readonly outOfScope: boolean | undefined;
}

export interface VertexConfig {
  readonly markers: VertexMarkers;
  /** The settings files a Vertex process is started with: the configured one and the one last checked. */
  readonly settingsFiles: readonly string[];
  /** Directory of the server's own copies of the settings file, `<sha256>.json` each. */
  readonly copiesDir: string;
  readonly readProcesses: PaneProcessesRead;
  readonly log: (line: string) => void;
  /** Root of the Claude Code store; by default `~/.claude/projects`. */
  readonly storeRoot?: string | undefined;
  /** Tests: the clock; by default `Date.now`. */
  readonly now?: (() => number) | undefined;
}

/** What the argv of a session's process says; nothing else of it is kept. */
export interface VertexProcessFact {
  /** Started with a Vertex settings file, so its conversation is from Vertex. */
  readonly namesSettings: boolean;
  /** That file also sends the process there: Claude Code skips a broken one and runs on the subscription. */
  readonly onVertex: boolean;
  /** The conversation it was started to fork; `null` = none. */
  readonly forks: string | null;
}

/** A sweep looks for a missing conversation file again after this time; {@link VertexSessions.settle} at once. */
const MISSING_FILE_RETRY_MS = 5_000;

const COPY_NAME = /^[0-9a-f]{64}\.json$/;

/** The real path, or `null` when nothing stands there; any other error is not an answer and rejects. */
async function realpathOrNull(file: string): Promise<string | null> {
  try {
    return await realpath(file);
  } catch (error) {
    const code = (error as { code?: unknown }).code;
    if (code === 'ENOENT' || code === 'ENOTDIR') return null;
    throw error;
  }
}

/** Whose Vertex settings `file` is: a copy the server made, the owner's file, or `null` for any other file. */
async function vertexSettingsOf(
  file: string, config: Pick<VertexConfig, 'settingsFiles' | 'copiesDir'>,
): Promise<'copy' | 'owner' | null> {
  const isCopy = (dir: string, of: string): boolean => path.dirname(of) === dir && COPY_NAME.test(path.basename(of));
  if (isCopy(config.copiesDir, file)) return 'copy';
  if (config.settingsFiles.includes(file)) return 'owner';
  const real = await realpathOrNull(file);
  if (real === null) return null;
  for (const source of config.settingsFiles) if (await realpathOrNull(source) === real) return 'owner';
  const copies = await realpathOrNull(config.copiesDir);
  return copies !== null && isCopy(copies, real) ? 'copy' : null;
}

/**
 * The Vertex facts of one argv; rejects when the disk could not tell which file it names. A copy never changes and was
 * checked before it was made, so its path is enough. The owner's file may have changed since its check, so it counts
 * for the process only when it is good now.
 */
export async function vertexProcessFact(
  argv: readonly string[], config: Pick<VertexConfig, 'settingsFiles' | 'copiesDir'>,
): Promise<VertexProcessFact> {
  const file = vertexSettingsArgument(argv);
  const whose = file === null ? null : await vertexSettingsOf(file, config);
  return {
    namesSettings: whose !== null,
    onVertex: whose === 'copy' || (whose === 'owner' && file !== null && (await checkVertexSettings(file)).ok),
    forks: forkedConversation(argv),
  };
}

/** What is known of one conversation a session writes or wrote. */
interface Watch {
  readonly conversation: string;
  readonly file: VertexTranscript;
  /** When the session was first seen in this conversation. */
  readonly since: number;
  /** Found to be from Vertex: stays so. */
  vertex: boolean;
  /** Handed to the markers, which also write it again after a failure. */
  marked: boolean;
  /** The conversation its process was started to fork: the file names it only from the first prompt on. */
  forks: string | null;
  /** Processes the registry last listed for the conversation; `null` = never seen running. */
  processes: readonly CliProcess[] | null;
  /**
   * The session writes the conversation no more: its process ended or moved to another one. `read`: a read that began
   * after that reached the end of the file or found none; an earlier one may have missed the last lines. `undefined`
   * = it writes.
   */
  over: { read: boolean } | undefined;
  /** The conversation the session wrote before, until its file is read to the end after the move. */
  from: Watch | undefined;
  /** Whether it continues that one as a Vertex conversation: settled once, near the move; `undefined` = not yet. */
  continues: boolean | undefined;
  /** The conversation before is known, or looked for in the file ({@link VertexSessions.#lookBefore}). */
  looked: boolean;
  readAt: number;
}

/** Whether the process may have written the conversation; without a known start the pid alone tells. */
const writes = ({ processes }: Watch, { pid, startedAt }: CliProcess): boolean => processes === null
  || processes.some((one) => one.pid === pid
    && (one.startedAt === startedAt || one.startedAt === undefined || startedAt === undefined));

/** The conversations whose content the one of `watch` goes on with. */
const parentsOf = ({ file, forks }: Watch): readonly string[] =>
  (forks === null ? [...file.forkedFrom] : [forks, ...file.forkedFrom]);

/** A process the server started on Vertex. */
interface StartedProcess {
  /** Right before the start, epoch ms: no process and no answer of before is of this one. */
  readonly at: number;
  /** Its instance, once the registry lists it; `null` = not listed yet. */
  process: string | null;
  /** An answer from elsewhere came since: stays so, also when the conversation it stands in is let go. */
  strayed: boolean;
}

const NOT_VERTEX: VertexFacts = { vertex: false, vertexProcess: false };
const UNKNOWN: VertexFacts = { vertex: undefined, vertexProcess: undefined };

export class VertexSessions {
  readonly #config: VertexConfig;
  readonly #port: PaneProcessPort;
  readonly #processes: PaneProcessReader<VertexSession, VertexProcessFact>;
  readonly #origins: VertexOrigins;
  /** Keyed by the session object, so the memory ends with its card. */
  readonly #watches = new WeakMap<VertexSession, Watch>();
  /**
   * Process instances after whose start an answer from elsewhere came, in any conversation they wrote; without a known
   * start it may be older than the process. Kept to the end of the server, a short text per process.
   */
  readonly #strayed = new Set<string>();
  /** Sessions whose process the server started on Vertex; gone with the card, so only for that start. */
  readonly #started = new WeakMap<VertexSession, StartedProcess>();
  #sweeping = false;
  #writeFailed = false;

  constructor(
    config: VertexConfig, port: PaneProcessPort, processes: PaneProcessReader<VertexSession, VertexProcessFact>,
  ) {
    this.#config = config;
    this.#port = port;
    this.#processes = processes;
    const { markers, storeRoot } = config;
    this.#origins = new VertexOrigins({ markers, storeRoot, mark: (conversation) => { this.#mark(conversation); } });
    // A conversation found to be from Vertex is marked at once, before anything asks about it.
    processes.onTaken((session) => { this.factsOf(session); });
  }

  /** The facts as known now, without reading. A Codex or Antigravity session is never from Vertex. */
  factsOf(session: VertexSession): VertexFacts {
    if (isStateOnlyEngine(session.engine)) return NOT_VERTEX;
    if (session.engineSessionId === undefined || session.outOfScope === true) return UNKNOWN;
    const watch = this.#watchOf(session, session.engineSessionId);
    const live = this.#port.cliProcesses(watch.conversation);
    if (live !== null) {
      watch.processes = live;
      for (const proc of live) this.#noteStray(watch, proc);
    }
    const facts = GONE.has(session.state) ? this.#endedFacts(watch) : this.#liveFacts(session, watch, live);
    if (live !== null || GONE.has(session.state)) this.#letGo(watch);
    return facts;
  }

  /** The server starts the process of the session on Vertex; `at`: right before that. */
  started(session: VertexSession, at: number): void {
    this.#started.set(session, { at, process: null, strayed: false });
  }

  /** The pane may hold another process than the one started: herdr starts its panes again without the settings. */
  reattached(session: VertexSession): void {
    this.#started.delete(session);
    this.#processes.forget(session);
  }

  #endedFacts(watch: Watch): VertexFacts {
    watch.over ??= { read: false };
    return { vertex: this.#fromVertex(watch, { left: false, ended: true }), vertexProcess: false };
  }

  #liveFacts(session: VertexSession, watch: Watch, live: readonly CliProcess[] | null): VertexFacts {
    watch.over = undefined;
    const reading = this.#processes.readingOf(session);
    if (reading?.facts.namesSettings === true) this.#found(watch);
    watch.forks ??= reading?.facts.forks ?? null;
    // A reading outlives a registry that lists nothing (`pane-process.ts`), so "no" takes a process listed now.
    const own = reading === undefined ? undefined
      : live?.find((proc) => instanceOf(proc) === instanceOf(reading));
    const proved = reading === undefined || own === undefined ? undefined
      : reading.facts.onVertex && this.#onlyVertexAnswers(session, watch, own);
    // Asked every time: it remembers an answer from elsewhere before the file it stands in is let go.
    const started = this.#startedOnVertex(session, watch, live);
    return {
      vertex: this.#fromVertex(watch, { left: false, ended: own !== undefined }),
      vertexProcess: proved ?? started,
    };
  }

  /**
   * What the start by the server alone tells: `true` while the process it started runs, `false` after an answer from
   * elsewhere since then, `undefined` = no such start, or the registry lists other processes and not that one. Listed
   * processes older than the start are of a registry read before it.
   */
  #startedOnVertex(
    session: VertexSession, current: Watch, live: readonly CliProcess[] | null,
  ): boolean | undefined {
    const started = this.#started.get(session);
    if (started === undefined) return undefined;
    const since = live?.filter((proc) => proc.startedAt === undefined || proc.startedAt >= started.at) ?? [];
    const [only] = since;
    if (started.process === null && since.length === 1 && only !== undefined) started.process = instanceOf(only);
    const listed = since.some((proc) => instanceOf(proc) === started.process);
    if (started.process === null ? since.length > 0 : !listed) return undefined;
    for (let watch: Watch | undefined = current; watch !== undefined; watch = watch.from) {
      if ((watch.file.otherAnswerAt ?? 0) >= started.at) started.strayed = true;
    }
    return !started.strayed;
  }

  /**
   * After a reading of the CLI registry: reads what the conversation files and the panes' processes gained, one file
   * at a time. A sweep that comes while the previous one still reads starts no other.
   */
  sweep(sessions: Iterable<VertexSession>): void {
    this.#config.markers.writeAgain();
    const all = [...sessions];
    for (const session of all) this.factsOf(session);
    if (this.#sweeping) return;
    this.#sweeping = true;
    void this.#readFiles(all).finally(() => { this.#sweeping = false; });
  }

  /**
   * The facts after everything a read can add now: the argv of the process, the conversation file to its end and the
   * files its content came from. For a decision that must not act on an older answer; a reading of the CLI registry
   * is not started here.
   */
  async settle(session: VertexSession): Promise<VertexFacts> {
    this.factsOf(session);
    // First, because the argv of a fork names one of the files to read.
    await this.#processes.settled(session);
    const toEnd = (file: VertexTranscript): Promise<void> => file.readToEnd();
    for (let watch = this.#watches.get(session); watch !== undefined; watch = watch.from) {
      await this.#read(watch, toEnd);
      if (!watch.vertex) await this.#origins.read(watch.conversation, parentsOf(watch), session.cwd, toEnd);
    }
    return this.factsOf(session);
  }

  /**
   * Whether a conversation is from Vertex by its id alone, for a new process on it: the marker, then its file read to
   * the end. `undefined` = the markers or the file could not be read. A conversation without a file is not from
   * Vertex, because nothing was written to it. One without a Vertex answer is asked about through the conversations
   * it goes on from: Rarog may have seen none of them.
   */
  async ofConversation(conversation: string, cwd: string): Promise<boolean | undefined> {
    const { markers, storeRoot: root } = this.#config;
    if (markers.has(conversation) === true) return true;
    const file = new VertexTranscript({ root, cwd, conversation });
    await file.readToEnd();
    if (!file.vertex) await this.#origins.read(conversation, file.forkedFrom, cwd, (before) => before.readToEnd());
    const vertex = file.vertex || this.#origins.fromVertex(conversation, file.forkedFrom);
    if (vertex === true) this.#mark(conversation);
    // Asked after the reads: a session may have marked the conversation meanwhile.
    const marked = markers.has(conversation);
    if (marked !== false) return marked;
    return file.complete || file.missing ? vertex : undefined;
  }

  async #readFiles(sessions: readonly VertexSession[]): Promise<void> {
    for (const session of sessions) {
      for (let watch = this.#watches.get(session); watch !== undefined; watch = watch.from) {
        const { file, over, readAt } = watch;
        const settled = file.missing && over?.read !== false && this.#now() - readAt < MISSING_FILE_RETRY_MS
          || file.complete && over?.read === true;
        if (!settled) await this.#read(watch, () => file.read());
        await this.#sweepOrigins(watch, session.cwd);
      }
      this.factsOf(session);
    }
  }

  /** A file before that is gone does not come back, and an ended conversation takes no more over. */
  async #sweepOrigins(watch: Watch, cwd: string): Promise<void> {
    const { conversation, over } = watch;
    const parents = parentsOf(watch);
    if (watch.vertex || (over?.read === true && this.#origins.fromVertex(conversation, parents) !== undefined)) return;
    await this.#origins.read(conversation, parents, cwd, (file) => (file.missing ? Promise.resolve() : file.read()));
  }

  async #read(watch: Watch, read: (file: VertexTranscript) => Promise<void>): Promise<void> {
    const { file, over } = watch;
    watch.readAt = this.#now();
    await read(file);
    if (over !== undefined && (file.complete || file.missing)) over.read = true;
  }

  #now(): number {
    return (this.#config.now ?? Date.now)();
  }

  #watchOf(session: VertexSession, conversation: string): Watch {
    const known = this.#watches.get(session);
    if (known?.conversation === conversation) return known;
    if (known !== undefined) known.over = { read: false };
    const watch = this.#newWatch(session, conversation);
    if (known !== undefined) {
      watch.from = known;
      watch.continues = undefined;
      watch.looked = true;
    }
    this.#watches.set(session, watch);
    return watch;
  }

  #newWatch(session: VertexSession, conversation: string): Watch {
    return {
      conversation, since: this.#now(), vertex: false, marked: false, forks: null, processes: null, over: undefined,
      from: undefined, continues: false, looked: false, readAt: 0,
      file: new VertexTranscript({ root: this.#config.storeRoot, cwd: session.cwd, conversation }),
    };
  }

  /**
   * A server started after a `/clear` did not see the move, so it finds the conversation before in the file of the new
   * one. Only for {@link VertexSessions.#onlyVertexAnswers}: whether the new one continues it is not asked. `seen`: the
   * conversations looked at on the way here; files that name each other end the look back.
   */
  #lookBefore(session: VertexSession, watch: Watch, seen: ReadonlySet<string>): void {
    if (watch.looked || !watch.file.complete) return;
    watch.looked = true;
    const { clearedFrom } = watch.file;
    if (clearedFrom === undefined || seen.has(clearedFrom)) return;
    watch.from = this.#newWatch(session, clearedFrom);
    watch.from.over = { read: false };
  }

  /**
   * Whether the conversation of `watch` is from Vertex. `left`: the session has moved on from it, so a file that never
   * appeared holds nothing. `ended`: its process ended, or the registry lists it and its argv is read, so nothing more
   * can come from there.
   */
  #fromVertex(watch: Watch, seen: { readonly left: boolean; readonly ended: boolean }): boolean | undefined {
    const { conversation, file } = watch;
    // First, because it also settles the conversations before this one.
    const continues = this.#continuesVertex(watch, seen.ended);
    const marked = this.#config.markers.has(conversation);
    if (marked === true) watch.marked = true;
    const vertex = marked === true || watch.vertex || continues === true || file.vertex
      || this.#origins.fromVertex(conversation, parentsOf(watch));
    if (vertex === true) {
      this.#found(watch);
      return true;
    }
    const read = watch.over?.read !== false && (file.complete || (seen.left && file.missing));
    return vertex === false && continues === false && marked === false && read && seen.ended ? false : undefined;
  }

  /**
   * Whether the session came to this conversation from a Vertex one in the same process, so `/clear` does not lose
   * the mark. Another process in the pane does not continue it, and neither does an older conversation the process
   * opened: that one has answers from before the move.
   */
  #continuesVertex(watch: Watch, ended: boolean): boolean | undefined {
    const { from, file, processes } = watch;
    if (from === undefined) return watch.continues;
    const before = this.#fromVertex(from, { left: true, ended: true });
    if (watch.continues !== undefined || before === undefined) return watch.continues;
    if (before && (!(file.complete || file.missing) || (processes === null && !ended))) return undefined;
    const sameProcess = processes === null || processes.some((proc) => writes(from, proc));
    const older = file.otherAnswerAt !== undefined && file.otherAnswerAt < watch.since;
    watch.continues = before && sameProcess && !older;
    return watch.continues;
  }

  /** Lets go of the conversations before, the oldest first, once their files can add nothing. */
  #letGo(watch: Watch): void {
    const { from } = watch;
    if (from === undefined) return;
    this.#letGo(from);
    const settled = watch.vertex || watch.continues !== undefined;
    if (settled && from.from === undefined && from.over?.read === true) watch.from = undefined;
  }

  /** Remembers a process that an answer from elsewhere may be of, in this conversation or in one before it. */
  #noteStray(current: Watch, proc: CliProcess): void {
    for (let watch: Watch | undefined = current; watch !== undefined; watch = watch.from) {
      const at = watch.file.otherAnswerAt;
      if (at !== undefined && at >= (proc.startedAt ?? 0) && writes(watch, proc)) {
        this.#strayed.add(instanceOf(proc));
      }
    }
  }

  /**
   * Whether every answer since the start of the process came from Vertex, in each conversation it wrote; `undefined`
   * while one of them is not read to its end, or when an answer from elsewhere may be of an earlier process.
   */
  #onlyVertexAnswers(session: VertexSession, current: Watch, proc: CliProcess): boolean | undefined {
    if (this.#strayed.has(instanceOf(proc))) return proc.startedAt === undefined ? undefined : false;
    const seen = new Set<string>();
    for (let watch: Watch | undefined = current; watch !== undefined; watch = watch.from) {
      seen.add(watch.conversation);
      this.#lookBefore(session, watch, seen);
      const { file, over } = watch;
      if (writes(watch, proc) && (over?.read === false || !(file.complete || file.missing))) return undefined;
    }
    return true;
  }

  /** The conversation is from Vertex: remembered here and marked for every session. */
  #found(watch: Watch): void {
    watch.vertex = true;
    if (watch.marked) return;
    watch.marked = true;
    this.#mark(watch.conversation);
  }

  /** Marks the conversation; one that cannot be written holds in memory and is logged once. */
  #mark(conversation: string): void {
    try {
      this.#config.markers.mark(conversation);
    } catch (error) {
      if (this.#writeFailed) return;
      this.#writeFailed = true;
      const code = (error as { code?: unknown }).code;
      this.#config.log(`vertex: cannot mark a conversation (${typeof code === 'string' ? code : 'error'});`
        + ' its protection lasts until a restart of the server');
    }
  }
}
