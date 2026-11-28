/**
 * Watcher of the coordinator directory `<main checkout>/.rarog/` of projects with a coordinator: a change of a thread
 * file (`threads/<slug>.md`) tells the caller to read that project again, with one call per burst. The plugin writes a
 * thread file through a temporary file and a rename, so the directory is watched, not the file. The main checkout is
 * watched too, for the `.rarog` entry: a watcher stays with the directory it opened, so after `.rarog` appears, is
 * removed, moved or replaced, the watcher of `.rarog` is opened again on what stands there now. It reads no file and
 * decides nothing about threads.
 *
 * `fs.watch` in a macOS-guarded folder of home waits for the consent window, so a project in such a folder is watched
 * only while the folder gate holds that folder open, as the git watcher does: an unknown folder is checked first, a
 * closed one pauses the project, and `open` starts it again with one call, because changes made meanwhile were not
 * seen.
 */
import { type FSWatcher, watch } from 'node:fs';
import path from 'node:path';
import { DIRECT_DISK, guardedFolderOf } from '../folder-gate/disk.ts';
import { folderGate } from '../folder-gate/install.ts';
import type { FolderGate } from '../folder-gate/types.ts';
import { COORDINATION_DIR, THREADS_DIR, THREAD_SLUG_RE } from './thread-file.ts';

/** Delay between the first event of a burst and the call; later events of the burst join it. */
export const DEFAULT_COORDINATION_DEBOUNCE_MS = 300;

/** The `fs.watch` form the watcher uses; a test passes a stand-in. */
export type CoordinationWatchFn = (
  dir: string, options: { readonly recursive: boolean; readonly persistent: false },
  listener: (event: string, name: string | null) => void,
) => FSWatcher;

export interface CoordinationWatcherOptions {
  /** Called once per burst with the main checkout whose thread files changed. */
  readonly onChange: (main: string) => void;
  readonly debounceMs?: number;
  readonly watchFn?: CoordinationWatchFn;
  /** The folder gate of the guarded folders; default the gate of the process. */
  readonly gate?: FolderGate;
  /** Whether `.rarog` is a directory now; default an `lstat` through the work-area disk port. */
  readonly exists?: (dir: string) => boolean;
}

interface Project {
  count: number;
  /** Watches `.rarog` recursively, or `null` while it does not exist. */
  data: FSWatcher | null;
  /** Watches the main checkout (not recursively) for the `.rarog` entry. */
  root: FSWatcher | null;
  timer: NodeJS.Timeout | null;
  folders: string[];
  paused: boolean;
}

/** Whether an event name relative to `.rarog` can change what the thread reader finds. */
export function isThreadEvent(name: string | null): boolean {
  if (name === null) return true;
  const parts = name.split(path.sep);
  if (parts[0] !== THREADS_DIR) return false;
  if (parts.length === 1) return true;
  const file = parts[1] ?? '';
  return parts.length === 2 && file.endsWith('.md') && THREAD_SLUG_RE.test(file.slice(0, -'.md'.length));
}

function isDirectory(dir: string): boolean {
  try {
    return DIRECT_DISK.sync('lstat', { path: dir }).isDirectory();
  } catch {
    return false;
  }
}

const defaultWatch: CoordinationWatchFn = (dir, options, listener) =>
  watch(dir, { recursive: options.recursive, persistent: options.persistent }, (event, name) => {
    listener(event, typeof name === 'string' ? name : null);
  });

/** One watcher for every project with a coordinator; `watch` and `unwatch` are counted per main checkout. */
export class CoordinationWatcher {
  readonly #onChange: (main: string) => void;
  readonly #debounceMs: number;
  readonly #watchFn: CoordinationWatchFn;
  readonly #gate: FolderGate;
  readonly #exists: (dir: string) => boolean;
  readonly #projects = new Map<string, Project>();
  readonly #offGate: () => void;
  #closed = false;

  constructor(opts: CoordinationWatcherOptions) {
    this.#onChange = opts.onChange;
    this.#debounceMs = opts.debounceMs ?? DEFAULT_COORDINATION_DEBOUNCE_MS;
    this.#watchFn = opts.watchFn ?? defaultWatch;
    this.#gate = opts.gate ?? folderGate();
    this.#exists = opts.exists ?? isDirectory;
    this.#offGate = this.#gate.onChange((folder) => { this.#folderChanged(folder); });
  }

  watch(main: string): void {
    if (this.#closed) return;
    const known = this.#projects.get(main);
    if (known !== undefined) {
      known.count += 1;
      return;
    }
    const project: Project = {
      count: 1, data: null, root: null, timer: null, folders: this.#foldersOf(main), paused: false,
    };
    this.#projects.set(main, project);
    if (this.#allOpen(project)) this.#start(main, project);
    else project.paused = true;
  }

  unwatch(main: string): void {
    const project = this.#projects.get(main);
    if (project === undefined) return;
    project.count -= 1;
    if (project.count > 0) return;
    this.#stop(project);
    this.#projects.delete(main);
  }

  close(): void {
    this.#closed = true;
    this.#offGate();
    for (const project of this.#projects.values()) this.#stop(project);
    this.#projects.clear();
  }

  /** Watches the main checkout for the `.rarog` entry, and `.rarog` itself while it is a directory. */
  #start(main: string, project: Project): void {
    project.root ??= this.#open(main, project, main, false, (name) => {
      if (name !== null && name !== COORDINATION_DIR) return;
      this.#renewData(main, project);
      this.#bump(main, project);
    });
    if (project.data === null) this.#openData(main, project);
  }

  /**
   * The `.rarog` entry changed (created, removed, moved, replaced): the old watcher may hold a directory that is no
   * longer there and would never report again, with or without an error, so it goes and a new one opens.
   */
  #renewData(main: string, project: Project): void {
    if (project.data !== null) closeQuietly(project.data);
    project.data = null;
    this.#openData(main, project);
  }

  #openData(main: string, project: Project): void {
    const data = path.join(main, COORDINATION_DIR);
    if (!this.#exists(data)) return;
    project.data = this.#open(main, project, data, true, (name) => {
      if (isThreadEvent(name)) this.#bump(main, project);
    });
  }

  #open(
    main: string, project: Project, dir: string, recursive: boolean, onName: (name: string | null) => void,
  ): FSWatcher | null {
    try {
      const watcher = this.#watchFn(dir, { recursive, persistent: false }, (_event, name) => { onName(name); });
      watcher.on('error', () => { this.#failed(main, project, watcher); });
      return watcher;
    } catch {
      return null;
    }
  }

  /** A watcher failed (its directory was removed): close it; for `.rarog`, look again for what stands there now. */
  #failed(main: string, project: Project, watcher: FSWatcher): void {
    closeQuietly(watcher);
    if (project.data === watcher) {
      project.data = null;
      if (this.#projects.get(main) === project && !project.paused) this.#start(main, project);
      this.#bump(main, project);
    } else if (project.root === watcher) {
      project.root = null;
    }
  }

  #bump(main: string, project: Project): void {
    if (this.#closed || project.timer !== null) return;
    const timer = setTimeout(() => {
      project.timer = null;
      if (this.#projects.get(main) === project) this.#onChange(main);
    }, this.#debounceMs);
    timer.unref();
    project.timer = timer;
  }

  #closeRoot(project: Project): void {
    if (project.root !== null) closeQuietly(project.root);
    project.root = null;
  }

  #stop(project: Project): void {
    if (project.timer !== null) clearTimeout(project.timer);
    project.timer = null;
    if (project.data !== null) closeQuietly(project.data);
    project.data = null;
    this.#closeRoot(project);
  }

  /**
   * The guarded folders the main checkout lies in, as written or where it resolves: `fs.watch` follows a symbolic
   * link, and the gate judges text only. Both forms are metadata, which never waits for a consent window.
   */
  #foldersOf(main: string): string[] {
    if (!this.#gate.enabled) return [];
    const forms = [main];
    for (const op of ['realpath', 'realpathNative'] as const) {
      try {
        forms.push(DIRECT_DISK.sync(op, { path: main }));
      } catch {
        // The other forms decide.
      }
    }
    const folders = new Set<string>();
    for (const form of forms) {
      const folder = this.#gate.stateOf(form)?.folder ?? guardedFolderOf(form)?.folder;
      if (folder !== undefined) folders.add(folder);
    }
    return [...folders];
  }

  #allOpen(project: Project): boolean {
    let ready = true;
    for (const folder of project.folders) {
      const state = this.#gate.stateOf(folder)?.state;
      if (state === 'open') continue;
      ready = false;
      if (state === 'unknown') void this.#gate.check(folder, 0);
    }
    return ready;
  }

  #folderChanged(folder: string): void {
    if (this.#closed) return;
    for (const [main, project] of this.#projects) {
      if (!project.folders.includes(folder)) continue;
      if (this.#allOpen(project)) {
        if (!project.paused) continue;
        project.paused = false;
        this.#start(main, project);
        this.#bump(main, project);
      } else if (!project.paused) {
        project.paused = true;
        this.#stop(project);
      }
    }
  }
}

function closeQuietly(watcher: FSWatcher): void {
  try {
    watcher.close();
  } catch {
    // A watcher after `error` may be closed already.
  }
}
