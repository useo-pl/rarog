/**
 * Start of a project coordinator, decided before anything exists in herdr. A Launch with the coordinator switch
 * reserves its project's role in the coordinator registry; a resume of the conversation the registry keeps for the
 * project reserves it again; a fork and any other resume stay ordinary. A reserved start gets the plugin copy for
 * `--plugin-dir` and `/rarog:coordinator` as its first prompt, and its ticket settles the reservation exactly once.
 * The module starts no process and writes no session state; the plugin path comes from the copy it made, never from
 * the client.
 */
import path from 'node:path';
import type { SessionState } from '@rarog/shared';
import { say } from '@rarog/shared/sentences';
import type { CoordinatorRegistry, CoordinatorReservation } from '../coordination/registry.ts';
import { projectOfSession } from '../coordination/summary.ts';
import { DIRECT_DISK, type WorkAreaDisk } from '../folder-gate/disk.ts';
import { DISK_LAYOUT } from '../herdr/commands/registry.ts';
import type { PluginCopyResult } from '../herdr/plugin-copy.ts';
import { BadRequestError, BadStateError } from './errors.ts';

/** The coordinator skill of the plugin; every coordinator start and resume sends it first, so its rules are fresh. */
export const COORDINATOR_SKILL_COMMAND = '/rarog:coordinator';

/** A process whose state is one of these is gone, so it runs from no plugin copy. */
export const GONE: ReadonlySet<SessionState> = new Set(['done', 'resumable']);

/**
 * First prompt of a coordinator start: the skill command with the user's prompt as its arguments. A prompt that
 * already starts with the command (the start prompt sent again after a hook blocked it) stays as it is.
 */
export function coordinatorPrompt(prompt: string | undefined): string {
  const own = prompt ?? '';
  if (own.trim() === '') return COORDINATOR_SKILL_COMMAND;
  const first = /^\S+/.exec(own.trimStart())?.[0] ?? '';
  return first.toLowerCase() === COORDINATOR_SKILL_COMMAND ? own : `${COORDINATOR_SKILL_COMMAND} ${own}`;
}

/** The user's words of a coordinator's start prompt (the text after the skill command) for the card label. */
export function coordinatorLabel(text: string): string | null {
  const trimmed = text.trim();
  const own = trimmed.toLowerCase().startsWith(COORDINATOR_SKILL_COMMAND)
    ? trimmed.slice(COORDINATOR_SKILL_COMMAND.length).trim()
    : trimmed;
  return own === '' ? null : own;
}

/** What a session tells about its process for the copy cleanup. */
export interface PluginCopyUser {
  readonly state: SessionState;
  /**
   * The copy the process runs from: `null` = none, `undefined` = not known (a found pane not read yet,
   * `sessions/plugin-recovery.ts`).
   */
  readonly pluginDir: string | null | undefined;
}

/** The plugin directories of a session's command catalog: its coordinator plugin copy, if any. */
export function pluginDirsOf(session: Pick<PluginCopyUser, 'pluginDir'>): readonly string[] | undefined {
  return typeof session.pluginDir === 'string' ? [session.pluginDir] : undefined;
}

/**
 * The `--plugin-dir` values of the live sessions, which the copy keeps; `null` while a live session's arguments are
 * not known (a pane found after a server restart and not read yet, or whose read failed, may run a coordinator from an
 * older copy), and then nothing goes.
 */
export function pluginCopiesInUse(sessions: Iterable<PluginCopyUser>): ReadonlySet<string> | null {
  const dirs = new Set<string>();
  for (const session of sessions) {
    if (GONE.has(session.state)) continue;
    if (session.pluginDir === undefined) return null;
    if (session.pluginDir !== null) dirs.add(session.pluginDir);
  }
  return dirs;
}

/** The fields of a start the decision reads (`CreateSessionOptions`). */
export interface CoordinatorStartRequest {
  readonly cwd: string;
  readonly coordinator?: boolean;
  readonly resumeFrom?: string;
  readonly fork?: boolean;
  /** The card a resume goes back to (`resume()`, a restart); absent for a new card. */
  readonly sessionId?: string;
}

/** What the decision reads of the manager at the moment of the start. */
export interface CoordinatorStartPort {
  /** The card id a conversation keeps across panes (`HerdrManagerDeps.aliasFor`). */
  aliasFor(conversation: string): string | undefined;
  sessions(): Iterable<PluginCopyUser>;
  /** The live Claude Code processes of a conversation (`CliRegistryState.cliPidsOf`); `null` = unknown or none. */
  cliPids(conversation: string): readonly number[] | null;
}

/** The card of a reserved start once its pane exists. */
export interface StartedCoordinator {
  readonly id: string;
  /** The conversation the new process runs (`HerdrLaunchHandle.agentSessionId`). */
  readonly conversation: string;
  /** `HerdrLaunchHandle.ready`. */
  readonly ready: Promise<unknown>;
  /** The card still stands under its id as the same object. */
  readonly current: () => boolean;
}

/** A reserved coordinator start: `release` when the start fails, `started` once the card exists. */
export interface CoordinatorTicket {
  /** The plugin copy for `--plugin-dir`. */
  readonly pluginDir: string;
  /** The start failed before its pane was ready: the project is free again. A settled ticket ignores it. */
  release(): void;
  /**
   * The pane exists: the ticket confirms the role when the process is ready and the card still stands, else it
   * releases the reservation; then the card's summary goes out again.
   */
  started(card: StartedCoordinator): void;
}

export interface CoordinatorStartOptions {
  readonly registry: CoordinatorRegistry;
  /** `ensurePluginCopy` over the server's data directory, keeping the copies in `inUse`. */
  readonly pluginCopy: (inUse: ReadonlySet<string> | null) => PluginCopyResult;
  /** The card's role may have changed: its summary goes out again (`SessionCoordination.conversationChanged`). */
  readonly roleChanged: (sessionId: string) => void;
  /** One line per failed copy; paths and the error code only. */
  readonly log: (line: string) => void;
  readonly disk?: WorkAreaDisk;
}

class Ticket implements CoordinatorTicket {
  readonly pluginDir: string;
  readonly #registry: CoordinatorRegistry;
  readonly #reservation: CoordinatorReservation;
  readonly #roleChanged: (sessionId: string) => void;
  #settled = false;

  constructor(
    registry: CoordinatorRegistry, reservation: CoordinatorReservation, pluginDir: string,
    roleChanged: (sessionId: string) => void,
  ) {
    this.#registry = registry;
    this.#reservation = reservation;
    this.pluginDir = pluginDir;
    this.#roleChanged = roleChanged;
  }

  release(): void {
    if (this.#settled) return;
    this.#settled = true;
    this.#registry.release(this.#reservation);
  }

  started(card: StartedCoordinator): void {
    if (this.#settled) return;
    card.ready.then(() => {
      if (this.#settled) return;
      if (!card.current()) {
        this.release();
        return;
      }
      this.#settled = true;
      this.#registry.confirm(this.#reservation, card.id, card.conversation);
      this.#roleChanged(card.id);
    }, () => { this.release(); });
  }
}

/** The coordinator decision of every start; one instance per server, shared by every manager start. */
export class CoordinatorStart {
  readonly #registry: CoordinatorRegistry;
  readonly #pluginCopy: (inUse: ReadonlySet<string> | null) => PluginCopyResult;
  readonly #roleChanged: (sessionId: string) => void;
  readonly #log: (line: string) => void;
  readonly #disk: WorkAreaDisk;

  constructor(opts: CoordinatorStartOptions) {
    this.#registry = opts.registry;
    this.#pluginCopy = opts.pluginCopy;
    this.#roleChanged = opts.roleChanged;
    this.#log = opts.log;
    this.#disk = opts.disk ?? DIRECT_DISK;
  }

  /**
   * The ticket of a coordinator start, or `null` for an ordinary one. Synchronous from the reservation to the copy,
   * so two starts cannot both pass. `coordinator` counts only for a new conversation: with `resumeFrom` the registry
   * alone decides, so the switch never makes a resumed conversation the coordinator.
   *
   * @throws {BadRequestError} the Launch is not in the top folder of a project's main git checkout
   * @throws {BadStateError} the project's coordinator lives or starts, or the plugin copy failed
   */
  admit(opts: CoordinatorStartRequest, port: CoordinatorStartPort): CoordinatorTicket | null {
    if (opts.fork === true) return null;
    let reservation: CoordinatorReservation;
    if (opts.resumeFrom !== undefined) {
      const project = projectOfSession({ peek: () => undefined }, opts.cwd, this.#disk);
      const id = opts.sessionId ?? port.aliasFor(opts.resumeFrom);
      const reserved = this.#registry.reserveResume(project, opts.resumeFrom, id);
      if (reserved === null) return null;
      reservation = reserved;
    } else if (opts.coordinator === true) {
      reservation = this.#reserveLaunch(opts.cwd, port);
    } else {
      return null;
    }
    const copy = this.#pluginCopy(pluginCopiesInUse(port.sessions()));
    if (!copy.ok) {
      this.#registry.release(reservation);
      this.#log(`coordinator: plugin copy failed (${copy.code}): ${copy.reason}`);
      throw new BadStateError(copy.code === 'path'
        ? say('session.coordinator-plugin-path')
        : say('session.coordinator-plugin-missing', { reason: copy.code }));
    }
    return new Ticket(this.#registry, reservation, copy.dir, this.#roleChanged);
  }

  /**
   * A Launch reserves the project of its directory, which must be the top folder of a main checkout: `.git` right
   * under it is a directory. The registry keys a project by the main checkout the summary overlay reads
   * (`projectOfSession`), and in a subdirectory or a linked worktree the Launch directory is another string.
   * A live process of the project's stored conversation refuses the Launch like a live coordinator: after a server
   * restart nothing in memory knows it ran with the plugin, and the plugin of a second coordinator would refuse its
   * claim while the first lives. An unknown process reading admits.
   */
  #reserveLaunch(cwd: string, port: Pick<CoordinatorStartPort, 'cliPids'>): CoordinatorReservation {
    const refused = new BadRequestError(say('session.coordinator-not-project', { cwd }));
    let project: string;
    try {
      const real = this.#disk.sync('realpath', { path: cwd });
      if (!this.#disk.sync('lstat', { path: path.join(real, DISK_LAYOUT.gitDir) }).isDirectory()) throw refused;
      project = projectOfSession({ peek: () => undefined }, cwd, this.#disk);
    } catch {
      // A missing `.git`, a closed guarded folder or any other read error: no proof of a main checkout.
      throw refused;
    }
    const reserved = this.#registry.reserveLaunch(project, (conversation) => port.cliPids(conversation) !== null);
    if (reserved.ok) return reserved.reservation;
    if (reserved.reason === 'live') throw new BadStateError(say('session.coordinator-live'));
    if (reserved.reason === 'starting') throw new BadStateError(say('session.coordinator-starting'));
    throw refused;
  }
}
