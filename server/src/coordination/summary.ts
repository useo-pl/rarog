/**
 * Coordination fields of the session summaries: `projectRoot` and `coordination`, laid over a summary from memory
 * ({@link SessionCoordination.overlay}), and the reads that keep that memory fresh: the main checkout of each session
 * directory, the thread files of each project seen, the git facts of each thread session and the coordinator the
 * registry holds. When a read or a session event changes what a summary carries, the sessions it touches get
 * `session-changed` through the port the manager binds. The thread state itself is the rule in `state.ts`; the Merge
 * events come from the transcript entries of the live coordinator and of its threads the followers pass in
 * (`merge-events.ts`). Each successful read of a project also lets the cards of its closed threads go
 * (`closed-cards.ts`), and a session whose pane is gone has its project read again for that; the one listener of
 * {@link SessionCoordination.onProjectRead} (the closed threads archive) hears the reads described there. Events of
 * the watcher can be lost, so a watched project is also read on a `state` event or a new conversation of a session in
 * it, and on a timer; these fallback reads are spaced per project. A failed read keeps the threads read before. It
 * writes no file.
 */
import path from 'node:path';
import type { BackgroundTask, ServerEvent, SessionCoordination as Coordination, SessionState, SessionSummary,
  ThreadMerge } from '@rarog/shared';
import { areaDiskOf, inExcludedOnDisk, inWorkAreaOnDisk } from '../config/work-area.ts';
import { DIRECT_DISK, type WorkAreaDisk } from '../folder-gate/disk.ts';
import type { GitArgsRunner } from '../git-status.ts';
import { hasBackgroundWork } from '../herdr/background/index.ts';
import { type ProjectResolution, ProjectRoots } from '../project-root.ts';
import { type ClosedCardsPort, forgetClosedThreadCards, goneCardProjects } from './closed-cards.ts';
import { MergeEvents } from './merge-events.ts';
import type { CoordinatorRegistry } from './registry.ts';
import { threadCoordination } from './state.ts';
import { isClosed, readProjectThreads, type ThreadFile } from './thread-file.ts';
import { ThreadGitFacts } from './thread-git.ts';
import { CoordinationWatcher } from './watch.ts';

/** What the overlay reads of a session of the manager. */
export interface CoordinatedSession {
  readonly id: string;
  readonly cwd: string;
  readonly state: SessionState;
  /** The conversation the session runs; a thread file names its thread session by it. */
  readonly engineSessionId: string | undefined;
  readonly backgroundTasks: readonly BackgroundTask[] | undefined;
}

/** The manager's side, bound once the manager exists; `cardReleased` and `forgetCards` serve `closed-cards.ts`. */
export interface CoordinationSessions extends ClosedCardsPort {
  session(id: string): CoordinatedSession | undefined;
  sessions(): Iterable<CoordinatedSession>;
  /** Sends `session-changed` with a fresh summary of the session. */
  emit(id: string): void;
  /**
   * The live processes of a conversation from the newest reading of the CLI process registry; `null` = unknown (no
   * reading, a failed one, or the conversation is not in it).
   */
  cliPids(conversation: string): readonly number[] | null;
}

/** The watcher of the coordinator directories, counted per main checkout (`watch.ts`). */
export interface CoordinationDirWatcher {
  watch(main: string): void;
  unwatch(main: string): void;
  close(): void;
}

export interface SessionCoordinationOptions {
  readonly registry: CoordinatorRegistry;
  /** The work area (`RAROG_HERDR_ROOTS`) and home, for the main checkout of a session directory. */
  readonly roots: readonly string[];
  readonly home: string;
  /** The server's git runner (`git-status.ts`). */
  readonly run: GitArgsRunner;
  readonly disk?: WorkAreaDisk;
  /**
   * Whether the session's process was started with the coordinator plugin; the registry gives the role only then.
   * Default: never, so no session holds the role.
   */
  readonly pluginOf?: (sessionId: string) => boolean;
  /** Default: {@link CoordinationWatcher} with its own debounce. */
  readonly watcher?: (onChange: (main: string) => void) => CoordinationDirWatcher;
  readonly now?: () => number;
}

/** The thread files of one project as last read, and the read in flight. */
interface Project {
  threads: readonly ThreadFile[];
  reading: boolean;
  again: boolean;
  /** Whether a successful read has settled the threads yet. */
  seen: boolean;
  /** A read the watcher or a caller asked for is pending: the listener hears it even when the threads are the same. */
  forced: boolean;
  /** When the last fallback read was started. */
  fallbackAt: number;
}

/** Fallback reads of each watched project on a timer, for watcher events that never arrive. */
const FALLBACK_READ_INTERVAL_MS = 45_000;
/** The least time between two fallback reads of one project; a burst of session events gives one read. */
const FALLBACK_READ_GAP_MS = 1_500;

/** A closed coordinator, or one whose process is gone, holds no role. */
const NOT_LIVE: ReadonlySet<SessionState> = new Set(['done', 'resumable']);

/**
 * The main checkout a session in `cwd` counts for: the project root of a worktree session, else the real path of
 * `cwd`. A Launch of a coordinator stores its project under the same string.
 */
export function projectOfSession(roots: Pick<ProjectRoots, 'peek'>, cwd: string, disk: WorkAreaDisk = DIRECT_DISK):
string {
  const root = roots.peek(cwd);
  if (root !== undefined) return root;
  try {
    return disk.sync('realpath', { path: cwd });
  } catch {
    return path.resolve(cwd);
  }
}

export class SessionCoordination {
  readonly #registry: CoordinatorRegistry;
  readonly #roots: ProjectRoots;
  readonly #disk: WorkAreaDisk;
  readonly #area: { readonly roots: readonly string[]; readonly home: string };
  readonly #git: ThreadGitFacts;
  readonly #watcher: CoordinationDirWatcher;
  readonly #pluginOf: (sessionId: string) => boolean;
  readonly #now: () => number;
  #port: CoordinationSessions | null = null;
  readonly #projects = new Map<string, Project>();
  /** Conversation → its thread file and project, over every project read. */
  readonly #threadOf = new Map<string, { readonly main: string; readonly thread: ThreadFile }>();
  /** Session id → the project whose coordinator role it held when last seen. */
  readonly #holding = new Map<string, string>();
  readonly #watched = new Set<string>();
  /** Session id → the merge state its last summary carried, so `since` stays while the state stays. */
  readonly #previous = new Map<string, ThreadMerge>();
  /** Session id → its last `coordination`, to tell whether a state event changed it. */
  readonly #shown = new Map<string, string>();
  /** Thread sessions whose first git read was asked. */
  readonly #gitAsked = new Set<string>();
  readonly #dirty = new Set<string>();
  readonly #merges: MergeEvents;
  #projectRead: ((main: string, threads: readonly ThreadFile[]) => void) | null = null;
  /** The timer of the fallback reads; runs while a project is watched. */
  #tick: NodeJS.Timeout | null = null;
  #flushQueued = false;
  #closed = false;

  constructor(opts: SessionCoordinationOptions) {
    this.#registry = opts.registry;
    this.#disk = opts.disk ?? DIRECT_DISK;
    this.#area = { roots: opts.roots, home: opts.home };
    this.#roots = new ProjectRoots({
      roots: opts.roots, home: opts.home, disk: this.#disk, changed: (cwd) => { this.#cwdChanged(cwd); },
    });
    this.#git = new ThreadGitFacts({ run: opts.run, disk: this.#disk });
    this.#pluginOf = opts.pluginOf ?? (() => false);
    this.#now = opts.now ?? ((): number => Date.now());
    this.#merges = new MergeEvents(this.#now);
    const onChange = (main: string): void => { this.#read(main); };
    this.#watcher = opts.watcher?.(onChange) ?? new CoordinationWatcher({ onChange });
  }

  bind(port: CoordinationSessions): void {
    this.#port = port;
  }

  /**
   * The one listener of the successful reads of a project's thread files, with the threads each found: the first read
   * of a project, a read whose threads changed, and every read the watcher or a caller asked for. A fallback read that
   * found the same threads is not heard.
   */
  onProjectRead(listener: (main: string, threads: readonly ThreadFile[]) => void): void {
    this.#projectRead = listener;
  }

  /**
   * The project of a session directory in three states, from the same reads as `projectRoot` (`ProjectRoots.resolve`):
   * the open projects key their entries by it.
   */
  resolveProject(cwd: string): Promise<ProjectResolution> {
    return this.#roots.resolve(cwd);
  }

  /** Reads the thread files of a project, as a summary that names it would; outside the work area it reads nothing. */
  readProject(main: string): void {
    this.#read(main);
  }

  /** The coordination fields over a summary the manager builds; answers from memory and starts the reads it lacks. */
  overlay(summary: SessionSummary, session: CoordinatedSession): void {
    if (this.#closed) return;
    const { projectRoot, coordination } = this.#fieldsOf(session);
    if (projectRoot !== undefined) summary.projectRoot = projectRoot;
    if (coordination !== undefined) summary.coordination = coordination;
  }

  /**
   * An event of the manager's stream. A state change moves the role of a coordinator and the merge state of a
   * thread, which a `state` frame does not carry, so the sessions whose `coordination` changed get `session-changed`;
   * a thread also reads its git facts again, because a write in its worktree that moved neither `HEAD` nor the index
   * is seen by no watcher. A `state` event also reads the session's project again when it is watched, since the
   * coordinator and its threads change state around their writes of thread files.
   */
  noteEvent(event: ServerEvent): void {
    if (this.#closed || (event.type !== 'state' && event.type !== 'git-status')) return;
    const session = this.#port?.session(event.sessionId);
    if (session === undefined) return;
    this.#refreshGit(session);
    if (event.type !== 'state') return;
    if (this.#shown.get(session.id) !== JSON.stringify(this.#fieldsOf(session).coordination)) {
      this.#markDirty(session.id);
    }
    this.#fallbackRead(projectOfSession(this.#roots, session.cwd, this.#disk));
  }

  /** The git watcher saw a change in these session directories. */
  gitChanged(cwds: readonly string[]): void {
    if (this.#closed) return;
    this.#roots.forget(cwds);
    const changed = new Set(cwds);
    for (const session of this.#port?.sessions() ?? []) if (changed.has(session.cwd)) this.#refreshGit(session);
  }

  /**
   * The session's pane runs another conversation (`/clear`, `/resume`); only its `engineSessionId` changed, which no
   * frame carries. The facts of the previous conversation go, and the session's summary is built again: that asks the
   * registry about the new conversation, so a coordinator that lost its role sends its threads fresh summaries too.
   * A watched project of the session is read again.
   */
  conversationChanged(sessionId: string): void {
    if (this.#closed) return;
    this.#previous.delete(sessionId);
    this.#shown.delete(sessionId);
    this.#gitAsked.delete(sessionId);
    this.#git.forget(sessionId);
    this.#markDirty(sessionId);
    const session = this.#port?.session(sessionId);
    if (session !== undefined) this.#fallbackRead(projectOfSession(this.#roots, session.cwd, this.#disk));
  }

  /**
   * The session's pane is gone and its card stays closed: the thread files of its project are read again, the
   * project known for its directory and the one its thread file was last found in, with no coordinator required.
   * The read that follows lets the card go when its thread is closed (`closed-cards.ts`).
   */
  paneGone(sessionId: string): void {
    if (this.#closed) return;
    const session = this.#port?.session(sessionId);
    if (session === undefined) return;
    const conversation = session.engineSessionId;
    const known = conversation === undefined ? undefined : this.#threadOf.get(conversation)?.main;
    const project = projectOfSession(this.#roots, session.cwd, this.#disk);
    for (const main of goneCardProjects(session.cwd, [known, project])) this.#read(main);
  }

  /** The session left the manager: it holds no role, and its thread memory goes. */
  forget(sessionId: string): void {
    this.#registry.ended(sessionId);
    this.#released(sessionId);
    this.#previous.delete(sessionId);
    this.#shown.delete(sessionId);
    this.#gitAsked.delete(sessionId);
    this.#git.forget(sessionId);
  }

  /** `checked` of the thread file of the session, from memory; `undefined` for no thread or no checked commit. */
  checkedOf(sessionId: string): string | undefined {
    const conversation = this.#port?.session(sessionId)?.engineSessionId;
    return (conversation === undefined ? undefined : this.#threadOf.get(conversation)?.thread.checked) ?? undefined;
  }

  /**
   * Whether a message from another session in the transcript of `conversation` is a prompt bubble: for a thread of a
   * live coordinator, whose work arrives that way, and for a live coordinator, whose threads report that way. Answers
   * from memory, synchronously, at every line a follower reads.
   */
  crossSessionPrompts(conversation: string): boolean {
    if (this.#closed) return false;
    const found = this.#threadOf.get(conversation);
    if (found !== undefined && this.#registry.coordinatorOf(found.main) !== undefined) return true;
    return this.#coordinatorRunning(conversation) !== undefined;
  }

  /**
   * One entry a follower read from the transcript of `conversation`, live, in file order. A live coordinator's entries
   * count: a Merge prompt makes its thread `merging`, the end of its turn ends that. So do a thread's: a message whose
   * sender process the CLI process registry lists for its live coordinator's conversation sends it back.
   */
  transcriptEntry(conversation: string, entry: unknown): void {
    if (this.#closed) return;
    const found = this.#threadOf.get(conversation);
    if (found !== undefined) {
      const pids = (one: string): readonly number[] | null => this.#port?.cliPids(one) ?? null;
      if (this.#merges.threadEntry(found.main, found.thread.name, entry, pids)) this.#threadTouched(found.thread);
    }
    const project = this.#coordinatorRunning(conversation);
    if (project === undefined) return;
    const threads = this.#projects.get(project)?.threads ?? [];
    for (const name of this.#merges.coordinatorEntry(project, conversation, entry, threads)) {
      this.#threadTouched(threads.find((thread) => thread.name === name));
    }
  }

  /** The project whose live coordinator runs `conversation` now. */
  #coordinatorRunning(conversation: string): string | undefined {
    for (const [sessionId, project] of this.#holding) {
      if (this.#registry.coordinatorOf(project) !== sessionId) continue;
      if (this.#port?.session(sessionId)?.engineSessionId === conversation) return project;
    }
    return undefined;
  }

  /** The sessions running the thread's conversation get fresh summaries. */
  #threadTouched(thread: ThreadFile | undefined): void {
    if (thread === undefined) return;
    for (const session of this.#port?.sessions() ?? []) {
      if (session.engineSessionId === thread.session) this.#markDirty(session.id);
    }
  }

  close(): void {
    this.#closed = true;
    this.#watcher.close();
    this.#syncTick();
  }

  #fieldsOf(session: CoordinatedSession): { projectRoot?: string; coordination?: Coordination } {
    const projectRoot = this.#roots.peek(session.cwd);
    const project = projectOfSession({ peek: () => projectRoot }, session.cwd, this.#disk);
    if (!this.#projects.has(project)) this.#read(project);
    this.#observe(session, project);
    let coordination: Coordination | undefined;
    if (this.#registry.coordinatorOf(project) === session.id) {
      const open = (this.#projects.get(project)?.threads ?? []).filter((thread) => !isClosed(thread)).length;
      coordination = { role: 'coordinator', threads: open };
    } else {
      const found = session.engineSessionId === undefined ? undefined : this.#threadOf.get(session.engineSessionId);
      if (found !== undefined) coordination = this.#threadRole(session, found.main, found.thread);
      else this.#previous.delete(session.id);
    }
    this.#shown.set(session.id, JSON.stringify(coordination));
    return {
      ...(projectRoot === undefined ? {} : { projectRoot }),
      ...(coordination === undefined ? {} : { coordination }),
    };
  }

  #inArea(main: string): boolean {
    try {
      const area = areaDiskOf(this.#disk);
      return !inExcludedOnDisk(main, this.#area.roots, this.#area.home, area)
        && inWorkAreaOnDisk(main, this.#area.roots, this.#area.home, area);
    } catch {
      return false;
    }
  }

  /** Asks the registry whether the session is its project's coordinator; a changed holder touches the project. */
  #observe(session: CoordinatedSession, project: string): void {
    if (NOT_LIVE.has(session.state)) this.#registry.ended(session.id);
    else {
      this.#registry.observe({
        sessionId: session.id, project, conversation: session.engineSessionId, plugin: this.#pluginOf(session.id),
      });
    }
    const held = this.#registry.coordinatorOf(project) === session.id ? project : undefined;
    const before = this.#holding.get(session.id);
    if (held === before) return;
    if (held === undefined) {
      this.#released(session.id);
      return;
    }
    this.#released(session.id);
    this.#holding.set(session.id, held);
    if (session.engineSessionId !== undefined) this.#merges.started(held, session.engineSessionId);
    this.#holderChanged(held, session.id);
  }

  #released(sessionId: string): void {
    const project = this.#holding.get(sessionId);
    if (project === undefined) return;
    this.#holding.delete(sessionId);
    this.#merges.ended(project);
    this.#holderChanged(project, sessionId);
  }

  /** The project gained or lost its coordinator: the watcher follows, and its threads get fresh summaries. */
  #holderChanged(project: string, holder: string): void {
    // A project outside the work area, or in an excluded folder, is never watched nor read.
    const live = this.#registry.coordinatorOf(project) !== undefined && this.#inArea(project);
    if (live && !this.#watched.has(project)) {
      this.#watched.add(project);
      this.#watcher.watch(project);
      // Thread files written while nobody watched.
      this.#read(project);
    } else if (!live && this.#watched.delete(project)) {
      this.#watcher.unwatch(project);
    }
    this.#syncTick();
    for (const session of this.#port?.sessions() ?? []) {
      if (session.id === holder) continue;
      const conversation = session.engineSessionId;
      if (conversation !== undefined && this.#threadOf.get(conversation)?.main === project) this.#markDirty(session.id);
    }
  }

  #threadRole(session: CoordinatedSession, main: string, thread: ThreadFile): Coordination {
    if (!this.#gitAsked.has(session.id)) this.#refreshGit(session);
    const git = this.#git.get(session.id);
    const coordinatorId = this.#registry.coordinatorOf(main);
    const coordinator = coordinatorId === undefined ? undefined : this.#port?.session(coordinatorId);
    const role = threadCoordination(thread.name, {
      file: {
        ...(thread.checked === null ? {} : { checked: thread.checked }),
        ...(thread.merged === null ? {} : { merged: thread.merged }),
      },
      session: { state: session.state, backgroundWork: hasBackgroundWork(session.state, session.backgroundTasks) },
      git: {
        ...(git?.head == null ? {} : { head: git.head }),
        ...(git?.clean == null ? {} : { clean: git.clean }),
        commits: git?.commits ?? 0, files: git?.files ?? 0,
      },
      ...(coordinator === undefined ? {} : { coordinator: { id: coordinator.id, state: coordinator.state } }),
      events: this.#merges.eventsOf(main, thread.name),
    }, new Date(this.#now()).toISOString(), this.#previous.get(session.id));
    // Unknown counts (no branch, a failed read, no read yet) give no merge state rather than a made-up 0, except for
    // `merged`: a merged branch has no commits over the main branch, so its counts are 0 even once it is deleted.
    if (role.merge !== undefined && role.merge.state !== 'merged' && (git?.commits == null || git.files == null)) {
      delete role.merge;
    }
    // An abandoned thread is offered no Merge and shows no merge state.
    if (thread.abandoned !== null) delete role.merge;
    if (role.merge === undefined) this.#previous.delete(session.id);
    else this.#previous.set(session.id, role.merge);
    return role;
  }

  /** Reads the git facts of a thread session again; a change sends its summary. */
  #refreshGit(session: CoordinatedSession): void {
    const conversation = session.engineSessionId;
    const found = conversation === undefined ? undefined : this.#threadOf.get(conversation);
    if (found === undefined) return;
    this.#gitAsked.add(session.id);
    void this.#git.refresh(session.id, found.main, found.thread).then((changed) => {
      if (changed) this.#markDirty(session.id);
    }, () => undefined);
  }

  /** The fallback timer runs while a project is watched and the overlay is open. */
  #syncTick(): void {
    const wanted = !this.#closed && this.#watched.size > 0;
    if (wanted && this.#tick === null) {
      this.#tick = setInterval(() => {
        for (const main of this.#watched) this.#fallbackRead(main);
      }, FALLBACK_READ_INTERVAL_MS);
      this.#tick.unref();
    } else if (!wanted && this.#tick !== null) {
      clearInterval(this.#tick);
      this.#tick = null;
    }
  }

  /**
   * A read besides the watcher, whose events can be lost below `fs.watch`: only of a watched project, and at most one
   * per {@link FALLBACK_READ_GAP_MS}. The reads the watcher asks for are never held back.
   */
  #fallbackRead(main: string): void {
    if (this.#closed || !this.#watched.has(main)) return;
    const now = this.#now();
    const known = this.#projects.get(main);
    if (known !== undefined && now - known.fallbackAt < FALLBACK_READ_GAP_MS) return;
    this.#read(main, true);
    const project = this.#projects.get(main);
    if (project !== undefined) project.fallbackAt = now;
  }

  /**
   * Reads the thread files of a project; a read asked while one runs runs once more after it. A project outside the
   * work area, or in an excluded folder, is never read: it holds no threads. A failed read keeps the threads read
   * before, so a passing refusal unlinks no thread.
   */
  #read(main: string, fallback = false): void {
    if (this.#closed) return;
    let project = this.#projects.get(main);
    if (project === undefined) {
      project = { threads: [], reading: false, again: false, seen: false, forced: false, fallbackAt: -Infinity };
      this.#projects.set(main, project);
    }
    if (!this.#inArea(main)) return;
    if (!fallback) project.forced = true;
    if (project.reading) {
      project.again = true;
      return;
    }
    const entry = project;
    entry.reading = true;
    void (async () => {
      try {
        do {
          entry.again = false;
          const forced = entry.forced;
          entry.forced = false;
          const read = await readProjectThreads(main, this.#disk);
          if (this.#closed) return;
          if (read.ok) {
            const first = !entry.seen;
            entry.seen = true;
            const changed = this.#settle(main, entry, read.threads);
            if (this.#port !== null) forgetClosedThreadCards(read, this.#port);
            if (forced || first || changed) this.#projectRead?.(main, read.threads);
          }
        } while (entry.again);
      } catch {
        // `readProjectThreads` answers a refusal instead of throwing; nothing to keep from an unexpected throw.
      } finally {
        entry.reading = false;
      }
    })();
  }

  /**
   * New thread files of a project: the index follows, and the sessions they name get fresh summaries. Answers whether
   * the threads changed.
   */
  #settle(main: string, project: Project, threads: readonly ThreadFile[]): boolean {
    const before = project.threads;
    project.threads = threads;
    if (JSON.stringify(before) === JSON.stringify(threads)) return false;
    const touched = new Set<string>();
    for (const thread of before) {
      touched.add(thread.session);
      if (this.#threadOf.get(thread.session)?.main === main) this.#threadOf.delete(thread.session);
    }
    for (const thread of threads) {
      touched.add(thread.session);
      this.#threadOf.set(thread.session, { main, thread });
      if (thread.merged !== null) this.#merges.merged(main, thread.name);
    }
    const holder = this.#registry.coordinatorOf(main);
    if (holder !== undefined) this.#markDirty(holder);
    for (const session of this.#port?.sessions() ?? []) {
      if (session.engineSessionId === undefined || !touched.has(session.engineSessionId)) continue;
      this.#markDirty(session.id);
      this.#refreshGit(session);
    }
    return true;
  }

  /** The main checkout of a session directory changed: its sessions get fresh summaries. */
  #cwdChanged(cwd: string): void {
    for (const session of this.#port?.sessions() ?? []) if (session.cwd === cwd) this.#markDirty(session.id);
  }

  /** Sends the summaries of touched sessions once, after the code that touched them, never inside a summary build. */
  #markDirty(sessionId: string): void {
    if (this.#closed) return;
    this.#dirty.add(sessionId);
    if (this.#flushQueued) return;
    this.#flushQueued = true;
    queueMicrotask(() => {
      this.#flushQueued = false;
      const ids = [...this.#dirty];
      this.#dirty.clear();
      if (this.#closed) return;
      for (const id of ids) this.#port?.emit(id);
    });
  }
}
