/**
 * Harness of the coordinator plugin tests (`plugin/rarog/`): `bin/rarog-coordinator` and `hooks/recipient.mjs` run
 * as subprocesses against git repositories in a scratch directory, with a herdr stand-in
 * (`coordinator-herdr-stub.mjs`) first in `PATH`, fake Claude Code processes (`argv0` `claude`, so `ps` shows them as
 * Claude Code), messaging sockets and transcripts in a scratch `CLAUDE_CONFIG_DIR`. Nothing reaches the real herdr,
 * a real Claude Code session or the repository the tests run in: every run refuses a working directory outside the
 * scratch root, because the tool finds its project through git from that directory and writes to it.
 *
 * The plugin runs from a read-only copy, so a write into the plugin's own directory fails the test. The tests need
 * `ps`, process signals and unix sockets, so they run outside the sandbox (like every server test with `listen()`).
 */
import { spawn, spawnSync, type ChildProcess } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import {
  appendFileSync, chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..');
export const PLUGIN_SOURCE = path.join(REPO, 'plugin', 'rarog');
const STUB = path.join(REPO, 'server', 'test', 'helpers', 'coordinator-herdr-stub.mjs');

export interface RunResult {
  out: string;
  code: number | null;
}

/** The calling coordinator session: conversation id, messaging socket and the pid of its Claude Code process. */
export interface Caller {
  sid: string;
  sock: string;
  cpid: number;
}

export interface StubAgent {
  agent_session?: { value?: string } | null;
  agent_status?: string;
  pane_id?: string;
  pid?: number;
  [key: string]: unknown;
}

export interface Harness {
  root: string;
  plugin: string;
  socks: string;
  cfg: string;
  stubLog: string;
  /** Environment of every tool and hook run (no sandbox marker, stub herdr first in `PATH`). */
  env: NodeJS.ProcessEnv;
  run(dir: string, args: string[], caller: Caller, extraEnv?: NodeJS.ProcessEnv): RunResult;
  hook(input: unknown, sock: string | null, extraEnv?: NodeJS.ProcessEnv): RunResult;
  hookRaw(input: string, sock: string | null, extraEnv?: NodeJS.ProcessEnv): RunResult;
  /** A process that `ps` shows as `<argv0> -e … -- <args>`; killed by `close()`. */
  fake(args: string[], argv0?: string): ChildProcess;
  /** A sleeping process with a messaging socket file `<socks>/<pid>.sock` (a regular file unless `real`). */
  session(real?: boolean): { pid: number; sock: string; proc: ChildProcess };
  /** A real unix socket `<dir>/<pid>.sock` (bound with a relative name: the scratch path may be long). */
  mksock(dir: string, pid: number): string;
  transcript(id: string, lines: unknown[]): string;
  appendTranscript(id: string, lines: unknown[]): void;
  stub(): { agents: StubAgent[]; [key: string]: unknown };
  stubSet(change: (state: { agents: StubAgent[]; [key: string]: unknown }) => void): void;
  stubCalls(): string[][];
  close(): void;
}

/** git with the test identity and no inherited GIT_* variable. */
export function gitIn(dir: string, args: string[]): string {
  const env: NodeJS.ProcessEnv = {};
  for (const [key, value] of Object.entries(process.env)) if (!key.startsWith('GIT_')) env[key] = value;
  const r = spawnSync('git', ['-C', dir, '-c', 'user.name=t', '-c', 'user.email=t@t', ...args], {
    encoding: 'utf8', env,
  });
  if (r.status !== 0) throw new Error(`git ${args.join(' ')} in ${dir}: ${r.stderr}`);
  return r.stdout.replace(/\n$/u, '');
}

/** A new repository on `main` with one commit of `files` (path → content). */
export function makeRepo(dir: string, files: Record<string, string>): string {
  mkdirSync(dir, { recursive: true });
  gitIn(dir, ['init', '-q', '-b', 'main']);
  // The coordinator's rebase and a commit in a check need an identity: the machine may have none, and the plugin drops
  // GIT_* variables.
  appendFileSync(path.join(dir, '.git', 'config'), '[user]\n\tname = t\n\temail = t@t\n');
  for (const [file, content] of Object.entries(files)) {
    mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
    writeFileSync(path.join(dir, file), content);
  }
  gitIn(dir, ['add', '-A']);
  gitIn(dir, ['commit', '-q', '--allow-empty', '-m', 'init']);
  return dir;
}

/** The owner's /rarog:coordinator as Claude Code 2.1.332 writes it to the transcript; `args` = the request. */
export function commandEntry(timestamp: string, args?: string): Record<string, unknown> {
  const tail = args === undefined ? '' : `\n<command-args>${args}</command-args>`;
  return {
    type: 'user',
    message: {
      role: 'user',
      content: `<command-message>rarog:coordinator</command-message>\n<command-name>/rarog:coordinator</command-name>${tail}`,
    },
    origin: { kind: 'human' },
    timestamp,
  };
}

export function humanPrompt(text: string, timestamp: string): Record<string, unknown> {
  return { type: 'user', message: { role: 'user', content: text }, origin: { kind: 'human' }, timestamp };
}

/** Reads one key of a thread file `<main>/.rarog/threads/<slug>.md`. */
export function threadKey(main: string, slug: string, key: string): string {
  const text = readFileSync(path.join(main, '.rarog', 'threads', `${slug}.md`), 'utf8');
  return new RegExp(`^${key}: ?(.*)$`, 'mu').exec(text)?.[1] ?? '';
}

export function makeHarness(prefix: string): Harness {
  const root = realpathSync(mkdtempSync(path.join(tmpdir(), prefix)));
  const plugin = path.join(root, 'share', 'rarog');
  cpSync(PLUGIN_SOURCE, plugin, { recursive: true });
  chmodSync(path.join(plugin, 'bin', 'rarog-coordinator'), 0o755);
  spawnSync('chmod', ['-R', 'a-w', plugin]);
  const stubDir = path.join(root, 'stub');
  const socks = path.join(root, 's');
  const cfg = path.join(root, 'cfg');
  for (const dir of [stubDir, socks, path.join(cfg, 'projects', '-r')]) mkdirSync(dir, { recursive: true });
  writeFileSync(path.join(stubDir, 'herdr'), `#!/bin/sh\nexec "${process.execPath}" "${STUB}" "$@"\n`, { mode: 0o755 });
  const stubState = path.join(root, 'herdr-state.json');
  const stubLog = path.join(root, 'herdr.log');
  writeFileSync(stubState, JSON.stringify({ agents: [], panes: {}, n: 0, busy: 0, notready: 0 }));
  writeFileSync(stubLog, '');

  const env: NodeJS.ProcessEnv = { ...process.env };
  for (const key of ['SANDBOX_RUNTIME', 'HERDR_PANE_ID', 'HERDR_TAB_ID', 'CLAUDE_CODE_SESSION_ID',
    'CLAUDE_CODE_MESSAGING_SOCKET', 'CLAUDE_PID', 'CLAUDECODE']) delete env[key];
  for (const key of Object.keys(env)) if (key.startsWith('GIT_')) delete env[key];
  Object.assign(env, {
    PATH: `${path.join(plugin, 'bin')}:${stubDir}:${process.env['PATH'] ?? ''}`,
    HERDR_WORKSPACE_ID: 'wT', CLAUDE_CONFIG_DIR: cfg, STUB_STATE: stubState, STUB_LOG: stubLog,
  });

  const procs: ChildProcess[] = [];
  const inside = (dir: string): void => {
    const real = realpathSync(dir);
    if (real !== root && !real.startsWith(`${root}${path.sep}`)) throw new Error(`run outside the scratch root: ${dir}`);
  };
  const transcriptPath = (id: string): string => path.join(cfg, 'projects', '-r', `${id}.jsonl`);
  const jsonl = (lines: unknown[]): string => lines.map((line) => `${JSON.stringify(line)}\n`).join('');

  const harness: Harness = {
    root, plugin, socks, cfg, stubLog, env,
    run(dir, args, caller, extraEnv = {}) {
      inside(dir);
      const r = spawnSync(path.join(plugin, 'bin', 'rarog-coordinator'), args, {
        cwd: dir, encoding: 'utf8', timeout: 120_000,
        env: {
          ...env, CLAUDE_CODE_SESSION_ID: caller.sid, CLAUDE_CODE_MESSAGING_SOCKET: caller.sock,
          CLAUDE_PID: String(caller.cpid), ...extraEnv,
        },
      });
      return { out: `${r.stdout ?? ''}${r.stderr ?? ''}`.trim(), code: r.status };
    },
    hook(input, sock, extraEnv = {}) {
      return harness.hookRaw(JSON.stringify(input), sock, extraEnv);
    },
    hookRaw(input: string, sock: string | null, extraEnv: NodeJS.ProcessEnv = {}) {
      const hookEnv: NodeJS.ProcessEnv = { ...env, ...extraEnv };
      if (sock === null) delete hookEnv['CLAUDE_CODE_MESSAGING_SOCKET'];
      else hookEnv['CLAUDE_CODE_MESSAGING_SOCKET'] = sock;
      const r = spawnSync(process.execPath, [path.join(plugin, 'hooks', 'recipient.mjs')], {
        input, encoding: 'utf8', env: hookEnv, timeout: 60_000,
      });
      return { out: `${r.stdout ?? ''}${r.stderr ?? ''}`.trim(), code: r.status };
    },
    fake(args, argv0 = 'claude') {
      const proc = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1 << 30)', '--', ...args], {
        argv0, stdio: 'ignore',
      });
      procs.push(proc);
      return proc;
    },
    session(real = false) {
      const proc = harness.fake(['--session-sleeper'], 'sleeper');
      const pid = proc.pid ?? 0;
      const sock = real ? harness.mksock(socks, pid) : path.join(socks, `${String(pid)}.sock`);
      if (!real) writeFileSync(sock, '');
      return { pid, sock, proc };
    },
    mksock(dir, pid) {
      const name = `${String(pid)}.sock`;
      spawnSync('rm', ['-f', path.join(dir, name)]);
      const r = spawnSync(process.execPath, ['-e',
        'require("net").createServer().listen(process.argv[1], () => process.exit(0))', name], { cwd: dir });
      if (r.status !== 0) throw new Error(`socket ${name} in ${dir} not bound`);
      return path.join(dir, name);
    },
    transcript(id, lines) {
      writeFileSync(transcriptPath(id), jsonl(lines));
      return transcriptPath(id);
    },
    appendTranscript(id, lines) {
      appendFileSync(transcriptPath(id), jsonl(lines));
    },
    stub() {
      return JSON.parse(readFileSync(stubState, 'utf8')) as { agents: StubAgent[] };
    },
    stubSet(change) {
      const state = harness.stub();
      change(state);
      writeFileSync(stubState, JSON.stringify(state));
    },
    stubCalls() {
      return readFileSync(stubLog, 'utf8').split('\n').filter(Boolean).map((line) => JSON.parse(line) as string[]);
    },
    close() {
      for (const proc of procs) {
        try {
          proc.kill('SIGKILL');
        } catch {
          // already gone
        }
      }
      if (existsSync(plugin)) spawnSync('chmod', ['-R', 'u+w', plugin]);
    },
  };
  return harness;
}

/** Kills a fake process and waits until it is reaped: a killed child stays visible to `kill(pid, 0)` until then. */
export async function stop(proc: ChildProcess): Promise<void> {
  if (proc.exitCode !== null || proc.signalCode !== null) return;
  const exited = new Promise<void>((resolve) => { proc.once('exit', () => { resolve(); }); });
  proc.kill('SIGKILL');
  await exited;
}

export const newId = (): string => randomUUID();
export const now = (): string => new Date().toISOString();
