/**
 * The settings file of a Claude Code process on Google Vertex: the server's own copy of the owner's file,
 * `<dataDir>/vertex/settings/<sha256>.json`, the one path that may follow `--settings` (`herdr/argv.ts`). The owner's
 * file may change at any moment, and Claude Code skips a broken one and runs on the subscription, so a process never
 * gets the file itself.
 *
 * {@link prepareVertexStart} decides on every start anew: the owner's file must pass the check
 * (`herdr/vertex-settings.ts`) and be the one, by path and sum, that the last trial question went through. The copy is
 * written from the checked bytes, never from a second read. {@link createVertexReady} answers the same question
 * without writing, cheap enough to ask often. Neither asks Vertex anything.
 *
 * A refusal is a code: nothing of the file, its content or its path is in it. The module starts nothing, and knows no
 * sessions: the caller passes the copies live processes use to {@link pruneVertexCopies}.
 */
import { createHash, randomBytes } from 'node:crypto';
import { lstatSync, readdirSync, renameSync, rmSync, unlinkSync, writeFileSync } from 'node:fs';
import { lstat, realpath } from 'node:fs/promises';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { isVertexSettingsValue } from '../herdr/argv.ts';
import { dirIssue, ensureDir } from '../herdr/plugin-copy.ts';
import { checkVertexSettings, readSettingsBytes, readVertexSettings } from '../herdr/vertex-settings.ts';
import type { VertexSettingsFile } from '../herdr/vertex-settings.ts';
import { readCheckedSettings, vertexCopiesDir, vertexDir } from './vertex-store.ts';

const COPY_MODE = 0o400;
const COPY_NAME = /^[0-9a-f]{64}\.json$/;
/** A copy being written. */
const TMP_PREFIX = '.tmp-';
/**
 * Age a copy must reach before a process starts with it. The proof behind the consent card of a subagent takes a
 * settings file changed less than 2 s before the start of the process, read from `ps`, for one changed after it
 * (`HOOK_LIST_START_SLACK_MS`), and then does not hold for as long as the process lives. The rest is for `ps` itself.
 */
const COPY_MIN_AGE_MS = 3_000;

/** Where the settings come from: the server's configuration. */
export interface VertexSource {
  readonly dataDir: string;
  /** `RAROG_VERTEX_SETTINGS`; `undefined` = not set. */
  readonly settingsFile: string | undefined;
}

/**
 * Why no process may start on Vertex:
 * - `not-configured`: the configuration names no settings file;
 * - `settings`: the file cannot be read or does not pass the check (`rarog vertex status` says why);
 * - `never-checked`: no trial question passed;
 * - `changed`: another file, or other content, than in the last trial; `rarog vertex check` asks again;
 * - `path`: the path of the copy cannot stand in argv, for example a data directory with a space;
 * - `data-dir`: a directory on the way to the copy is missing, not the server's own, or others can write it;
 * - `write`: the copy cannot be written.
 */
export type VertexRefusal =
  'not-configured' | 'settings' | 'never-checked' | 'changed' | 'path' | 'data-dir' | 'write';

/** `settings`: the copy, for `HerdrLaunchRequest.vertexSettings`. */
export type VertexStart =
  | { readonly ok: true; readonly settings: string }
  | { readonly ok: false; readonly code: VertexRefusal };

const refuse = (code: VertexRefusal): { readonly ok: false; readonly code: VertexRefusal } => ({ ok: false, code });

const copyName = (sha256: string): string => `${sha256}.json`;

const copyPath = (dataDir: string, sha256: string): string => path.join(vertexCopiesDir(dataDir), copyName(sha256));

/**
 * Why a file that passed the check may still not go into a process, or `null`: the rule of every start, which
 * `rarog vertex status` prints too.
 */
export function startRefusalOf(
  source: VertexSettingsFile, dataDir: string,
): Extract<VertexRefusal, 'never-checked' | 'changed' | 'path'> | null {
  const checked = readCheckedSettings(dataDir);
  if (checked === null) return 'never-checked';
  if (checked.file !== source.file || checked.sha256 !== source.sha256) return 'changed';
  return isVertexSettingsValue(copyPath(dataDir, source.sha256)) ? null : 'path';
}

const sha256Of = (bytes: Buffer): string => createHash('sha256').update(bytes).digest('hex');

/**
 * When the copy last changed, epoch ms; `null` = `file` is not the copy as this server writes it: a regular file of
 * its user, read-only, with the bytes of its name.
 */
async function goodCopyChangedAt(file: string, sha256: string): Promise<number | null> {
  try {
    const read = await readSettingsBytes(file);
    if (typeof read === 'string' || (read.stats.mode & 0o7777n) !== BigInt(COPY_MODE)) return null;
    return sha256Of(read.bytes) === sha256 ? Number(read.stats.ctimeMs) : null;
  } catch {
    return null;
  }
}

/** Writes the copy next to its place and moves it there; a symlink in that place is replaced, not followed. */
function writeCopy(file: string, bytes: Buffer): void {
  const tmp = path.join(path.dirname(file), `${TMP_PREFIX}${randomBytes(6).toString('hex')}`);
  try {
    writeFileSync(tmp, bytes, { flag: 'wx', mode: COPY_MODE });
    renameSync(tmp, file);
  } catch (error) {
    rmSync(tmp, { force: true });
    throw error;
  }
}

/** Tests: the clock and the wait. */
export interface VertexCopyClock {
  readonly now: () => number;
  readonly sleep: (ms: number) => Promise<unknown>;
}

/**
 * The copy a new process on Vertex gets, or why it may not start. Right after a copy was written, so on the first
 * start with new settings, the answer waits up to {@link COPY_MIN_AGE_MS}. Never throws.
 */
export async function prepareVertexStart(
  { dataDir, settingsFile }: VertexSource, { now, sleep }: VertexCopyClock = { now: Date.now, sleep: delay },
): Promise<VertexStart> {
  if (settingsFile === undefined) return refuse('not-configured');
  const source = await readVertexSettings(settingsFile);
  if (!source.ok) return refuse('settings');
  const refusal = startRefusalOf(source, dataDir);
  if (refusal !== null) return refuse(refusal);

  const file = copyPath(dataDir, source.sha256);
  // `vertex/` itself is never created here: it turns the protection on (`vertex-store.ts`).
  if ((dirIssue(vertexDir(dataDir)) ?? ensureDir(path.dirname(file))) !== null) return refuse('data-dir');
  let changedAt = await goodCopyChangedAt(file, source.sha256);
  if (changedAt === null) {
    try {
      writeCopy(file, source.bytes);
    } catch {
      return refuse('write');
    }
    changedAt = await goodCopyChangedAt(file, source.sha256);
    if (changedAt === null) return refuse('write');
  }
  // At most the whole age, also when the clock went back since the copy was written.
  const rest = Math.min(changedAt + COPY_MIN_AGE_MS - now(), COPY_MIN_AGE_MS);
  if (rest > 0) await sleep(rest);
  return { ok: true, settings: file };
}

/** Which file stands under the path and when it last changed; `null` = none, or it cannot be told. */
async function identityOf(file: string): Promise<string | null> {
  try {
    const real = await realpath(file);
    const { dev, ino, size, mtimeNs, ctimeNs } = await lstat(real, { bigint: true });
    return [real, dev, ino, size, mtimeNs, ctimeNs].join(' ');
  } catch {
    return null;
  }
}

/**
 * Whether {@link prepareVertexStart} would find the settings good now: the file passes the check and is the one of the
 * last trial question. A file that passed is read again only when its identity changed, so the question may be asked
 * often; one that did not is read every time, because the reason may have been the read. A new `rarog vertex check`
 * counts without a restart of the server. Writes nothing and never throws.
 */
export function createVertexReady({ dataDir, settingsFile }: VertexSource): () => Promise<boolean> {
  let passed: { readonly identity: string; readonly source: VertexSettingsFile } | null = null;
  return async () => {
    if (settingsFile === undefined) return false;
    // Taken before the read: a file that changes in between has another identity the next time.
    const identity = await identityOf(settingsFile);
    if (identity === null) return false;
    let source = passed?.identity === identity ? passed.source : null;
    if (source === null) {
      const check = await checkVertexSettings(settingsFile);
      if (!check.ok) return false;
      source = check;
      passed = { identity, source };
    }
    return startRefusalOf(source, dataDir) === null;
  };
}

/**
 * Removes the copies that are neither in `inUse` nor the one of the last trial, and the rest of an interrupted write;
 * returns the removed paths. `inUse`: the `--settings` values of live processes and of starts under way, compared by
 * the file name, which is the sum of the content; `null` = not known, and nothing is removed. A file with another name,
 * a symlink and a directory stay. Never throws.
 */
export function pruneVertexCopies(dataDir: string, inUse: ReadonlySet<string> | null): string[] {
  const dir = vertexCopiesDir(dataDir);
  // Both directories, as before a start: a symlink in the place of `vertex/` would lead to files of someone else.
  if (inUse === null || (dirIssue(vertexDir(dataDir)) ?? dirIssue(dir)) !== null) return [];
  const keep = new Set([...inUse].map((file) => path.basename(file)));
  const checked = readCheckedSettings(dataDir);
  if (checked !== null) keep.add(copyName(checked.sha256));
  let names: string[];
  try {
    names = readdirSync(dir).sort();
  } catch {
    return [];
  }
  const removed: string[] = [];
  for (const name of names) {
    if (keep.has(name) || !(COPY_NAME.test(name) || name.startsWith(TMP_PREFIX))) continue;
    const file = path.join(dir, name);
    try {
      if (!lstatSync(file).isFile()) continue;
      unlinkSync(file);
      removed.push(file);
    } catch {
      // A copy that cannot be removed now stays for the next time.
    }
  }
  return removed;
}
