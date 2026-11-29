// Shared by lib/coordinator.mjs (bin/rarog-coordinator) and hooks/recipient.mjs: where the coordinator data lives,
// the strict reader and writer of a thread file and of the coordinator marker, and the process table.
// Every reader is closed on error: a file that does not match the format exactly is reported, never guessed.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';

export const THREAD_PREFIX = '[A] ';
export const MAX_FILE_BYTES = 16 * 1024;
export const NAME_MAX = 24;
export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export const SHA_RE = /^[0-9a-f]{40}$/;
// A leading hyphen is refused because the slug is also a git branch and a command-line argument.
export const SLUG_RE = /^[a-z0-9][a-z0-9-]{0,39}$/;
export const MODES = new Set(['default', 'acceptEdits', 'plan', 'auto', 'dontAsk', 'bypassPermissions']);
export const MODEL_RE = /^[A-Za-z0-9._[\]-]{1,64}$/;
// ASCII letters, digits and hyphens; at most four words separated by single spaces.
const NAME_RE = /^[A-Za-z0-9][A-Za-z0-9-]*(?: [A-Za-z0-9-]+){0,3}$/;
const THREAD_KEYS = ['format', 'name', 'session', 'branch', 'worktree', 'base', 'checked', 'merged', 'abandoned'];
const THREAD_REQUIRED = ['format', 'name', 'session', 'branch', 'worktree', 'base'];
const MARKER_KEYS = ['format', 'conversation', 'socket', 'since', 'mode', 'model'];

/** The coordinator's directory in the main checkout, ignored by git through `.git/info/exclude`. */
export const DATA_DIR = '.rarog';
export const THREADS_DIR = 'threads';
export const MARKER_FILE = 'coordinator.md';
/** The line `claim` adds to `<git common dir>/info/exclude`. */
export const EXCLUDE_LINE = `/${DATA_DIR}/`;

// An ISO 8601 UTC timestamp as Date.prototype.toISOString writes it, the milliseconds optional.
const UTC_TIMESTAMP_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{3})?Z$/;

/** True for a UTC timestamp that names a real moment: the shape above, and a calendar date that exists. */
export function isUtcTimestamp(value) {
  if (typeof value !== 'string' || !UTC_TIMESTAMP_RE.test(value)) return false;
  const time = Date.parse(value);
  if (Number.isNaN(time)) return false;
  const iso = new Date(time).toISOString();
  return iso === value || iso === value.replace(/Z$/, '.000Z');
}

/** A thread is closed once it is merged or abandoned. */
export function isClosed(t) {
  return Boolean(t.merged) || Boolean(t.abandoned);
}

export function isThreadName(name) {
  return typeof name === 'string' && name.length <= NAME_MAX && NAME_RE.test(name);
}

/** Environment for git and for project checks: no inherited GIT_* variable may redirect them to another repo. */
export function cleanGitEnv(extra = {}) {
  const env = {};
  for (const [key, value] of Object.entries(process.env)) if (!key.startsWith('GIT_')) env[key] = value;
  env.GIT_TERMINAL_PROMPT = '0';
  env.GIT_EDITOR = 'true';
  return { ...env, ...extra };
}

export function gitRaw(dir, args) {
  return execFileSync('git', ['-C', dir, ...args], {
    encoding: 'utf8', env: cleanGitEnv(), stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 64 * 1024 * 1024,
  });
}

export function git(dir, args) {
  return gitRaw(dir, args).replace(/\n$/, '');
}

/**
 * The main checkout is the parent of the shared git directory; the coordinator's files live in `<main>/.rarog/`
 * (the thread files in `threads/`, the role marker, `checks`, `init`, the locks), never in a thread's worktree.
 */
export function projectPaths(cwd) {
  const common = git(cwd, ['rev-parse', '--path-format=absolute', '--git-common-dir']);
  if (path.basename(common) !== '.git') throw new Error(`git common dir ${common} is not <main checkout>/.git`);
  const main = path.dirname(common);
  const data = path.join(main, DATA_DIR);
  return { main, common, data, threads: path.join(data, THREADS_DIR) };
}

/** Files under the coordinator's directory that git tracks: an ignore rule never applies to them. */
export function dataDirTracked(main) {
  return gitRaw(main, ['ls-files', '-z', '--', DATA_DIR]).split('\0').filter(Boolean);
}

/**
 * True only when git ignores the coordinator's directory itself and a file at its top level (exit 0 of
 * `git check-ignore -q` for both): a rule that ignores only a part of it, such as `!/.rarog/` with
 * `/.rarog/threads/`, would let the marker and `checks` reach a commit. Call it after dataDirTracked: git reports
 * a directory with a tracked file in it as not ignored.
 */
export function dataDirIgnored(main) {
  for (const p of [`${DATA_DIR}/`, `${DATA_DIR}/${MARKER_FILE}`]) {
    try {
      execFileSync('git', ['-C', main, 'check-ignore', '-q', '--', p], { env: cleanGitEnv(), stdio: 'ignore' });
    } catch {
      return false;
    }
  }
  return true;
}

function parseBlock(text, knownKeys) {
  if (Buffer.byteLength(text, 'utf8') > MAX_FILE_BYTES) return { error: 'larger than 16 KiB' };
  if (/[\r\0]/.test(text)) return { error: 'contains a carriage return or NUL' };
  const lines = text.split('\n');
  if (lines[0] !== '---') return { error: 'does not start with ---' };
  const end = lines.indexOf('---', 1);
  if (end < 0) return { error: 'no closing ---' };
  const seen = new Set();
  const fields = {};
  for (const line of lines.slice(1, end)) {
    const match = /^([a-z]+):(?: (.*))?$/.exec(line);
    if (!match) return { error: `line is not "key: value": ${JSON.stringify(line.slice(0, 40))}` };
    const [, key, value = ''] = match;
    if (seen.has(key)) return { error: `repeated key ${key}` };
    seen.add(key);
    if (knownKeys.includes(key)) fields[key] = value;
  }
  return { fields, body: lines.slice(end + 1).join('\n') };
}

function readRegularFile(file) {
  const stat = fs.lstatSync(file);
  if (!stat.isFile()) throw new Error('not a regular file (symbolic link or directory)');
  return fs.readFileSync(file, 'utf8');
}

export function threadWorktreePath(main, slug) {
  return path.join(main, '.claude', 'worktrees', slug);
}

/**
 * Why `p` cannot be used as a path inside the main checkout, or null when it can: every existing component below
 * `main` must be a real file or directory (a symbolic link anywhere refuses, also in `.rarog` or
 * `.claude/worktrees`), and realpath(p) must stay inside realpath(main). Components that do not exist yet are fine.
 */
export function pathProblem(main, p) {
  const rel = path.relative(main, p);
  if (!rel || rel.startsWith('..') || path.isAbsolute(rel)) return `${p} is not inside ${main}`;
  let current = main;
  let existing = main;
  for (const part of rel.split(path.sep)) {
    current = path.join(current, part);
    let stat;
    try {
      stat = fs.lstatSync(current);
    } catch (error) {
      if (error.code === 'ENOENT') break;
      return `cannot inspect ${current} (${error.code})`;
    }
    if (stat.isSymbolicLink()) return `${current} is a symbolic link`;
    existing = current;
  }
  const realMain = fs.realpathSync(main);
  const realExisting = fs.realpathSync(existing);
  if (realExisting !== realMain && !realExisting.startsWith(`${realMain}${path.sep}`)) {
    return `${existing} resolves to ${realExisting}, outside ${realMain}`;
  }
  return null;
}

/** Reads one thread file. Returns { thread } or { error }. */
export function readThreadFile(file, slug, main) {
  let parsed;
  try {
    parsed = parseBlock(readRegularFile(file), THREAD_KEYS);
  } catch (error) {
    return { error: error.message };
  }
  if (parsed.error) return parsed;
  const f = parsed.fields;
  for (const key of THREAD_REQUIRED) if (!(key in f)) return { error: `missing key ${key}` };
  if (f.format !== '1') return { error: `format ${JSON.stringify(f.format)} is not 1` };
  if (!isThreadName(f.name)) return { error: `name ${JSON.stringify(f.name)} is outside the thread name alphabet` };
  if (!UUID_RE.test(f.session)) return { error: 'session is not a lowercase UUID' };
  if (f.branch !== slug) return { error: `branch ${JSON.stringify(f.branch)} differs from the file name` };
  if (f.worktree !== threadWorktreePath(main, slug)) {
    return { error: `worktree is not ${threadWorktreePath(main, slug)}` };
  }
  const problem = pathProblem(main, f.worktree);
  if (problem) return { error: `worktree: ${problem}` };
  if (!SHA_RE.test(f.base)) return { error: 'base is not a 40-character SHA' };
  for (const key of ['checked', 'merged']) {
    f[key] = f[key] ?? '';
    if (f[key] !== '' && !SHA_RE.test(f[key])) return { error: `${key} is neither empty nor a 40-character SHA` };
  }
  f.abandoned = f.abandoned ?? '';
  if (f.abandoned !== '' && !isUtcTimestamp(f.abandoned)) {
    return { error: 'abandoned is neither empty nor a UTC timestamp' };
  }
  return {
    thread: {
      slug, file, name: f.name, session: f.session, branch: f.branch, worktree: f.worktree,
      base: f.base, checked: f.checked, merged: f.merged, abandoned: f.abandoned, body: parsed.body,
    },
  };
}

/**
 * All thread files of the project (`<threads>/<slug>.md`). A missing directory means no threads; a path that is not
 * a plain directory throws. Damaged files come back in `errors` (callers refuse to act while any file is damaged).
 */
export function readThreads(threadsDir, main) {
  let stat;
  try {
    stat = fs.lstatSync(threadsDir);
  } catch (error) {
    if (error.code === 'ENOENT') return { threads: [], errors: [] };
    throw error;
  }
  if (!stat.isDirectory()) throw new Error(`${threadsDir} is not a directory`);
  const threads = [];
  const errors = [];
  for (const entry of fs.readdirSync(threadsDir).sort()) {
    if (!entry.endsWith('.md')) continue;
    const slug = entry.slice(0, -3);
    if (!SLUG_RE.test(slug)) {
      errors.push(`${entry}: file name is not a thread slug`);
      continue;
    }
    const result = readThreadFile(path.join(threadsDir, entry), slug, main);
    if (result.error) errors.push(`${entry}: ${result.error}`);
    else threads.push(result.thread);
  }
  const byName = new Map();
  const bySession = new Map();
  for (const thread of threads) {
    if (byName.has(thread.name)) errors.push(`${thread.slug}.md: name "${thread.name}" also in ${byName.get(thread.name)}.md`);
    else byName.set(thread.name, thread.slug);
    if (bySession.has(thread.session)) errors.push(`${thread.slug}.md: session also in ${bySession.get(thread.session)}.md`);
    else bySession.set(thread.session, thread.slug);
  }
  return { threads, errors };
}

const keyLine = (key, value) => (value ? `${key}: ${value}` : `${key}:`);

/** The thread file text; `abandoned` is written only when set, so an open thread's file has no such line. */
export function serializeThread(t) {
  const head = [
    '---', 'format: 1', `name: ${t.name}`, `session: ${t.session}`, `branch: ${t.branch}`,
    `worktree: ${t.worktree}`, `base: ${t.base}`, keyLine('checked', t.checked), keyLine('merged', t.merged),
    ...(t.abandoned ? [`abandoned: ${t.abandoned}`] : []), '---',
  ];
  return `${head.join('\n')}\n${t.body.replace(/\n+$/, '')}\n`;
}

/** Reads the coordinator marker. Returns null when it does not exist, { error } when it is damaged. */
export function readMarker(dataDir) {
  const file = path.join(dataDir, MARKER_FILE);
  let parsed;
  try {
    parsed = parseBlock(readRegularFile(file), MARKER_KEYS);
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    return { error: error.message };
  }
  if (parsed.error) return parsed;
  const f = parsed.fields;
  if (f.format !== '1') return { error: 'format is not 1' };
  if (!UUID_RE.test(f.conversation ?? '')) return { error: 'conversation is not a lowercase UUID' };
  if (!f.socket || !path.isAbsolute(f.socket)) return { error: 'socket is not an absolute path' };
  if (!f.since || Number.isNaN(Date.parse(f.since))) return { error: 'since is not a timestamp' };
  if (f.mode && !MODES.has(f.mode)) return { error: 'mode is unknown' };
  if (f.model && !MODEL_RE.test(f.model)) return { error: 'model is outside the allowed characters' };
  return {
    marker: { conversation: f.conversation, socket: f.socket, since: f.since, mode: f.mode ?? '', model: f.model ?? '' },
  };
}

export function serializeMarker(m) {
  return [
    '---', 'format: 1', `conversation: ${m.conversation}`, `socket: ${m.socket}`, `since: ${m.since}`,
    keyLine('mode', m.mode), keyLine('model', m.model), '---', '',
  ].join('\n');
}

/**
 * Write through a temporary file and rename; refuses to write through a symbolic link. The temporary name is random
 * and is created exclusively without following a link (O_EXCL | O_NOFOLLOW), so nothing planted under that name
 * can redirect the write; it does not end in .md, so readers never take it for a thread file.
 */
export function writeAtomic(file, text) {
  try {
    if (fs.lstatSync(file).isSymbolicLink()) throw new Error(`${file} is a symbolic link`);
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
  }
  if (Buffer.byteLength(text, 'utf8') > MAX_FILE_BYTES) throw new Error(`${file} would be larger than 16 KiB`);
  const tmp = path.join(path.dirname(file), `.${path.basename(file)}.${crypto.randomBytes(8).toString('hex')}.tmp`);
  const { O_WRONLY, O_CREAT, O_EXCL, O_NOFOLLOW } = fs.constants;
  const fd = fs.openSync(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600);
  try {
    try {
      fs.writeSync(fd, text);
    } finally {
      fs.closeSync(fd);
    }
    fs.renameSync(tmp, file);
  } catch (error) {
    fs.rmSync(tmp, { force: true });
    throw error;
  }
}

/** `ps -axo pid=,command=`; throws when ps cannot run (inside the Claude Code sandbox it cannot). */
export function processTable() {
  const out = execFileSync('ps', ['-axo', 'pid=,command='], {
    encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 64 * 1024 * 1024,
  });
  const procs = [];
  for (const line of out.split('\n')) {
    const match = /^\s*(\d+)\s+(.*)$/.exec(line);
    if (match) procs.push({ pid: Number(match[1]), command: match[2] });
  }
  return procs;
}

/**
 * True when a `ps` command line is Claude Code: the program is `claude` (any directory), or `node` running a script
 * whose path contains `/claude` (an npm install). Any other program, a shell or `logger` with the same words, is not.
 */
export function isClaudeCommand(command) {
  const tokens = command.trim().split(/\s+/);
  const program = path.basename(tokens[0] ?? '');
  if (program === 'claude') return true;
  if (program !== 'node') return false;
  const script = tokens.slice(1).find((token) => !token.startsWith('-')) ?? '';
  return script.includes('/claude');
}

/**
 * A thread's process is Claude Code carrying its conversation id after --session-id (start) or --resume (restart),
 * as separate arguments.
 */
export function commandHasSession(command, session) {
  if (!isClaudeCommand(command)) return false;
  const tokens = command.split(/\s+/);
  for (let i = 0; i < tokens.length; i += 1) {
    if ((tokens[i] === '--session-id' || tokens[i] === '--resume') && tokens[i + 1] === session) return true;
    if (tokens[i] === `--session-id=${session}` || tokens[i] === `--resume=${session}`) return true;
  }
  return false;
}

export function sessionPids(procs, session) {
  return procs.filter((p) => commandHasSession(p.command, session)).map((p) => p.pid);
}

/** Directory of the messaging sockets of this user's sessions: the one of the calling session's own socket. */
export function socketDir() {
  const own = process.env.CLAUDE_CODE_MESSAGING_SOCKET;
  return own && path.isAbsolute(own) ? path.dirname(own) : '/tmp/cc-socks';
}

/** The messaging socket of a process: <socket dir>/<pid>.sock when that file exists and is a socket, else null. */
export function processSocket(pid) {
  const socket = path.join(socketDir(), `${pid}.sock`);
  try {
    return fs.lstatSync(socket).isSocket() ? socket : null;
  } catch {
    return null;
  }
}

/** The messaging address of a live thread process, when its socket exists. */
export function socketAddress(pid) {
  const socket = processSocket(pid);
  return socket ? `uds:${socket}` : null;
}
