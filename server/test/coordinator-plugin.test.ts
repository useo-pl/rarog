/**
 * The coordinator plugin's tool `bin/rarog-coordinator` (`plugin/rarog/`) on scratch repositories, with a herdr
 * stand-in and fake Claude Code processes (harness: `server/test/helpers/coordinator-plugin-harness.ts`): claim,
 * thread start, check, merge by fast-forward, the outcomes that send a thread back, the merge lock and its hold time.
 * The cases run in order and share one project, as a coordinator works through its threads. Outside the sandbox:
 * the tool reads `ps` and signals processes.
 */
import { spawnSync } from 'node:child_process';
import { existsSync, lstatSync, mkdirSync, readFileSync, rmSync, utimesSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  type Caller, type Harness, commandEntry, gitIn, humanPrompt, makeHarness, makeRepo, newId, now, threadKey,
} from './helpers/coordinator-plugin-harness.ts';

const h: Harness = makeHarness('kp');
afterAll(() => h.close());
// Every tool run starts node, ps and several git commands; on a loaded machine one case takes tens of seconds.
const SLOW = { timeout: 180_000 };

const R = path.join(h.root, 'r');
const COORD = newId();
let caller: Caller;
/** A coordinator process started with --model and --permission-mode, and one resumed without --model. */
let withModel = 0;
let withoutModel = 0;

const k = (slug: string, key: string): string => threadKey(R, slug, key);
const mainSha = (): string => gitIn(R, ['rev-parse', 'refs/heads/main']);
const wt = (slug: string): string => path.join(R, '.claude', 'worktrees', slug);
const run = (args: string[], extraEnv?: NodeJS.ProcessEnv): string => h.run(R, args, caller, extraEnv).out;
const commit = (dir: string, file: string, content: string, message: string): string => {
  writeFileSync(path.join(dir, file), content);
  gitIn(dir, ['add', '--', file]);
  gitIn(dir, ['commit', '-q', '-m', message]);
  return gitIn(dir, ['rev-parse', 'HEAD']);
};
const setChecks = (text: string): void => writeFileSync(path.join(R, '.rarog', 'checks'), text);
const mergeLock = path.join(R, '.git', 'rarog-merge.lock');
const mergeLockName = path.join(R, '.rarog', 'merge-lock');
const escapeRe = (text: string): string => text.replace(/[.*+?^${}()|[\]\\]/gu, '\\$&');
const deadPid = (): number => spawnSync('/usr/bin/true').pid;
const agentStarts = (): string[][] => h.stubCalls().filter((call) => call[0] === 'agent' && call[1] === 'start');

beforeAll(async () => {
  const coordinator = h.session();
  caller = { sid: COORD, sock: coordinator.sock, cpid: 0 };
  withModel = h.fake(['--plugin-dir', 'x', '--model', 'opus[1m]', '--permission-mode', 'auto']).pid ?? 0;
  withoutModel = h.fake(['--resume', COORD, '--plugin-dir', 'x']).pid ?? 0;
  caller.cpid = withModel;
  makeRepo(R, { 'app.txt': 'line one\nline two\n' });
  await sleep(200);
});

describe('claim', SLOW, () => {
  it('a project whose .gitignore brings .rarog/ back -> refused, nothing written', () => {
    const r0 = makeRepo(path.join(h.root, 'r0'), { '.gitignore': '!/.rarog/\n' });
    const out = h.run(r0, ['claim'], caller).out;
    expect(out).toMatch(/^refused claim: .*\.rarog is not ignored by git.*!\/\.rarog\/ in \.gitignore/su);
    expect(existsSync(path.join(r0, '.rarog'))).toBe(false);
  });

  it('without /rarog:coordinator as the latest human prompt -> refused; a peer entry with the tag does not count', () => {
    h.transcript(COORD, [
      { type: 'permission-mode', permissionMode: 'auto' },
      { type: 'assistant', message: { model: 'claude-haiku-5-5', content: [] } },
      humanPrompt('hello', now()),
      {
        type: 'user', isMeta: true, origin: { kind: 'peer', from: 'uds:/x/1.sock' },
        message: { content: '<command-name>/rarog:coordinator</command-name>' }, timestamp: now(),
      },
    ]);
    expect(run(['claim'])).toMatch(/^refused claim:/u);
    expect(existsSync(path.join(R, '.rarog', 'coordinator.md'))).toBe(false);
  });

  it('adds /.rarog/ to .git/info/exclude once, so git ignores the coordinator files', () => {
    const exclude = readFileSync(path.join(R, '.git', 'info', 'exclude'), 'utf8');
    expect(exclude.split('\n').filter((line) => line === '/.rarog/')).toHaveLength(1);
    expect(gitIn(R, ['status', '--porcelain', '--untracked-files=all'])).toBe('');
  });

  it('after the owner\'s /rarog:coordinator -> coordinator, with mode and model of the process', () => {
    h.appendTranscript(COORD, [
      commandEntry(now()),
      { type: 'user', isMeta: true, message: { content: [{ type: 'text', text: 'Base directory for this skill' }] } },
    ]);
    expect(run(['claim'])).toMatch(/^ok claim: this session is now the coordinator/u);
    const marker = readFileSync(path.join(R, '.rarog', 'coordinator.md'), 'utf8');
    expect(marker).toContain(`conversation: ${COORD}\n`);
    expect(marker).toContain('mode: auto\n');
    expect(marker).toContain('model: opus[1m]\n');
    run(['claim']);
    const exclude = readFileSync(path.join(R, '.git', 'info', 'exclude'), 'utf8');
    expect(exclude.split('\n').filter((line) => line === '/.rarog/')).toHaveLength(1);
  });
});

describe('start', SLOW, () => {
  it('a name with ; or $( -> refused before git and herdr', () => {
    expect(run(['start', '--name', 'Fix; rm', '--goal', 'x'])).toMatch(/^refused start:.*shell characters/u);
    expect(run(['start', '--name', 'Fix $(id)', '--goal', 'x'])).toMatch(/^refused start:.*shell characters/u);
    expect(h.stubCalls()).toEqual([]);
    expect(existsSync(path.join(R, '.claude'))).toBe(false);
  });

  it('two threads: worktree from local main, thread file, herdr tab in the main checkout, retried while busy', () => {
    h.stubSet((s) => { s['busy'] = 2; });
    expect(run(['start', '--name', 'Apple one', '--goal', 'Add the apple file']))
      .toMatch(/^ok start: thread "\[A\] Apple one" started/u);
    const session = k('apple-one', 'session');
    expect(session).toMatch(/^[0-9a-f-]{36}$/u);
    expect(k('apple-one', 'base')).toBe(mainSha());
    expect(gitIn(wt('apple-one'), ['branch', '--show-current'])).toBe('apple-one');
    const tab = h.stubCalls().find((call) => call[0] === 'tab' && call[1] === 'create') ?? [];
    expect(tab[tab.indexOf('--cwd') + 1]).toBe(R);
    const starts = agentStarts();
    expect(starts).toHaveLength(3);
    const last = starts.at(-1) ?? [];
    expect(last.slice(last.indexOf('--') + 1)).toEqual([
      '--worktree', 'apple-one', '--session-id', session, '--name', '[A] Apple one', '--model', 'opus[1m]',
      '--permission-mode', 'auto',
    ]);
    expect(run(['start', '--name', 'Pear two', '--goal', 'Add the pear change']))
      .toMatch(/^ok start: thread "\[A\] Pear two" started/u);
  });

  it('over a branch left without worktree, from a coordinator without --model -> finished, thread without --model', () => {
    gitIn(R, ['branch', 'plum-three', 'main']);
    caller.cpid = withoutModel;
    const out = run(['start', '--name', 'Plum three', '--goal', 'Add the plum file']);
    caller.cpid = withModel;
    expect(out).toMatch(/^ok start: thread "\[A\] Plum three" started/u);
    const last = agentStarts().at(-1) ?? [];
    expect(last).not.toContain('--model');
    expect(last.slice(-2)).toEqual(['--permission-mode', 'auto']);
    expect(gitIn(wt('plum-three'), ['branch', '--show-current'])).toBe('plum-three');
    expect(run(['start', '--name', 'Plum three'])).toMatch(/^ok start: thread "\[A\] Plum three" was already running/u);
  });
});

describe('check and merge', SLOW, () => {
  let headApple = '';
  let headPear = '';
  let mainBefore = '';

  it('no checks configured -> refused, naming .rarog/checks', () => {
    expect(run(['check', 'Apple one'])).toMatch(/^refused check: no checks configured.*\.rarog\/checks/u);
    setChecks('# project checks\ntest ! -f fail\n');
  });

  it('a green check records checked = head and the hold time of the merge lock', () => {
    writeFileSync(path.join(wt('apple-one'), 'a.txt'), 'a\n');
    headApple = commit(wt('apple-one'), 'app.txt', 'apple\nline two\n', 'apple work');
    gitIn(wt('apple-one'), ['add', 'a.txt']);
    gitIn(wt('apple-one'), ['commit', '-q', '-m', 'apple file']);
    headApple = gitIn(wt('apple-one'), ['rev-parse', 'HEAD']);
    const out = run(['check', 'Apple one']);
    expect(out).toMatch(/^ok check: thread "\[A\] Apple one" checked=.*merge lock held for \d+ s/u);
    expect(k('apple-one', 'checked')).toBe(headApple);
    expect(existsSync(mergeLock)).toBe(false);
  });

  it('Merge (worktree locked like a live session) -> fast-forward, merged, cleanup, hold time in the report', async () => {
    const session = k('apple-one', 'session');
    const thread = h.fake(['--session-id', session]);
    h.stubSet((s) => { for (const a of s.agents) if (a.agent_session?.value === session) a.pid = thread.pid; });
    gitIn(R, ['worktree', 'lock', '--reason', 'claude session', wt('apple-one')]);
    await sleep(200);
    const out = run(['merge', 'Apple one']);
    expect(out).toMatch(/^ok merge: thread "\[A\] Apple one" merged by fast-forward/u);
    expect(out).toContain('not pushed');
    expect(out).toMatch(/merge lock held for \d+ s/u);
    expect(mainSha()).toBe(headApple);
    expect(gitIn(R, ['log', '--merges', '--oneline', 'main'])).toBe('');
    expect(k('apple-one', 'merged')).toBe(headApple);
    expect(existsSync(wt('apple-one'))).toBe(false);
    expect(gitIn(R, ['show-ref', '--verify', 'refs/heads/apple-one'])).toContain(headApple);
    expect(h.stubCalls().some((call) => call[0] === 'pane' && call[1] === 'close')).toBe(true);
    expect(existsSync(mergeLock)).toBe(false);
  });

  it('an untracked file in the main checkout -> Merge refused naming it, main unchanged', () => {
    headPear = commit(wt('pear-two'), 'app.txt', 'pear\nline two\n', 'pear work');
    writeFileSync(path.join(R, 'stray.txt'), 'stray\n');
    mainBefore = mainSha();
    expect(run(['merge', 'Pear two'])).toMatch(/^refused merge:.*stray\.txt/u);
    expect(mainSha()).toBe(mainBefore);
    expect(existsSync(mergeLock)).toBe(false);
    rmSync(path.join(R, 'stray.txt'));
  });

  it('a conflict with main -> rebase aborted, branch back where it was, nothing reached main (send back)', () => {
    const out = run(['merge', 'Pear two']);
    expect(out).toMatch(/^failed merge: rebase of .*conflict in app\.txt.*nothing reached main/u);
    expect(out).toMatch(/note: the merge lock was held for \d+ s/u);
    expect(gitIn(wt('pear-two'), ['rev-parse', 'HEAD'])).toBe(headPear);
    expect(existsSync(path.join(R, '.git', 'worktrees', 'pear-two', 'rebase-merge'))).toBe(false);
    expect(k('pear-two', 'checked')).toBe('');
    expect(mainSha()).toBe(mainBefore);
    expect(existsSync(mergeLock)).toBe(false);
  });

  it('green, then main moves and the check goes red twice on one commit -> checked kept, then cleared', () => {
    commit(wt('plum-three'), 'c.txt', 'c\n', 'plum work');
    expect(run(['check', 'Plum three'])).toMatch(/^ok check: thread "\[A\] Plum three" checked=/u);
    const green = gitIn(wt('plum-three'), ['rev-parse', 'HEAD']);
    expect(k('plum-three', 'checked')).toBe(green);
    commit(R, 'm.txt', 'm\n', 'main moved');
    writeFileSync(path.join(wt('plum-three'), 'fail'), '');
    const out = run(['check', 'Plum three']);
    const rebased = gitIn(wt('plum-three'), ['rev-parse', 'HEAD']);
    expect(out).toMatch(/^failed check: check `test ! -f fail` failed/u);
    expect(out).toContain(`rebased onto main ${mainSha().slice(0, 7)}`);
    expect(out).toContain('files left in the worktree: fail');
    expect(gitIn(wt('plum-three'), ['rev-list', '--count', `${mainSha()}..${rebased}`])).toBe('1');
    expect(k('plum-three', 'checked')).toBe(green);
    expect(run(['check', 'Plum three'])).toContain('checked cleared');
    expect(k('plum-three', 'checked')).toBe('');
    expect(gitIn(wt('plum-three'), ['rev-parse', 'HEAD'])).toBe(rebased);
  });
});

describe('merge lock', SLOW, () => {
  it('held by another session (no owner file, young) -> refused, lock left, nothing changed', () => {
    mkdirSync(mergeLock);
    const main = mainSha();
    const file = readFileSync(path.join(R, '.rarog', 'threads', 'plum-three.md'), 'utf8');
    const out = run(['merge', 'Plum three']);
    expect(out).toMatch(/^refused merge: merge lock .* is held: since .*no owner file/u);
    expect(out).not.toContain('STALE');
    expect(existsSync(mergeLock)).toBe(true);
    expect(mainSha()).toBe(main);
    expect(readFileSync(path.join(R, '.rarog', 'threads', 'plum-three.md'), 'utf8')).toBe(file);
    rmSync(mergeLock, { recursive: true });
  });

  it('left by a killed call (owner gone), by a reused pid or older than 30 min without owner -> STALE, ask the owner', () => {
    const dead = deadPid();
    mkdirSync(mergeLock);
    writeFileSync(path.join(mergeLock, 'owner'), `pid: ${String(dead)}\nconversation: ${COORD}\nsince: ${now()}\n`);
    expect(run(['status'])).toMatch(new RegExp(`merge lock STALE .*min ago\\), taken by pid ${String(dead)} \\(not running\\), conversation ${COORD}`, 'u'));
    const out = run(['merge', 'Plum three']);
    expect(out).toMatch(/^refused merge: merge lock .*is STALE.*not running.*ask whether.*only the owner removes it/u);
    expect(existsSync(path.join(mergeLock, 'owner'))).toBe(true);
    const other = h.fake(['--other-program'], 'sleeper');
    writeFileSync(path.join(mergeLock, 'owner'), `pid: ${String(other.pid)}\nconversation: ${COORD}\nsince: ${now()}\n`);
    expect(run(['merge', 'Plum three'])).toMatch(/is STALE.*\(not running\)/u);
    rmSync(path.join(mergeLock, 'owner'));
    utimesSync(mergeLock, new Date('2026-01-01T00:00:00Z'), new Date('2026-01-01T00:00:00Z'));
    expect(run(['merge', 'Plum three'])).toMatch(/^refused merge: merge lock .*is STALE.*no owner file/u);
    rmSync(mergeLock, { recursive: true });
  });

  it('a live holder older than 30 min -> HELD; a holder ps cannot read -> UNKNOWN, no advice to remove it', async () => {
    const holder = h.fake(['coordinator.mjs'], 'node');
    await sleep(200);
    mkdirSync(mergeLock);
    writeFileSync(path.join(mergeLock, 'owner'),
      `pid: ${String(holder.pid)}\nconversation: ${newId()}\nsince: 2026-01-01T00:00:00.000Z\n`);
    const status = run(['status']);
    expect(status).toMatch(/merge lock HELD .*still running/u);
    expect(status).not.toContain('STALE');
    const shim = path.join(h.root, 'psfail');
    mkdirSync(shim, { recursive: true });
    writeFileSync(path.join(shim, 'ps'), '#!/bin/sh\nif [ "$*" = "-o command= -p $PS_FAIL_PID" ]; then '
      + 'echo "ps: simulated failure" >&2; exit 1; fi\nexec /bin/ps "$@"\n', { mode: 0o755 });
    const env = { PATH: `${shim}:${h.env['PATH'] ?? ''}`, PS_FAIL_PID: String(holder.pid) };
    expect(run(['status'], env)).toMatch(/merge lock UNKNOWN/u);
    const out = run(['merge', 'Plum three'], env);
    expect(out).toMatch(/^refused merge: merge lock .*unknown/u);
    expect(out).not.toContain('STALE');
    expect(out).not.toContain('rm -r');
    rmSync(mergeLock, { recursive: true });
  });

  it('taken over by another holder during the checks -> merge fails, the other lock stays', () => {
    expect(run(['start', '--name', 'Date eight', '--goal', 'Add the date file'])).toMatch(/^ok start:/u);
    commit(wt('date-eight'), 't.txt', 't\n', 'date work');
    setChecks('test ! -f fail\nL="$RAROG_MAIN/.git/rarog-merge.lock"; rm -r -- "$L" && mkdir "$L" && printf \'token: someone-else\\n\' > "$L/owner"\n');
    const main = mainSha();
    expect(run(['merge', 'Date eight'])).toMatch(/^failed merge:.*merge lock.*nothing reached main/u);
    expect(mainSha()).toBe(main);
    expect(readFileSync(path.join(mergeLock, 'owner'), 'utf8')).toBe('token: someone-else\n');
    rmSync(mergeLock, { recursive: true });
    setChecks('test ! -f fail\n');
  });

  it('a lock name in .rarog/merge-lock -> check and merge wait for that lock in the git directory', () => {
    const shared = path.join(R, '.git', 'scalanie.lock');
    writeFileSync(mergeLockName, 'scalanie.lock\n');
    mkdirSync(shared);
    const main = mainSha();
    const checked = k('date-eight', 'checked');
    expect(run(['check', 'Date eight'])).toMatch(new RegExp(`^refused check: merge lock ${escapeRe(shared)} is held`, 'u'));
    expect(run(['merge', 'Date eight'])).toMatch(new RegExp(`^refused merge: merge lock ${escapeRe(shared)} is held`, 'u'));
    expect(run(['status'])).toMatch(/merge lock HELD/u);
    expect(mainSha()).toBe(main);
    expect(k('date-eight', 'checked')).toBe(checked);
    rmSync(shared, { recursive: true });
    expect(run(['check', 'Date eight'])).toMatch(/^ok check: thread "\[A\] Date eight"/u);
    expect(existsSync(shared)).toBe(false);
    expect(existsSync(mergeLock)).toBe(false);
  });

  it('a lock name with a slash, .., no .lock ending, a name of git\'s own or two lines -> refused, nothing changed', () => {
    for (const name of ['../x.lock\n', 'a/b.lock\n', 'objects\n', 'index.lock\n', '\n', 'a.lock\nb.lock\n']) {
      writeFileSync(mergeLockName, name);
      expect(run(['check', 'Date eight']), JSON.stringify(name))
        .toMatch(/^refused check: the merge lock name in .*\.rarog\/merge-lock is unusable: /u);
    }
    expect(run(['status'])).toMatch(/^refused status: the merge lock name/u);
    rmSync(mergeLockName);
    mkdirSync(mergeLock);
    expect(run(['check', 'Date eight'])).toMatch(new RegExp(`^refused check: merge lock ${escapeRe(mergeLock)} is held`, 'u'));
    rmSync(mergeLock, { recursive: true });
  });
});

describe('refusals and status', SLOW, () => {
  it('claim and start while another call holds the metadata lock -> refused, marker, threads and herdr unchanged', async () => {
    const holder = h.fake(['coordinator.mjs'], 'node');
    await sleep(200);
    const lock = path.join(R, '.rarog', 'metadata.lock');
    mkdirSync(lock);
    writeFileSync(path.join(lock, 'owner'),
      `pid: ${String(holder.pid)}\nconversation: ${newId()}\nsince: ${now()}\ntoken: x\n`);
    const marker = readFileSync(path.join(R, '.rarog', 'coordinator.md'), 'utf8');
    const tabs = h.stubCalls().filter((call) => call[0] === 'tab' && call[1] === 'create').length;
    expect(run(['claim'])).toMatch(/^refused claim: metadata lock .*metadata\.lock is held/u);
    expect(readFileSync(path.join(R, '.rarog', 'coordinator.md'), 'utf8')).toBe(marker);
    expect(run(['start', '--name', 'Iota nine', '--goal', 'Add the iota file']))
      .toMatch(/^refused start: metadata lock .*metadata\.lock is held/u);
    expect(existsSync(path.join(R, '.rarog', 'threads', 'iota-nine.md'))).toBe(false);
    expect(h.stubCalls().filter((call) => call[0] === 'tab' && call[1] === 'create').length).toBe(tabs);
    expect(existsSync(path.join(lock, 'owner'))).toBe(true);
    rmSync(lock, { recursive: true });
  });

  it('a working thread -> check refused; close of an unmerged thread and Merge of an unknown one -> refused', () => {
    const session = k('pear-two', 'session');
    h.stubSet((s) => { for (const a of s.agents) if (a.agent_session?.value === session) a.agent_status = 'working'; });
    expect(run(['check', 'Pear two'])).toMatch(/^refused check:.*working/u);
    h.stubSet((s) => { for (const a of s.agents) if (a.agent_session?.value === session) a.agent_status = 'idle'; });
    expect(run(['close', 'Pear two'])).toMatch(/^refused close:.*not merged/u);
    expect(run(['merge', 'Nobody'])).toMatch(/^refused merge: no thread named "Nobody"/u);
  });

  it('status: role, locks, checks and one line per thread', () => {
    const out = run(['status']);
    expect(out).toMatch(/^ok status: role coordinator \(this conversation\)/u);
    expect(out).toMatch(/thread "\[A\] Apple one" slug=apple-one state=merged/u);
  });

  it('start repeated while the thread panel waits at a startup dialog -> no second panel with the same session', async () => {
    h.stubSet((s) => { s['notready'] = 1; });
    expect(run(['start', '--name', 'Fig four', '--goal', 'Add the fig file']))
      .toMatch(/^failed start: the thread panel .*waits at a dialog/u);
    h.fake(['--worktree', 'fig-four', '--session-id', k('fig-four', 'session')]);
    await sleep(200);
    const tabs = h.stubCalls().filter((call) => call[0] === 'tab' && call[1] === 'create').length;
    expect(run(['start', '--name', 'Fig four']))
      .toMatch(/^failed start: the thread process \(pid .*already runs.*no second panel opened/u);
    expect(h.stubCalls().filter((call) => call[0] === 'tab' && call[1] === 'create')).toHaveLength(tabs);
    expect(agentStarts().filter((call) => call[2]?.startsWith('t-fig-four'))).toHaveLength(1);
  });
});

describe('what a merge never does', SLOW, () => {
  let headLime = '';

  it('a check that commits or edits a tracked file -> failed check, checked not recorded', () => {
    expect(run(['start', '--name', 'Lime five', '--goal', 'Add the lime file'])).toMatch(/^ok start:/u);
    headLime = commit(wt('lime-five'), 'e.txt', 'e\n', 'lime work');
    setChecks('test ! -f fail\ngit commit -q --allow-empty -m sneaky\n');
    expect(run(['check', 'Lime five'])).toMatch(/^failed check:.*thread changed during the checks/u);
    expect(k('lime-five', 'checked')).toBe('');
    gitIn(wt('lime-five'), ['reset', '-q', '--hard', headLime]);
    setChecks('test ! -f fail\nprintf x >> app.txt\n');
    expect(run(['check', 'Lime five'])).toMatch(/^failed check:.*thread changed during the checks.*app\.txt/u);
    expect(k('lime-five', 'checked')).toBe('');
    gitIn(wt('lime-five'), ['checkout', '-q', '--', 'app.txt']);
    setChecks('test ! -f fail\n');
  });

  it('a merge commit in the thread branch -> check refused, nothing recorded', () => {
    expect(run(['start', '--name', 'Kiwi six', '--goal', 'Add the kiwi files'])).toMatch(/^ok start:/u);
    const dir = wt('kiwi-six');
    gitIn(dir, ['checkout', '-q', '-b', 'kiwi-side']);
    commit(dir, 'side.txt', 'side\n', 'kiwi side');
    gitIn(dir, ['checkout', '-q', 'kiwi-six']);
    commit(dir, 'line.txt', 'line\n', 'kiwi main line');
    gitIn(dir, ['merge', '-q', '--no-ff', '-m', 'merge kiwi side', 'kiwi-side']);
    expect(run(['check', 'Kiwi six'])).toMatch(/^refused check:.*merge commits in the thread branch/u);
    expect(k('kiwi-six', 'checked')).toBe('');
  });

  it('a held merge lock refuses a check; a rebase this call did not start is never aborted', () => {
    mkdirSync(mergeLock);
    expect(run(['check', 'Lime five'])).toMatch(/^refused check: merge lock.*is held/u);
    rmSync(mergeLock, { recursive: true });
    const hook = path.join(R, '.git', 'hooks', 'pre-rebase');
    writeFileSync(hook, '#!/bin/sh\nd=$(git rev-parse --path-format=absolute --git-path rebase-merge)\n'
      + 'mkdir -p "$d" && echo refs/heads/pear-two > "$d/head-name" && git rev-parse HEAD > "$d/orig-head" '
      + '&& git rev-parse HEAD > "$d/onto" && touch "$d/sentinel"\nexit 1\n', { mode: 0o755 });
    const state = gitIn(wt('pear-two'), ['rev-parse', '--path-format=absolute', '--git-path', 'rebase-merge']);
    expect(run(['check', 'Pear two'])).toMatch(/^refused check:.*not aborted/u);
    expect(existsSync(path.join(state, 'sentinel'))).toBe(true);
    rmSync(hook);
    rmSync(state, { recursive: true, force: true });
  });

  it('the main checkout leaves main during the checks -> merge fails, no branch moves', () => {
    setChecks('test ! -f fail\ngit -C "$RAROG_MAIN" checkout -q -b side\n');
    const main = mainSha();
    expect(run(['merge', 'Lime five'])).toMatch(/^failed merge:.*not main/u);
    expect(mainSha()).toBe(main);
    expect(gitIn(R, ['rev-parse', 'side'])).toBe(main);
    gitIn(R, ['checkout', '-q', 'main']);
    gitIn(R, ['branch', '-q', '-D', 'side']);
    setChecks('test ! -f fail\n');
  });

  it('branch.main.mergeOptions=--squash -> still a fast-forward, main checkout clean', () => {
    gitIn(R, ['config', 'branch.main.mergeOptions', '--squash']);
    expect(run(['merge', 'Lime five'])).toMatch(/^ok merge: thread "\[A\] Lime five" merged by fast-forward/u);
    expect(mainSha()).toBe(headLime);
    expect(gitIn(R, ['rev-parse', 'HEAD'])).toBe(headLime);
    expect(gitIn(R, ['status', '--porcelain', '--untracked-files=no'])).toBe('');
    gitIn(R, ['config', '--unset', 'branch.main.mergeOptions']);
  });

  it('start: the branch moves between reading and resetting it -> refused, the racing commit kept', () => {
    gitIn(R, ['branch', 'oak-ten', `${mainSha()}~1`]);
    const base = gitIn(R, ['rev-parse', 'oak-ten']);
    const racing = gitIn(R, ['commit-tree', '-p', base, '-m', 'racing commit', `${base}^{tree}`]);
    const shim = path.join(h.root, 'gitshim');
    mkdirSync(shim, { recursive: true });
    const realGit = spawnSync('/bin/sh', ['-c', 'command -v git'], { encoding: 'utf8' }).stdout.trim();
    writeFileSync(path.join(shim, 'git'), '#!/bin/sh\n'
      + 'if [ -e "$RACE_ONCE" ] && [ "$3" = rev-list ]; then rm -f "$RACE_ONCE"; '
      + '"$RACE_GIT" -C "$2" update-ref "refs/heads/$RACE_BRANCH" "$RACE_TO"; fi\nexec "$RACE_GIT" "$@"\n', { mode: 0o755 });
    const once = path.join(h.root, 'race-once');
    writeFileSync(once, '');
    const out = run(['start', '--name', 'Oak ten', '--goal', 'Add the oak file'], {
      PATH: `${shim}:${h.env['PATH'] ?? ''}`, RACE_ONCE: once, RACE_GIT: realGit, RACE_BRANCH: 'oak-ten', RACE_TO: racing,
    });
    expect(existsSync(once)).toBe(false);
    expect(out).toMatch(/^refused start:.*oak-ten.*moved/u);
    expect(gitIn(R, ['rev-parse', 'oak-ten'])).toBe(racing);
    expect(existsSync(wt('oak-ten'))).toBe(false);
  });

  it('writeAtomic does not follow a symbolic link planted at a temporary name', () => {
    const dir = path.join(h.root, 'wa');
    mkdirSync(dir);
    const target = path.join(h.root, 'wa-target');
    writeFileSync(target, 'secret\n');
    const r = spawnSync(process.execPath, ['--input-type=module', '-e', [
      'import fs from "node:fs"; import path from "node:path";',
      'const [lib, dir, target] = process.argv.slice(1);',
      'const { writeAtomic } = await import(lib);',
      'fs.symlinkSync(target, path.join(dir, `.f.md.tmp-${process.pid}`));',
      'writeAtomic(path.join(dir, "f.md"), "new\\n");',
    ].join('\n'), path.join(h.plugin, 'lib', 'threads.mjs'), dir, target], { encoding: 'utf8' });
    expect(r.status, r.stderr).toBe(0);
    expect(readFileSync(target, 'utf8')).toBe('secret\n');
    expect(readFileSync(path.join(dir, 'f.md'), 'utf8')).toBe('new\n');
    expect(lstatSync(path.join(dir, 'f.md')).isFile()).toBe(true);
  });

  it('invariants: no merge commit on main, every herdr call went to the stand-in', () => {
    expect(gitIn(R, ['log', '--merges', '--oneline', 'main'])).toBe('');
    expect(h.stubCalls().length).toBeGreaterThan(0);
    expect(gitIn(R, ['status', '--porcelain', '--untracked-files=all', '--', '.rarog'])).toBe('');
  });
});
