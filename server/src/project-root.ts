/**
 * The main checkout of a directory inside a linked git worktree, read from the `.git` file and `commondir` without
 * running `git`. Reads go through a port that resolves links and reads text, so the caller decides what a read may
 * see and when a changed file stops the read. A layout the function cannot read unambiguously comes back as "no
 * proof" with the `.git` path; the caller turns it into its own refusal.
 *
 * `ProjectRoots` is that read for session summaries and for the open projects (`resolve`, three states): on the
 * work-area disk port, only for a main checkout inside the work area, with conclusive answers remembered per
 * directory until the session's git watcher reports a change. It never runs `git` and never writes.
 */
import path from 'node:path';
import { areaDiskOf, inExcludedOnDisk, inWorkAreaOnDisk } from './config/work-area.ts';
import { DIRECT_DISK, type WorkAreaDisk } from './folder-gate/disk.ts';
import { DISK_LAYOUT } from './herdr/commands/registry.ts';

/** Linked worktree gita: plik `.git` z jedną linią `gitdir: <katalog>`, a w tym katalogu `commondir`. */
const GIT_FILE_PREFIX = 'gitdir: ';
const GIT_COMMONDIR = 'commondir';

/** A path after resolution: the physical path and the kind of entry there (`null` = none). */
export interface CheckoutEntry {
  readonly real: string;
  readonly info: { readonly kind: string } | null;
}

/** Read port: link resolution and text of a file (`null` = no file); either may throw to stop the read. */
export interface CheckoutReader {
  linked(file: string): Promise<CheckoutEntry>;
  text(file: string): Promise<string | null>;
}

/** The main checkout (`null` = `cwd` is not in a linked worktree) or no proof, with the `.git` file that had none. */
export type MainCheckout =
  | { readonly ok: true; readonly root: string | null }
  | { readonly ok: false; readonly dotGit: string };

/** Katalog i wszystkie wyżej, od niego do korzenia. */
export function upwards(dir: string): string[] {
  const out: string[] = [];
  let current = path.resolve(dir);
  for (;;) {
    out.push(current);
    const parent = path.dirname(current);
    if (parent === current) return out;
    current = parent;
  }
}

/**
 * Główny checkout dla `cwd` w linked worktree gita albo `null` (opis modułu; dokumentacja Claude Code: settings,
 * „Where Claude Code keeps the local file in a git repository”; worktrees, „What worktrees share with the main
 * checkout”). Najbliższy `.git` od `cwd` w górę: katalog = zwykły checkout (`null`); plik = jedna linia
 * `gitdir: <katalog>` (ścieżka bezwzględna albo względna wobec katalogu pliku), a w tym katalogu `commondir` ze
 * wspólnym katalogiem repozytorium; bez `commondir` to nie worktree (submoduł, `--separate-git-dir`), korzeniem jest
 * katalog z plikiem `.git`. Wspólny katalog musi się nazywać `.git`, główny checkout to katalog nad nim; repozytorium
 * bare, `gitdir` bez katalogu i każdy inny układ = brak dowodu. Odczyt bez uruchamiania `git`; pliki `.git` i
 * `commondir` przechodzą przez sprawdzenie startu, katalogi gita nie (zmieniają się przy każdej operacji gita),
 * dowiązania tak.
 */
export async function mainCheckoutOf(reader: CheckoutReader, cwd: string): Promise<MainCheckout> {
  for (const dir of upwards(cwd)) {
    const dotGit = path.join(dir, DISK_LAYOUT.gitDir);
    const found = await reader.linked(dotGit);
    if (found.info === null) continue;
    if (found.info.kind === 'dir') return { ok: true, root: null };
    const lines = (await reader.text(dotGit) ?? '').split('\n').filter((line) => line.trim() !== '');
    const line = lines.length === 1 ? lines[0] ?? '' : '';
    const target = line.startsWith(GIT_FILE_PREFIX) ? line.slice(GIT_FILE_PREFIX.length).trim() : '';
    if (target === '') return { ok: false, dotGit };
    const gitDir = await reader.linked(path.isAbsolute(target) ? target : `${path.dirname(found.real)}/${target}`);
    if (gitDir.info?.kind !== 'dir') return { ok: false, dotGit };
    const common = (await reader.text(path.join(gitDir.real, GIT_COMMONDIR)))?.trim();
    if (common === undefined) return { ok: true, root: null };
    if (common === '' || common.includes('\n')) return { ok: false, dotGit };
    const commonDir = await reader.linked(path.isAbsolute(common) ? common : `${gitDir.real}/${common}`);
    if (commonDir.info?.kind !== 'dir' || path.basename(commonDir.real) !== DISK_LAYOUT.gitDir) {
      return { ok: false, dotGit };
    }
    return { ok: true, root: path.dirname(commonDir.real) };
  }
  return { ok: true, root: null };
}

/** Ceiling of a `.git` file and of `commondir`: one path, not kilobytes. A longer file is not a git pointer. */
const POINTER_MAX_BYTES = 4 * 1024;

/** Codes of a lookup that finds nothing under the path. */
const NOTHING_UNDER_PATH: ReadonlySet<string> = new Set(['ENOENT', 'ENOTDIR']);

const nothingUnder = (error: unknown): boolean => NOTHING_UNDER_PATH.has((error as { code?: string }).code ?? '');

/**
 * The read port of {@link mainCheckoutOf} on a work-area disk. A symlink in the last segment of a pointer path
 * (`.git`, the `gitdir` target, the shared directory) stops the read, because such a link could put a session under
 * any repository's main checkout; links earlier on the path resolve. Pointer files are read only as regular files
 * within {@link POINTER_MAX_BYTES} and never through a link, so a FIFO under the name cannot hold the read.
 */
function checkoutReaderOf(disk: WorkAreaDisk): CheckoutReader {
  return {
    async linked(file) {
      let entry;
      try {
        entry = await disk.call('lstat', { path: file });
      } catch (error) {
        if (nothingUnder(error)) return { real: file, info: null };
        throw error;
      }
      if (entry.isSymbolicLink()) throw new Error(`a symlink stands at ${file}`);
      const kind = entry.isDirectory() ? 'dir' : entry.isFile() ? 'file' : 'other';
      return { real: await disk.call('realpath', { path: file }), info: { kind } };
    },
    async text(file) {
      let head;
      try {
        head = await disk.call('readHead', { path: file, maxBytes: POINTER_MAX_BYTES, followSymlink: false });
      } catch (error) {
        if (nothingUnder(error)) return null;
        throw error;
      }
      if (head === null || head.truncated) throw new Error(`not a git pointer file: ${file}`);
      return head.bytes.toString('utf8');
    },
  };
}

/** What {@link ProjectRoots} needs from the server. */
export interface ProjectRootsConfig {
  /** The roots of the work area (`RAROG_HERDR_ROOTS`): a main checkout outside them gives no project root. */
  readonly roots: readonly string[];
  readonly home: string;
  /** The work-area disk port; {@link DIRECT_DISK} when absent. */
  readonly disk?: WorkAreaDisk;
  /** A read changed the answer served for `cwd`: the summaries of sessions in `cwd` change. */
  readonly changed: (cwd: string) => void;
}

/** A conclusive answer for a directory; `stale` after a git watcher event, served until the next read settles. */
interface Known {
  readonly root: string | null;
  stale: boolean;
}

/** The answer of one read: conclusive (a main checkout or none), or refused and not remembered. */
type Verdict = { readonly kind: 'root'; readonly root: string | null } | { readonly kind: 'refused' };

/** A read in flight for a directory: its number, the directories (as written) that asked, and its answer. */
interface Pending {
  readonly id: number;
  readonly askers: Set<string>;
  readonly answer: Promise<Verdict>;
}

/**
 * The project a directory belongs to, in three states: `root`, a linked worktree of a main checkout inside the work
 * area (its real path); `none`, a directory that is its own project (`real`, its real path through the disk port);
 * `refused`, a read the server may not make or could not finish (an excluded or closed folder, a main checkout outside
 * the work area, a layout without proof).
 */
export type ProjectResolution =
  | { readonly kind: 'root'; readonly root: string }
  | { readonly kind: 'none'; readonly real: string }
  | { readonly kind: 'refused' };

/** The port that resolves the project of a session directory (`ProjectRoots.resolve`). */
export interface ProjectResolver {
  resolve(cwd: string): Promise<ProjectResolution>;
}

const REFUSED: Verdict = { kind: 'refused' };

/**
 * The main checkout a session in `cwd` belongs to, for its summary (`projectRoot`); `undefined` for a directory that
 * is a main checkout itself, lies in no repository, in a submodule, or belongs to a main checkout outside the work
 * area, where actions of the project's group would reach a directory the server does not serve.
 *
 * Reads go through the work-area disk port, so a guarded folder that is closed refuses them without a macOS consent
 * window; a directory in an excluded or closed folder is refused before any read. A conclusive answer (a main
 * checkout, or none) is remembered by the real path of the directory, so other spellings of it share the answer. A
 * git watcher event ({@link forget}) reads again at once and serves the old answer until the new one settles, so
 * the session does not leave its group between the two. A refusal or a failed read is not remembered: the next
 * summary reads again, which is how a folder that opens later gives the field.
 */
export class ProjectRoots {
  readonly #roots: readonly string[];
  readonly #home: string;
  readonly #disk: WorkAreaDisk;
  readonly #changed: (cwd: string) => void;
  readonly #known = new Map<string, Known>();
  readonly #pending = new Map<string, Pending>();
  #reads = 0;

  constructor(config: ProjectRootsConfig) {
    this.#roots = config.roots;
    this.#home = config.home;
    this.#disk = config.disk ?? DIRECT_DISK;
    this.#changed = config.changed;
  }

  /**
   * The answer for a summary, without waiting: the remembered main checkout of `cwd`, or `undefined`. A directory
   * without a fresh answer starts a read unless one runs; when it settles with another answer, `changed` gets `cwd`.
   */
  peek(cwd: string): string | undefined {
    const key = this.#keyOf(cwd);
    const known = this.#known.get(key);
    if (known === undefined || known.stale) void this.#start(cwd, key, false);
    return known?.root ?? undefined;
  }

  /** The main checkout of `cwd` now: the remembered fresh answer, else the read in flight or a new one. */
  read(cwd: string): Promise<string | undefined> {
    return this.#verdict(cwd, this.#keyOf(cwd)).then((verdict) => (verdict.kind === 'root' ? verdict.root ?? undefined
      : undefined));
  }

  /**
   * The project of `cwd` now, from the same answers as {@link read}, without folding a directory that is its own
   * project into a refusal: a remembered fresh answer, else the read in flight or a new one.
   */
  resolve(cwd: string): Promise<ProjectResolution> {
    const key = this.#keyOf(cwd);
    return this.#verdict(cwd, key).then((verdict): ProjectResolution => {
      if (verdict.kind === 'refused') return { kind: 'refused' };
      return verdict.root === null ? { kind: 'none', real: key } : { kind: 'root', root: verdict.root };
    });
  }

  /** The remembered fresh answer for `key`, else the read in flight or a new one. */
  #verdict(cwd: string, key: string): Promise<Verdict> {
    const known = this.#known.get(key);
    if (known !== undefined && !known.stale) return Promise.resolve({ kind: 'root', root: known.root });
    return this.#start(cwd, key, false);
  }

  /**
   * The git watcher saw a change in the repositories of these session directories: each one with an answer or a read
   * in flight reads again now; a read already in flight may have missed the change, so its answer is dropped.
   */
  forget(cwds: readonly string[]): void {
    for (const cwd of cwds) {
      const key = this.#keyOf(cwd);
      const known = this.#known.get(key);
      if (known === undefined && !this.#pending.has(key)) continue;
      if (known !== undefined) known.stale = true;
      void this.#start(cwd, key, true);
    }
  }

  /** The real path of `cwd` (metadata only, never waits for a consent window); as written when it does not resolve. */
  #keyOf(cwd: string): string {
    try {
      return this.#disk.sync('realpath', { path: cwd });
    } catch {
      return path.resolve(cwd);
    }
  }

  /** Joins the read in flight for `key`, or starts one; `restart` starts a new one that takes over its askers. */
  #start(cwd: string, key: string, restart: boolean): Promise<Verdict> {
    const running = this.#pending.get(key);
    if (running !== undefined && !restart) {
      running.askers.add(cwd);
      return running.answer;
    }
    this.#reads += 1;
    const id = this.#reads;
    const askers = new Set(running?.askers ?? []).add(cwd);
    const answer = this.#lookUp(cwd).then((verdict) => this.#settle(key, id, verdict));
    this.#pending.set(key, { id, askers, answer });
    return answer;
  }

  /** Remembers a conclusive answer, drops a refused one, and tells the askers when the served answer changed. */
  #settle(key: string, id: number, verdict: Verdict): Verdict {
    const found = verdict.kind === 'root' ? verdict.root : null;
    const pending = this.#pending.get(key);
    if (pending?.id !== id) return verdict;
    this.#pending.delete(key);
    const served = this.#known.get(key)?.root ?? null;
    if (verdict.kind === 'root') this.#known.set(key, { root: verdict.root, stale: false });
    else this.#known.delete(key);
    if (found !== served) for (const cwd of pending.askers) this.#changed(cwd);
    return verdict;
  }

  async #lookUp(cwd: string): Promise<Verdict> {
    try {
      if (!path.isAbsolute(cwd)) return REFUSED;
      const area = areaDiskOf(this.#disk);
      if (inExcludedOnDisk(cwd, this.#roots, this.#home, area)) return REFUSED;
      const main = await mainCheckoutOf(checkoutReaderOf(this.#disk), cwd);
      if (!main.ok) return REFUSED;
      if (main.root === null) return { kind: 'root', root: null };
      return inWorkAreaOnDisk(main.root, this.#roots, this.#home, area) ? { kind: 'root', root: main.root } : REFUSED;
    } catch {
      return REFUSED;
    }
  }
}
