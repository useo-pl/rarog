/**
 * Closing a thread with the coordinator plugin's tool `bin/rarog-coordinator` (`plugin/rarog/`, the worktree part in
 * `lib/close.mjs`): `close` after a merge and `close --abandon` for a thread that will not be merged. A close runs
 * under the merge lock and the metadata lock, closes the idle thread's herdr panel and removes its worktree with every
 * file in it, listing the files that existed only there (never anything under `node_modules`); the branch always
 * stays. It refuses, changing nothing, while the thread works or waits at a dialog and while the worktree is not on
 * the thread branch or is in a rebase or merge, because those states hold commits on no branch. `--abandon` records
 * `abandoned` before the panel closes, so a second close finishes an interrupted one. Harness:
 * `server/test/helpers/coordinator-plugin-harness.ts`, with the herdr stand-in; outside the sandbox, like the other
 * plugin tests.
 */
import { type ChildProcess, spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  type Caller, type Harness, type StubAgent, commandEntry, gitIn, makeHarness, makeRepo, newId, now, stop, threadKey,
} from './helpers/coordinator-plugin-harness.ts';

const h: Harness = makeHarness('kc');
afterAll(() => h.close());
// Every tool run starts node, ps and several git commands; one close also waits up to 15 s for a thread process.
const SLOW = { timeout: 180_000 };

const R = path.join(h.root, 'r');
const COORD = newId();
let caller: Caller;
const ISO_UTC = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/u;

const run = (args: string[]): string => h.run(R, args, caller).out;
const k = (slug: string, key: string): string => threadKey(R, slug, key);
const wt = (slug: string): string => path.join(R, '.claude', 'worktrees', slug);
const threadFile = (slug: string): string => path.join(R, '.rarog', 'threads', `${slug}.md`);
const mergeLock = path.join(R, '.git', 'rarog-merge.lock');
const setChecks = (text: string): void => writeFileSync(path.join(R, '.rarog', 'checks'), text);
const paneCloses = (): string[][] => h.stubCalls().filter((call) => call[0] === 'pane' && call[1] === 'close');
const agentOf = (slug: string): StubAgent | undefined =>
  h.stub().agents.find((a) => a.agent_session?.value === k(slug, 'session'));
const setAgent = (slug: string, change: Partial<StubAgent>): void => {
  const session = k(slug, 'session');
  h.stubSet((s) => { for (const a of s.agents) if (a.agent_session?.value === session) Object.assign(a, change); });
};
const branchHead = (slug: string): string => gitIn(R, ['rev-parse', '--verify', '-q', `refs/heads/${slug}`]);
const registered = (slug: string): boolean => gitIn(R, ['worktree', 'list', '--porcelain'])
  .split('\n').includes(`worktree ${wt(slug)}`);
const write = (file: string, content: string): void => {
  mkdirSync(path.dirname(file), { recursive: true });
  writeFileSync(file, content);
};
const commit = (dir: string, file: string, content: string, message: string): string => {
  write(path.join(dir, file), content);
  gitIn(dir, ['add', '--', file]);
  gitIn(dir, ['commit', '-q', '-m', message]);
  return gitIn(dir, ['rev-parse', 'HEAD']);
};

interface Thread {
  slug: string;
  proc: ChildProcess;
  head: string;
  pane: string;
}

/**
 * Starts a thread with one commit on its branch and a live Claude Code process carrying its conversation id. With
 * `closable` the herdr stand-in ends that process when its panel closes, as herdr does; without it the process
 * outlives the panel.
 */
async function startThread(name: string, closable = true): Promise<Thread> {
  const out = run(['start', '--name', name, '--goal', `Work on ${name}`]);
  if (!out.startsWith('ok start:')) throw new Error(out);
  const slug = name.toLowerCase().replace(/ /gu, '-');
  const proc = h.fake(['--worktree', slug, '--session-id', k(slug, 'session')]);
  if (closable) setAgent(slug, { pid: proc.pid ?? 0 });
  const head = commit(wt(slug), `${slug}.txt`, 'work\n', `${slug} work`);
  await sleep(200);
  return { slug, proc, head, pane: agentOf(slug)?.pane_id ?? '' };
}

/** What a refusal must leave as it was: the thread file byte for byte, the panel, the worktree and the branch. */
function expectUnchanged(t: Thread, file: string, closes: number): void {
  expect(readFileSync(threadFile(t.slug), 'utf8')).toBe(file);
  expect(paneCloses()).toHaveLength(closes);
  expect(agentOf(t.slug)?.pane_id).toBe(t.pane);
  expect(existsSync(wt(t.slug))).toBe(true);
  expect(registered(t.slug)).toBe(true);
  expect(branchHead(t.slug)).toBe(t.head);
}

/** What every finished close leaves: no panel, no worktree, the branch at the thread's last commit. */
function expectClosed(t: Thread): void {
  expect(agentOf(t.slug)).toBeUndefined();
  expect(existsSync(wt(t.slug))).toBe(false);
  expect(registered(t.slug)).toBe(false);
  expect(branchHead(t.slug)).toBe(t.head);
}

beforeAll(async () => {
  const coordinator = h.session();
  const cpid = h.fake(['--plugin-dir', 'x', '--permission-mode', 'auto']).pid ?? 0;
  caller = { sid: COORD, sock: coordinator.sock, cpid };
  makeRepo(R, { 'app.txt': 'x\n', '.gitignore': '/.development/\nnode_modules/\n' });
  h.transcript(COORD, [commandEntry(now())]);
  await sleep(200);
  const claim = run(['claim']);
  if (!claim.startsWith('ok claim:')) throw new Error(claim);
  setChecks('true\n');
});

describe('close --abandon: the worktree goes with every file in it', SLOW, () => {
  it('a file in an ignored .development/, an untracked file and a changed tracked file -> worktree removed, each '
    + 'named in removed:, node_modules never; abandoned recorded; branch kept', async () => {
    const t = await startThread('Fig four');
    write(path.join(wt(t.slug), '.development', 'notes', 'plan.md'), 'plan\n');
    write(path.join(wt(t.slug), 'draft.txt'), 'draft\n');
    write(path.join(wt(t.slug), 'app.txt'), 'changed\n');
    write(path.join(wt(t.slug), 'node_modules', 'pkg', 'index.js'), 'module\n');
    const out = run(['close', '--abandon', 'Fig four']);
    expect(out).toBe('ok close: thread "Fig four" abandoned; branch fig-four kept; '
      + 'removed: .development/notes/plan.md, app.txt, draft.txt\n'
      + `note: thread "Fig four": panel ${t.pane} closed, worktree removed`);
    expect(k(t.slug, 'abandoned')).toMatch(ISO_UTC);
    expect(k(t.slug, 'merged')).toBe('');
    expect(paneCloses().at(-1)?.[2]).toBe(t.pane);
    expectClosed(t);
  });

  it('a change kept only in the index (staged, then the file put back) -> named in removed:', async () => {
    const t = await startThread('Quince ten');
    write(path.join(wt(t.slug), 'app.txt'), 'staged\n');
    gitIn(wt(t.slug), ['add', 'app.txt']);
    write(path.join(wt(t.slug), 'app.txt'), 'x\n');
    const out = run(['close', '--abandon', 'Quince ten']);
    expect(out.split('\n')[0]).toBe('ok close: thread "Quince ten" abandoned; branch quince-ten kept; removed: app.txt');
    expectClosed(t);
  });

  it('a new file staged, then deleted from the disk -> named in removed:', async () => {
    const t = await startThread('Elder twelve');
    write(path.join(wt(t.slug), 'staged.txt'), 'staged\n');
    gitIn(wt(t.slug), ['add', 'staged.txt']);
    rmSync(path.join(wt(t.slug), 'staged.txt'));
    const out = run(['close', '--abandon', 'Elder twelve']);
    expect(out.split('\n')[0]).toBe('ok close: thread "Elder twelve" abandoned; branch elder-twelve kept; removed: staged.txt');
    expectClosed(t);
  });

  it('only node_modules, also nested in an untracked directory -> worktree removed without a list (name before the '
    + 'flag)', async () => {
    const t = await startThread('Kiwi six');
    write(path.join(wt(t.slug), 'node_modules', 'a', 'index.js'), 'a\n');
    write(path.join(wt(t.slug), 'tools', 'node_modules', 'b', 'index.js'), 'b\n');
    const out = run(['close', 'Kiwi six', '--abandon']);
    expect(out).toBe('ok close: thread "Kiwi six" abandoned; branch kiwi-six kept\n'
      + `note: thread "Kiwi six": panel ${t.pane} closed, worktree removed`);
    expectClosed(t);
  });

  it('more than 20 such files -> the first 20 named and the count of the rest', async () => {
    const t = await startThread('Lime five');
    for (let i = 1; i <= 23; i += 1) write(path.join(wt(t.slug), 'out', `f${String(i).padStart(2, '0')}.txt`), 'x\n');
    const out = run(['close', '--abandon', 'Lime five']);
    const shown = Array.from({ length: 20 }, (_, i) => `out/f${String(i + 1).padStart(2, '0')}.txt`).join(', ');
    expect(out).toMatch(new RegExp(`^ok close: thread "Lime five" abandoned; branch lime-five kept; removed: `
      + `${shown.replace(/[.]/gu, '\\.')} and 3 more$`, 'mu'));
    expectClosed(t);
  });
});

describe('close --abandon: refusals change nothing', SLOW, () => {
  it('a detached HEAD with a commit, another branch, a merge or a rebase in progress -> refused', async () => {
    const t = await startThread('Oak ten');
    const dir = wt(t.slug);
    const file = readFileSync(threadFile(t.slug), 'utf8');
    const closes = paneCloses().length;

    gitIn(dir, ['checkout', '-q', '--detach']);
    const loose = commit(dir, 'loose.txt', 'loose\n', 'commit on no branch');
    expect(run(['close', '--abandon', 'Oak ten'])).toMatch(/^refused close: .*detached HEAD.*not on the thread branch oak-ten.*nothing changed/u);
    expect(gitIn(dir, ['rev-parse', 'HEAD'])).toBe(loose);
    expectUnchanged(t, file, closes);

    gitIn(dir, ['checkout', '-q', '-b', 'oak-side']);
    expect(run(['close', '--abandon', 'Oak ten'])).toMatch(/^refused close: .*on branch oak-side, not on the thread branch oak-ten/u);
    expectUnchanged(t, file, closes);

    gitIn(dir, ['checkout', '-q', '-b', 'oak-clash', 'main']);
    commit(dir, 'app.txt', 'theirs\n', 'clashing change');
    gitIn(dir, ['checkout', '-q', 'oak-ten']);
    const ours = commit(dir, 'app.txt', 'ours\n', 'our change');
    t.head = ours;
    const merging = spawnSync('git', ['-C', dir, '-c', 'user.name=t', '-c', 'user.email=t@t', 'merge', 'oak-clash'], {
      encoding: 'utf8',
    });
    expect(merging.status).not.toBe(0);
    expect(run(['close', '--abandon', 'Oak ten'])).toMatch(/^refused close: a merge is in progress in .*nothing changed/u);
    expectUnchanged(t, file, closes);
    gitIn(dir, ['merge', '--abort']);

    const rebasing = spawnSync('git', ['-C', dir, '-c', 'user.name=t', '-c', 'user.email=t@t', 'rebase', 'oak-clash'], {
      encoding: 'utf8',
    });
    expect(rebasing.status).not.toBe(0);
    expect(run(['close', '--abandon', 'Oak ten'])).toMatch(/^refused close: a rebase is in progress in .*nothing changed/u);
    gitIn(dir, ['rebase', '--abort']);
    expectUnchanged(t, file, closes);
  });

  it('a working thread, one waiting at a dialog, and close of an open thread without --abandon -> refused', async () => {
    const t = await startThread('Plum three');
    const file = readFileSync(threadFile(t.slug), 'utf8');
    const closes = paneCloses().length;
    setAgent(t.slug, { agent_status: 'working' });
    expect(run(['close', '--abandon', 'Plum three'])).toMatch(/^refused close: thread "Plum three" is working.*nothing changed/u);
    setAgent(t.slug, { agent_status: 'blocked' });
    expect(run(['close', '--abandon', 'Plum three'])).toMatch(/^refused close: thread "Plum three" is waiting at a dialog.*nothing changed/u);
    setAgent(t.slug, { agent_status: 'idle' });
    expect(run(['close', 'Plum three'])).toMatch(/^refused close: thread "Plum three" is not merged.*--abandon.*nothing changed/u);
    expectUnchanged(t, file, closes);
  });

  it('the panel holds another conversation (the thread ran /clear) -> refused, the panel and that conversation kept',
    async () => {
      const t = await startThread('Date eleven');
      const file = readFileSync(threadFile(t.slug), 'utf8');
      const closes = paneCloses().length;
      const other = newId();
      setAgent(t.slug, { agent_session: { value: other } });
      expect(run(['close', '--abandon', 'Date eleven']))
        .toMatch(new RegExp(`^refused close: the panel ${t.pane} of thread "Date eleven" now holds another conversation \\(${other}.*nothing changed`, 'u'));
      expect(readFileSync(threadFile(t.slug), 'utf8')).toBe(file);
      expect(paneCloses()).toHaveLength(closes);
      expect(existsSync(wt(t.slug))).toBe(true);
      expect(branchHead(t.slug)).toBe(t.head);
    });

  it('another agent works below the worktree, or the conversation runs in a second, working panel -> refused, '
    + 'nothing changed', async () => {
    const t = await startThread('Fig thirteen');
    const file = readFileSync(threadFile(t.slug), 'utf8');
    const closes = paneCloses().length;
    const own = agentOf(t.slug);
    h.stubSet((st) => {
      st.agents.push({ ...own, pane_id: 'wT:px', agent_session: { value: newId() }, agent_status: 'idle',
        foreground_cwd: path.join(wt(t.slug), 'server') });
    });
    expect(run(['close', '--abandon', 'Fig thirteen']))
      .toMatch(/^refused close: another agent works in the worktree of thread "Fig thirteen" \(panel wT:px\).*nothing changed/u);
    expectUnchanged(t, file, closes);
    h.stubSet((st) => {
      const extra = st.agents.find((a) => a.pane_id === 'wT:px');
      if (extra) Object.assign(extra, { agent_session: own?.agent_session, agent_status: 'working', foreground_cwd: '/elsewhere' });
    });
    expect(run(['close', '--abandon', 'Fig thirteen'])).toMatch(/^refused close: thread "Fig thirteen" is working.*nothing changed/u);
    expectUnchanged(t, file, closes);
    h.stubSet((st) => { st.agents = st.agents.filter((a) => a.pane_id !== 'wT:px'); });
  });

  it('a running check holds the merge lock -> refused naming the lock and its live holder', async () => {
    // the check runs until the test removes the sentinel (at most 60 s), so it holds the merge lock the whole time
    const hold = path.join(h.root, 'hold-check');
    writeFileSync(hold, '');
    setChecks(`i=0; while [ -e "${hold}" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i+1)); done\n`);
    const check = spawn(path.join(h.plugin, 'bin', 'rarog-coordinator'), ['check', 'Plum three'], {
      cwd: R, stdio: ['ignore', 'pipe', 'pipe'],
      env: {
        ...h.env, CLAUDE_CODE_SESSION_ID: caller.sid, CLAUDE_CODE_MESSAGING_SOCKET: caller.sock,
        CLAUDE_PID: String(caller.cpid),
      },
    });
    let checkOut = '';
    check.stdout.on('data', (chunk: Buffer) => { checkOut += chunk.toString(); });
    const ended = new Promise<void>((resolve) => { check.once('exit', () => { resolve(); }); });
    try {
      for (let i = 0; i < 300 && !existsSync(path.join(mergeLock, 'owner')); i += 1) await sleep(100);
      expect(existsSync(path.join(mergeLock, 'owner'))).toBe(true);
      const file = readFileSync(threadFile('plum-three'), 'utf8');
      const closes = paneCloses().length;
      const out = run(['close', '--abandon', 'Plum three']);
      expect(out).toMatch(/^refused close: merge lock .*rarog-merge\.lock is held: .*\(still running\).*check, merge or close.*nothing changed/u);
      expect(readFileSync(threadFile('plum-three'), 'utf8')).toBe(file);
      expect(paneCloses()).toHaveLength(closes);
      expect(existsSync(wt('plum-three'))).toBe(true);
    } finally {
      rmSync(hold, { force: true });
      await ended;
      setChecks('true\n');
    }
    expect(checkOut).toMatch(/^ok check: thread "Plum three" checked=/u);
  });

  it('another call holds the metadata lock -> refused, the merge lock released', async () => {
    const holder = h.fake(['coordinator.mjs'], 'node');
    await sleep(200);
    const lock = path.join(R, '.rarog', 'metadata.lock');
    mkdirSync(lock);
    writeFileSync(path.join(lock, 'owner'), `pid: ${String(holder.pid)}\nconversation: ${newId()}\nsince: ${now()}\ntoken: x\n`);
    try {
      const file = readFileSync(threadFile('plum-three'), 'utf8');
      const closes = paneCloses().length;
      expect(run(['close', '--abandon', 'Plum three'])).toMatch(/^refused close: metadata lock .*metadata\.lock is held/u);
      expect(readFileSync(threadFile('plum-three'), 'utf8')).toBe(file);
      expect(paneCloses()).toHaveLength(closes);
      expect(existsSync(mergeLock)).toBe(false);
      expect(existsSync(path.join(lock, 'owner'))).toBe(true);
    } finally {
      rmSync(lock, { recursive: true, force: true });
      await stop(holder);
    }
  });
});

describe('note and close share the metadata lock', SLOW, () => {
  it('another call holds the metadata lock -> note refused, the thread file unchanged', async () => {
    const holder = h.fake(['coordinator.mjs'], 'node');
    await sleep(200);
    const lock = path.join(R, '.rarog', 'metadata.lock');
    mkdirSync(lock);
    writeFileSync(path.join(lock, 'owner'), `pid: ${String(holder.pid)}\nconversation: ${newId()}\nsince: ${now()}\ntoken: x\n`);
    try {
      const file = readFileSync(threadFile('plum-three'), 'utf8');
      expect(run(['note', 'Plum three', '--next', 'later'])).toMatch(/^refused note: metadata lock .*metadata\.lock is held/u);
      expect(readFileSync(threadFile('plum-three'), 'utf8')).toBe(file);
    } finally {
      rmSync(lock, { recursive: true, force: true });
      await stop(holder);
    }
  });
});

describe('an interrupted close is finished by the next one', SLOW, () => {
  it('cut right after abandoned was written, panel and worktree still there -> close --abandon finishes, the time '
    + 'kept', async () => {
    const t = await startThread('Date eight');
    write(path.join(wt(t.slug), 'draft.txt'), 'draft\n');
    const at = '2026-11-29T10:00:00.000Z';
    writeFileSync(threadFile(t.slug), readFileSync(threadFile(t.slug), 'utf8').replace(/^merged:$/mu, `merged:\nabandoned: ${at}`));
    expect(run(['status'])).toMatch(/thread "Date eight" slug=date-eight state=abandoned /u);
    const out = run(['close', '--abandon', 'Date eight']);
    expect(out).toBe('ok close: thread "Date eight" abandoned; branch date-eight kept; removed: draft.txt\n'
      + `note: thread "Date eight": panel ${t.pane} closed, worktree removed`);
    expect(k(t.slug, 'abandoned')).toBe(at);
    expectClosed(t);
  });

  it('herdr fails to close the panel -> failed, abandoned already recorded, panel and worktree kept; the next close '
    + 'finishes', async () => {
    const t = await startThread('Elm seven');
    h.stubSet((s) => { s['closefail'] = 1; });
    const first = run(['close', '--abandon', 'Elm seven']);
    expect(first).toMatch(new RegExp(`^failed close: thread "Elm seven" abandoned; branch elm-seven kept; herdr pane close `
      + `${t.pane} failed .*panel and worktree kept; run rarog-coordinator close "Elm seven" again to finish$`, 'u'));
    const at = k(t.slug, 'abandoned');
    expect(at).toMatch(ISO_UTC);
    expect(agentOf(t.slug)?.pane_id).toBe(t.pane);
    expect(existsSync(wt(t.slug))).toBe(true);
    const second = run(['close', 'Elm seven']);
    expect(second).toBe('ok close: thread "Elm seven" abandoned; branch elm-seven kept\n'
      + `note: thread "Elm seven": panel ${t.pane} closed, worktree removed`);
    expect(k(t.slug, 'abandoned')).toBe(at);
    expectClosed(t);
  });

  it('the thread process outlives its panel -> failed with abandoned recorded and the worktree kept; once the process '
    + 'is gone, close --abandon finishes', async () => {
    const t = await startThread('Pear two', false);
    const first = run(['close', '--abandon', 'Pear two']);
    expect(first).toMatch(new RegExp(`^failed close: thread "Pear two" abandoned; branch pear-two kept; panel ${t.pane} `
      + `closed; worktree kept: the thread process \\(pid ${String(t.proc.pid)}\\) still runs; .*close`, 'u'));
    const at = k(t.slug, 'abandoned');
    expect(at).toMatch(ISO_UTC);
    expect(existsSync(wt(t.slug))).toBe(true);
    await stop(t.proc);
    const second = run(['close', '--abandon', 'Pear two']);
    expect(second).toBe('ok close: thread "Pear two" abandoned; branch pear-two kept\n'
      + 'note: thread "Pear two": no panel open, worktree removed');
    expect(k(t.slug, 'abandoned')).toBe(at);
    expectClosed(t);
  });
});

describe('an abandoned thread', SLOW, () => {
  it('start, check and merge refuse it; close without --abandon has nothing left to do', () => {
    const file = readFileSync(threadFile('fig-four'), 'utf8');
    expect(run(['start', '--name', 'Fig four'])).toMatch(/^refused start: thread fig-four was abandoned at .*choose another name/u);
    expect(run(['check', 'Fig four'])).toMatch(/^refused check: thread "Fig four" is already abandoned at .*nothing changed/u);
    expect(run(['merge', 'Fig four'])).toMatch(/^refused merge: thread "Fig four" is already abandoned at .*nothing changed/u);
    expect(run(['close', 'Fig four'])).toBe('ok close: thread "Fig four" abandoned; branch fig-four kept\n'
      + 'note: thread "Fig four": no panel open, worktree already removed');
    expect(readFileSync(threadFile('fig-four'), 'utf8')).toBe(file);
    expect(branchHead('fig-four')).not.toBe('');
  });
});

describe('close after a merge', SLOW, () => {
  it('merge removes the worktree with its untracked and ignored files and names them; close then has nothing left',
    async () => {
      const t = await startThread('Apple one');
      write(path.join(wt(t.slug), '.development', 'n.md'), 'note\n');
      write(path.join(wt(t.slug), 'draft.txt'), 'draft\n');
      const out = run(['merge', 'Apple one']);
      expect(out).toMatch(/^ok merge: thread "Apple one" merged by fast-forward/u);
      expect(out).toMatch(new RegExp('; cleanup: branch apple-one kept; removed: \\.development/n\\.md, draft\\.txt\n'
        + `note: thread "Apple one": panel ${t.pane} closed, worktree removed$`, 'u'));
      expect(k(t.slug, 'merged')).toBe(t.head);
      expect(k(t.slug, 'abandoned')).toBe('');
      expectClosed(t);
      expect(existsSync(mergeLock)).toBe(false);
      expect(run(['close', 'Apple one'])).toBe('ok close: thread "Apple one"; branch apple-one kept\n'
        + 'note: thread "Apple one": no panel open, worktree already removed');
      expect(run(['close', '--abandon', 'Apple one'])).toMatch(/^ok close: thread "Apple one"; branch apple-one kept\n/u);
      expect(k(t.slug, 'abandoned')).toBe('');
    });

  it('the cleanup after a merge fails at the panel -> the merge stands; close then closes the panel and removes the '
    + 'worktree', async () => {
    const t = await startThread('Cherry nine');
    write(path.join(wt(t.slug), 'draft.txt'), 'draft\n');
    h.stubSet((s) => { s['closefail'] = 1; });
    const out = run(['merge', 'Cherry nine']);
    expect(out).toMatch(new RegExp('^ok merge: thread "Cherry nine" merged by fast-forward.*; cleanup: failed: thread '
      + `"Cherry nine"; branch cherry-nine kept; herdr pane close ${t.pane} failed .*panel and worktree kept; `
      + 'run rarog-coordinator close "Cherry nine" again to finish$', 'u'));
    expect(gitIn(R, ['rev-parse', 'refs/heads/main'])).toBe(t.head);
    expect(k(t.slug, 'merged')).toBe(t.head);
    expect(agentOf(t.slug)?.pane_id).toBe(t.pane);
    expect(existsSync(wt(t.slug))).toBe(true);
    expect(run(['close', 'Cherry nine'])).toBe('ok close: thread "Cherry nine"; branch cherry-nine kept; removed: draft.txt\n'
      + `note: thread "Cherry nine": panel ${t.pane} closed, worktree removed`);
    expect(k(t.slug, 'abandoned')).toBe('');
    expectClosed(t);
  });
});
