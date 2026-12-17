/**
 * Visits of a session card: when a person last opened it on any device (`SessionSummary.visitedAt`), so that every
 * device orders its session list the same way. `<dataDir>/session-visits.json` keeps the newest
 * {@link SESSION_VISITS_MAX_ENTRIES} visits by card id with the engine conversation of the card and survives a server
 * restart; the demo, and a card with no conversation id yet, keep the time in memory only.
 *
 * A visit changes no other field of the card: not `lastActivityAt`, `seen` or `stateSince`, and it sends no push and
 * calls nothing in herdr. An unreadable file gives an empty store and one log line, and the server starts. The module
 * does not import `manager.ts`.
 */
import { randomBytes } from 'node:crypto';
import { mkdir, rename, unlink, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import type { SessionSummary } from '@rarog/shared';
import { readRegularFileSync } from '../safe-read.ts';
import type { Session } from './session.ts';

/** Store file name in `dataDir`. */
export const SESSION_VISITS_FILENAME = 'session-visits.json';

/** Visits the store keeps; past it the oldest visit leaves, so the list order of old cards falls back to "never". */
export const SESSION_VISITS_MAX_ENTRIES = 500;

/** File format version. */
const FORMAT = 1;

/** Read cap of the file: a full store of ids and conversation ids is far below it. */
const MAX_BYTES = 1024 * 1024;

/** Longest id or conversation id an entry may hold; card ids and engine uuids are 36 characters. */
const MAX_ID_CHARS = 200;

const PREFIX = 'session-visits:';

/** What a visit reads of a card (`Session` fits as is). */
export type VisitedSession = Pick<Session, 'id' | 'engineSessionId' | 'observedSessionId'>;

export interface SessionVisitsOptions {
  /** Server data directory; missing = memory only (the demo). */
  readonly dataDir?: string;
  readonly now: () => number;
  /** One line per unreadable file or failed write; no path, no content. */
  readonly log: (line: string) => void;
  /** Tells the devices of the card's new visit time (`session-changed`). */
  readonly emitSessionChanged: (session: Session) => void;
}

interface Entry {
  /** The engine conversation of the card at the visit; missing = the visit lives in memory only. */
  agentSessionId: string | undefined;
  /** Epoch ms of the visit. */
  readonly at: number;
  /** The card object that owns the entry, while it lives: its conversation is read again before a final write. */
  owner?: WeakRef<VisitedSession>;
}

/**
 * The conversation id a stored visit is tied to: the engine session of a Claude card, the observed session of a
 * state-only card. A card without one has no address that outlives the pane.
 */
function addressOf(session: VisitedSession): string | undefined {
  const id = session.engineSessionId ?? session.observedSessionId;
  return id === undefined || id === '' ? undefined : id;
}

function isId(value: unknown): value is string {
  return typeof value === 'string' && value !== '' && value.length <= MAX_ID_CHARS;
}

/** File text → entries oldest first; `null` = not the store's file. */
function parseStore(text: string): [string, Entry][] | null {
  let value: unknown;
  try {
    value = JSON.parse(text) as unknown;
  } catch {
    return null;
  }
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return null;
  const record = value as Record<string, unknown>;
  const list = record['visits'];
  if (record['format'] !== FORMAT || !Array.isArray(list) || list.length > SESSION_VISITS_MAX_ENTRIES) return null;
  const out = new Map<string, Entry>();
  for (const item of list) {
    if (typeof item !== 'object' || item === null || Array.isArray(item)) return null;
    const { id, agentSessionId, at } = item as Record<string, unknown>;
    if (!isId(id) || !isId(agentSessionId) || typeof at !== 'string') return null;
    const ms = Date.parse(at);
    if (Number.isNaN(ms) || out.has(id)) return null;
    out.set(id, { agentSessionId, at: ms });
  }
  return [...out].sort(([, a], [, b]) => a.at - b.at);
}

function codeOf(err: unknown): string {
  const code = (err as NodeJS.ErrnoException | undefined)?.code;
  return typeof code === 'string' ? code : 'error';
}

export class SessionVisits {
  readonly #opts: SessionVisitsOptions;
  /** Card id → its last visit, oldest first: a visit moves its entry to the end. */
  readonly #entries = new Map<string, Entry>();
  /**
   * Card objects that own the entry under their id: the one visited in this process, or one adopted with the
   * entry's conversation. A new object under a known id (a herdr restart gives a key, and so an id, to another pane)
   * gets the stored time only when its conversation matches.
   */
  readonly #owners = new WeakSet<VisitedSession>();
  /** The newest visit time handed out or read from the file. */
  #last = 0;
  #chain: Promise<void> = Promise.resolve();
  #writeQueued = false;

  constructor(opts: SessionVisitsOptions) {
    this.#opts = opts;
    if (opts.dataDir === undefined) return;
    for (const [id, entry] of this.#load(opts.dataDir)) {
      this.#entries.set(id, entry);
      this.#last = Math.max(this.#last, entry.at);
    }
  }

  /**
   * A person opened the card. The time is strictly newer than any visit before it, also when the clock went back,
   * so the order of two visits is the order they reached the server.
   */
  visit(session: Session): void {
    const at = Math.max(this.#opts.now(), this.#last + 1);
    this.#last = at;
    this.#entries.delete(session.id);
    this.#entries.set(session.id, { agentSessionId: addressOf(session), at, owner: new WeakRef(session) });
    this.#owners.add(session);
    for (const id of this.#entries.keys()) {
      if (this.#entries.size <= SESSION_VISITS_MAX_ENTRIES) break;
      this.#entries.delete(id);
    }
    this.#schedule();
    this.#opts.emitSessionChanged(session);
  }

  /**
   * Puts the card's visit time on its summary. A card that owns its entry and now writes another conversation
   * (`/clear` in the live pane) carries the entry along, so the time comes back after a server restart too.
   */
  overlay(summary: SessionSummary, session: VisitedSession): void {
    const entry = this.#entries.get(session.id);
    if (entry === undefined) return;
    const address = addressOf(session);
    if (!this.#owners.has(session)) {
      if (entry.agentSessionId === undefined || entry.agentSessionId !== address) return;
      this.#owners.add(session);
      entry.owner = new WeakRef(session);
    } else if (this.#readdress(entry)) {
      this.#schedule();
    }
    summary.visitedAt = new Date(entry.at).toISOString();
  }

  /**
   * The card's pane came back after a break in the herdr connection, writing `conversation`. A change of conversation
   * nobody watched may be another pane under the same key (a herdr restart), not `/clear`, so the card loses its
   * visit; an empty id says nothing and changes nothing.
   */
  reattached(session: VisitedSession, conversation: string): void {
    const entry = this.#entries.get(session.id);
    if (entry === undefined || conversation === '' || conversation === entry.agentSessionId) return;
    this.#entries.delete(session.id);
    this.#owners.delete(session);
    this.#schedule();
  }

  /**
   * Writes the entries whose card moved to another conversation since its last summary (`/clear` with no frame
   * after it), then resolves when every write scheduled so far has ended. The manager calls it before it stops.
   */
  idle(): Promise<void> {
    let moved = false;
    for (const entry of this.#entries.values()) moved = this.#readdress(entry) || moved;
    if (moved) this.#schedule();
    return this.#chain;
  }

  /** Ties the entry to the conversation its live owner writes now; `true` = the address changed. */
  #readdress(entry: Entry): boolean {
    const owner = entry.owner?.deref();
    const address = owner === undefined ? undefined : addressOf(owner);
    if (address === undefined || address === entry.agentSessionId) return false;
    entry.agentSessionId = address;
    return true;
  }

  /** Schedules one write of the entries as they are when it starts; a write already waiting is that write. */
  #schedule(): void {
    const dataDir = this.#opts.dataDir;
    if (dataDir === undefined || this.#writeQueued) return;
    this.#writeQueued = true;
    this.#chain = this.#chain.then(async () => {
      this.#writeQueued = false;
      await this.#write(dataDir);
    });
  }

  /** Atomic write of the entries with a conversation id (temporary file, then `rename`); `0600` in a `0700` directory. */
  async #write(dataDir: string): Promise<void> {
    const visits = [...this.#entries].flatMap(([id, { agentSessionId, at }]) => (
      agentSessionId === undefined ? [] : [{ id, agentSessionId, at: new Date(at).toISOString() }]
    ));
    const body = `${JSON.stringify({ format: FORMAT, visits })}\n`;
    const tmp = join(dataDir, `.${SESSION_VISITS_FILENAME}.${randomBytes(6).toString('hex')}.tmp`);
    try {
      await mkdir(dataDir, { recursive: true, mode: 0o700 });
      await writeFile(tmp, body, { encoding: 'utf8', mode: 0o600, flag: 'wx' });
      await rename(tmp, join(dataDir, SESSION_VISITS_FILENAME));
    } catch (err) {
      await unlink(tmp).catch(() => undefined);
      this.#opts.log(`${PREFIX} ${SESSION_VISITS_FILENAME} not written (${codeOf(err)})`);
    }
  }

  /** The file at start; missing = no visit yet, unreadable = one log line and no visit. */
  #load(dataDir: string): [string, Entry][] {
    let text: string | null;
    try {
      // Regular files only: a FIFO, a device or a symlink under this name is an unreadable store.
      const read = readRegularFileSync(join(dataDir, SESSION_VISITS_FILENAME), { maxBytes: MAX_BYTES, followSymlink: false });
      text = read === null || read.truncated ? null : read.bytes.toString('utf8');
    } catch (err) {
      if (codeOf(err) !== 'ENOENT') this.#unreadable();
      return [];
    }
    const entries = text === null ? null : parseStore(text);
    if (entries === null) {
      this.#unreadable();
      return [];
    }
    return entries;
  }

  #unreadable(): void {
    this.#opts.log(`${PREFIX} ${SESSION_VISITS_FILENAME} unreadable, starting with no visit; the next visit replaces it`);
  }
}
