/**
 * Registry of project coordinators: which conversation a Launch with the coordinator switch started in a project, and
 * which live session holds the coordinator role now. The role of a session comes from here only.
 *
 * `<dataDir>/coordinators.json` maps the main checkout of a project to the conversation id of its coordinator and
 * survives a server restart. A session is the coordinator while it runs that very conversation in a process with the
 * coordinator plugin and no other session holds the role. Any other conversation is ordinary: a fork, a new
 * conversation in the coordinator's pane, and a session that invoked the coordinator skill without a Launch. The
 * registry does not follow a pane from one conversation to the next; a pane that comes back to the stored
 * conversation takes the role again. The holder and the reservation of a starting coordinator live in memory only.
 *
 * The module reads no thread file, git or herdr, decides no session state, and never throws.
 */
import { randomBytes } from 'node:crypto';
import { mkdir, rename, unlink, writeFile } from 'node:fs/promises';
import { isAbsolute, join } from 'node:path';
import { ENGINE_SESSION_ID_RE } from '@rarog/shared';
import { readRegularFileSync } from '../safe-read.ts';

/** Registry file name in `dataDir`. */
export const COORDINATOR_REGISTRY_FILENAME = 'coordinators.json';

/** File format version. */
const FORMAT = 1;

/** Projects the file keeps at most; a new Launch beyond it drops the project with the oldest Launch. */
export const COORDINATOR_REGISTRY_MAX_ENTRIES = 200;

/**
 * Read cap of the file. A write never goes over it (it drops the oldest entries until the text fits), so a file the
 * registry wrote always reads back.
 */
const MAX_BYTES = 1024 * 1024;

/** Longest project path an entry may hold; macOS `PATH_MAX` is 1024, Linux 4096. */
const MAX_PATH_CHARS = 4096;

const PREFIX = 'coordinators:';

/** A session as the session manager sees it now; the registry answers whether it is its project's coordinator. */
export interface CoordinatorCandidate {
  /** Rarog session id (the summary id). */
  readonly sessionId: string;
  /** Main checkout of the session's project: its real path, the same string as at the Launch. */
  readonly project: string;
  /** The conversation (engine session id) the session runs now; `undefined` while it is not known yet. */
  readonly conversation: string | undefined;
  /** The session's process was started with the coordinator plugin. */
  readonly plugin: boolean;
}

/** A coordinator start in progress; it holds its project until `confirm` or `release`. */
export interface CoordinatorReservation {
  readonly project: string;
  /** `launch`: a Launch with the coordinator switch; `resume`: a resume of the stored conversation. */
  readonly kind: 'launch' | 'resume';
}

/**
 * Answer to a Launch with the coordinator switch. `starting`: another coordinator of the project is starting;
 * `live`: the project has a live coordinator, or a live process of its stored conversation; `invalid`: the project is
 * not an absolute path.
 */
export type LaunchReservation =
  | { readonly ok: true; readonly reservation: CoordinatorReservation }
  | { readonly ok: false; readonly reason: 'starting' | 'live' | 'invalid' };

export interface CoordinatorRegistry {
  /**
   * Reserves the role for a Launch with the coordinator switch, synchronously, so two Launches cannot both pass.
   * The caller ends the reservation with `confirm` once the session started, or `release` when the start failed.
   * `live` answers whether a process runs the project's stored conversation; `true` refuses as `live` even with no
   * holder, because the holder lives in memory only and a server restart loses it while the process lives on.
   */
  reserveLaunch(project: string, live?: (conversation: string) => boolean): LaunchReservation;
  /**
   * Reserves the role for a resume of `conversation` by session `sessionId`; `null` = resume it as an ordinary
   * session. Granted only for the project's stored conversation, without another start in progress and without a
   * live coordinator other than `sessionId` itself (a restart of the coordinator in its own session keeps the role).
   * `undefined`: the resume gets a new card whose id exists only once its pane does; no live coordinator may hold the
   * role then, and `confirm` takes the id it reports.
   */
  reserveResume(project: string, conversation: string, sessionId: string | undefined): CoordinatorReservation | null;
  /**
   * The reserved start succeeded: `sessionId` runs `conversation` and holds the role. A Launch stores the
   * conversation for the project and writes the file. `false` = no role (the reservation already ended, the id is
   * malformed, or a resume reports another conversation or session than it reserved).
   */
  confirm(reservation: CoordinatorReservation, sessionId: string, conversation: string): boolean;
  /** The reserved start failed: the project is free again, the stored conversation stays. */
  release(reservation: CoordinatorReservation): void;
  /**
   * Whether the session is its project's coordinator now. A free role goes to the first session seen with the stored
   * conversation and the plugin. A holder that reports another conversation or a process without the plugin loses
   * the role; an unknown conversation changes nothing.
   */
  observe(candidate: CoordinatorCandidate): boolean;
  /** The session closed, vanished or left the list: it no longer holds the role. The stored conversation stays. */
  ended(sessionId: string): void;
  /** Session id of the project's live coordinator. */
  coordinatorOf(project: string): string | undefined;
  /** The projects with a stored coordinator. */
  projects(): string[];
  /** The session holds the coordinator role. */
  holds(sessionId: string): boolean;
  /** Resolves when every write scheduled so far has ended. */
  idle(): Promise<void>;
}

export interface CoordinatorRegistryOptions {
  /** Server data directory (`config.dataDir`). */
  readonly dataDir: string;
  /** One line per unreadable file or failed write; no path, no content. */
  readonly log: (line: string) => void;
  readonly now?: () => number;
}

/** One stored coordinator: the conversation a Launch started for the project, and when. */
interface Entry {
  readonly conversation: string;
  /** ISO instant of the Launch. */
  readonly since: string;
}

/** A reservation with what `confirm` of a resume checks; the object itself is the key. */
interface Reserved extends CoordinatorReservation {
  readonly conversation?: string;
  readonly sessionId?: string;
}

/** An absolute path without NUL: a relative one would resolve against the server's own cwd. */
function isProject(project: unknown): project is string {
  return typeof project === 'string' && project.length <= MAX_PATH_CHARS && isAbsolute(project)
    && !project.includes('\0');
}

/** The id later goes into `--resume`, so only the engine session id shape passes. */
function isConversation(conversation: unknown): conversation is string {
  return typeof conversation === 'string' && ENGINE_SESSION_ID_RE.test(conversation);
}

/** File text → entries; `null` = not the registry's file. */
function parseRegistry(text: string): Map<string, Entry> | null {
  let value: unknown;
  try {
    value = JSON.parse(text) as unknown;
  } catch {
    return null;
  }
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return null;
  const record = value as Record<string, unknown>;
  const list = record['coordinators'];
  if (record['format'] !== FORMAT || !Array.isArray(list) || list.length > COORDINATOR_REGISTRY_MAX_ENTRIES) {
    return null;
  }
  const entries = new Map<string, Entry>();
  for (const item of list) {
    if (typeof item !== 'object' || item === null || Array.isArray(item)) return null;
    const { project, conversation, since } = item as Record<string, unknown>;
    if (!isProject(project) || !isConversation(conversation) || entries.has(project)) return null;
    if (typeof since !== 'string' || !Number.isFinite(Date.parse(since))) return null;
    entries.set(project, { conversation, since });
  }
  return entries;
}

/** File system error code for a log line (no path, no content). */
function codeOf(err: unknown): string {
  const code = (err as NodeJS.ErrnoException | undefined)?.code;
  return typeof code === 'string' ? code : 'error';
}

class Registry implements CoordinatorRegistry {
  readonly #dataDir: string;
  readonly #file: string;
  readonly #log: (line: string) => void;
  readonly #now: () => number;
  /** Project → its stored coordinator; what the file holds after the last write. */
  readonly #entries: Map<string, Entry>;
  /** Project → the start in progress. */
  readonly #reserved = new Map<string, Reserved>();
  /** Project → session id of the live coordinator. */
  readonly #holders = new Map<string, string>();
  /** Session id → the project whose role it holds. */
  readonly #heldBy = new Map<string, string>();
  /** One chain for every write, so a slow write cannot land after a newer one. */
  #chain: Promise<void> = Promise.resolve();
  /** A write waits on the chain and has not started yet. */
  #writeQueued = false;

  constructor(opts: CoordinatorRegistryOptions) {
    this.#dataDir = opts.dataDir;
    this.#file = join(opts.dataDir, COORDINATOR_REGISTRY_FILENAME);
    this.#log = opts.log;
    this.#now = opts.now ?? ((): number => Date.now());
    this.#entries = this.#load();
  }

  reserveLaunch(project: string, live?: (conversation: string) => boolean): LaunchReservation {
    if (!isProject(project)) return { ok: false, reason: 'invalid' };
    if (this.#reserved.has(project)) return { ok: false, reason: 'starting' };
    if (this.#holders.has(project)) return { ok: false, reason: 'live' };
    const stored = this.#entries.get(project)?.conversation;
    if (stored !== undefined && live?.(stored) === true) return { ok: false, reason: 'live' };
    const reservation: Reserved = Object.freeze({ project, kind: 'launch' });
    this.#reserved.set(project, reservation);
    return { ok: true, reservation };
  }

  reserveResume(project: string, conversation: string, sessionId: string | undefined): CoordinatorReservation | null {
    if (!isProject(project) || !isConversation(conversation)) return null;
    if (this.#entries.get(project)?.conversation !== conversation || this.#reserved.has(project)) return null;
    const holder = this.#holders.get(project);
    if (holder !== undefined && holder !== sessionId) return null;
    const reservation: Reserved = Object.freeze({
      project, kind: 'resume', conversation, ...(sessionId === undefined ? {} : { sessionId }),
    });
    this.#reserved.set(project, reservation);
    return reservation;
  }

  confirm(reservation: CoordinatorReservation, sessionId: string, conversation: string): boolean {
    const { project } = reservation;
    const reserved = this.#reserved.get(project);
    if (reserved === undefined || reserved !== reservation) return false;
    this.#reserved.delete(project);
    if (!isConversation(conversation)) return false;
    const holder = this.#holders.get(project);
    if (holder !== undefined && holder !== sessionId) return false;
    if (reserved.kind === 'resume') {
      if (reserved.sessionId !== undefined && reserved.sessionId !== sessionId) return false;
      if (reserved.conversation !== conversation) return false;
      if (this.#entries.get(project)?.conversation !== conversation) return false;
    } else {
      this.#store(project, conversation);
    }
    this.#hold(project, sessionId);
    return true;
  }

  release(reservation: CoordinatorReservation): void {
    if (this.#reserved.get(reservation.project) === reservation) this.#reserved.delete(reservation.project);
  }

  observe(candidate: CoordinatorCandidate): boolean {
    const { sessionId, project, conversation, plugin } = candidate;
    const held = this.#heldBy.get(sessionId);
    if (held !== undefined && held !== project) this.ended(sessionId);
    if (!isProject(project)) return false;
    const stored = this.#entries.get(project)?.conversation;
    if (held === project) {
      if (plugin && (conversation === undefined || conversation === stored)) return true;
      this.ended(sessionId);
      return false;
    }
    if (!plugin || conversation === undefined || conversation !== stored) return false;
    if (this.#holders.has(project) || this.#reserved.has(project)) return false;
    this.#hold(project, sessionId);
    return true;
  }

  ended(sessionId: string): void {
    const project = this.#heldBy.get(sessionId);
    if (project === undefined) return;
    this.#heldBy.delete(sessionId);
    if (this.#holders.get(project) === sessionId) this.#holders.delete(project);
  }

  coordinatorOf(project: string): string | undefined {
    return this.#holders.get(project);
  }

  projects(): string[] {
    return [...this.#entries.keys()];
  }

  holds(sessionId: string): boolean {
    return this.#heldBy.has(sessionId);
  }

  idle(): Promise<void> {
    return this.#chain;
  }

  /** `sessionId` holds the role of `project`, and of no other project. */
  #hold(project: string, sessionId: string): void {
    this.ended(sessionId);
    this.#holders.set(project, sessionId);
    this.#heldBy.set(sessionId, project);
  }

  /** Stores the Launch of `project` (it replaces the project's older coordinator) and schedules a write. */
  #store(project: string, conversation: string): void {
    this.#entries.delete(project);
    this.#entries.set(project, { conversation, since: new Date(this.#now()).toISOString() });
    this.#drop(Math.max(0, this.#entries.size - COORDINATOR_REGISTRY_MAX_ENTRIES));
    // A write not started yet takes this change too: it writes the entries as they are when it starts.
    if (this.#writeQueued) return;
    this.#writeQueued = true;
    this.#chain = this.#chain.then(() => {
      this.#writeQueued = false;
      return this.#write();
    }).catch((err: unknown) => {
      this.#log(`${PREFIX} ${COORDINATOR_REGISTRY_FILENAME} not written (${codeOf(err)})`);
    });
  }

  /**
   * Drops the `count` entries with the oldest Launch, the first ones of `#entries` (a Launch moves its project to the
   * end, and the file keeps that order); a live holder of a dropped project loses the role.
   */
  #drop(count: number): void {
    if (count <= 0) return;
    for (const project of [...this.#entries.keys()].slice(0, count)) {
      this.#entries.delete(project);
      const holder = this.#holders.get(project);
      if (holder !== undefined) this.ended(holder);
    }
  }

  /** The entries as file text; the oldest entries leave while the text would be over the read cap. */
  #body(): string {
    const items = [...this.#entries].map(([project, entry]) =>
      JSON.stringify({ project, conversation: entry.conversation, since: entry.since }));
    const head = `{"format":${String(FORMAT)},"coordinators":[`;
    const tail = ']}\n';
    let size = Buffer.byteLength(head + tail, 'utf8')
      + items.reduce((sum, item) => sum + Buffer.byteLength(item, 'utf8'), 0) + Math.max(0, items.length - 1);
    // The oldest Launch stands first (`#drop`).
    let over = 0;
    while (size > MAX_BYTES && over < items.length) {
      size -= Buffer.byteLength(items[over] ?? '', 'utf8') + 1;
      over += 1;
    }
    this.#drop(over);
    return `${head}${items.slice(over).join(',')}${tail}`;
  }

  /** Atomic write of the current entries (temporary file, then `rename`); `0600` in a `0700` directory. */
  async #write(): Promise<void> {
    const body = this.#body();
    const tmp = join(this.#dataDir, `.${COORDINATOR_REGISTRY_FILENAME}.${randomBytes(6).toString('hex')}.tmp`);
    try {
      await mkdir(this.#dataDir, { recursive: true, mode: 0o700 });
      await writeFile(tmp, body, { encoding: 'utf8', mode: 0o600, flag: 'wx' });
      await rename(tmp, this.#file);
    } catch (err) {
      await unlink(tmp).catch(() => undefined);
      this.#log(`${PREFIX} ${COORDINATOR_REGISTRY_FILENAME} not written (${codeOf(err)})`);
    }
  }

  /** The file at start; missing = no coordinator yet, unreadable = one log line and no coordinator. */
  #load(): Map<string, Entry> {
    let text: string | null;
    try {
      // Regular files only: a FIFO, a device or a symlink under this name is an unreadable registry.
      const read = readRegularFileSync(this.#file, { maxBytes: MAX_BYTES, followSymlink: false });
      text = read === null || read.truncated ? null : read.bytes.toString('utf8');
    } catch (err) {
      if (codeOf(err) !== 'ENOENT') this.#unreadable();
      return new Map();
    }
    const entries = text === null ? null : parseRegistry(text);
    if (entries === null) {
      this.#unreadable();
      return new Map();
    }
    return entries;
  }

  #unreadable(): void {
    this.#log(`${PREFIX} ${COORDINATOR_REGISTRY_FILENAME} unreadable, starting with no coordinator; `
      + 'the next Launch of a coordinator replaces it');
  }
}

/** Opens the registry: reads the file once, synchronously, so every answer after this comes from memory. */
export function openCoordinatorRegistry(opts: CoordinatorRegistryOptions): CoordinatorRegistry {
  return new Registry(opts);
}
