/**
 * The open projects: the projects the server keeps open until the user closes them, also with no session left in
 * them. `<dataDir>/open-projects.json` holds each project's identity (the real path of its main checkout) and its key
 * (the spelling the app sees) and survives a server restart; the demo keeps the list in memory only. The `closing`
 * mark of a project lives in memory only.
 *
 * The store never drops a project by itself: a project leaves only through `remove` (a project close), and only once
 * the file no longer holds it; a removal whose write fails keeps the project. Past {@link OPEN_PROJECTS_MAX_ENTRIES} a
 * new project is not opened, with one log line. An unreadable file gives an empty list and one log line, and the server
 * starts. The module resolves no directory, reads no session and never throws.
 */
import { randomBytes } from 'node:crypto';
import { mkdir, rename, unlink, writeFile } from 'node:fs/promises';
import { isAbsolute, join } from 'node:path';
import { type OpenProject, PROJECT_KEY_MAX_CHARS } from '@rarog/shared';
import { readRegularFileSync } from '../safe-read.ts';
import type { ProjectId } from './key.ts';

/** Store file name in `dataDir`. */
export const OPEN_PROJECTS_FILENAME = 'open-projects.json';

/** File format version. */
const FORMAT = 1;

/** Projects the store keeps at most; a new project beyond it is not opened, and nothing is dropped. */
export const OPEN_PROJECTS_MAX_ENTRIES = 500;

/**
 * Read cap of the file. A path the store holds is at most {@link PROJECT_KEY_MAX_CHARS} UTF-16 units, each at most 3
 * bytes in the file (no control character, no lone surrogate), so a full store of the longest entries (about 12 MB)
 * fits and a file the store wrote always reads back.
 */
const MAX_BYTES = 16 * 1024 * 1024;

const PREFIX = 'open-projects:';

/**
 * The answer of {@link OpenProjectStore.remove}: `removed` = off the list and off the file, `absent` = no open project
 * has this key, `not-written` = the file write failed and the project stays open.
 */
export type ProjectRemoval = 'removed' | 'absent' | 'not-written';

/** Control characters: a path with one is not a project path the app could show. */
const CONTROL = /[\u0000-\u001f\u007f]/u;
/** A lone surrogate: not text, and six bytes a unit in the file. */
const LONE_SURROGATE = /[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/;

export interface OpenProjectStore {
  /** Every open project, sorted by key, with `closing: true` while a close runs. */
  list(): OpenProject[];
  /**
   * Opens a project: `true` = a new entry (written to the file outside the demo, and the listeners hear it). An
   * identity already open keeps its first key; a full store or a path the store cannot hold opens nothing.
   */
  open(project: ProjectId): boolean;
  /** The identity of the open project under `key`; `undefined` = no open project has this key. */
  identityOf(key: string): string | undefined;
  /** Marks or unmarks an open project as closing (memory only); `false` = no such key, or no change. */
  setClosing(key: string, closing: boolean): boolean;
  /**
   * Closes the open project under `key`: the file is written without it (outside the demo), and only then does the
   * entry leave the list and the listeners hear it, so a device never learns of a close the file does not hold. A
   * failed write keeps the entry and tells nobody.
   */
  remove(key: string): Promise<ProjectRemoval>;
  /** Listens to every change of {@link list}; the returned function detaches the listener. */
  onChange(listener: () => void): () => void;
  /** Resolves when every write scheduled so far has ended. */
  idle(): Promise<void>;
}

export interface OpenProjectStoreOptions {
  /** Server data directory (`config.dataDir`); missing = memory only (the demo). */
  readonly dataDir?: string;
  /** One line per unreadable file, failed write or full store; no path, no content. */
  readonly log: (line: string) => void;
  /** The projects open at start in memory only (the demo seed). */
  readonly seed?: readonly ProjectId[];
}

interface Entry {
  readonly identity: string;
  readonly key: string;
  closing: boolean;
  /** A removal waits for its write: the entry stays listed, and a write that starts now leaves it out of the file. */
  removing: boolean;
}

/** An absolute path the store can hold: well-formed text without a control character, within the key cap. */
function isProjectPath(value: unknown): value is string {
  return typeof value === 'string' && value.length <= PROJECT_KEY_MAX_CHARS && isAbsolute(value)
    && !CONTROL.test(value) && !LONE_SURROGATE.test(value);
}

/** One file entry, `null` = an entry the store cannot hold. */
function entryOf(value: unknown): ProjectId | null {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return null;
  const { identity, key } = value as Record<string, unknown>;
  return isProjectPath(identity) && isProjectPath(key) ? { identity, key } : null;
}

/** File text → entries in file order; `null` = not the store's file. */
function parseStore(text: string): ProjectId[] | null {
  let value: unknown;
  try {
    value = JSON.parse(text) as unknown;
  } catch {
    return null;
  }
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return null;
  const record = value as Record<string, unknown>;
  const list = record['projects'];
  if (record['format'] !== FORMAT || !Array.isArray(list) || list.length > OPEN_PROJECTS_MAX_ENTRIES) return null;
  const identities = new Set<string>();
  const keys = new Set<string>();
  const out: ProjectId[] = [];
  for (const item of list) {
    const entry = entryOf(item);
    // A repeated identity or key is not a file this store wrote: one key must name one project for the app.
    if (entry === null || identities.has(entry.identity) || keys.has(entry.key)) return null;
    identities.add(entry.identity);
    keys.add(entry.key);
    out.push(entry);
  }
  return out;
}

/** File system error code for a log line (no path, no content). */
function codeOf(err: unknown): string {
  const code = (err as NodeJS.ErrnoException | undefined)?.code;
  return typeof code === 'string' ? code : 'error';
}

class Store implements OpenProjectStore {
  readonly #dataDir: string | undefined;
  readonly #log: (line: string) => void;
  /** Identity → entry, in the order the projects were opened (the file keeps that order). */
  readonly #entries = new Map<string, Entry>();
  readonly #listeners = new Set<() => void>();
  /** One chain for every write, so a slow write cannot land after a newer one; `true` = the last write landed. */
  #chain: Promise<boolean> = Promise.resolve(true);
  /** A write waits on the chain and has not started yet. */
  #writeQueued = false;
  /** The full store was logged; the next refusal stays quiet. */
  #fullLogged = false;

  constructor(opts: OpenProjectStoreOptions) {
    this.#dataDir = opts.dataDir;
    this.#log = opts.log;
    const start = opts.dataDir === undefined ? opts.seed ?? [] : this.#load(opts.dataDir);
    for (const { identity, key } of start) {
      this.#entries.set(identity, { identity, key, closing: false, removing: false });
    }
  }

  list(): OpenProject[] {
    return [...this.#entries.values()]
      .sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : 0))
      .map((entry) => (entry.closing ? { key: entry.key, closing: true } : { key: entry.key }));
  }

  open(project: ProjectId): boolean {
    const entry = entryOf(project);
    if (entry === null || this.#entries.has(entry.identity)) return false;
    // The key is what the app groups by and what a close names, so a second project under the same spelling (a symlink
    // whose target changed) is not kept; the project already listed under that key stays.
    if ([...this.#entries.values()].some((item) => item.key === entry.key)) {
      this.#log(`${PREFIX} another project is already open under the same path, the new one is not kept`);
      return false;
    }
    if (this.#entries.size >= OPEN_PROJECTS_MAX_ENTRIES) {
      if (!this.#fullLogged) {
        this.#fullLogged = true;
        this.#log(`${PREFIX} ${String(OPEN_PROJECTS_MAX_ENTRIES)} projects open, a new project is not kept; `
          + 'close a project to keep new ones');
      }
      return false;
    }
    this.#entries.set(entry.identity, { identity: entry.identity, key: entry.key, closing: false, removing: false });
    void this.#schedule();
    this.#changed();
    return true;
  }

  identityOf(key: string): string | undefined {
    return this.#byKey(key)?.identity;
  }

  setClosing(key: string, closing: boolean): boolean {
    const entry = this.#byKey(key);
    if (entry === undefined || entry.closing === closing) return false;
    entry.closing = closing;
    this.#changed();
    return true;
  }

  async remove(key: string): Promise<ProjectRemoval> {
    const entry = this.#byKey(key);
    if (entry === undefined) return 'absent';
    if (this.#dataDir === undefined) {
      this.#entries.delete(entry.identity);
    } else {
      entry.removing = true;
      // The write step itself drops the entry or clears the mark, before any later write can start.
      await this.#schedule();
      if (this.#entries.get(entry.identity) === entry) return 'not-written';
    }
    this.#changed();
    return 'removed';
  }

  onChange(listener: () => void): () => void {
    this.#listeners.add(listener);
    return () => { this.#listeners.delete(listener); };
  }

  idle(): Promise<void> {
    return this.#chain.then(() => undefined);
  }

  #byKey(key: string): Entry | undefined {
    return [...this.#entries.values()].find((item) => item.key === key);
  }

  /** Tells every listener; a failing listener is not the store's business. */
  #changed(): void {
    for (const listener of this.#listeners) {
      try {
        listener();
      } catch {
        // The next listener still hears the change.
      }
    }
  }

  /**
   * Schedules a write of the entries as they are when it starts and resolves with its outcome (`true` = written); a
   * write already waiting to start is that write. When it ends, the entries it left out as removing leave the list
   * (written) or lose the mark (not written). The demo writes nothing.
   */
  #schedule(): Promise<boolean> {
    const dataDir = this.#dataDir;
    if (dataDir === undefined) return Promise.resolve(true);
    if (this.#writeQueued) return this.#chain;
    this.#writeQueued = true;
    this.#chain = this.#chain.then(async () => {
      this.#writeQueued = false;
      const leaving = [...this.#entries.values()].filter((entry) => entry.removing);
      const written = await this.#write(dataDir);
      for (const entry of leaving) {
        if (!written) entry.removing = false;
        else if (this.#entries.get(entry.identity) === entry) this.#entries.delete(entry.identity);
      }
      return written;
    });
    return this.#chain;
  }

  /**
   * Atomic write of the current entries without the removing ones (temporary file, then `rename`); `0600` in a `0700`
   * directory. `false` = not written, with one log line.
   */
  async #write(dataDir: string): Promise<boolean> {
    const items = [...this.#entries.values()].filter((entry) => !entry.removing)
      .map(({ key, identity }) => JSON.stringify({ key, identity }));
    const body = `{"format":${String(FORMAT)},"projects":[${items.join(',')}]}\n`;
    const tmp = join(dataDir, `.${OPEN_PROJECTS_FILENAME}.${randomBytes(6).toString('hex')}.tmp`);
    try {
      await mkdir(dataDir, { recursive: true, mode: 0o700 });
      await writeFile(tmp, body, { encoding: 'utf8', mode: 0o600, flag: 'wx' });
      await rename(tmp, join(dataDir, OPEN_PROJECTS_FILENAME));
      return true;
    } catch (err) {
      await unlink(tmp).catch(() => undefined);
      this.#log(`${PREFIX} ${OPEN_PROJECTS_FILENAME} not written (${codeOf(err)})`);
      return false;
    }
  }

  /** The file at start; missing = no project yet, unreadable = one log line and no project. */
  #load(dataDir: string): ProjectId[] {
    let text: string | null;
    try {
      // Regular files only: a FIFO, a device or a symlink under this name is an unreadable store.
      const read = readRegularFileSync(join(dataDir, OPEN_PROJECTS_FILENAME), { maxBytes: MAX_BYTES, followSymlink: false });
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
    this.#log(`${PREFIX} ${OPEN_PROJECTS_FILENAME} unreadable, starting with no open project; `
      + 'the next project opened replaces it');
  }
}

/**
 * Opens the store: with `dataDir` it reads the file once, synchronously, so every answer after this comes from memory;
 * without it the list starts from `seed` and stays in memory.
 */
export function openProjectStore(opts: OpenProjectStoreOptions): OpenProjectStore {
  return new Store(opts);
}
