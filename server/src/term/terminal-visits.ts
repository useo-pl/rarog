/**
 * Visits of a terminal: when a person last opened it on any device (`visitedAt` in `GET /api/term`), so that every
 * device orders its terminals among the sessions the same way (`sessions/session-visits.ts` does it for a card).
 * `<dataDir>/terminal-visits.json` keeps the newest {@link TERMINAL_VISITS_MAX_ENTRIES} visits by terminal id and
 * survives a server restart. The id is a hash of the directory and the slot, so closing a terminal forgets its visit:
 * the next shell in that slot starts with none.
 *
 * A visit touches neither herdr nor the shell. An unreadable file gives an empty store and one log line.
 */
import { randomBytes } from 'node:crypto';
import { mkdir, rename, unlink, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { TERM_ID_RE } from '@rarog/shared';
import { readRegularFileSync } from '../safe-read.ts';

/** Store file name in `dataDir`. */
export const TERMINAL_VISITS_FILENAME = 'terminal-visits.json';

/** Visits the store keeps; past it the oldest visit leaves. */
export const TERMINAL_VISITS_MAX_ENTRIES = 200;

/** File format version. */
const FORMAT = 1;

/** Read cap of the file: a full store is far below it. */
const MAX_BYTES = 256 * 1024;

/** The latest time read from the file: past the range of `Date` the next visit could not be stamped. */
const MAX_TIME_MS = Date.UTC(9999, 0);

export interface TerminalVisitsOptions {
  /** Server data directory; missing = memory only. */
  readonly dataDir?: string;
  readonly now: () => number;
  /** One line per unreadable file or failed write; no path, no content. */
  readonly log: (line: string) => void;
}

/** File text → visits oldest first; `null` = not the store's file. */
function parseStore(text: string): [string, number][] | null {
  let value: unknown;
  try {
    value = JSON.parse(text) as unknown;
  } catch {
    return null;
  }
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return null;
  const { format, visits } = value as Record<string, unknown>;
  if (format !== FORMAT || !Array.isArray(visits) || visits.length > TERMINAL_VISITS_MAX_ENTRIES) return null;
  const out = new Map<string, number>();
  for (const item of visits) {
    if (typeof item !== 'object' || item === null || Array.isArray(item)) return null;
    const { id, at } = item as Record<string, unknown>;
    if (typeof id !== 'string' || !TERM_ID_RE.test(id) || typeof at !== 'string') return null;
    const ms = Date.parse(at);
    if (Number.isNaN(ms) || ms > MAX_TIME_MS || out.has(id)) return null;
    out.set(id, ms);
  }
  return [...out].sort(([, a], [, b]) => a - b);
}

function codeOf(err: unknown): string {
  const code = (err as NodeJS.ErrnoException | undefined)?.code;
  return typeof code === 'string' ? code : 'error';
}

export class TerminalVisits {
  readonly #opts: TerminalVisitsOptions;
  /** Terminal id → epoch ms of its last visit, oldest first: a visit moves its entry to the end. */
  readonly #visits = new Map<string, number>();
  /** The newest visit time handed out or read from the file. */
  #last = 0;
  #chain: Promise<void> = Promise.resolve();
  #writeQueued = false;

  constructor(opts: TerminalVisitsOptions) {
    this.#opts = opts;
    if (opts.dataDir === undefined) return;
    for (const [id, at] of this.#load(opts.dataDir)) {
      this.#visits.set(id, at);
      this.#last = Math.max(this.#last, at);
    }
  }

  /** A person opened the terminal. Returns the visit time, strictly newer than any visit of a terminal before it. */
  visit(id: string): string {
    const at = Math.max(this.#opts.now(), this.#last + 1);
    this.#last = at;
    this.#visits.delete(id);
    this.#visits.set(id, at);
    for (const oldest of this.#visits.keys()) {
      if (this.#visits.size <= TERMINAL_VISITS_MAX_ENTRIES) break;
      this.#visits.delete(oldest);
    }
    this.#schedule();
    return new Date(at).toISOString();
  }

  /** The last visit of the terminal (ISO 8601 in UTC with milliseconds); `undefined` = never opened by a person. */
  at(id: string): string | undefined {
    const at = this.#visits.get(id);
    return at === undefined ? undefined : new Date(at).toISOString();
  }

  /** The terminal was closed. */
  forget(id: string): void {
    if (this.#visits.delete(id)) this.#schedule();
  }

  /** Schedules one write of the visits as they are when it starts; a write already waiting is that write. */
  #schedule(): void {
    const dataDir = this.#opts.dataDir;
    if (dataDir === undefined || this.#writeQueued) return;
    this.#writeQueued = true;
    this.#chain = this.#chain.then(async () => {
      this.#writeQueued = false;
      await this.#write(dataDir);
    });
  }

  /** Atomic write (temporary file, then `rename`); `0600` in a `0700` directory. */
  async #write(dataDir: string): Promise<void> {
    const visits = [...this.#visits].map(([id, at]) => ({ id, at: new Date(at).toISOString() }));
    const tmp = join(dataDir, `.${TERMINAL_VISITS_FILENAME}.${randomBytes(6).toString('hex')}.tmp`);
    try {
      await mkdir(dataDir, { recursive: true, mode: 0o700 });
      await writeFile(tmp, `${JSON.stringify({ format: FORMAT, visits })}\n`, { encoding: 'utf8', mode: 0o600, flag: 'wx' });
      await rename(tmp, join(dataDir, TERMINAL_VISITS_FILENAME));
    } catch (err) {
      await unlink(tmp).catch(() => undefined);
      this.#opts.log(`term: ${TERMINAL_VISITS_FILENAME} not written (${codeOf(err)})`);
    }
  }

  /** The file at start; missing = no visit yet, unreadable = one log line and no visit. */
  #load(dataDir: string): [string, number][] {
    let entries: [string, number][] | null = null;
    try {
      // Regular files only: a FIFO, a device or a symlink under this name is an unreadable store.
      const read = readRegularFileSync(join(dataDir, TERMINAL_VISITS_FILENAME), { maxBytes: MAX_BYTES, followSymlink: false });
      if (read !== null && !read.truncated) entries = parseStore(read.bytes.toString('utf8'));
    } catch (err) {
      if (codeOf(err) === 'ENOENT') return [];
    }
    if (entries !== null) return entries;
    this.#opts.log(`term: ${TERMINAL_VISITS_FILENAME} unreadable, starting with no visit; the next visit replaces it`);
    return [];
  }
}
