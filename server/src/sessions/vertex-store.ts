/**
 * Vertex state in the data directory, `<dataDir>/vertex/`:
 *
 * - the directory itself: the protection of Vertex conversations is on. `rarog vertex set` creates it and nothing in
 *   Rarog removes it, so `rarog vertex off` and a lost configuration keep the conversations protected;
 * - `checked.json`: the settings file the last trial question went through, by path and sha256. Another sum means the
 *   file changed and needs a new trial;
 * - `settings/<sha256>.json`: the server's own copies of that file, one per content (`vertex-copy.ts`);
 * - `conversations/<conversation id>`: an empty file per conversation that is from Vertex. A conversation cut before
 *   its first answer has no other trace, so the markers are kept for good.
 */
import { randomBytes } from 'node:crypto';
import { lstatSync, mkdirSync, readdirSync, renameSync, rmdirSync, unlinkSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { ENGINE_SESSION_ID_PATTERN } from '../cli-store.ts';
import type { VertexSettingsFile } from '../herdr/vertex-settings.ts';
import { readRegularFileSync } from '../safe-read.ts';

const STATE_FILENAME = 'checked.json';
const FORMAT = 1;
const STATE_MAX_BYTES = 16 * 1024;
const DIR_MODE = 0o700;
const FILE_MODE = 0o600;

export const vertexDir = (dataDir: string): string => path.join(dataDir, 'vertex');

/** The server's own copies of the settings file, `<sha256>.json` each. */
export const vertexCopiesDir = (dataDir: string): string => path.join(vertexDir(dataDir), 'settings');

const conversationsDir = (dataDir: string): string => path.join(vertexDir(dataDir), 'conversations');

const codeOf = (error: unknown): unknown => (error as { code?: unknown } | null)?.code;

/** Whether the protection is on. An error other than a missing directory leaves it on: doubt protects. */
export function vertexProtected(dataDir: string): boolean {
  try {
    lstatSync(vertexDir(dataDir));
    return true;
  } catch (error) {
    return codeOf(error) !== 'ENOENT';
  }
}

/** The settings file of the last passed trial; `null` = none, or a state file that cannot be read. */
export function readCheckedSettings(dataDir: string): VertexSettingsFile | null {
  try {
    const read = readRegularFileSync(path.join(vertexDir(dataDir), STATE_FILENAME), {
      maxBytes: STATE_MAX_BYTES, followSymlink: false,
    });
    if (read === null || read.truncated) return null;
    const { version, file, sha256 } = JSON.parse(read.bytes.toString('utf8')) as Record<string, unknown>;
    if (version !== FORMAT || typeof file !== 'string' || typeof sha256 !== 'string') return null;
    return /^[0-9a-f]{64}$/.test(sha256) ? { file, sha256 } : null;
  } catch {
    return null;
  }
}

/** A check written next to its place: `commit` puts it there, `cancel` takes it back with what was created for it. */
export interface PendingCheck {
  commit(): void;
  cancel(): void;
}

/**
 * Turns the protection on and prepares the new check. Both writes that may fail (the directory, the file) happen here,
 * so the caller can change the configuration in between and still take everything back. A missing data directory is an
 * error, not created: `cancel` would leave it behind.
 */
export function writeCheckedSettings(dataDir: string, checked: VertexSettingsFile): PendingCheck {
  const dir = vertexDir(dataDir);
  const created = !vertexProtected(dataDir);
  if (created) mkdirSync(dir, { mode: DIR_MODE });
  const target = path.join(dir, STATE_FILENAME);
  const tmp = `${target}.${randomBytes(6).toString('hex')}.tmp`;
  const cancel = (): void => {
    try {
      unlinkSync(tmp);
    } catch (error) {
      if (codeOf(error) !== 'ENOENT') throw error;
    }
    if (created) rmdirSync(dir);
  };
  try {
    const { file, sha256 } = checked;
    writeFileSync(tmp, `${JSON.stringify({ version: FORMAT, file, sha256 }, null, 2)}\n`, {
      mode: FILE_MODE, flag: 'wx',
    });
  } catch (error) {
    cancel();
    throw error;
  }
  return { commit: () => { renameSync(tmp, target); }, cancel };
}

/**
 * The markers of one data directory. The server is their only writer, so it lists them once. A marker that could not
 * be written counts here like a written one, for every session, until {@link VertexMarkers.writeAgain} writes it.
 *
 * Ids are compared in lower case, as Claude Code writes them: the disk of a Mac finds the conversation file of an id
 * in any letter case, so a request could name a marked conversation in another one.
 */
export class VertexMarkers {
  readonly #dir: string;
  #known: Set<string> | null = null;
  /** Marked conversations without a file yet. */
  readonly #unwritten = new Set<string>();

  constructor(dataDir: string) {
    this.#dir = conversationsDir(dataDir);
  }

  /** Whether the conversation is marked; `undefined` = the markers cannot be read. */
  has(conversation: string): boolean | undefined {
    const id = conversation.toLowerCase();
    return this.#unwritten.has(id) ? true : this.#list()?.has(id);
  }

  /** How many conversations are marked; `undefined` = the markers cannot be read. */
  count(): number | undefined {
    const known = this.#list();
    return known === null ? undefined : new Set([...known, ...this.#unwritten]).size;
  }

  /** Marks the conversation; throws when the marker cannot be written, and the conversation is marked all the same. */
  mark(conversation: string): void {
    if (!ENGINE_SESSION_ID_PATTERN.test(conversation)) throw new Error('not a conversation id');
    const id = conversation.toLowerCase();
    this.#unwritten.add(id);
    this.#write(id);
  }

  /** Writes the markers that could not be written before; what fails again waits for the next call. */
  writeAgain(): void {
    try {
      for (const conversation of this.#unwritten) this.#write(conversation);
    } catch {
      // `mark` told its caller already.
    }
  }

  #write(conversation: string): void {
    mkdirSync(this.#dir, { recursive: true, mode: DIR_MODE });
    try {
      writeFileSync(path.join(this.#dir, conversation), '', { mode: FILE_MODE, flag: 'wx' });
    } catch (error) {
      if (codeOf(error) !== 'EEXIST') throw error;
    }
    this.#known?.add(conversation);
    this.#unwritten.delete(conversation);
  }

  #list(): ReadonlySet<string> | null {
    if (this.#known !== null) return this.#known;
    try {
      this.#known = new Set(readdirSync(this.#dir).map((name) => name.toLowerCase()));
    } catch (error) {
      if (codeOf(error) === 'ENOENT') this.#known = new Set();
    }
    return this.#known;
  }
}
