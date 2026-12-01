/**
 * Reader of the coordinator's thread files, `<main checkout>/.rarog/threads/<slug>.md`, in the strict format the
 * coordinator plugin writes (`plugin/rarog/lib/threads.mjs`, same keys and limits). Reads go through the work-area
 * disk port, so a closed guarded folder gives a refusal instead of a consent window. A file that does not match the
 * format exactly is no thread, and its session stays an ordinary one. It writes nothing and runs no git.
 */
import path from 'node:path';
import { DIRECT_DISK, type WorkAreaDisk } from '../folder-gate/disk.ts';

/** The coordinator's directory in the main checkout, and the thread files in it. */
export const COORDINATION_DIR = '.rarog';
export const THREADS_DIR = 'threads';
/** Prefix of a thread session's name in front of the thread name. */
export const THREAD_SESSION_PREFIX = '[A] ';
export const THREAD_FILE_MAX_BYTES = 16 * 1024;
export const THREAD_NAME_MAX = 24;
/** The slug is the file name and the branch; a leading hyphen would read as an option of git. */
export const THREAD_SLUG_RE = /^[a-z0-9][a-z0-9-]{0,39}$/;
/** ASCII letters, digits and hyphens; at most four words separated by single spaces. */
const THREAD_NAME_RE = /^[A-Za-z0-9][A-Za-z0-9-]*(?: [A-Za-z0-9-]+){0,3}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const SHA_RE = /^[0-9a-f]{40}$/;
/** An ISO 8601 UTC timestamp as `Date.prototype.toISOString` writes it, the milliseconds optional. */
const UTC_TIMESTAMP_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{3})?Z$/u;
/**
 * The keys of the block, in the order the plugin writes them; any other key is skipped. The plugin writes
 * `abandoned` only when it is set.
 */
export const THREAD_KEYS = [
  'format', 'name', 'session', 'branch', 'worktree', 'base', 'checked', 'merged', 'abandoned',
] as const;
const THREAD_REQUIRED = ['format', 'name', 'session', 'branch', 'worktree', 'base'] as const;
type ThreadKey = (typeof THREAD_KEYS)[number];
const KEY_LINE = /^([a-z]+):(?: (.*))?$/;

/**
 * One thread as its file describes it. `checked` and `merged`: a full SHA, or `null` while empty; `abandoned`: the
 * UTC timestamp at which the thread was given up, or `null` while empty or absent.
 */
export interface ThreadFile {
  readonly slug: string;
  readonly name: string;
  readonly session: string;
  readonly branch: string;
  readonly worktree: string;
  readonly base: string;
  readonly checked: string | null;
  readonly merged: string | null;
  readonly abandoned: string | null;
}

/**
 * One thread file read: a thread, a `reason` why the file is no thread (a fact about the file: its content, its kind,
 * its size, its absence, where its worktree lies), or a `failure` that says nothing about the file (the system ran out
 * of descriptors, an I/O error, a refused folder), after which the file may well be a thread.
 */
export type ThreadFileRead = ThreadFileParse | { readonly failure: string };

/** The format check of one thread file's text: a thread, or why the text is no thread. */
export type ThreadFileParse = { readonly thread: ThreadFile } | { readonly reason: string };

/**
 * The threads of a project, with the files that are no thread; `ok: false` when the directory cannot be read, or one
 * thread file read ends in a failure that says nothing about the file.
 */
export type ProjectThreads =
  | {
    readonly ok: true;
    readonly threads: readonly ThreadFile[];
    readonly rejected: readonly { readonly file: string; readonly reason: string }[];
  }
  | { readonly ok: false; readonly reason: string };

/** The disk calls of the reader: the port's promise form. */
export type ThreadDisk = Pick<WorkAreaDisk, 'call'>;

/** A UTC timestamp that names a real moment: the shape of {@link UTC_TIMESTAMP_RE} and a calendar date that exists. */
function isUtcTimestamp(value: string): boolean {
  if (!UTC_TIMESTAMP_RE.test(value)) return false;
  const time = Date.parse(value);
  if (Number.isNaN(time)) return false;
  const iso = new Date(time).toISOString();
  return iso === value || iso === value.replace(/Z$/u, '.000Z');
}

/** A thread is closed once it is merged or abandoned. */
export function isClosed(thread: Pick<ThreadFile, 'merged' | 'abandoned'>): boolean {
  return thread.merged !== null || thread.abandoned !== null;
}

export function isThreadName(name: string): boolean {
  return name.length <= THREAD_NAME_MAX && THREAD_NAME_RE.test(name);
}

export function threadsDirOf(main: string): string {
  return path.join(main, COORDINATION_DIR, THREADS_DIR);
}

const errnoOf = (error: unknown): string =>
  (typeof error === 'object' && error !== null && typeof (error as { code?: unknown }).code === 'string'
    ? (error as { code: string }).code : 'error');

/** Errors of a path the thread file names that say the path is not there as written: a fact about the file. */
const PATH_FACTS: ReadonlySet<string> = new Set(['ENOENT', 'ENOTDIR', 'ELOOP', 'ENAMETOOLONG']);

/** The block between the two `---` lines: known keys only, the rest checked for shape and repetition. */
function parseBlock(text: string): { fields: Partial<Record<ThreadKey, string>> } | { reason: string } {
  if (/[\r\0]/u.test(text)) return { reason: 'contains a carriage return or NUL' };
  const lines = text.split('\n');
  if (lines[0] !== '---') return { reason: 'does not start with ---' };
  const end = lines.indexOf('---', 1);
  if (end < 0) return { reason: 'no closing ---' };
  const seen = new Set<string>();
  const fields: Partial<Record<ThreadKey, string>> = {};
  for (const line of lines.slice(1, end)) {
    const match = KEY_LINE.exec(line);
    if (match === null) return { reason: `line is not "key: value": ${JSON.stringify(line.slice(0, 40))}` };
    const key = match[1] ?? '';
    if (seen.has(key)) return { reason: `repeated key ${key}` };
    seen.add(key);
    if ((THREAD_KEYS as readonly string[]).includes(key)) fields[key as ThreadKey] = match[2] ?? '';
  }
  return { fields };
}

/**
 * The format of one thread file, without the disk: `text` is the whole file, `slug` its name without `.md`. The
 * worktree must be `<main>/.claude/worktrees/<slug>` for the main checkout the file names; {@link readThreadFile}
 * checks that this main checkout is `main` and that the path has no symbolic link.
 */
export function parseThreadText(text: string, slug: string): ThreadFileParse {
  if (Buffer.byteLength(text, 'utf8') > THREAD_FILE_MAX_BYTES) return { reason: 'larger than 16 KiB' };
  if (!THREAD_SLUG_RE.test(slug)) return { reason: 'file name is not a thread slug' };
  const parsed = parseBlock(text);
  if ('reason' in parsed) return parsed;
  const f = parsed.fields;
  for (const key of THREAD_REQUIRED) if (f[key] === undefined) return { reason: `missing key ${key}` };
  const name = f.name ?? '';
  const session = f.session ?? '';
  const worktree = f.worktree ?? '';
  const base = f.base ?? '';
  if (f.format !== '1') return { reason: `format ${JSON.stringify(f.format)} is not 1` };
  if (!isThreadName(name)) return { reason: `name ${JSON.stringify(name)} is outside the thread name alphabet` };
  if (!UUID_RE.test(session)) return { reason: 'session is not a lowercase UUID' };
  if (f.branch !== slug) return { reason: `branch ${JSON.stringify(f.branch)} differs from the file name` };
  const suffix = path.join('.claude', 'worktrees', slug);
  const underMain = worktree.endsWith(`${path.sep}${suffix}`);
  if (!path.isAbsolute(worktree) || path.normalize(worktree) !== worktree || !underMain) {
    return { reason: `worktree is not <main checkout>/${suffix}` };
  }
  if (!SHA_RE.test(base)) return { reason: 'base is not a 40-character SHA' };
  const checked = f.checked ?? '';
  const merged = f.merged ?? '';
  for (const [key, value] of [['checked', checked], ['merged', merged]] as const) {
    if (value !== '' && !SHA_RE.test(value)) return { reason: `${key} is neither empty nor a 40-character SHA` };
  }
  const abandoned = f.abandoned ?? '';
  if (abandoned !== '' && !isUtcTimestamp(abandoned)) {
    return { reason: 'abandoned is neither empty nor a UTC timestamp' };
  }
  return {
    thread: {
      slug, name, session, branch: slug, worktree, base,
      checked: checked === '' ? null : checked, merged: merged === '' ? null : merged,
      abandoned: abandoned === '' ? null : abandoned,
    },
  };
}

/**
 * Why `target` cannot be used as a path inside `root`, or `null` when it can: every existing component below `root`
 * must be a real file or directory (a symbolic link anywhere refuses), and the real path of the deepest existing one
 * must stay inside the real path of `root`. Components that do not exist (a removed worktree) are fine. Another
 * error of {@link PATH_FACTS} (a component below a file) is the reason; any other error of the disk is thrown.
 */
async function pathProblem(disk: ThreadDisk, root: string, target: string): Promise<string | null> {
  const rel = path.relative(root, target);
  if (rel === '' || rel.startsWith('..') || path.isAbsolute(rel)) return `${target} is not inside ${root}`;
  let current = root;
  let existing = root;
  for (const part of rel.split(path.sep)) {
    current = path.join(current, part);
    let stat;
    try {
      stat = await disk.call('lstat', { path: current });
    } catch (error) {
      if (errnoOf(error) === 'ENOENT') break;
      if (PATH_FACTS.has(errnoOf(error))) return `cannot inspect ${current} (${errnoOf(error)})`;
      throw error;
    }
    if (stat.isSymbolicLink()) return `${current} is a symbolic link`;
    existing = current;
  }
  const realRoot = await disk.call('realpath', { path: root });
  const realExisting = await disk.call('realpath', { path: existing });
  if (realExisting !== realRoot && !realExisting.startsWith(`${realRoot}${path.sep}`)) {
    return `${existing} resolves to ${realExisting}, outside ${realRoot}`;
  }
  return null;
}

/**
 * One thread file of the project in `main`: read without following a symbolic link, at most 16 KiB, then
 * {@link parseThreadText}. The main checkout the worktree path names must resolve to the same directory as `main`
 * (the plugin writes it as git gives it, the server may know it by its real path), and the worktree path below it
 * must pass {@link pathProblem}. Besides the format, these are reasons: the file gone (`ENOENT`, removed after the
 * listing), a symbolic link, another kind of entry, more than 16 KiB, and a named main checkout or worktree path that
 * is not there as written ({@link PATH_FACTS}). Any other error of the disk is a `failure`.
 */
export async function readThreadFile(
  main: string, slug: string, disk: ThreadDisk = DIRECT_DISK,
): Promise<ThreadFileRead> {
  const file = path.join(threadsDirOf(main), `${slug}.md`);
  let text: string;
  try {
    const head = await disk.call('readHead', { path: file, maxBytes: THREAD_FILE_MAX_BYTES, followSymlink: false });
    if (head === null) return { reason: 'not a regular file' };
    if (head.truncated) return { reason: 'larger than 16 KiB' };
    text = head.bytes.toString('utf8');
  } catch (error) {
    const code = errnoOf(error);
    if (code === 'ELOOP') return { reason: 'a symbolic link' };
    return code === 'ENOENT' ? { reason: `cannot read (${code})` } : { failure: `cannot read (${code})` };
  }
  const parsed = parseThreadText(text, slug);
  if ('reason' in parsed) return parsed;
  const fileMain = parsed.thread.worktree.slice(0, -path.join('.claude', 'worktrees', slug).length - 1);
  try {
    if (fileMain !== main) {
      const realMain = await disk.call('realpath', { path: main });
      let realFileMain: string;
      try {
        realFileMain = await disk.call('realpath', { path: fileMain });
      } catch (error) {
        if (!PATH_FACTS.has(errnoOf(error))) throw error;
        return { reason: `worktree: cannot resolve ${fileMain} (${errnoOf(error)})` };
      }
      if (realFileMain !== realMain) return { reason: `worktree is not inside the main checkout ${main}` };
    }
    const problem = await pathProblem(disk, fileMain, parsed.thread.worktree);
    if (problem !== null) return { reason: `worktree: ${problem}` };
  } catch (error) {
    return { failure: `worktree: cannot resolve (${errnoOf(error)})` };
  }
  return parsed;
}

/** Whether `dir` is a plain directory: `null` when absent, a reason when it is anything else or cannot be read. */
async function plainDirectory(disk: ThreadDisk, dir: string): Promise<boolean | string> {
  try {
    const stat = await disk.call('lstat', { path: dir });
    return stat.isDirectory() ? true : `${dir} is not a plain directory`;
  } catch (error) {
    return errnoOf(error) === 'ENOENT' ? false : `cannot inspect ${dir} (${errnoOf(error)})`;
  }
}

/**
 * Every thread of the project in `main`. No `.rarog` or no `threads` directory: no threads. Either one as a symbolic
 * link or another kind of entry, a directory that cannot be listed, or a thread file whose read ends in a `failure`:
 * `ok: false`, so that the caller keeps what it read before instead of losing a thread to a passing error. A `.md`
 * file that is no thread goes to `rejected`; so do both files when two of them carry the same name or session, since
 * a Merge prompt and a session must each find one thread. Other entries (the writer's temporary files, `checks`) are
 * not read.
 */
export async function readProjectThreads(main: string, disk: ThreadDisk = DIRECT_DISK): Promise<ProjectThreads> {
  for (const dir of [path.join(main, COORDINATION_DIR), threadsDirOf(main)]) {
    const plain = await plainDirectory(disk, dir);
    if (plain === false) return { ok: true, threads: [], rejected: [] };
    if (typeof plain === 'string') return { ok: false, reason: plain };
  }
  let names: readonly string[];
  try {
    names = (await disk.call('readdir', { path: threadsDirOf(main), encoding: 'utf8' }))
      .map((entry) => String(entry.name)).filter((name) => name.endsWith('.md')).sort();
  } catch (error) {
    return { ok: false, reason: `cannot list ${threadsDirOf(main)} (${errnoOf(error)})` };
  }
  const found: ThreadFile[] = [];
  const rejected: { file: string; reason: string }[] = [];
  for (const file of names) {
    const slug = file.slice(0, -'.md'.length);
    const read = THREAD_SLUG_RE.test(slug)
      ? await readThreadFile(main, slug, disk) : { reason: 'file name is not a thread slug' };
    if ('failure' in read) return { ok: false, reason: `${file}: ${read.failure}` };
    if ('thread' in read) found.push(read.thread);
    else rejected.push({ file, reason: read.reason });
  }
  const count = (key: 'name' | 'session', value: string): number => found.filter((t) => t[key] === value).length;
  const threads: ThreadFile[] = [];
  for (const thread of found) {
    const file = `${thread.slug}.md`;
    if (count('name', thread.name) > 1) rejected.push({ file, reason: `name "${thread.name}" in another file too` });
    else if (count('session', thread.session) > 1) rejected.push({ file, reason: 'session in another file too' });
    else threads.push(thread);
  }
  return { ok: true, threads, rejected };
}

export function threadOfSession(threads: readonly ThreadFile[], session: string): ThreadFile | undefined {
  return threads.find((thread) => thread.session === session);
}

/** The thread with exactly this name (the name of a Merge prompt). */
export function threadNamed(threads: readonly ThreadFile[], name: string): ThreadFile | undefined {
  return threads.find((thread) => thread.name === name);
}
