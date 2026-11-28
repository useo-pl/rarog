/**
 * The recipient hook of the coordinator plugin (`plugin/rarog/hooks/recipient.mjs`, a PreToolUse hook on
 * SendMessage): only the coordinator writes, and only to an open thread of its project whose Claude Code process
 * runs. Every other recipient, input or error is a deny. Run as a subprocess on a scratch project whose thread
 * files and marker the test writes itself (harness: `server/test/helpers/coordinator-plugin-harness.ts`).
 *
 * The time limit and `onFailure: "block"` of `hooks/hooks.json` are applied by Claude Code, not by the script, so the
 * timing cases run the hook through a model of that contract: the documented hook fields (command, args with
 * `${CLAUDE_PLUGIN_ROOT}`, `timeout` in seconds, `onFailure`) and the behaviour measured on Claude Code 2.1.332: a
 * hook that runs past its timeout, or exits non-zero, blocks the call when `onFailure` is "block". The model is not a
 * live CLI; it checks that the plugin's own configuration lets a slow hook through and blocks a hung one.
 */
import { spawn, spawnSync } from 'node:child_process';
import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { type Harness, gitIn, makeHarness, makeRepo, newId, now, stop } from './helpers/coordinator-plugin-harness.ts';

const h: Harness = makeHarness('kh');
afterAll(() => h.close());
// Every hook run starts node and ps; on a loaded machine one case takes tens of seconds.
const SLOW = { timeout: 180_000 };

const R = path.join(h.root, 'r');
const COORD = newId();
const OTHER = newId();
const OPEN = newId();
const MERGED = newId();
const IDLE = newId();
let sock = '';
let openPid = 0;
let coordinatorPid = 0;

function threadFile(slug: string, name: string, session: string, merged: string): string {
  const base = gitIn(R, ['rev-parse', 'HEAD']);
  return ['---', 'format: 1', `name: ${name}`, `session: ${session}`, `branch: ${slug}`,
    `worktree: ${path.join(R, '.claude', 'worktrees', slug)}`, `base: ${base}`, 'checked:',
    merged ? `merged: ${base}` : 'merged:', '---', 'Goal: x', ''].join('\n');
}

const input = (to: string, session = COORD, cwd = R): Record<string, unknown> => ({
  session_id: session, cwd, hook_event_name: 'PreToolUse', tool_name: 'SendMessage', tool_input: { to, message: 'ping' },
});
const allowed = (r: { out: string; code: number | null }): boolean => r.code === 0 && r.out === '';
const denied = (r: { out: string; code: number | null }): boolean => r.code === 0
  && (JSON.parse(r.out) as { hookSpecificOutput?: { permissionDecision?: string } })
    .hookSpecificOutput?.permissionDecision === 'deny';

beforeAll(async () => {
  makeRepo(R, { 'app.txt': 'x\n' });
  const coordinator = h.session();
  sock = coordinator.sock;
  coordinatorPid = coordinator.pid;
  mkdirSync(path.join(R, '.rarog', 'threads'), { recursive: true });
  writeFileSync(path.join(R, '.rarog', 'coordinator.md'), ['---', 'format: 1', `conversation: ${COORD}`,
    `socket: ${sock}`, `since: ${now()}`, 'mode: auto', 'model:', '---', ''].join('\n'));
  writeFileSync(path.join(R, '.rarog', 'threads', 'pear-two.md'), threadFile('pear-two', 'Pear two', OPEN, ''));
  writeFileSync(path.join(R, '.rarog', 'threads', 'apple-one.md'), threadFile('apple-one', 'Apple one', MERGED, 'x'));
  writeFileSync(path.join(R, '.rarog', 'threads', 'plum-three.md'), threadFile('plum-three', 'Plum three', IDLE, ''));
  openPid = h.fake(['--session-id', OPEN]).pid ?? 0;
  writeFileSync(path.join(h.socks, `${String(openPid)}.sock`), '');
  await sleep(200);
});

describe('recipient', SLOW, () => {
  it('an open thread with a live process -> allowed; "[A] <name> [ref]" -> denied, pointing to the uds: address', () => {
    expect(allowed(h.hook(input('[A] Pear two'), sock))).toBe(true);
    const ref = h.hook(input('[A] Pear two [35ed74]'), sock);
    expect(denied(ref)).toBe(true);
    expect(ref.out).toContain('uds:');
  });

  it('uds: addresses: only the thread process\'s real socket in the sender\'s socket directory', () => {
    expect(denied(h.hook(input(`uds:${h.socks}/${String(openPid)}.sock`), sock))).toBe(true);
    h.mksock(h.socks, openPid);
    expect(allowed(h.hook(input(`uds:${h.socks}/${String(openPid)}.sock`), sock))).toBe(true);
    expect(denied(h.hook(input(`uds:/tmp/cc-socks/${String(openPid)}.sock`), sock))).toBe(true);
    const other = path.join(h.root, 's2');
    mkdirSync(other);
    h.mksock(other, openPid);
    expect(denied(h.hook(input(`uds:${other}/${String(openPid)}.sock`), sock))).toBe(true);
    expect(denied(h.hook(input(`uds:${h.socks}/../s/${String(openPid)}.sock`), sock))).toBe(true);
    expect(denied(h.hook(input(`uds:/tmp/cc-socks/${String(coordinatorPid)}.sock`), sock))).toBe(true);
  });

  it('a merged thread, a name without a thread file, an open thread without a process -> denied', () => {
    expect(denied(h.hook(input('[A] Apple one'), sock))).toBe(true);
    expect(denied(h.hook(input('[A] Nobody'), sock))).toBe(true);
    expect(denied(h.hook(input('[A] Plum three'), sock))).toBe(true);
  });

  it('another program carrying the thread\'s --session-id -> denied; Claude Code installed with npm -> allowed', async () => {
    const logger = h.fake(['--session-id', IDLE], 'logger');
    const loggerSock = h.mksock(h.socks, logger.pid ?? 0);
    await sleep(200);
    expect(denied(h.hook(input('[A] Plum three'), sock))).toBe(true);
    expect(denied(h.hook(input(`uds:${loggerSock}`), sock))).toBe(true);
    await stop(logger);
    const cli = path.join(h.root, 'npm', 'claude-code', 'start.js');
    mkdirSync(path.dirname(cli), { recursive: true });
    writeFileSync(cli, 'setInterval(() => {}, 1 << 30);\n');
    const npm = spawn(process.execPath, [cli, '--session-id', IDLE], { stdio: 'ignore' });
    try {
      await sleep(300);
      expect(allowed(h.hook(input('[A] Plum three'), sock))).toBe(true);
    } finally {
      npm.kill('SIGKILL');
    }
  });

  it('the sender is not the coordinator, runs it in another process, or has no messaging socket -> denied', () => {
    expect(denied(h.hook(input('[A] Pear two', OTHER), sock))).toBe(true);
    const otherProcess = h.hook(input('[A] Pear two'), path.join(h.socks, '999999.sock'));
    expect(denied(otherProcess)).toBe(true);
    expect(otherProcess.out).toContain('not the coordinator process');
    expect(denied(h.hook(input('[A] Pear two'), null))).toBe(true);
  });

  it('input that is not a SendMessage call -> denied', () => {
    for (const raw of ['null', '{}', 'not json',
      JSON.stringify({ session_id: COORD, cwd: R, tool_name: 'Bash', tool_input: { command: 'ls' } }),
      JSON.stringify({ session_id: COORD, cwd: R, tool_name: 'SendMessage' })]) {
      expect(denied(h.hookRaw(raw, sock)), raw).toBe(true);
    }
  });

  it('a damaged thread file, or a project without a coordinator directory -> denied', () => {
    const broken = path.join(R, '.rarog', 'threads', 'broken.md');
    writeFileSync(broken, '---\nformat: 1\nname: Broken\n');
    expect(denied(h.hook(input('[A] Pear two'), sock))).toBe(true);
    rmSync(broken);
    const r2 = makeRepo(path.join(h.root, 'r2'), { 'a.txt': 'a\n' });
    expect(denied(h.hook(input('[A] Pear two', COORD, r2), sock))).toBe(true);
  });
});

interface HookEntry {
  type: string;
  command: string;
  args: string[];
  timeout: number;
  onFailure?: string;
}

/** Runs the plugin's SendMessage hook as its `hooks.json` entry says: allowed, denied or blocked (with the reason). */
async function runAsConfigured(plugin: string, payload: unknown, env: NodeJS.ProcessEnv): Promise<string> {
  const config = JSON.parse(readFileSync(path.join(plugin, 'hooks', 'hooks.json'), 'utf8')) as {
    hooks: { PreToolUse: { matcher: string; hooks: HookEntry[] }[] };
  };
  const group = config.hooks.PreToolUse.find((one) => one.matcher === 'SendMessage');
  const entry = group?.hooks[0];
  if (entry === undefined) throw new Error('no SendMessage hook in hooks.json');
  const args = entry.args.map((arg) => arg.replaceAll('${CLAUDE_PLUGIN_ROOT}', plugin));
  const child = spawn(entry.command, args, { env, detached: true, stdio: ['pipe', 'pipe', 'pipe'] });
  let stdout = '';
  child.stdout.on('data', (chunk: Buffer) => { stdout += chunk.toString(); });
  child.stdin.end(JSON.stringify(payload));
  const block = entry.onFailure === 'block';
  return new Promise((resolve) => {
    const timer = setTimeout(() => {
      try {
        process.kill(-(child.pid ?? 0), 'SIGKILL');
      } catch {
        // already gone
      }
      resolve(block ? 'blocked: timed out' : 'allowed: timed out, not blocking');
    }, entry.timeout * 1000);
    child.on('exit', (code) => {
      clearTimeout(timer);
      if (code !== 0) {
        resolve(block ? `blocked: exit ${String(code)}` : 'allowed: failed, not blocking');
        return;
      }
      resolve(stdout.includes('"permissionDecision":"deny"') ? 'denied' : 'allowed');
    });
  });
}

describe.concurrent('recipient hook as hooks.json configures it', () => {
  const slowPs = (seconds: number): NodeJS.ProcessEnv => {
    const shim = path.join(h.root, `ps-${String(seconds)}`);
    mkdirSync(shim, { recursive: true });
    writeFileSync(path.join(shim, 'ps'), `#!/bin/sh\nsleep ${String(seconds)}\nexec /bin/ps "$@"\n`, { mode: 0o755 });
    return { ...h.env, PATH: `${shim}:${h.env['PATH'] ?? ''}`, CLAUDE_CODE_MESSAGING_SOCKET: sock };
  };

  it('a hook slowed to 15 s by a loaded machine -> the message goes through', async () => {
    expect(await runAsConfigured(h.plugin, input('[A] Pear two'), slowPs(15))).toBe('allowed');
  }, 60_000);

  it('a hook hung for 40 s -> blocked by the time limit', async () => {
    expect(await runAsConfigured(h.plugin, input('[A] Pear two'), slowPs(40))).toBe('blocked: timed out');
  }, 60_000);

  it('the hook script missing -> blocked', async () => {
    const copy = path.join(h.root, 'no-hook');
    spawnSync('cp', ['-R', h.plugin, copy]);
    spawnSync('chmod', ['-R', 'u+w', copy]);
    rmSync(path.join(copy, 'hooks', 'recipient.mjs'));
    expect(await runAsConfigured(copy, input('[A] Pear two'), { ...h.env, CLAUDE_CODE_MESSAGING_SOCKET: sock }))
      .toMatch(/^blocked: exit /u);
  });
});
