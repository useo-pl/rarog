// rarog-coordinator: the only way the coordinator starts a thread, checks it, merges it into main and closes it.
// Every action prints one result line for the model: "ok <action>: …", "refused <action>: …" (nothing changed),
// "failed <action>: …" (an outcome to act on, such as a red check), "copy: …" or "error <action>: …".
// Exit codes: 0 ok, 1 internal error, 2 usage, 3 refused or copy, 4 failed.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync, spawnSync } from 'node:child_process';
import {
  THREAD_PREFIX, UUID_RE, SLUG_RE, MODES, MODEL_RE, DATA_DIR, MARKER_FILE, EXCLUDE_LINE,
  isThreadName, cleanGitEnv, git, gitRaw, projectPaths, dataDirIgnored, dataDirTracked, readThreadFile, readThreads,
  serializeThread, readMarker, serializeMarker, writeAtomic, processTable, sessionPids, socketAddress,
  threadWorktreePath, pathProblem,
} from './threads.mjs';

const HERDR = 'herdr';
const EXIT = { refused: 3, copy: 3, failed: 4, usage: 2 };
// The owner's /rarog:coordinator as Claude Code 2.1.332 writes it to the transcript: the whole user entry is the
// command tags, optionally with the request in <command-args>. The tags quoted inside another prompt do not count.
const COMMAND_ENTRY = new RegExp('^\\s*<command-message>rarog:coordinator</command-message>\\s*'
  + '<command-name>/rarog:coordinator</command-name>(?:\\s*<command-args>[\\s\\S]*</command-args>)?\\s*$');
// A project may still keep coordinator files in .development/watki/; claim moves them to .rarog/ once.
const LEGACY_DIR = path.join('.development', 'watki');
const COPY_SENTENCE = 'This is a copy of the coordinator conversation. Write to the coordinator.';
const RESERVED_SLUGS = new Set(['coordinator']);
const MAX_GOAL = 1000;

class Outcome extends Error {
  constructor(kind, message) {
    super(message);
    this.kind = kind;
  }
}
const refuse = (message) => { throw new Outcome('refused', message); };
const fail = (message) => { throw new Outcome('failed', message); };
const usage = (message) => { throw new Outcome('usage', `${message}; run "rarog-coordinator help"`); };

const notes = [];

const oneLine = (text) => String(text ?? '').replace(/\s+/g, ' ').trim();
const short = (sha) => (sha ? sha.slice(0, 7) : '-');
const threadAddress = (name) => `"${THREAD_PREFIX}${name}"`;
const sleep = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
const real = (p) => { try { return fs.realpathSync(p); } catch { return path.resolve(p); } };

// Two locks, both directories with an owner file inside. The merge lock (see mergeLockPath) is held by check and
// merge (see mergeRange); the metadata lock `.rarog/metadata.lock` is held by claim and start for their whole run,
// so two of them never read the marker or a thread file at the same time. No call holds both. The owner file names
// this tool's pid, the conversation, the time and a random token; a call removes only a lock whose owner file still
// carries its own token. A call killed with SIGKILL (a Bash timeout) leaves its lock behind; the owner file lets
// status and the refusal say whether the holder still runs.
const LOCK_OWNER_FILE = 'owner';
const LOCK_STALE_MS = 30 * 60 * 1000;
const MERGE_LOCK_HELD = 'another check or merge of this project, or another merge into main, is running';
const METADATA_LOCK_HELD = 'another claim or start of this project is running; run this again after it ends';
const heldLocks = [];

const MERGE_LOCK_DEFAULT = 'rarog-merge.lock';
const MERGE_LOCK_NAME_FILE = 'merge-lock';
const MERGE_LOCK_NAME_RE = /^[a-z0-9][a-z0-9_-]{0,58}\.lock$/;
// files git itself locks with `<file>.lock` that may not exist yet in a repository
const GIT_LOCKED_FILES = new Set(['index', 'config', 'packed-refs', 'shallow', 'description']);

/**
 * The merge lock is a directory in the git common directory, so a project whose own sessions already take a lock
 * directory there before they merge into main can share it with the coordinator: the project writes that
 * directory's name to `.rarog/merge-lock` (one line), and check and merge then wait for the same lock as the
 * project's own merges. Without that file the lock is `rarog-merge.lock`. The name is lowercase letters, digits, `-`
 * and `_` ending in `.lock`, and never the lock name of a file git keeps there, so the lock cannot block git itself
 * and a stale-lock refusal never points at a directory of git. A name that breaks these rules refuses the call.
 */
function mergeLockPath(c) {
  const file = path.join(c.data, MERGE_LOCK_NAME_FILE);
  const unusable = (reason) => refuse(`the merge lock name in ${file} is unusable: ${reason}; write one line with the `
    + `name of the lock directory in ${c.common} (lowercase letters, digits, - and _, ending in .lock), or remove the `
    + `file to use ${MERGE_LOCK_DEFAULT}; nothing changed`);
  let stat;
  try {
    stat = fs.lstatSync(file);
  } catch (error) {
    if (error.code === 'ENOENT') return path.join(c.common, MERGE_LOCK_DEFAULT);
    throw error;
  }
  if (!stat.isFile()) unusable('not a regular file (symbolic link or directory)');
  if (stat.size > 256) unusable('larger than 256 bytes');
  const text = fs.readFileSync(file, 'utf8').replace(/\n$/, '');
  if (/[\n\r]/.test(text)) unusable('more than one line');
  const name = text.trim();
  if (!name) unusable('empty');
  if (!MERGE_LOCK_NAME_RE.test(name)) unusable(`${JSON.stringify(name)} is not a directory name ending in .lock`);
  const base = name.slice(0, -'.lock'.length);
  if (GIT_LOCKED_FILES.has(base) || fs.existsSync(path.join(c.common, base))) {
    unusable(`${JSON.stringify(name)} is the lock name of git's own ${base}`);
  }
  return path.join(c.common, name);
}

const metadataLockPath = (c) => path.join(c.data, 'metadata.lock');

function ownerToken(dir) {
  try {
    return /^token: (\S+)$/m.exec(fs.readFileSync(path.join(dir, LOCK_OWNER_FILE), 'utf8'))?.[1] ?? '';
  } catch {
    return '';
  }
}

/** True while the lock directory still carries this call's token (nobody removed it and took it again). */
function stillHeld(held) {
  return ownerToken(held.dir) === held.token;
}

function releaseLock(held) {
  const index = heldLocks.indexOf(held);
  if (index < 0) return;
  heldLocks.splice(index, 1);
  if (!stillHeld(held)) {
    notes.push(`note: the lock ${held.dir} was replaced by another holder while this call ran; it was left in place`);
    return;
  }
  try {
    fs.rmSync(path.join(held.dir, LOCK_OWNER_FILE), { force: true });
    fs.rmdirSync(held.dir);
  } catch (error) {
    notes.push(`note: could not remove the lock ${held.dir} (${error.code}); show this line to the owner`);
  }
}

function releaseLocks() {
  while (heldLocks.length) releaseLock(heldLocks[heldLocks.length - 1]);
}

/** Takes a lock and returns its { dir, token }, or null when the directory already exists. */
function takeLock(dir, conversation) {
  try {
    fs.mkdirSync(dir);
  } catch (error) {
    if (error.code === 'EEXIST') return null;
    throw error;
  }
  const held = { dir, token: crypto.randomBytes(16).toString('hex') };
  heldLocks.push(held);
  fs.writeFileSync(path.join(dir, LOCK_OWNER_FILE), `pid: ${process.pid}\nconversation: ${conversation}\n`
    + `since: ${new Date().toISOString()}\ntoken: ${held.token}\n`, { mode: 0o600, flag: 'wx' });
  return held;
}

/**
 * Whether the process named in an owner file holds the lock: "running" (that pid is this tool), "gone" (no such
 * process, or the pid now belongs to another program), "unknown" (ps could not read it).
 */
function holderState(pid) {
  try {
    process.kill(pid, 0);
  } catch (error) {
    if (error.code === 'ESRCH') return 'gone';
    if (error.code !== 'EPERM') return 'unknown';
  }
  try {
    const command = execFileSync('ps', ['-o', 'command=', '-p', String(pid)], {
      encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'],
    });
    return command.includes('coordinator.mjs') ? 'running' : 'gone';
  } catch {
    return 'unknown';
  }
}

/**
 * What the lock directory says about its holder; null when there is no lock. state: "held" while the holder runs
 * (at any age) or while a lock without a named holder is younger than 30 minutes; "stale" only when the named holder
 * is gone, or nobody is named and the lock is older than 30 minutes; "unknown" when the holder cannot be checked.
 */
function lockInfo(dir) {
  let stat;
  try {
    stat = fs.statSync(dir);
  } catch {
    return null;
  }
  const info = { since: stat.mtime.toISOString(), pid: 0, conversation: '', owner: false, holder: 'none' };
  try {
    const text = fs.readFileSync(path.join(dir, LOCK_OWNER_FILE), 'utf8');
    const field = (key) => new RegExp(`^${key}: (.+)$`, 'm').exec(text)?.[1]?.trim() ?? '';
    info.owner = true;
    info.pid = Number(field('pid')) || 0;
    info.conversation = field('conversation');
    if (!Number.isNaN(Date.parse(field('since')))) info.since = field('since');
  } catch {
    // no owner file: a lock taken by hand (mkdir) or by an older tool
  }
  if (info.pid) info.holder = holderState(info.pid);
  info.ageMs = Date.now() - Date.parse(info.since);
  if (info.holder === 'running') info.state = 'held';
  else if (info.holder === 'gone') info.state = 'stale';
  else if (info.holder === 'unknown') info.state = 'unknown';
  else info.state = info.ageMs > LOCK_STALE_MS ? 'stale' : 'held';
  return info;
}

function lockText(info) {
  const age = `${Math.max(0, Math.round(info.ageMs / 60000))} min`;
  const state = { running: 'still running', gone: 'not running', unknown: 'state unknown: ps could not read it' };
  const holder = info.owner
    ? `taken by pid ${info.pid || '?'} (${state[info.holder] ?? 'no pid in the owner file'}), conversation ${info.conversation || '?'}`
    : 'no owner file (taken by hand or by another tool)';
  return `since ${info.since} (${age} ago), ${holder}`;
}

function lockState(info) {
  if (!info) return 'free';
  if (info.state === 'stale') return `STALE (ask the owner; do not remove it yourself) ${lockText(info)}`;
  if (info.state === 'unknown') return `UNKNOWN (its holder cannot be checked; ask the owner) ${lockText(info)}`;
  return `HELD ${lockText(info)}`;
}

/** Takes the lock or refuses with what its owner file says; never removes a lock it did not take. */
function acquireLock(dir, label, conversation, heldText) {
  const held = takeLock(dir, conversation);
  if (held) return held;
  const info = lockInfo(dir);
  if (info?.state === 'stale') {
    refuse(`${label} ${dir} is STALE: ${lockText(info)}; do not remove it yourself: show this line to the owner and `
      + `ask whether the session that took it is gone; only the owner removes it (rm -r -- ${dir}); nothing changed`);
  }
  if (info?.state === 'unknown') {
    refuse(`${label} ${dir} is in an unknown state: ${lockText(info)}; do not remove it: show this line to the owner `
      + 'and try again later; nothing changed');
  }
  return refuse(`${label} ${dir} is held${info ? `: ${lockText(info)}` : ''}; ${heldText}; nothing changed`);
}

for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) {
  process.on(signal, () => {
    releaseLocks();
    process.stdout.write(`error: interrupted by ${signal}; the locks this call held were released\n`);
    process.exit(130);
  });
}

function gitTry(dir, args) {
  const r = spawnSync('git', ['-C', dir, ...args], {
    encoding: 'utf8', env: cleanGitEnv(), maxBuffer: 64 * 1024 * 1024,
  });
  return { ok: r.status === 0, out: (r.stdout ?? '').replace(/\n$/, ''), err: oneLine(r.stderr || r.error?.message) };
}

// ---------- environment ----------

function requireUnsandboxed() {
  let visible = false;
  try {
    const out = execFileSync('ps', ['-o', 'pid=', '-p', String(process.pid)], {
      encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'],
    });
    visible = out.trim() === String(process.pid);
  } catch {
    visible = false;
  }
  if (process.env.SANDBOX_RUNTIME === '1' || !visible) {
    refuse('runs only outside the sandbox: call it again with dangerouslyDisableSandbox: true '
      + '(git worktrees, herdr and process checks fail inside it); nothing changed');
  }
}

/** `<git common dir>/info/exclude`, the per-repository ignore file that is never committed. */
function excludeFile(c) {
  return path.join(c.common, 'info', 'exclude');
}

/**
 * Adds `/.rarog/` to `.git/info/exclude` when it is not there yet (only claim calls this). Refuses to write through a
 * symbolic link. Returns true when the line was added.
 */
function ensureExcluded(c) {
  const file = excludeFile(c);
  const info = path.dirname(file);
  for (const p of [info, file]) {
    let stat = null;
    try {
      stat = fs.lstatSync(p);
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
    if (stat?.isSymbolicLink()) refuse(`${p} is a symbolic link; nothing changed`);
  }
  let text = '';
  try {
    text = fs.readFileSync(file, 'utf8');
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
  }
  if (text.split('\n').some((line) => line.trim() === EXCLUDE_LINE)) return false;
  fs.mkdirSync(info, { recursive: true });
  const separator = text === '' || text.endsWith('\n') ? '' : '\n';
  fs.appendFileSync(file, `${separator}# coordinator files of Rarog (rarog-coordinator)\n${EXCLUDE_LINE}\n`);
  return true;
}

/**
 * The project of the calling session. `.rarog/` must be ignored by git as a whole: claim adds it to
 * `.git/info/exclude`, and every action refuses while git tracks a file under it or does not ignore it (for example
 * a `!/.rarog/` line in `.gitignore`, which wins over the exclude file), because the coordinator files must never
 * reach a commit.
 */
function context({ exclude = false } = {}) {
  let paths;
  try {
    paths = projectPaths(process.cwd());
  } catch (error) {
    refuse(`not inside a git repository with a main checkout (${oneLine(error.stderr || error.message)}); nothing changed`);
  }
  const problem = pathProblem(paths.main, paths.threads);
  if (problem) refuse(`the coordinator directory ${paths.data} is unsafe: ${problem}; nothing changed`);
  if (exclude && ensureExcluded(paths)) notes.push(`note: added ${EXCLUDE_LINE} to ${excludeFile(paths)}`);
  const tracked = dataDirTracked(paths.main);
  if (tracked.length) {
    refuse(`files in ${paths.data} are tracked by git: ${tracked.slice(0, 5).join(', ')}${tracked.length > 5 ? ', …' : ''}; `
      + 'the coordinator files must never reach a commit: show this line to the owner, who removes them from git '
      + `(git rm -r --cached -- ${DATA_DIR}) and commits that; nothing changed`);
  }
  if (!dataDirIgnored(paths.main)) {
    refuse(`${paths.data} is not ignored by git (${exclude
      ? `${EXCLUDE_LINE} is in ${excludeFile(paths)}, but another ignore rule, such as !${EXCLUDE_LINE} in .gitignore, `
        + 'brings it back; remove that rule'
      : `the owner's /rarog:coordinator runs claim, which adds ${EXCLUDE_LINE} to ${excludeFile(paths)}`}); `
      + 'nothing changed');
  }
  return paths;
}

function loadThreads(c) {
  const { threads, errors } = readThreads(c.threads, c.main);
  if (errors.length) refuse(`damaged thread files in ${c.threads}: ${errors.join('; ')}; fix or move them; nothing changed`);
  return threads;
}

/** Whether anything (a file, a directory or a link) exists at `p`. */
function present(p) {
  try {
    fs.lstatSync(p);
    return true;
  } catch (error) {
    if (error.code === 'ENOENT') return false;
    throw error;
  }
}

/**
 * Moves the files of `.development/watki/` into `.rarog/`: the marker, `checks` and `init` to `.rarog/`, thread
 * files (`<slug>.md`) and red-check marks (`<slug>.red`) to `.rarog/threads/`. Every claim runs it under the
 * metadata lock, so a move cut short ends at the next claim; the move is done once the old directory holds no file
 * it knows. A known file whose target already exists refuses before anything moves, naming every such file; the
 * old directory's lock refuses too. Other files stay where they are.
 */
function migrateLegacy(c) {
  const legacy = path.join(c.main, LEGACY_DIR);
  if (!fs.existsSync(legacy)) return;
  const problem = pathProblem(c.main, path.join(legacy, 'x'));
  if (problem) refuse(`${legacy} is unsafe to move from: ${problem}; nothing changed`);
  const entries = fs.readdirSync(legacy).sort();
  if (entries.includes('.lock')) {
    refuse(`${legacy}/.lock exists: a claim or start may still run there; show this line to the owner, who removes `
      + 'the lock once no such call runs; nothing changed');
  }
  const moves = [];
  for (const name of entries) {
    const from = path.join(legacy, name);
    if (!fs.lstatSync(from).isFile()) continue;
    if (name === MARKER_FILE || name === 'checks' || name === 'init') moves.push([from, path.join(c.data, name)]);
    else if (/^[a-z0-9][a-z0-9-]{0,39}\.(?:md|red)$/.test(name)) moves.push([from, path.join(c.threads, name)]);
  }
  if (!moves.length) return;
  const taken = moves.filter(([, to]) => present(to));
  if (taken.length) {
    refuse(`the files of ${legacy} cannot move to ${c.data}: ${taken.map(([from, to]) => `${path.basename(from)} `
      + `(${path.relative(c.main, to)} exists)`).join(', ')}; show this line to the owner, who keeps one copy of each `
      + 'and removes the other; nothing changed');
  }
  fs.mkdirSync(c.threads, { recursive: true });
  for (const [from, to] of moves) fs.renameSync(from, to);
  const left = fs.readdirSync(legacy);
  if (!left.length) fs.rmdirSync(legacy);
  notes.push(`note: moved ${moves.length} file(s) from ${legacy} to ${c.data}${left.length
    ? `; left in ${legacy}: ${left.join(', ')}` : `; ${legacy} removed`}`);
}

function identity() {
  const id = process.env.CLAUDE_CODE_SESSION_ID ?? '';
  const socket = process.env.CLAUDE_CODE_MESSAGING_SOCKET ?? '';
  if (!UUID_RE.test(id)) refuse('CLAUDE_CODE_SESSION_ID is missing: run this from the Bash tool of the coordinator session');
  if (!path.isAbsolute(socket)) {
    refuse('CLAUDE_CODE_MESSAGING_SOCKET is missing: run this from the Bash tool of the coordinator session');
  }
  return { id, socket };
}

function pidAlive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return error.code === 'EPERM';
  }
}

/** A messaging socket is alive while its file exists and the process named by it (<pid>.sock) runs. */
function socketAlive(socket) {
  if (!fs.existsSync(socket)) return false;
  const match = /(?:^|\/)(\d+)\.sock$/.exec(socket);
  return match ? pidAlive(Number(match[1])) : true;
}

// ---------- the coordinator's own transcript (role, mode and model) ----------

function transcriptFile(id) {
  const base = path.join(process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), '.claude'), 'projects');
  let dirs;
  try {
    dirs = fs.readdirSync(base);
  } catch {
    return null;
  }
  let best = null;
  for (const dir of dirs) {
    const file = path.join(base, dir, `${id}.jsonl`);
    try {
      const stat = fs.statSync(file);
      if (stat.isFile() && (!best || stat.mtimeMs > best.mtime)) best = { file, mtime: stat.mtimeMs };
    } catch {
      // not in this project directory
    }
  }
  return best?.file ?? null;
}

function readEntries(file) {
  if (!file) return [];
  const entries = [];
  for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
    if (!line) continue;
    try {
      entries.push(JSON.parse(line));
    } catch {
      // a partly written last line
    }
  }
  return entries;
}

/** The latest prompt the owner typed: a user entry with origin "human", not meta, not a tool result. */
function lastHumanPrompt(entries) {
  for (let i = entries.length - 1; i >= 0; i -= 1) {
    const e = entries[i];
    if (e?.type !== 'user' || e.isMeta === true || e.origin?.kind !== 'human') continue;
    const content = e.message?.content;
    if (Array.isArray(content) && content.some((part) => part?.type === 'tool_result')) continue;
    const text = typeof content === 'string' ? content
      : Array.isArray(content) ? content.filter((part) => part?.type === 'text').map((part) => part.text).join('\n') : '';
    return { text, timestamp: e.timestamp ?? '' };
  }
  return null;
}

/** Flags of the coordinator's own claude process (CLAUDE_PID, set by Claude Code for the Bash tool). */
function processFlags() {
  const pid = process.env.CLAUDE_PID ?? '';
  if (!/^\d+$/.test(pid)) return { found: false, model: '', mode: '' };
  let command;
  try {
    command = execFileSync('ps', ['-o', 'command=', '-p', pid], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
  } catch {
    return { found: false, model: '', mode: '' };
  }
  // ps drops the shell quoting; model ids and mode names have no spaces, so splitting on blanks keeps them whole
  const tokens = command.trim().split(/\s+/);
  const flag = (name) => {
    for (let i = 0; i < tokens.length; i += 1) {
      if (tokens[i] === name) return tokens[i + 1] ?? '';
      if (tokens[i].startsWith(`${name}=`)) return tokens[i].slice(name.length + 1);
    }
    return '';
  };
  const model = flag('--model');
  const mode = flag('--permission-mode');
  return { found: true, model: MODEL_RE.test(model) ? model : '', mode: MODES.has(mode) ? mode : '' };
}

/**
 * Settings a thread inherits. Model: only the coordinator's --model argument, kept as typed (for example
 * "opus[1m]"; the transcript names the model without the context suffix), so without --model the thread gets the
 * default from the owner's settings. Permission mode: the latest one in the transcript (the owner may switch it
 * during the session), else the --permission-mode argument.
 */
function sessionSettings(entries) {
  let transcriptMode = '';
  for (const e of entries) {
    if (e?.type === 'permission-mode' && MODES.has(e.permissionMode)) transcriptMode = e.permissionMode;
  }
  const flags = processFlags();
  return { mode: transcriptMode || flags.mode, model: flags.model, processFound: flags.found };
}

// ---------- role (coordinator marker) ----------

function markerPath(c) {
  return path.join(c.data, MARKER_FILE);
}

function readRole(c, id) {
  const r = readMarker(c.data);
  if (r === null) return { role: 'none' };
  if (r.error) refuse(`${markerPath(c)} is damaged (${r.error}); nothing changed`);
  return { role: r.marker.conversation === id ? 'coordinator' : 'copy', marker: r.marker };
}

function copyOutcome(c, marker) {
  throw new Outcome('copy', `this conversation is not the coordinator of ${c.main} (the coordinator is conversation `
    + `${marker.conversation}). Tell the owner in their language: "${COPY_SENTENCE}" Act as an ordinary session: `
    + 'no threads, no merge, no SendMessage to threads; nothing changed');
}

function renewText(threads) {
  const open = threads.filter((t) => !t.merged);
  if (!open.length) return 'no open threads';
  return `renew notify_when_idle: SendMessage with notify_when_idle: true to each open thread: ${open.map((t) => threadAddress(t.name)).join(', ')}`;
}

/** Every changing action: this conversation must be the one in the marker, in exactly one live process. */
function requireCoordinator(c, me, threads) {
  const r = readRole(c, me.id);
  if (r.role === 'none') {
    refuse(`${c.main} has no coordinator yet: the owner types /rarog:coordinator in this session's terminal; nothing changed`);
  }
  if (r.role === 'copy') copyOutcome(c, r.marker);
  const marker = r.marker;
  if (marker.socket !== me.socket) {
    if (socketAlive(marker.socket)) {
      refuse(`another live process (${marker.socket}) runs this coordinator conversation, or ran it until a /clear; close one of them; nothing changed`);
    }
    writeAtomic(markerPath(c), serializeMarker({ ...marker, socket: me.socket }));
    notes.push(`note: the coordinator process changed (resume); its notify_when_idle subscriptions died with the old process; ${renewText(threads)}`);
  }
  return marker;
}

// ---------- git helpers ----------

function listWorktrees(main) {
  const list = [];
  let current = null;
  for (const line of git(main, ['worktree', 'list', '--porcelain']).split('\n')) {
    if (line.startsWith('worktree ')) {
      current = { path: line.slice('worktree '.length), branch: '', locked: false };
      list.push(current);
    } else if (current && line.startsWith('branch ')) {
      current.branch = line.slice('branch '.length);
    } else if (current && (line === 'locked' || line.startsWith('locked '))) {
      current.locked = true;
    }
  }
  return list;
}

function findWorktree(main, wt) {
  const target = real(wt);
  return listWorktrees(main).find((w) => real(w.path) === target) ?? null;
}

function statusEntries(dir, extra) {
  const parts = gitRaw(dir, ['status', '--porcelain=v1', '-z', ...extra]).split('\0');
  const entries = [];
  for (let i = 0; i < parts.length; i += 1) {
    const part = parts[i];
    if (!part) continue;
    const code = part.slice(0, 2);
    entries.push({ code, file: part.slice(3) });
    if (code[0] === 'R' || code[0] === 'C') i += 1;
  }
  return entries;
}

/** Changes in the main checkout, without the directories of registered worktrees (they show as untracked). */
function mainCheckoutChanges(c) {
  const mainReal = real(c.main);
  const worktreeDirs = new Set(listWorktrees(c.main)
    .map((w) => path.relative(mainReal, real(w.path)))
    .filter((rel) => rel && !rel.startsWith('..') && !path.isAbsolute(rel))
    .map((rel) => `${rel}/`));
  return statusEntries(c.main, ['--untracked-files=all'])
    .filter((e) => !(e.code === '??' && worktreeDirs.has(e.file)))
    .map((e) => e.file);
}

function mainSha(c) {
  const r = gitTry(c.main, ['rev-parse', '--verify', '-q', 'refs/heads/main']);
  if (!r.ok) refuse(`${c.main} has no local branch main; nothing changed`);
  return r.out;
}

// ---------- herdr ----------

function herdr(args) {
  const r = spawnSync(HERDR, args, { encoding: 'utf8', timeout: 120_000, maxBuffer: 64 * 1024 * 1024 });
  if (r.error) return { ok: false, err: oneLine(r.error.message) };
  if (r.status !== 0) return { ok: false, err: oneLine(`${r.stderr ?? ''} ${r.stdout ?? ''}`) || `exit ${r.status}` };
  let json = null;
  try {
    json = JSON.parse(r.stdout);
  } catch {
    // some commands print no JSON
  }
  return { ok: true, json };
}

function herdrAgents() {
  const r = herdr(['agent', 'list']);
  if (!r.ok) refuse(`cannot read the herdr agent list (${r.err}); nothing changed`);
  const agents = r.json?.result?.agents;
  if (!Array.isArray(agents)) refuse('the herdr agent list has no result.agents; nothing changed');
  return agents;
}

/** The thread's pane: by conversation id, or by the worktree it works in (after /clear the id differs). */
function findThreadAgent(agents, t) {
  const bySession = agents.find((a) => a?.agent_session?.value === t.session);
  if (bySession) return bySession;
  const wt = real(t.worktree);
  return agents.find((a) => a?.agent === 'claude' && typeof a.foreground_cwd === 'string' && real(a.foreground_cwd) === wt)
    ?? null;
}

const isBusy = (agent) => agent && (agent.agent_status === 'working' || agent.agent_status === 'blocked');

function requireThreadIdle(t) {
  const agent = findThreadAgent(herdrAgents(), t);
  if (isBusy(agent)) {
    refuse(`thread ${threadAddress(t.name)} is ${agent.agent_status === 'blocked' ? 'waiting at a dialog for the owner (herdr: blocked)' : 'working (herdr: working)'}; `
      + 'nothing changed; try again when it is idle');
  }
  return agent;
}

// ---------- project files: checks and init ----------

function readLines(c, name) {
  let text;
  try {
    text = fs.readFileSync(path.join(c.data, name), 'utf8');
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
  return text.split('\n').map((line) => line.trim()).filter((line) => line && !line.startsWith('#'));
}

/**
 * True when the project has a gitleaks configuration (`.gitleaks.toml` in the main checkout) and no check line runs
 * gitleaks, so a thread could bring a token to main unseen; status says so and the skill proposes the scan.
 */
function secretScanMissing(c, checks) {
  try {
    if (!fs.lstatSync(path.join(c.main, '.gitleaks.toml')).isFile()) return false;
  } catch {
    return false;
  }
  return !(checks ?? []).some((line) => /\bgitleaks\b/.test(line));
}

function requireChecks(c) {
  const lines = readLines(c, 'checks');
  if (!lines || !lines.length) {
    refuse(`no checks configured: write the project's check commands, one per line, to ${path.join(c.data, 'checks')} `
      + '(they run in the thread worktree); nothing changed');
  }
  return lines;
}

function runLines(lines, cwd, env) {
  for (const line of lines) {
    const r = spawnSync('/bin/bash', ['-c', line], { cwd, env, encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });
    if (r.status !== 0) {
      const output = `${r.stdout ?? ''}${r.stderr ?? ''}`.split('\n').filter(Boolean).slice(-15);
      return { line, status: r.status ?? r.signal ?? oneLine(r.error?.message), output };
    }
  }
  return null;
}

// ---------- threads ----------

function resolveThread(c, threads, arg) {
  if (!arg) usage('the thread name is required');
  let name = arg.trim();
  if (name.startsWith(THREAD_PREFIX)) name = name.slice(THREAD_PREFIX.length);
  const thread = threads.find((t) => t.name === name) ?? threads.find((t) => t.slug === name);
  if (!thread) {
    const open = threads.filter((t) => !t.merged).map((t) => threadAddress(t.name)).join(', ') || 'none';
    refuse(`no thread named "${name}" in ${c.threads} (open threads: ${open}); nothing changed`);
  }
  return thread;
}

function freshThread(c, t) {
  const r = readThreadFile(t.file, t.slug, c.main);
  if (r.error) refuse(`${t.file} became damaged (${r.error}); nothing changed`);
  return r.thread;
}

/** Rebase state directories that exist in the worktree (git's rebase-merge and rebase-apply). */
function rebaseStateDirs(wt) {
  return ['rebase-merge', 'rebase-apply']
    .map((name) => git(wt, ['rev-parse', '--path-format=absolute', '--git-path', name]))
    .filter((dir) => fs.existsSync(dir));
}

function readStateFile(dir, name) {
  try {
    return fs.readFileSync(path.join(dir, name), 'utf8').trim();
  } catch {
    return '';
  }
}

/** What changed in the thread worktree since `head` was checked out: branch, HEAD, tracked files; '' when nothing. */
function threadChanges(wt, t, head) {
  const changes = [];
  const branch = gitTry(wt, ['symbolic-ref', '-q', 'HEAD']).out;
  if (branch !== `refs/heads/${t.branch}`) changes.push(`the worktree is on ${branch || 'a detached HEAD'}, not ${t.branch}`);
  const now = gitTry(wt, ['rev-parse', 'HEAD']).out;
  if (now !== head) changes.push(`HEAD ${short(head)} -> ${short(now)}`);
  const tracked = statusEntries(wt, ['--untracked-files=no']).map((e) => e.file);
  if (tracked.length) changes.push(`tracked files modified: ${tracked.join(', ')}`);
  return changes.join('; ');
}

function rebaseAndCheck(c, t, checks, verb) {
  requireThreadIdle(t);
  const wt = t.worktree;
  const entry = findWorktree(c.main, wt);
  if (!entry) refuse(`thread worktree ${wt} is missing; nothing changed`);
  if (entry.branch !== `refs/heads/${t.branch}`) refuse(`thread worktree ${wt} is not on branch ${t.branch}; nothing changed`);
  if (rebaseStateDirs(wt).length) {
    refuse(`a rebase is in progress in ${wt}; finish it there or run git rebase --abort; nothing changed`);
  }
  const tracked = statusEntries(wt, ['--untracked-files=no']).map((e) => e.file);
  if (tracked.length) {
    refuse(`thread ${threadAddress(t.name)} has uncommitted changes (${tracked.join(', ')}); ask the thread to commit; nothing changed`);
  }
  const before = git(wt, ['rev-parse', 'HEAD']);
  const base = mainSha(c);
  if (git(wt, ['rev-list', '--count', `${base}..${before}`]) === '0') {
    refuse(`thread ${threadAddress(t.name)} has no commits ahead of main; nothing to ${verb}`);
  }
  // main takes only a linear branch: a merge commit would reach main as it is, and a rebase would drop it together
  // with the changes made only in its conflict resolution
  const merges = git(wt, ['rev-list', '--merges', `${base}..${before}`]).split('\n').filter(Boolean);
  if (merges.length) {
    refuse(`thread ${threadAddress(t.name)} has merge commits in the thread branch (${merges.length}: `
      + `${merges.map(short).join(', ')}); main takes only a branch without merge commits: ask the thread to rebase `
      + `its commits onto main without merge commits; nothing changed; nothing to ${verb}`);
  }
  let rebased = false;
  if (!gitTry(wt, ['merge-base', '--is-ancestor', base, before]).ok) {
    rebased = true;
    const r = gitTry(wt, ['rebase', '--no-rebase-merges', base]);
    if (!r.ok) {
      // abort only the rebase this call started: its state names our onto and our starting commit
      const dirs = rebaseStateDirs(wt);
      const own = dirs.length === 1 && readStateFile(dirs[0], 'onto') === base
        && readStateFile(dirs[0], 'orig-head') === before;
      if (!own && dirs.length) {
        refuse(`git rebase did not start in ${wt} (${r.err}): a rebase this call did not start is in progress there; `
          + 'it was not aborted; ask the thread to finish or abort it; nothing changed');
      }
      if (!own) refuse(`git rebase onto main ${short(base)} did not start in ${wt} (${r.err}); nothing changed`);
      const conflicts = gitTry(wt, ['diff', '--name-only', '--diff-filter=U']).out.split('\n').filter(Boolean);
      const abort = gitTry(wt, ['rebase', '--abort']);
      const after = gitTry(wt, ['rev-parse', 'HEAD']).out;
      const where = after === before ? `branch back at ${short(before)}`
        : `BUT the branch is at ${short(after)} instead of ${short(before)} (${abort.err || 'abort did not restore it'})`;
      fail(`rebase of ${threadAddress(t.name)} onto main ${short(base)} hit a conflict in ${conflicts.join(', ') || 'unknown files'}; `
        + `rebase aborted, ${where}; checked unchanged; nothing reached main; send the thread back with the conflicting files`);
    }
  }
  const head = git(wt, ['rev-parse', 'HEAD']);
  const env = cleanGitEnv({ RAROG_MAIN: c.main, RAROG_WORKTREE: wt, RAROG_SLUG: t.slug, RAROG_BASE: base, RAROG_HEAD: head });
  const red = runLines(checks, wt, env);
  const rebaseText = rebased ? `rebased onto main ${short(base)}` : `already on main ${short(base)}`;
  // the result belongs to `head` only when the checks saw exactly that commit: same branch, same HEAD, no tracked
  // file changed (by the thread or by a check); otherwise neither checked nor the red mark is recorded
  const changed = threadChanges(wt, t, head);
  if (changed) {
    fail(`thread changed during the checks: ${threadAddress(t.name)} (${changed}); the result does not belong to `
      + `${short(head)}${red ? ` (the check \`${red.line}\` also failed)` : ''}; checked unchanged; nothing reached main; `
      + 'tell the owner; when the thread is idle, check again');
  }
  const left = statusEntries(wt, ['--untracked-files=all']).filter((e) => e.code === '??').map((e) => e.file);
  const fresh = freshThread(c, t);
  const redFile = path.join(c.threads, `${t.slug}.red`);
  if (red) {
    let previousRed = '';
    try {
      previousRed = fs.readFileSync(redFile, 'utf8').trim();
    } catch {
      // first red check of this thread
    }
    let checkedText = fresh.checked ? `checked kept at ${short(fresh.checked)}` : 'checked stays empty';
    if (fresh.checked && (fresh.checked === head || previousRed === head)) {
      writeAtomic(t.file, serializeThread({ ...fresh, checked: '' }));
      checkedText = `checked cleared (the check failed again on ${short(head)})`;
    }
    writeAtomic(redFile, `${head}\n`);
    const tail = red.output.length ? ` | output tail: ${red.output.map(oneLine).join(' / ').slice(-600)}` : '';
    fail(`check \`${red.line}\` failed (exit ${red.status}) on ${threadAddress(t.name)} at ${short(head)} (${rebaseText}); `
      + `branch kept at ${short(head)} with all its commits; ${checkedText}; files left in the worktree: `
      + `${left.join(', ') || 'none'}; nothing reached main; send the thread back with the failing check${tail}`);
  }
  writeAtomic(t.file, serializeThread({ ...fresh, checked: head }));
  fs.rmSync(redFile, { force: true });
  const commits = git(wt, ['rev-list', '--count', `${base}..${head}`]);
  const files = git(wt, ['diff', '--name-only', base, head]).split('\n').filter(Boolean).length;
  return { head, base, rebaseText, commits, files, left };
}

/** Closes the thread's pane and removes its worktree; never when it works or has files. Returns { done, text }. */
function closeThread(c, t) {
  const wt = t.worktree;
  let entry = findWorktree(c.main, wt);
  if (entry) {
    const files = statusEntries(wt, ['--untracked-files=all']).map((e) => e.file);
    if (files.length) {
      return { done: false, text: `panel and worktree kept: the worktree has uncommitted or untracked files (${files.join(', ')})` };
    }
  }
  let agents;
  try {
    agents = herdrAgents();
  } catch (error) {
    return { done: false, text: `panel and worktree kept: ${error.message}` };
  }
  const agent = findThreadAgent(agents, t);
  if (isBusy(agent)) return { done: false, text: `panel and worktree kept: the thread is ${agent.agent_status} in herdr` };
  let closed = '';
  if (agent) {
    const r = herdr(['pane', 'close', agent.pane_id]);
    if (!r.ok) return { done: false, text: `panel and worktree kept: herdr pane close ${agent.pane_id} failed (${r.err})` };
    closed = `panel ${agent.pane_id} closed, `;
  }
  let pids = [];
  for (let i = 0; i < 30; i += 1) {
    pids = sessionPids(processTable(), t.session);
    if (!pids.length) break;
    sleep(500);
  }
  if (pids.length) return { done: false, text: `${closed}worktree kept: the thread process (pid ${pids.join(', ')}) still runs` };
  entry = findWorktree(c.main, wt);
  if (!entry) return { done: true, text: `${closed}worktree already removed, branch ${t.branch} kept` };
  if (entry.locked) {
    const unlock = gitTry(c.main, ['worktree', 'unlock', wt]);
    if (!unlock.ok) return { done: false, text: `${closed}worktree kept: git worktree unlock failed (${unlock.err})` };
  }
  const removed = gitTry(c.main, ['worktree', 'remove', wt]);
  if (!removed.ok) return { done: false, text: `${closed}worktree kept: git worktree remove failed (${removed.err})` };
  return { done: true, text: `${closed || 'no panel was open, '}worktree removed, branch ${t.branch} kept` };
}

// ---------- actions ----------

function actionClaim() {
  requireUnsandboxed();
  const me = identity();
  const c = context({ exclude: true });
  fs.mkdirSync(c.data, { recursive: true });
  // everything below reads the marker and the thread files under the metadata lock
  acquireLock(metadataLockPath(c), 'metadata lock', me.id, METADATA_LOCK_HELD);
  migrateLegacy(c);
  const threads = loadThreads(c);
  const r = readRole(c, me.id);
  const transcript = transcriptFile(me.id);
  const entries = readEntries(transcript);
  const { mode, model } = sessionSettings(entries);
  const settings = `mode ${mode || 'unknown'}, model ${model || 'unknown'}`;
  const write = () => writeAtomic(markerPath(c), serializeMarker({
    conversation: me.id, socket: me.socket, since: new Date().toISOString(), mode, model,
  }));
  if (r.role === 'coordinator') {
    const changed = r.marker.socket !== me.socket;
    if (changed && socketAlive(r.marker.socket)) {
      refuse(`another live process (${r.marker.socket}) runs this coordinator conversation, or ran it until a /clear; close one of them; nothing changed`);
    }
    write();
    const tail = changed ? `; the process changed since the last claim (resume): ${renewText(threads)}` : '';
    return `this session is the coordinator of ${c.main} (conversation ${me.id}, ${settings})${tail}`;
  }
  if (!transcript) {
    refuse(`cannot find this conversation's transcript (projects/*/${me.id}.jsonl) to see the owner's /rarog:coordinator; nothing changed`);
  }
  const prompt = lastHumanPrompt(entries);
  const typed = prompt !== null && COMMAND_ENTRY.test(prompt.text)
    && (r.role === 'none' || Date.parse(prompt.timestamp) > Date.parse(r.marker.since));
  if (!typed) {
    if (r.role === 'copy') copyOutcome(c, r.marker);
    refuse('the coordinator role needs /rarog:coordinator typed by the owner as the latest prompt of this conversation; '
      + 'nothing changed');
  }
  // A new conversation takes the role only from a coordinator whose process is gone. After /clear the process (and
  // its socket) stays the same while the conversation id changes: /clear ends the coordinator, so this is a copy too.
  if (r.role === 'copy' && (r.marker.socket === me.socket || socketAlive(r.marker.socket))) copyOutcome(c, r.marker);
  write();
  const from = r.role === 'copy'
    ? ` (took over from conversation ${r.marker.conversation}, whose process is gone)`
    : '';
  return `this session is now the coordinator of ${c.main} (conversation ${me.id}, ${settings})${from}; ${renewText(threads)}`;
}

function threadLine(c, t, agents, procs) {
  const entry = findWorktree(c.main, t.worktree);
  const head = gitTry(c.main, ['rev-parse', '--verify', '-q', `refs/heads/${t.branch}`]).out;
  let worktree = 'missing';
  if (entry) {
    const files = statusEntries(t.worktree, ['--untracked-files=all']).map((e) => e.file);
    worktree = files.length ? `changes (${files.join(', ')})` : 'clean';
  }
  const agent = agents ? findThreadAgent(agents, t) : null;
  const herdrState = !agents ? 'unknown' : agent ? `${agent.agent_status} in ${agent.pane_id}` : 'not running';
  const pids = sessionPids(procs, t.session);
  const address = pids.map(socketAddress).find(Boolean) ?? '-';
  const state = t.merged ? 'merged' : t.checked && t.checked === head ? 'checked (head = checked)' : 'open';
  return `thread ${threadAddress(t.name)} slug=${t.slug} state=${state} head=${short(head)} checked=${short(t.checked)} `
    + `merged=${short(t.merged)} worktree=${worktree} herdr=${herdrState} pid=${pids.join(',') || '-'} address=${address}`;
}

function actionStatus() {
  requireUnsandboxed();
  const c = context();
  const threads = loadThreads(c);
  const id = process.env.CLAUDE_CODE_SESSION_ID ?? '';
  let role = 'unknown (not called from a Claude Code session)';
  if (UUID_RE.test(id)) {
    const r = readRole(c, id);
    role = r.role === 'coordinator' ? 'coordinator (this conversation)'
      : r.role === 'copy' ? `copy (the coordinator is conversation ${r.marker.conversation})` : 'none (no coordinator yet)';
  }
  const checks = readLines(c, 'checks');
  let agents = null;
  let herdrError = '';
  try {
    agents = herdrAgents();
  } catch (error) {
    herdrError = error.message;
  }
  const procs = processTable();
  const open = threads.filter((t) => !t.merged).length;
  const metadata = lockInfo(metadataLockPath(c));
  const head = `role ${role}; main checkout ${c.main}; merge lock ${lockState(lockInfo(mergeLockPath(c)))}; `
    + `${metadata ? `metadata lock ${lockState(metadata)}; ` : ''}`
    + `checks ${checks ? `${checks.length} command(s)` : 'MISSING'}; `
    + `${secretScanMissing(c, checks) ? 'secret scan MISSING (the project has .gitleaks.toml and no check line runs '
      + 'gitleaks); ' : ''}threads ${open} open of ${threads.length}`
    + `${agents ? '' : `; herdr unreadable (${herdrError})`}`;
  return [head, ...threads.map((t) => threadLine(c, t, agents, procs))].join('\n');
}

function herdrName(slug, session) {
  return `t-${slug}`.slice(0, 27).replace(/-+$/, '') + `-${session.slice(0, 4)}`;
}

function actionStart(opt) {
  let name = (opt.name ?? '').trim();
  if (name.startsWith(THREAD_PREFIX)) name = name.slice(THREAD_PREFIX.length);
  if (/[;`$&|<>\\'"]/.test(name)) {
    refuse(`thread name ${JSON.stringify(name)} contains shell characters; use ASCII letters, digits, hyphens and single spaces; nothing changed`);
  }
  if (!isThreadName(name)) {
    refuse(`thread name ${JSON.stringify(name)} is outside the alphabet: ASCII letters, digits, hyphens, single spaces, `
      + 'at most 24 characters and 4 words; nothing changed');
  }
  const slug = opt.slug ?? name.toLowerCase().replace(/ /g, '-');
  if (!SLUG_RE.test(slug) || RESERVED_SLUGS.has(slug)) {
    refuse(`slug ${JSON.stringify(slug)} is not usable (lowercase letters, digits and hyphens, at most 40, not "coordinator"); nothing changed`);
  }
  const goal = oneLine(opt.goal);
  requireUnsandboxed();
  const c = context();
  const me = identity();
  if (!fs.existsSync(c.data)) {
    refuse(`${c.main} has no coordinator yet: the owner types /rarog:coordinator in this session's terminal; nothing changed`);
  }
  // the whole start (thread file, worktree, panel) runs under the metadata lock, so two starts of one thread cannot
  // write two session ids or open two panels; the thread files are read only after the lock is taken
  acquireLock(metadataLockPath(c), 'metadata lock', me.id, METADATA_LOCK_HELD);
  const threads = loadThreads(c);
  requireCoordinator(c, me, threads);
  const sameName = threads.find((t) => t.name === name && t.slug !== slug);
  if (sameName) refuse(`the name "${name}" belongs to thread ${sameName.slug}; choose another name; nothing changed`);
  let thread = threads.find((t) => t.slug === slug) ?? null;
  if (thread?.merged) refuse(`thread ${slug} was merged at ${short(thread.merged)}; choose another name; nothing changed`);
  if (thread && thread.name !== name) refuse(`slug ${slug} belongs to thread "${thread.name}"; nothing changed`);
  if (!thread && !goal) usage('--goal "<the owner\'s sentence>" is required for a new thread');
  if (goal.length > MAX_GOAL) refuse(`the goal is longer than ${MAX_GOAL} characters; shorten it; nothing changed`);
  const workspace = process.env.HERDR_WORKSPACE_ID ?? '';
  if (!/^[A-Za-z0-9:_-]+$/.test(workspace)) refuse('HERDR_WORKSPACE_ID is missing: the coordinator must run in a herdr pane; nothing changed');
  const agents = herdrAgents();
  const entries = readEntries(transcriptFile(me.id));
  const settings = sessionSettings(entries);
  const mode = settings.mode || 'default';
  if (!settings.mode) {
    notes.push('note: the permission mode was found neither in the transcript nor in --permission-mode; the thread starts in mode default');
  }
  if (!settings.processFound) {
    notes.push('note: the coordinator process (CLAUDE_PID) was not found; the thread starts without --model (default model)');
  }
  const base = mainSha(c);
  const wt = threadWorktreePath(c.main, slug);
  const wtProblem = pathProblem(c.main, wt);
  if (wtProblem) refuse(`the thread worktree path ${wt} is unsafe: ${wtProblem}; nothing changed`);

  // 1. worktree on branch <slug> from local main (finishes a branch left without worktree by a sandboxed call)
  let entry = findWorktree(c.main, wt);
  if (entry && entry.branch !== `refs/heads/${slug}`) refuse(`${wt} is a worktree on ${entry.branch || 'a detached HEAD'}, not ${slug}; nothing changed`);
  if (!entry) {
    if (fs.existsSync(wt)) refuse(`${wt} exists but is not a git worktree; nothing changed`);
    const branch = gitTry(c.main, ['rev-parse', '--verify', '-q', `refs/heads/${slug}`]);
    let added;
    if (branch.ok) {
      const own = git(c.main, ['rev-list', '--count', `${base}..${branch.out}`]);
      if (!thread && own !== '0') refuse(`branch ${slug} already exists with ${own} commits not on main; choose another name; nothing changed`);
      if (!thread && branch.out !== base) {
        // compare-and-swap: moves the branch only while it still points where it was read, so a commit made on it
        // in the meantime is never discarded
        const moved = gitTry(c.main, ['update-ref', `refs/heads/${slug}`, base, branch.out]);
        if (!moved.ok) {
          refuse(`branch ${slug} moved while start read it (it was ${short(branch.out)}) or cannot be set to main `
            + `(${moved.err}); nothing changed; choose another name or run start again`);
        }
      }
      added = gitTry(c.main, ['worktree', 'add', wt, slug]);
    } else {
      if (thread) refuse(`thread file ${thread.file} exists but branch ${slug} is gone; nothing changed`);
      added = gitTry(c.main, ['worktree', 'add', '-b', slug, wt, base]);
    }
    if (!added.ok) refuse(`git worktree add ${wt} failed (${added.err}); call again with dangerouslyDisableSandbox: true`);
    entry = findWorktree(c.main, wt);
  }

  // 2. project init and the thread file (written only after init succeeds, so a retry runs init again)
  if (!thread) {
    const init = readLines(c, 'init') ?? [];
    const red = runLines(init, wt, cleanGitEnv({ RAROG_MAIN: c.main, RAROG_WORKTREE: wt, RAROG_SLUG: slug, RAROG_BASE: base }));
    if (red) {
      fail(`init \`${red.line}\` failed (exit ${red.status}) in ${wt}: ${red.output.map(oneLine).join(' / ').slice(-400)}; `
        + 'worktree kept, no thread file, no panel; fix it and run start again');
    }
    fs.mkdirSync(c.threads, { recursive: true });
    thread = {
      slug, file: path.join(c.threads, `${slug}.md`), name, session: crypto.randomUUID(), branch: slug, worktree: wt,
      base: git(c.main, ['merge-base', base, slug]), checked: '', merged: '',
      body: `Goal: ${goal}\nNext step: send the brief\nLast report: none`,
    };
    writeAtomic(thread.file, serializeThread(thread));
  }

  // 3. panel: a new herdr tab in the main checkout, claude entering the worktree with --worktree
  // A thread pane that waits at a startup dialog may lack agent_session in herdr; its process and argv still carry
  // the session id, and a second panel with the same --session-id must never start.
  const running = agents.find((a) => a?.agent_session?.value === thread.session)
    ?? agents.find((a) => Array.isArray(a?.argv) && a.argv.includes(thread.session)) ?? null;
  if (running?.agent_status === 'blocked') {
    fail(`the thread panel ${running.pane_id} waits at a dialog (herdr: blocked); answer it in herdr, then run start again; `
      + 'no second panel opened; brief not sent');
  }
  const pids = sessionPids(processTable(), thread.session);
  if (!running && pids.length) {
    fail(`the thread process (pid ${pids.join(', ')}, session ${thread.session}) already runs, but herdr does not list it `
      + 'as an agent: it probably waits at a startup dialog in its panel; answer it there, then run start again; '
      + 'no second panel opened; brief not sent');
  }
  let pane = running?.pane_id;
  if (!running) {
    const clash = agents.find((a) => a?.terminal_title_stripped === `${THREAD_PREFIX}${name}`);
    if (clash) refuse(`another herdr pane (${clash.pane_id}) already shows the title "${THREAD_PREFIX}${name}"; choose another name; nothing changed in herdr`);
    const resume = transcriptFile(thread.session) !== null;
    const tab = herdr(['tab', 'create', '--workspace', workspace, '--cwd', c.main, '--label', `${THREAD_PREFIX}${name}`, '--no-focus']);
    const result = tab.json?.result ?? {};
    const tabId = result.tab?.tab_id ?? result.tab_id;
    pane = result.root_pane?.pane_id ?? result.pane?.pane_id ?? result.pane_id;
    if (!tab.ok || !tabId || !pane) refuse(`herdr tab create failed (${tab.err ?? 'no tab or pane id in the answer'}); worktree and thread file kept; run start again`);
    const claudeArgs = ['--worktree', slug, resume ? '--resume' : '--session-id', thread.session, '--name', `${THREAD_PREFIX}${name}`];
    if (settings.model) claudeArgs.push('--model', settings.model);
    claudeArgs.push('--permission-mode', mode);
    let started = null;
    let lastError = '';
    for (let attempt = 0; attempt < 20; attempt += 1) {
      const r = herdr(['agent', 'start', herdrName(slug, thread.session), '--kind', 'claude', '--pane', pane, '--timeout', '60000', '--', ...claudeArgs]);
      if (r.ok) {
        started = r;
        break;
      }
      lastError = r.err;
      if (!/agent_pane_busy/.test(lastError)) break;
      sleep(500);
    }
    if (!started) {
      if (/agent_not_ready/.test(lastError)) {
        fail(`the thread panel ${pane} started but waits at a dialog (${lastError}); answer it in herdr, then run start again; brief not sent`);
      }
      herdr(['tab', 'close', tabId]);
      fail(`herdr agent start failed (${lastError}); the new tab was closed; worktree and thread file kept; run start again; brief not sent`);
    }
  }

  // 4. the thread must be in its worktree before the brief goes out
  let found = null;
  for (let i = 0; i < 40; i += 1) {
    found = herdrAgents().find((a) => a?.agent_session?.value === thread.session) ?? null;
    if (found && typeof found.foreground_cwd === 'string' && real(found.foreground_cwd) === real(wt)) break;
    sleep(500);
  }
  if (!found || real(found.foreground_cwd ?? '') !== real(wt)) {
    fail(`the thread is not in its worktree (herdr foreground_cwd ${found?.foreground_cwd ?? 'unknown'}, expected ${wt}); `
      + `brief not sent; panel ${pane} left for inspection`);
  }
  if (real(found.cwd ?? '') !== real(c.main)) {
    notes.push(`note: the thread panel's cwd is ${found.cwd}, not the main checkout; Rarog would list it as another project`);
  }
  const how = running ? 'was already running' : 'started';
  return `thread ${threadAddress(name)} ${how}: slug ${slug}, session ${thread.session}, pane ${found.pane_id}, worktree ${wt}, `
    + `base ${short(thread.base)}, mode ${mode}, model ${settings.model || 'default'}; next: SendMessage the brief to `
    + `${threadAddress(name)} with notify_when_idle: true`;
}

function heldText(ms) {
  const seconds = Math.max(0, Math.round(ms / 1000));
  return seconds < 60 ? `${seconds} s` : `${Math.floor(seconds / 60)} min ${seconds % 60} s`;
}

/**
 * The whole range under the merge lock, in this one function: take the lock, then for a merge the clean main
 * checkout, then the rebase onto main and the checks (rebaseAndCheck), then for a merge the fast-forward of main.
 * Check and merge take the same lock, so a check never rebases a thread that a merge is rebasing and the other way
 * round. Holding the lock for a shorter part of this range is a change of this function alone. Returns the result
 * of the checks, for a merge also main before and after, and the time the lock was held.
 */
function mergeRange(c, t, me, checks, merge) {
  const verb = merge ? 'merge' : 'check';
  const lock = acquireLock(mergeLockPath(c), 'merge lock', me.id,
    `${MERGE_LOCK_HELD}; ${merge ? 'send Merge again later' : 'check again later'}`);
  const since = Date.now();
  let done = false;
  try {
    if (merge) {
      const branch = gitTry(c.main, ['symbolic-ref', '-q', 'HEAD']).out;
      if (branch !== 'refs/heads/main') refuse(`the main checkout ${c.main} is on ${branch || 'a detached HEAD'}, not main; nothing changed`);
      const dirty = mainCheckoutChanges(c);
      if (dirty.length) {
        refuse(`the main checkout ${c.main} has uncommitted or untracked files: ${dirty.join(', ')}; `
          + 'find out whose they are before merging; nothing changed');
      }
    }
    const r = rebaseAndCheck(c, t, checks, verb);
    if (!merge) {
      done = true;
      return { r, heldMs: Date.now() - since };
    }
    const dirtyAfter = mainCheckoutChanges(c);
    if (dirtyAfter.length) {
      fail(`the main checkout got files during the check (${dirtyAfter.join(', ')}); checked=${short(r.head)} saved; nothing reached main`);
    }
    const before = mainSha(c);
    if (before !== r.base) {
      fail(`main moved during the check (${short(r.base)} -> ${short(before)}); checked=${short(r.head)} saved; nothing reached main; `
        + 'the owner sends Merge again to rebase and check once more');
    }
    // right before the fast-forward: git merge works on the checkout's current branch, so it must still be main;
    // the lock must still be this call's; the range that reaches main must have no merge commit
    const branchNow = gitTry(c.main, ['symbolic-ref', '-q', 'HEAD']).out;
    if (branchNow !== 'refs/heads/main') {
      fail(`the main checkout ${c.main} switched to ${branchNow || 'a detached HEAD'} during the checks, not main; `
        + `checked=${short(r.head)} saved; nothing reached main; show this line to the owner`);
    }
    if (!stillHeld(lock)) {
      fail(`the merge lock ${lock.dir} was taken over by another holder during the checks; checked=${short(r.head)} saved; `
        + 'nothing reached main; the owner sends Merge again');
    }
    const merges = git(c.main, ['rev-list', '--merges', '--count', `${before}..${r.head}`]);
    if (merges !== '0') fail(`merge commits in the thread branch (${merges}) between main and ${short(r.head)}; nothing reached main`);
    // --no-squash: a branch.main.mergeOptions or merge config with --squash would change the index without main
    const ff = gitTry(c.main, ['merge', '--ff-only', '--no-squash', r.head]);
    if (!ff.ok) fail(`git merge --ff-only ${short(r.head)} failed (${ff.err}); nothing reached main`);
    const after = mainSha(c);
    const headAfter = gitTry(c.main, ['rev-parse', 'HEAD']).out;
    const branchAfter = gitTry(c.main, ['symbolic-ref', '-q', 'HEAD']).out;
    const tracked = statusEntries(c.main, ['--untracked-files=no']).map((e) => e.file);
    if (after === r.head) writeAtomic(t.file, serializeThread({ ...freshThread(c, t), checked: r.head, merged: after }));
    if (after !== r.head || headAfter !== r.head || branchAfter !== 'refs/heads/main' || tracked.length) {
      throw new Error(`after git merge --ff-only ${short(r.head)}: main is ${short(after)} (was ${short(before)}), `
        + `the main checkout is on ${branchAfter || 'a detached HEAD'} at ${short(headAfter)}, tracked changes in it: `
        + `${tracked.join(', ') || 'none'}; expected main, HEAD = ${short(r.head)} and a clean checkout; `
        + `${after === r.head ? `the thread file records merged=${short(after)}` : 'the thread file is unchanged'}; `
        + 'show this line to the owner and change nothing');
    }
    done = true;
    return { r, before, after, heldMs: Date.now() - since };
  } finally {
    releaseLock(lock);
    if (!done) notes.push(`note: the merge lock was held for ${heldText(Date.now() - since)}`);
  }
}

function actionCheck(arg) {
  requireUnsandboxed();
  const c = context();
  const me = identity();
  const threads = loadThreads(c);
  requireCoordinator(c, me, threads);
  const t = resolveThread(c, threads, arg);
  if (t.merged) refuse(`thread ${threadAddress(t.name)} is already merged at ${short(t.merged)}; nothing changed`);
  const checks = requireChecks(c);
  const { r, heldMs } = mergeRange(c, t, me, checks, false);
  return `thread ${threadAddress(t.name)} checked=${short(r.head)} (${r.rebaseText}): checks passed, ${r.commits} commits and `
    + `${r.files} files ahead of main; files left in the worktree: ${r.left.join(', ') || 'none'}; `
    + `merge lock held for ${heldText(heldMs)}; ready for the owner's "Merge: ${t.name}"`;
}

function actionMerge(arg) {
  requireUnsandboxed();
  const c = context();
  const me = identity();
  const threads = loadThreads(c);
  requireCoordinator(c, me, threads);
  const t = resolveThread(c, threads, arg);
  if (t.merged) refuse(`thread ${threadAddress(t.name)} is already merged at ${short(t.merged)}; nothing changed`);
  const checks = requireChecks(c);
  const { r, before, after, heldMs } = mergeRange(c, t, me, checks, true);
  const mergeCommits = git(c.main, ['rev-list', '--merges', '--count', `${before}..${after}`]);
  const subject = git(c.main, ['log', '-1', '--format=%s', after]);
  const line = `thread ${threadAddress(t.name)} merged by fast-forward: main ${short(before)}..${short(after)} `
    + `(now ${short(after)} "${subject}"), ${r.commits} commits, ${mergeCommits} merge commits, not pushed; `
    + `merge lock held for ${heldText(heldMs)}`;
  let cleanup;
  try {
    cleanup = closeThread(c, t).text;
  } catch (error) {
    cleanup = `panel and worktree kept: ${oneLine(error.message)}`;
  }
  return `${line}; cleanup: ${cleanup}`;
}

function actionClose(arg) {
  requireUnsandboxed();
  const c = context();
  const me = identity();
  const threads = loadThreads(c);
  requireCoordinator(c, me, threads);
  const t = resolveThread(c, threads, arg);
  if (!t.merged) refuse(`thread ${threadAddress(t.name)} is not merged; only merged threads are closed; nothing changed`);
  const r = closeThread(c, t);
  if (!r.done) fail(`thread ${threadAddress(t.name)}: ${r.text}`);
  return `thread ${threadAddress(t.name)}: ${r.text}`;
}

function actionNote(arg, opt) {
  if (opt.next === undefined && opt.report === undefined) usage('--next "<text>" or --report "<text>" is required');
  requireUnsandboxed();
  const c = context();
  const me = identity();
  const threads = loadThreads(c);
  requireCoordinator(c, me, threads);
  const t = resolveThread(c, threads, arg);
  let body = freshThread(c, t).body;
  const set = (label, value) => {
    const text = `${label}: ${oneLine(value).slice(0, MAX_GOAL)}`;
    const pattern = new RegExp(`^${label}:.*$`, 'm');
    body = pattern.test(body) ? body.replace(pattern, () => text) : `${body.replace(/\n+$/, '')}\n${text}`;
  };
  if (opt.next !== undefined) set('Next step', opt.next);
  if (opt.report !== undefined) set('Last report', opt.report);
  writeAtomic(t.file, serializeThread({ ...freshThread(c, t), body }));
  return `thread ${threadAddress(t.name)}: notes updated`;
}

const HELP = `rarog-coordinator <action> (always with dangerouslyDisableSandbox: true)
  claim                                    take or confirm the coordinator role (after /rarog:coordinator);
                                           adds /.rarog/ to .git/info/exclude; under the metadata lock
  status                                   role, locks, checks and one line per thread
  start --name "<name>" --goal "<sentence>" [--slug <slug>]   new thread under the metadata lock: worktree,
                                           thread file, herdr panel (one start at a time)
  check "<name>"                           under the merge lock: rebase onto main, run checks, record checked
  merge "<name>"                           under the merge lock: clean main checkout, rebase, checks, --ff-only
  close "<name>"                           merged thread: close its panel, remove its worktree (branch kept)
  note "<name>" [--next "<text>"] [--report "<text>"]   update the thread file's notes`;

function parseArgs(argv) {
  const positional = [];
  const options = {};
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg.startsWith('--')) {
      if (i + 1 >= argv.length) usage(`${arg} needs a value`);
      options[arg.slice(2)] = argv[i + 1];
      i += 1;
    } else {
      positional.push(arg);
    }
  }
  return { positional, options };
}

const action = process.argv[2] ?? 'help';
try {
  const { positional, options } = parseArgs(process.argv.slice(3));
  const actions = {
    help: () => HELP,
    claim: () => actionClaim(),
    status: () => actionStatus(),
    start: () => actionStart(options),
    check: () => actionCheck(positional[0]),
    merge: () => actionMerge(positional[0]),
    close: () => actionClose(positional[0]),
    note: () => actionNote(positional[0], options),
  };
  if (!Object.hasOwn(actions, action)) usage(`unknown action ${JSON.stringify(action)}`);
  const result = actions[action]();
  process.stdout.write(action === 'help' ? `${result}\n` : `ok ${action}: ${result}\n`);
} catch (error) {
  releaseLocks();
  if (error instanceof Outcome) {
    const prefix = error.kind === 'copy' ? 'copy' : `${error.kind} ${action}`;
    process.stdout.write(`${prefix}: ${error.message}\n`);
    process.exitCode = EXIT[error.kind];
  } else {
    process.stdout.write(`error ${action}: ${oneLine(error.stderr?.toString() || error.message)}\n`);
    process.exitCode = 1;
  }
} finally {
  releaseLocks();
  for (const note of notes) process.stdout.write(`${note}\n`);
}
