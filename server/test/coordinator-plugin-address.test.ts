/**
 * Thread names and messaging addresses of the coordinator plugin's tool `bin/rarog-coordinator` (`plugin/rarog/`):
 * a thread starts under its plain name, a resume keeps whatever name the session has now, and the tool names every
 * thread by its `uds:` address, resolved by `lib/address.mjs` from the conversation id in the thread file (one live
 * Claude Code process carrying that id in its argv, its messaging socket, and herdr's conversation id of that
 * process's pane when herdr has one). Harness: `server/test/helpers/coordinator-plugin-harness.ts`, with the herdr
 * stand-in; outside the sandbox, like the other plugin tests.
 */
import { rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { setTimeout as sleep } from 'node:timers/promises';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  type Caller, type Harness, commandEntry, gitIn, makeHarness, makeRepo, newId, now, stop, threadKey,
} from './helpers/coordinator-plugin-harness.ts';

const h: Harness = makeHarness('ka');
afterAll(() => h.close());
// Every tool run starts node, ps and several git commands; on a loaded machine one case takes tens of seconds.
const SLOW = { timeout: 180_000 };

const R = path.join(h.root, 'r');
const COORD = newId();
let caller: Caller;
let coordinatorProc: ReturnType<Harness['session']>;
/** The live process of thread "Fix checkout" and its messaging socket. */
let threadPid = 0;
let threadSock = '';

const run = (args: string[]): string => h.run(R, args, caller).out;
const lastCall = (group: string, cmd: string): string[] =>
  h.stubCalls().filter((call) => call[0] === group && call[1] === cmd).at(-1) ?? [];
const claudeArgs = (call: string[]): string[] => call.slice(call.indexOf('--') + 1);
const flag = (call: string[], name: string): string | undefined =>
  call.includes(name) ? call[call.indexOf(name) + 1] : undefined;
const statusLine = (name: string): string =>
  run(['status']).split('\n').find((line) => line.startsWith(`thread "${name}" `)) ?? '';
const escapeRe = (text: string): string => text.replace(/[.*+?^${}()|[\]\\]/gu, '\\$&');

beforeAll(async () => {
  coordinatorProc = h.session();
  const cpid = h.fake(['--plugin-dir', 'x', '--permission-mode', 'auto']).pid ?? 0;
  caller = { sid: COORD, sock: coordinatorProc.sock, cpid };
  makeRepo(R, { 'app.txt': 'x\n' });
  h.transcript(COORD, [commandEntry(now())]);
  await sleep(200);
  const claim = run(['claim']);
  if (!claim.startsWith('ok claim:')) throw new Error(claim);
});

describe('start: names', SLOW, () => {
  it('first start: --name with the plain name, no prefix, and no name offered as an address', () => {
    const out = run(['start', '--name', 'Fix checkout', '--goal', 'Fix the checkout total']);
    expect(out).toMatch(/^ok start: thread "Fix checkout" started/u);
    const start = claudeArgs(lastCall('agent', 'start'));
    expect(start.slice(0, 6)).toEqual([
      '--worktree', 'fix-checkout', '--session-id', threadKey(R, 'fix-checkout', 'session'), '--name', 'Fix checkout',
    ]);
    expect(flag(lastCall('tab', 'create'), '--label')).toBe('Fix checkout');
    expect(out).not.toContain('[A]');
    // the stand-in starts no process, so there is no address yet: the line points to status, not to a name
    expect(out).toMatch(/no address yet \(no live process\).*rarog-coordinator status/u);
  });

  it('a title another herdr pane shows is no refusal: the start goes on', () => {
    h.stubSet((s) => {
      s.agents.push({
        agent: 'claude', pane_id: 'wT:p90', tab_id: 'wT:t90', cwd: h.root, foreground_cwd: h.root, agent_status: 'idle',
        agent_session: { value: newId() }, terminal_title_stripped: 'Gamma three',
      });
    });
    expect(run(['start', '--name', 'Gamma three', '--goal', 'Add the gamma file']))
      .toMatch(/^ok start: thread "Gamma three" started/u);
  });

  it('resume of a thread whose panel is gone: --resume without --name', () => {
    const session = threadKey(R, 'fix-checkout', 'session');
    h.stubSet((s) => { s.agents = s.agents.filter((a) => a.agent_session?.value !== session); });
    h.transcript(session, [{ type: 'user', message: { role: 'user', content: 'brief' }, timestamp: now() }]);
    expect(run(['start', '--name', 'Fix checkout'])).toMatch(/^ok start: thread "Fix checkout" started/u);
    const start = claudeArgs(lastCall('agent', 'start'));
    expect(start.slice(0, 4)).toEqual(['--worktree', 'fix-checkout', '--resume', session]);
    expect(start).not.toContain('--name');
  });

  it('start of a running thread names its uds: address as the next step, not its name', async () => {
    const session = threadKey(R, 'fix-checkout', 'session');
    const proc = h.fake(['--worktree', 'fix-checkout', '--resume', session]);
    threadPid = proc.pid ?? 0;
    threadSock = h.mksock(h.socks, threadPid);
    h.stubSet((s) => {
      for (const a of s.agents) {
        if (a.agent_session?.value === session) Object.assign(a, { pid: threadPid, terminal_title_stripped: 'Checkout fix' });
      }
    });
    await sleep(200);
    const out = run(['start', '--name', 'Fix checkout']);
    expect(out).toMatch(/^ok start: thread "Fix checkout" was already running/u);
    expect(out).toContain(`next: SendMessage the brief to uds:${threadSock} with notify_when_idle: true`);
    expect(out).not.toContain('[A]');
  });
});

describe('status: address and title', SLOW, () => {
  it('the thread line gives address=uds:… and the current title from herdr', () => {
    const line = statusLine('Fix checkout');
    expect(line).toMatch(/ state=open /u);
    expect(line).toContain(' title="Checkout fix" ');
    expect(line).toMatch(new RegExp(`address=uds:${escapeRe(threadSock)}$`, 'u'));
    expect(statusLine('Gamma three')).toMatch(/ title="Gamma three" address=- \(no live process\)$/u);
  });

  it('two live processes carrying the thread\'s id -> no address', async () => {
    const twin = h.fake(['--resume', threadKey(R, 'fix-checkout', 'session')]);
    await sleep(200);
    try {
      expect(statusLine('Fix checkout')).toMatch(/ address=- \(2 live processes carry its conversation id/u);
    } finally {
      await stop(twin);
    }
    expect(statusLine('Fix checkout')).toMatch(/ address=uds:/u);
  });

  it('herdr gives another conversation id for the pane of that process (a /clear) -> no address, the reason', () => {
    const session = threadKey(R, 'fix-checkout', 'session');
    const cleared = newId();
    h.stubSet((s) => { for (const a of s.agents) if (a.pid === threadPid) a.agent_session = { value: cleared }; });
    try {
      expect(statusLine('Fix checkout')).toMatch(/ address=- \(conversation changed\)$/u);
    } finally {
      h.stubSet((s) => { for (const a of s.agents) if (a.pid === threadPid) a.agent_session = { value: session }; });
    }
  });

  it('herdr without a conversation id for the pane, or herdr unreadable -> the argv decides: the address', () => {
    const session = threadKey(R, 'fix-checkout', 'session');
    h.stubSet((s) => { for (const a of s.agents) if (a.pid === threadPid) a.agent_session = null; });
    expect(statusLine('Fix checkout')).toMatch(new RegExp(`address=uds:${escapeRe(threadSock)}$`, 'u'));
    h.stubSet((s) => {
      for (const a of s.agents) if (a.pid === threadPid) a.agent_session = { value: session };
      s['down'] = true;
    });
    try {
      const out = run(['status']);
      expect(out).toMatch(/herdr unreadable/u);
      expect(out).toMatch(new RegExp(`thread "Fix checkout" .*title=- address=uds:${escapeRe(threadSock)}$`, 'mu'));
    } finally {
      h.stubSet((s) => { s['down'] = false; });
    }
  });

  it('state is open, checked, merged or abandoned', () => {
    const base = gitIn(R, ['rev-parse', 'main']);
    const file = (slug: string, keys: string[]): void => {
      writeFileSync(path.join(R, '.rarog', 'threads', `${slug}.md`), ['---', 'format: 1',
        `name: ${slug.replace(/-/gu, ' ')}`, `session: ${newId()}`, `branch: ${slug}`,
        `worktree: ${path.join(R, '.claude', 'worktrees', slug)}`, `base: ${base}`, ...keys, '---', 'Goal: x', ''].join('\n'));
    };
    gitIn(R, ['branch', 'kiwi-checked', base]);
    file('kiwi-checked', [`checked: ${base}`, 'merged:']);
    file('lime-merged', [`checked: ${base}`, `merged: ${base}`]);
    file('plum-abandoned', ['checked:', 'merged:', 'abandoned: 2026-11-29T10:00:00.000Z']);
    try {
      const out = run(['status']);
      expect(out).toMatch(/^thread "kiwi checked" slug=kiwi-checked state=checked /mu);
      expect(out).toMatch(/^thread "lime merged" slug=lime-merged state=merged /mu);
      expect(out).toMatch(/^thread "plum abandoned" slug=plum-abandoned state=abandoned /mu);
      expect(out).toMatch(/^thread "Gamma three" slug=gamma-three state=open /mu);
      expect(out).toMatch(/threads 3 open of 5/u);
    } finally {
      for (const slug of ['kiwi-checked', 'lime-merged', 'plum-abandoned']) {
        rmSync(path.join(R, '.rarog', 'threads', `${slug}.md`));
      }
    }
  });
});

describe('claim: the renewal names addresses', SLOW, () => {
  it('a resumed coordinator process -> renew notify_when_idle at each open thread\'s uds: address', async () => {
    await stop(coordinatorProc.proc);
    const resumed = h.session();
    caller = { ...caller, sock: resumed.sock };
    const out = run(['claim']);
    expect(out).toMatch(/^ok claim: this session is the coordinator .*the process changed since the last claim/u);
    expect(out).toContain(`Fix checkout: uds:${threadSock}`);
    expect(out).toMatch(/Gamma three: no address \(no live process\)/u);
    expect(out).not.toContain('[A]');
  });

  it('a fresh project: the first claim has no threads to renew', () => {
    const r2 = makeRepo(path.join(h.root, 'r2'), { 'b.txt': 'b\n' });
    expect(h.run(r2, ['claim'], caller).out).toMatch(/^ok claim: this session is now the coordinator .*; no open threads$/mu);
  });
});

describe('resolver: herdr reads end in time and do not outlive the process they checked', SLOW, () => {
  const ownSocket = process.env.CLAUDE_CODE_MESSAGING_SOCKET;
  beforeAll(() => {
    process.env.CLAUDE_CODE_MESSAGING_SOCKET = path.join(h.socks, 'self.sock');
  });
  afterAll(() => {
    if (ownSocket === undefined) delete process.env.CLAUDE_CODE_MESSAGING_SOCKET;
    else process.env.CLAUDE_CODE_MESSAGING_SOCKET = ownSocket;
  });
  const session = (): string => threadKey(R, 'fix-checkout', 'session');
  type View = { error: string; agents: () => unknown[] | null; panePids: (pane: string) => Set<number> | null };
  type Resolved = { address: string | null; reason: string; missing: string };
  interface AddressModule {
    resolveAddress: (session: string, deps: { procs: unknown; view: View; unchanged?: () => boolean }) => Resolved;
    herdrView: (opts: { budgetMs: number }) => View;
  }
  const lib = async <T>(file: string): Promise<T> =>
    (await import(pathToFileURL(path.resolve(import.meta.dirname, '../../plugin/rarog/lib', file)).href)) as T;
  const address = (): Promise<AddressModule> => lib<AddressModule>('address.mjs');
  const procs = async (): Promise<unknown> => (await lib<{ processTable: () => unknown }>('threads.mjs')).processTable();
  const silentView = { error: '', agents: () => null, panePids: () => null };

  it('the live process with its socket still there after the reads: the address stands', async () => {
    const { resolveAddress } = await address();
    const r = resolveAddress(session(), { procs: await procs(), view: silentView });
    expect(r.address).toBe(`uds:${threadSock}`);
  });

  it('the process or its socket file changed during the reads (its pid may now be another process): no address', async () => {
    const { resolveAddress } = await address();
    const r = resolveAddress(session(), { procs: await procs(), view: silentView, unchanged: () => false });
    expect(r).toMatchObject({ address: null, missing: 'process', reason: 'the process changed while herdr was read' });
  });

  it('a spent read budget makes herdr unreadable without running it, so the argv decides', async () => {
    const { herdrView } = await address();
    const view = herdrView({ budgetMs: 0 });
    expect(view.agents()).toBeNull();
    expect(view.error).toContain('budget is spent');
    expect(view.panePids('p1')).toBeNull();
  });
});
