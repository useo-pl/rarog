/**
 * Copy of the coordinator plugin in the data directory, one per package version:
 * `<dataDir>/plugins/coordinator/<version>/`, the directory a coordinator gets in `--plugin-dir` (`argv.ts`).
 *
 * The package carries the plugin as `plugin/rarog/` next to its `package.json`; an update of the package replaces
 * those files, so a live coordinator never runs from the package itself. {@link ensurePluginCopy} reads the plugin and
 * the version from the package on disk at that moment, so the copy and its directory name come from the same package.
 * A copy whose content hash (relative path, execute bit and bytes of every file) differs from the package is written
 * again; copies of other versions go once no live session uses them ({@link prunePluginCopies}).
 *
 * The module does not decide who is a coordinator, does not start anything and does not know live sessions: the
 * caller passes the `--plugin-dir` values of live sessions, or `null` when it does not know them.
 */
import { randomBytes, createHash } from 'node:crypto';
import {
  chmodSync, lstatSync, mkdirSync, readdirSync, renameSync, rmSync, writeFileSync,
} from 'node:fs';
import path from 'node:path';
import { INSTALL_ROOT } from '../install/mode.ts';
import { readRegularFileSync } from '../safe-read.ts';
import { readPackageVersion } from '../version.ts';
import { isPluginDirValue } from './argv.ts';

/** The plugin directory under the install root (the package and the clone have the same layout). */
export const PLUGIN_SOURCE_SUBDIR: readonly string[] = ['plugin', 'rarog'];
/** The copies' directory under the data directory. */
export const PLUGIN_COPY_SUBDIR: readonly string[] = ['plugins', 'coordinator'];
/** Mode of every directory of the copy: like the data directory, nobody else writes code that runs from it. */
export const PLUGIN_COPY_DIR_MODE = 0o700;
/** Ceilings of the plugin tree: the plugin is a dozen small files, so more means a wrong directory. */
export const PLUGIN_COPY_MAX_FILES = 64;
export const PLUGIN_COPY_MAX_BYTES = 2 * 1024 * 1024;
export const PLUGIN_COPY_MAX_DEPTH = 8;
/** Work directory of a copy being written; a leftover one is removed by {@link prunePluginCopies}. */
const TMP_PREFIX = '.tmp-';
/** A replaced copy on its way out. */
const OLD_PREFIX = '.old-';
/** A version directory name: the `version` alphabet of `package.json` (`version.ts`), never `.` or `..`. */
const VERSION_NAME = /^[0-9A-Za-z.+-]{1,64}$/;

/** Whether a directory name under the copy root is a version copy (`.` and `..` never are). */
export const isVersionName = (name: string): boolean => VERSION_NAME.test(name) && name !== '.' && name !== '..';

interface PluginFile {
  /** Path relative to the plugin root, `/`-separated. */
  readonly rel: string;
  readonly bytes: Buffer;
  /** The owner's execute bit (`bin/rarog-coordinator` runs by name from `PATH`). */
  readonly exec: boolean;
}

/** A plugin tree read whole: files sorted by path and their hash. */
export type PluginTree =
  | { readonly ok: true; readonly files: readonly PluginFile[]; readonly hash: string }
  | { readonly ok: false; readonly reason: string };

function codeOf(failure: unknown): string {
  const code = (failure as { code?: unknown } | null)?.code;
  return typeof code === 'string' ? code : failure instanceof Error ? failure.message : String(failure);
}

/** Hash of the tree: for every file its path, execute bit, length and bytes, in path order. */
function treeHash(files: readonly PluginFile[]): string {
  const hash = createHash('sha256');
  for (const file of files) {
    hash.update(`${file.rel}\0${file.exec ? 'x' : '-'}\0${String(file.bytes.length)}\0`).update(file.bytes);
  }
  return hash.digest('hex');
}

/**
 * Every regular file under `root`, with its bytes. A symlink, FIFO, device or socket anywhere in the tree, a root
 * that is not a real directory, or a tree over the ceilings gives a reason instead: the copy runs outside the
 * sandbox, so it carries exactly what the package has, and a FIFO must not hang the server (`safe-read.ts`).
 */
export function readPluginTree(root: string): PluginTree {
  const files: PluginFile[] = [];
  let bytes = 0;
  const walk = (rel: string, depth: number): string | null => {
    const dir = path.join(root, rel);
    let names: string[];
    try {
      names = readdirSync(dir).sort();
    } catch (failure) {
      return `${dir}: ${codeOf(failure)}`;
    }
    for (const name of names) {
      const childRel = rel === '' ? name : `${rel}/${name}`;
      const child = path.join(root, childRel);
      let info;
      try {
        info = lstatSync(child);
      } catch (failure) {
        return `${child}: ${codeOf(failure)}`;
      }
      if (info.isDirectory()) {
        if (depth >= PLUGIN_COPY_MAX_DEPTH) return `${child}: deeper than ${String(PLUGIN_COPY_MAX_DEPTH)} levels`;
        const issue = walk(childRel, depth + 1);
        if (issue !== null) return issue;
        continue;
      }
      if (!info.isFile()) return `${child}: not a regular file or directory`;
      if (files.length >= PLUGIN_COPY_MAX_FILES) return `${root}: more than ${String(PLUGIN_COPY_MAX_FILES)} files`;
      let read;
      try {
        read = readRegularFileSync(child, { maxBytes: PLUGIN_COPY_MAX_BYTES - bytes, followSymlink: false });
      } catch (failure) {
        return `${child}: ${codeOf(failure)}`;
      }
      if (read === null) return `${child}: not a regular file`;
      if (read.truncated) return `${root}: more than ${String(PLUGIN_COPY_MAX_BYTES)} bytes`;
      bytes += read.bytes.length;
      files.push({ rel: childRel, bytes: read.bytes, exec: (info.mode & 0o100) !== 0 });
    }
    return null;
  };
  let info;
  try {
    info = lstatSync(root);
  } catch (failure) {
    return { ok: false, reason: `${root}: ${codeOf(failure)}` };
  }
  if (!info.isDirectory()) return { ok: false, reason: `${root}: not a directory (a symlink is not accepted)` };
  const issue = walk('', 1);
  if (issue !== null) return { ok: false, reason: issue };
  files.sort((a, b) => (a.rel < b.rel ? -1 : a.rel > b.rel ? 1 : 0));
  return { ok: true, files, hash: treeHash(files) };
}

/** `<dataDir>/plugins/coordinator`. */
export function pluginCopyRoot(dataDir: string): string {
  return path.join(dataDir, ...PLUGIN_COPY_SUBDIR);
}

/**
 * Why a directory on the way to the copies cannot hold them, or `null`: it must be a real directory (not a symlink)
 * of this user that nobody else can write. The Vertex settings copies keep the same rule (`sessions/vertex-copy.ts`).
 */
export function dirIssue(dir: string): string | null {
  let info;
  try {
    info = lstatSync(dir);
  } catch (failure) {
    return `${dir}: ${codeOf(failure)}`;
  }
  if (!info.isDirectory()) return `${dir}: expected a directory (symlinks and other types are rejected)`;
  const uid = process.getuid?.();
  if (uid !== undefined && info.uid !== uid) return `${dir}: owned by uid ${String(info.uid)}, not by this process`;
  if ((info.mode & 0o022) !== 0) return `${dir}: writable by group or others (mode ${(info.mode & 0o777).toString(8)})`;
  return null;
}

/** `dir` created with {@link PLUGIN_COPY_DIR_MODE} when missing, then checked by {@link dirIssue}. */
export function ensureDir(dir: string): string | null {
  try {
    mkdirSync(dir, { mode: PLUGIN_COPY_DIR_MODE });
  } catch (failure) {
    if (codeOf(failure) !== 'EEXIST') return `${dir}: ${codeOf(failure)}`;
  }
  return dirIssue(dir);
}

/** Writes the tree into the new directory `dir`: directories 0700, files read-only, `bin/` entries executable. */
function writeTree(dir: string, files: readonly PluginFile[]): void {
  for (const file of files) {
    const target = path.join(dir, ...file.rel.split('/'));
    mkdirSync(path.dirname(target), { recursive: true, mode: PLUGIN_COPY_DIR_MODE });
    writeFileSync(target, file.bytes, { flag: 'wx', mode: file.exec ? 0o500 : 0o400 });
    // The mode of `writeFileSync` passes through the umask; the execute bit must not depend on it.
    chmodSync(target, file.exec ? 0o500 : 0o400);
  }
}

/** Why a copy failed: `source` — the package's plugin or version; `path` — the copy path fails the argv rule. */
export type PluginCopyFailure = 'source' | 'path' | 'data-dir' | 'write';

export type PluginCopyResult =
  /** `written`: this call wrote the copy (first start of the version, or a copy that differed from the package). */
  | { readonly ok: true; readonly dir: string; readonly version: string; readonly written: boolean }
  | { readonly ok: false; readonly code: PluginCopyFailure; readonly reason: string };

export interface EnsurePluginCopyOptions {
  readonly dataDir: string;
  /** Root with `package.json` and `plugin/rarog/`; by default this installation. */
  readonly installRoot?: string;
  /**
   * `--plugin-dir` values of the live sessions. Copies in it stay; other versions are removed after the copy.
   * `null` — not known (the session list is not loaded): nothing is removed.
   */
  readonly inUse: ReadonlySet<string> | null;
}

/**
 * The copy for the package on disk, ready for `--plugin-dir`: an existing copy with the package's hash is used as it
 * is; a missing one, or one with another hash, is written to a work directory next to it, checked against the hash and
 * renamed into place. A copy that differs is replaced even when a live session runs from it: it no longer is what the
 * package ships. Then other versions not in `inUse` are removed. Synchronous, so two starts in one process never
 * interleave. Never throws.
 */
export function ensurePluginCopy(opts: EnsurePluginCopyOptions): PluginCopyResult {
  const installRoot = opts.installRoot ?? INSTALL_ROOT;
  let version: string;
  try {
    version = readPackageVersion(path.join(installRoot, 'package.json'));
  } catch (failure) {
    return { ok: false, code: 'source', reason: `package version: ${codeOf(failure)}` };
  }
  if (!isVersionName(version)) {
    return { ok: false, code: 'source', reason: `package version ${JSON.stringify(version)} cannot name a directory` };
  }
  const root = pluginCopyRoot(opts.dataDir);
  const dir = path.join(root, version);
  if (!isPluginDirValue(dir)) {
    return { ok: false, code: 'path', reason: `${dir}: the path fails the --plugin-dir rule (isPluginDirValue)` };
  }
  const source = readPluginTree(path.join(installRoot, ...PLUGIN_SOURCE_SUBDIR));
  if (!source.ok) return { ok: false, code: 'source', reason: source.reason };

  const issue = ensureDir(path.dirname(root)) ?? ensureDir(root);
  if (issue !== null) return { ok: false, code: 'data-dir', reason: issue };

  let present = true;
  try {
    lstatSync(dir);
  } catch {
    present = false;
  }
  if (present) {
    const copy = readPluginTree(dir);
    if (copy.ok && copy.hash === source.hash) {
      prunePluginCopies(opts.dataDir, { current: version, inUse: opts.inUse });
      return { ok: true, dir, version, written: false };
    }
  }

  const work = path.join(root, `${TMP_PREFIX}${randomBytes(6).toString('hex')}`);
  let old: string | null = null;
  try {
    mkdirSync(work, { mode: PLUGIN_COPY_DIR_MODE });
    writeTree(work, source.files);
    const written = readPluginTree(work);
    if (!written.ok || written.hash !== source.hash) {
      return { ok: false, code: 'write', reason: `${work}: the written copy differs from the package` };
    }
    if (present) {
      old = path.join(root, `${OLD_PREFIX}${randomBytes(6).toString('hex')}`);
      renameSync(dir, old);
    }
    renameSync(work, dir);
  } catch (failure) {
    // The old copy goes back when the new one did not take its place.
    if (old !== null) {
      try {
        renameSync(old, dir);
        old = null;
      } catch {
        // Left as `.old-*`: the next prune removes it, the next start writes the copy again.
      }
    }
    return { ok: false, code: 'write', reason: `${dir}: ${codeOf(failure)}` };
  } finally {
    rmSync(work, { recursive: true, force: true });
    if (old !== null) rmSync(old, { recursive: true, force: true });
  }
  prunePluginCopies(opts.dataDir, { current: version, inUse: opts.inUse });
  return { ok: true, dir, version, written: true };
}

export interface PruneOptions {
  /** The version of the package now, never removed; `null` — none. */
  readonly current: string | null;
  /** As in {@link EnsurePluginCopyOptions.inUse}: `null` keeps every version. */
  readonly inUse: ReadonlySet<string> | null;
}

/**
 * Removes copies no live session uses and leftovers of an interrupted copy; returns the removed paths. Only direct
 * children of the copies' directory that are real directories: a version-shaped name other than `current` and not in
 * `inUse`, or a `.tmp-*` and `.old-*` leftover. Anything else (a file, a symlink, another name) stays. Never throws.
 */
export function prunePluginCopies(dataDir: string, opts: PruneOptions): string[] {
  const root = pluginCopyRoot(dataDir);
  if (dirIssue(root) !== null) return [];
  let names: string[];
  try {
    names = readdirSync(root).sort();
  } catch {
    return [];
  }
  const removed: string[] = [];
  for (const name of names) {
    const dir = path.join(root, name);
    const leftover = name.startsWith(TMP_PREFIX) || name.startsWith(OLD_PREFIX);
    if (!leftover) {
      if (opts.inUse === null || !isVersionName(name) || name === opts.current || opts.inUse.has(dir)) continue;
    }
    try {
      if (!lstatSync(dir).isDirectory()) continue;
      rmSync(dir, { recursive: true, force: true });
      removed.push(dir);
    } catch {
      // A copy that cannot be removed now stays for the next prune.
    }
  }
  return removed;
}
