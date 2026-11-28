/**
 * Who is the coordinator, where its files live and what the project's checks catch, for the coordinator plugin's
 * tool `bin/rarog-coordinator` (`plugin/rarog/`): a copy of the conversation (another conversation, a fork, a
 * `/clear`) changes nothing, a resume renews the role, a new conversation takes it over only from a process that is
 * gone; `.rarog/` refuses symbolic links and takes over the files of `.development/watki/` once; a secret scan in
 * `.rarog/checks` sends a thread with a token back. Harness: `server/test/helpers/coordinator-plugin-harness.ts`;
 * outside the sandbox, like the other plugin tests.
 */
import { spawnSync } from 'node:child_process';
import { randomInt } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, readdirSync, symlinkSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  type Caller, type Harness, commandEntry, gitIn, humanPrompt, makeHarness, makeRepo, newId, now, stop,
} from './helpers/coordinator-plugin-harness.ts';

const h: Harness = makeHarness('kr');
afterAll(() => h.close());
// Every tool run starts node, ps and several git commands; on a loaded machine one case takes tens of seconds.
const SLOW = { timeout: 180_000 };

const R = path.join(h.root, 'r');
const COORD = newId();
const OTHER = newId();
const mainSha = (dir = R): string => gitIn(dir, ['rev-parse', 'refs/heads/main']);
/** A merged thread file of `main` for the slug and name. */
const threadText = (main: string, slug: string, name: string): string => ['---', 'format: 1', `name: ${name}`,
  `session: ${newId()}`, `branch: ${slug}`, `worktree: ${path.join(main, '.claude', 'worktrees', slug)}`,
  `base: ${mainSha(main)}`, 'checked:', `merged: ${mainSha(main)}`, '---', 'Goal: x', ''].join('\n');
let first: Caller;
let firstProc: ReturnType<Harness['session']>;

beforeAll(async () => {
  makeRepo(R, { 'app.txt': 'x\n' });
  firstProc = h.session();
  const cpid = h.fake(['--plugin-dir', 'x', '--permission-mode', 'auto']).pid ?? 0;
  first = { sid: COORD, sock: firstProc.sock, cpid };
  h.transcript(COORD, [commandEntry(now())]);
  await sleep(200);
  const claim = h.run(R, ['claim'], first).out;
  if (!claim.startsWith('ok claim:')) throw new Error(claim);
  writeFileSync(path.join(R, '.rarog', 'checks'), 'true\n');
  const start = h.run(R, ['start', '--name', 'Pear two', '--goal', 'Add the pear change'], first).out;
  if (!start.startsWith('ok start:')) throw new Error(start);
  writeFileSync(path.join(R, '.claude', 'worktrees', 'pear-two', 'p.txt'), 'p\n');
  gitIn(path.join(R, '.claude', 'worktrees', 'pear-two'), ['add', 'p.txt']);
  gitIn(path.join(R, '.claude', 'worktrees', 'pear-two'), ['commit', '-q', '-m', 'pear work']);
});

describe('copy, fork, /clear and resume', SLOW, () => {
  it('another conversation -> Merge gives the copy sentence, git unchanged', () => {
    const main = mainSha();
    const out = h.run(R, ['merge', 'Pear two'], { ...first, sid: OTHER });
    expect(out.out).toMatch(/^copy: .*This is a copy of the coordinator conversation\. Write to the coordinator\./u);
    expect(out.code).toBe(3);
    expect(mainSha()).toBe(main);
  });

  it('a fork carrying the copied command, or typing it while the original lives -> copy', () => {
    const fork = h.session();
    h.transcript(OTHER, [commandEntry('2020-01-01T00:00:00.000Z')]);
    expect(h.run(R, ['claim'], { ...first, sid: OTHER, sock: fork.sock }).out).toMatch(/^copy:/u);
    h.appendTranscript(OTHER, [commandEntry(now())]);
    expect(h.run(R, ['claim'], { ...first, sid: OTHER, sock: fork.sock }).out).toMatch(/^copy:/u);
  });

  it('/clear (a new conversation in the same process) ends the role, also after /rarog:coordinator; Merge changes nothing', () => {
    const cleared = { ...first, sid: OTHER };
    h.appendTranscript(OTHER, [commandEntry(now())]);
    expect(h.run(R, ['claim'], cleared).out).toMatch(/^copy:/u);
    const main = mainSha();
    const head = gitIn(path.join(R, '.claude', 'worktrees', 'pear-two'), ['rev-parse', 'HEAD']);
    expect(h.run(R, ['merge', 'Pear two'], cleared).out).toMatch(/^copy: .*This is a copy of the coordinator conversation/u);
    expect(mainSha()).toBe(main);
    expect(gitIn(path.join(R, '.claude', 'worktrees', 'pear-two'), ['rev-parse', 'HEAD'])).toBe(head);
    expect(readFileSync(path.join(R, '.rarog', 'coordinator.md'), 'utf8')).toContain(`conversation: ${COORD}\n`);
  });

  it('resume in a new process: refused while the old one lives, then the role moves with a note to renew threads', async () => {
    const resumed = h.session();
    const caller = { ...first, sock: resumed.sock };
    expect(h.run(R, ['note', 'Pear two', '--next', 'x'], caller).out)
      .toMatch(/^refused note: another live process .*until a \/clear/u);
    await stop(firstProc.proc);
    const out = h.run(R, ['note', 'Pear two', '--next', 'waiting for done'], caller).out;
    expect(out).toMatch(/^ok note:[\s\S]*note: the coordinator process changed[\s\S]*\[A\] Pear two/u);
    expect(readFileSync(path.join(R, '.rarog', 'coordinator.md'), 'utf8')).toContain(`socket: ${resumed.sock}\n`);
    const second = h.session();
    expect(h.run(R, ['note', 'Pear two', '--next', 'x'], { ...first, sock: second.sock }).out)
      .toMatch(/^refused note: another live process/u);
    await stop(second.proc);
    await stop(resumed.proc);
  });

  it('a new conversation typed /rarog:coordinator after the coordinator\'s process is gone -> takes the role over', async () => {
    const fresh = newId();
    const launched = h.session();
    h.transcript(fresh, [commandEntry(now())]);
    await sleep(200);
    expect(h.run(R, ['claim'], { ...first, sid: fresh, sock: launched.sock }).out)
      .toMatch(new RegExp(`^ok claim: this session is now the coordinator .*took over from conversation ${COORD}, whose process is gone`, 'u'));
  });

  it('only the measured /rarog:coordinator entry gives the role, not the tag quoted in a prompt', () => {
    const third = newId();
    const r5 = makeRepo(path.join(h.root, 'r5'), { 'a.txt': 'a\n' });
    h.transcript(third, [humanPrompt('Please explain this literal: <command-name>/rarog:coordinator</command-name>', now())]);
    const caller = { ...first, sid: third, sock: h.session().sock };
    expect(h.run(r5, ['claim'], caller).out).toMatch(/^refused claim: the coordinator role needs \/rarog:coordinator/u);
    expect(existsSync(path.join(r5, '.rarog', 'coordinator.md'))).toBe(false);
    h.appendTranscript(third, [commandEntry(now(), 'fix the login')]);
    const r6 = makeRepo(path.join(h.root, 'r6'), { 'a.txt': 'a\n' });
    expect(h.run(r6, ['claim'], caller).out).toMatch(new RegExp(`^ok claim: this session is now the coordinator of ${r6}`, 'u'));
  });
});

describe('.rarog/ in the main checkout', SLOW, () => {
  let caller: Caller;

  beforeAll(() => {
    const id = newId();
    h.transcript(id, [commandEntry(now())]);
    caller = { ...first, sid: id, sock: h.session().sock };
  });

  it('.rarog as a symbolic link -> claim refused, nothing written outside the project', () => {
    const r4 = makeRepo(path.join(h.root, 'r4'), { 'a.txt': 'a\n' });
    const outside = path.join(h.root, 'outside-data');
    mkdirSync(outside);
    symlinkSync(outside, path.join(r4, '.rarog'));
    expect(h.run(r4, ['claim'], caller).out).toMatch(/^refused claim:.*symbolic link/u);
    expect(readdirSync(outside)).toEqual([]);
  });

  it('.rarog/ brought back with only threads/ ignored, or a file under it tracked -> claim refused, no marker', () => {
    const rp = makeRepo(path.join(h.root, 'rp'), { '.gitignore': '!/.rarog/\n/.rarog/threads/\n' });
    expect(h.run(rp, ['claim'], caller).out).toMatch(/^refused claim: .*\.rarog is not ignored by git/u);
    expect(existsSync(path.join(rp, '.rarog', 'coordinator.md'))).toBe(false);
    const rt = makeRepo(path.join(h.root, 'rt'), { '.rarog/checks': 'true\n', 'a.txt': 'a\n' });
    expect(h.run(rt, ['claim'], caller).out).toMatch(/^refused claim: files in .*\.rarog are tracked by git: \.rarog\/checks/u);
    expect(existsSync(path.join(rt, '.rarog', 'coordinator.md'))).toBe(false);
  });

  it('.claude as a symbolic link -> start refused; a thread file whose worktree runs through a link -> damaged', () => {
    const r7 = makeRepo(path.join(h.root, 'r7'), { 'a.txt': 'a\n' });
    expect(h.run(r7, ['claim'], caller).out).toMatch(/^ok claim:/u);
    const outside = path.join(h.root, 'outside-claude');
    mkdirSync(outside);
    symlinkSync(outside, path.join(r7, '.claude'));
    expect(h.run(r7, ['start', '--name', 'Lime', '--goal', 'Add the lime file'], caller).out)
      .toMatch(/^refused start:.*symbolic link/u);
    expect(existsSync(path.join(outside, 'worktrees'))).toBe(false);
    mkdirSync(path.join(r7, '.rarog', 'threads'), { recursive: true });
    writeFileSync(path.join(r7, '.rarog', 'threads', 'mu.md'), ['---', 'format: 1', 'name: Mu', `session: ${newId()}`,
      'branch: mu', `worktree: ${path.join(r7, '.claude', 'worktrees', 'mu')}`, `base: ${mainSha(r7)}`, '---',
      'Goal: x', ''].join('\n'));
    expect(h.run(r7, ['status'], caller).out).toMatch(/^refused status: damaged thread files.*mu\.md.*symbolic link/u);
  });

  it('the first claim moves the files of .development/watki/ into .rarog/ once, unknown files stay', () => {
    const rm = makeRepo(path.join(h.root, 'rm'), { '.gitignore': '.development/\n' });
    const old = path.join(rm, '.development', 'watki');
    mkdirSync(old, { recursive: true });
    writeFileSync(path.join(old, 'coordinator.md'), ['---', 'format: 1', `conversation: ${caller.sid}`,
      `socket: ${caller.sock}`, `since: ${now()}`, 'mode: auto', 'model:', '---', ''].join('\n'));
    writeFileSync(path.join(old, 'checks'), 'true\n');
    writeFileSync(path.join(old, 'init'), 'true\n');
    const session = newId();
    writeFileSync(path.join(old, 'fig-four.md'), ['---', 'format: 1', 'name: Fig four', `session: ${session}`,
      'branch: fig-four', `worktree: ${path.join(rm, '.claude', 'worktrees', 'fig-four')}`, `base: ${mainSha(rm)}`,
      'checked:', `merged: ${mainSha(rm)}`, '---', 'Goal: x', ''].join('\n'));
    writeFileSync(path.join(old, 'fig-four.red'), `${mainSha(rm)}\n`);
    writeFileSync(path.join(old, 'notes.txt'), 'kept\n');
    const out = h.run(rm, ['claim'], caller).out;
    expect(out).toMatch(/^ok claim: this session is the coordinator/u);
    expect(out).toMatch(/note: moved 5 file\(s\) from .*\.development\/watki to .*\.rarog; left in .*: notes\.txt/u);
    for (const file of ['coordinator.md', 'checks', 'init', 'threads/fig-four.md', 'threads/fig-four.red']) {
      expect(existsSync(path.join(rm, '.rarog', file)), file).toBe(true);
    }
    expect(readdirSync(old)).toEqual(['notes.txt']);
    expect(h.run(rm, ['status'], caller).out).toMatch(/thread "\[A\] Fig four" slug=fig-four state=merged/u);
    writeFileSync(path.join(old, 'draft.txt'), 'x\n');
    expect(h.run(rm, ['claim'], caller).out).not.toContain('moved');
    expect(existsSync(path.join(old, 'draft.txt'))).toBe(true);
  });

  it('a move cut short (checks already in .rarog/) -> the next claim moves the rest', () => {
    const ri = makeRepo(path.join(h.root, 'ri'), { '.gitignore': '.development/\n' });
    const old = path.join(ri, '.development', 'watki');
    mkdirSync(old, { recursive: true });
    mkdirSync(path.join(ri, '.rarog'));
    writeFileSync(path.join(ri, '.rarog', 'checks'), 'true\n');
    writeFileSync(path.join(old, 'init'), 'true\n');
    writeFileSync(path.join(old, 'fig-five.md'), threadText(ri, 'fig-five', 'Fig five'));
    const out = h.run(ri, ['claim'], caller).out;
    expect(out).toMatch(/^ok claim:/u);
    expect(out).toMatch(/note: moved 2 file\(s\) from .*\.development\/watki to .*\.rarog; .*watki removed/u);
    for (const file of ['checks', 'init', 'threads/fig-five.md']) expect(existsSync(path.join(ri, '.rarog', file)), file).toBe(true);
    expect(existsSync(old)).toBe(false);
  });

  it('the same file in .development/watki/ and in .rarog/ -> claim refused naming it, nothing moved', () => {
    const rc = makeRepo(path.join(h.root, 'rc'), { '.gitignore': '.development/\n' });
    const old = path.join(rc, '.development', 'watki');
    mkdirSync(path.join(rc, '.rarog', 'threads'), { recursive: true });
    mkdirSync(old, { recursive: true });
    writeFileSync(path.join(rc, '.rarog', 'checks'), 'new\n');
    writeFileSync(path.join(old, 'checks'), 'old\n');
    writeFileSync(path.join(old, 'init'), 'true\n');
    writeFileSync(path.join(rc, '.rarog', 'threads', 'fig-six.md'), threadText(rc, 'fig-six', 'Fig six'));
    writeFileSync(path.join(old, 'fig-six.md'), threadText(rc, 'fig-six', 'Fig six'));
    expect(h.run(rc, ['claim'], caller).out).toMatch(/^refused claim: .*watki cannot move .*: checks \(.*\), fig-six\.md \(/u);
    expect(readFileSync(path.join(rc, '.rarog', 'checks'), 'utf8')).toBe('new\n');
    expect(readFileSync(path.join(old, 'checks'), 'utf8')).toBe('old\n');
    expect(readdirSync(old).sort()).toEqual(['checks', 'fig-six.md', 'init']);
    expect(existsSync(path.join(rc, '.rarog', 'init'))).toBe(false);
    expect(existsSync(path.join(rc, '.rarog', 'coordinator.md'))).toBe(false);
  });

  it('a lock left in .development/watki/ -> claim refused, nothing moved', () => {
    const rl = makeRepo(path.join(h.root, 'rl'), { 'a.txt': 'a\n' });
    const old = path.join(rl, '.development', 'watki');
    mkdirSync(path.join(old, '.lock'), { recursive: true });
    writeFileSync(path.join(old, 'checks'), 'true\n');
    expect(h.run(rl, ['claim'], caller).out).toMatch(/^refused claim: .*\.lock exists/u);
    expect(existsSync(path.join(old, 'checks'))).toBe(true);
    expect(existsSync(path.join(rl, '.rarog', 'checks'))).toBe(false);
  });
});

const hasGitleaks = spawnSync('gitleaks', ['version'], { encoding: 'utf8' }).status === 0;

/** The secret-scan lines the skill's role procedure proposes for .rarog/checks, from the plugin copy the tool runs. */
const proposedScan = (): string[] => readFileSync(path.join(h.plugin, 'skills', 'coordinator', 'role.md'), 'utf8')
  .split('\n').map((line) => line.trim()).filter((line) => line.startsWith('gitleaks '));

/** A token in the format of gitleaks' github-pat rule, drawn anew each run (no letters that make stopwords). */
function syntheticToken(): string {
  const alphabet = 'QXZJKWqxzjkw0123456789';
  return `ghp_${Array.from({ length: 36 }, () => alphabet[randomInt(alphabet.length)]).join('')}`;
}

/**
 * A project with .gitleaks.toml whose checks are `checks`, claimed by a new coordinator, with the started thread
 * `thread` (one name per case: the herdr stand-in is shared by every project of this file).
 */
function scanProject(name: string, thread: string, checks: string): { caller: Caller; repo: string; dir: string } {
  const repo = makeRepo(path.join(h.root, name), { '.gitleaks.toml': '[extend]\nuseDefault = true\n', 'a.txt': 'a\n' });
  const id = newId();
  h.transcript(id, [commandEntry(now())]);
  const caller = { ...first, sid: id, sock: h.session().sock };
  expect(h.run(repo, ['claim'], caller).out).toMatch(/^ok claim:/u);
  writeFileSync(path.join(repo, '.rarog', 'checks'), checks);
  expect(h.run(repo, ['start', '--name', thread, '--goal', 'Add a config file'], caller).out).toMatch(/^ok start:/u);
  return { caller, repo, dir: path.join(repo, '.claude', 'worktrees', thread.toLowerCase().replace(/ /gu, '-')) };
}

describe('a secret scan in .rarog/checks', SLOW, () => {
  it('status: .gitleaks.toml in the project and no check line running gitleaks -> secret scan MISSING', () => {
    const rg = makeRepo(path.join(h.root, 'rg'), { '.gitleaks.toml': '[extend]\nuseDefault = true\n' });
    const id = newId();
    h.transcript(id, [commandEntry(now())]);
    const caller = { ...first, sid: id, sock: h.session().sock };
    expect(h.run(rg, ['claim'], caller).out).toMatch(/^ok claim:/u);
    expect(h.run(rg, ['status'], caller).out).toMatch(/; checks MISSING; secret scan MISSING \(/u);
    const checks = path.join(rg, '.rarog', 'checks');
    writeFileSync(checks, 'true\n# gitleaks dir . -c .gitleaks.toml\n');
    expect(h.run(rg, ['status'], caller).out).toMatch(/; checks 1 command\(s\); secret scan MISSING \(/u);
    writeFileSync(checks, 'true\ngitleaks dir . -c .gitleaks.toml --redact\n');
    expect(h.run(rg, ['status'], caller).out).not.toContain('secret scan');
    expect(h.run(R, ['status'], caller).out).not.toContain('secret scan');
  });

  it.skipIf(!hasGitleaks)('a committed token -> failed check naming the scan; clean passes (requires gitleaks)', () => {
    const scan = proposedScan();
    expect(scan.length).toBeGreaterThan(0);
    const { caller, repo, dir } = scanProject('rs', 'Token file', `${scan.join('\n')}\n`);
    writeFileSync(path.join(dir, 'config.txt'), 'name = demo\n');
    gitIn(dir, ['add', 'config.txt']);
    gitIn(dir, ['commit', '-q', '-m', 'config']);
    expect(h.run(repo, ['check', 'Token file'], caller).out).toMatch(/^ok check: thread "\[A\] Token file" checked=/u);
    writeFileSync(path.join(dir, 'config.txt'), `name = demo\ntoken = ${syntheticToken()}\n`);
    gitIn(dir, ['commit', '-q', '-am', 'token']);
    const out = h.run(repo, ['check', 'Token file'], caller).out;
    expect(out.startsWith(`failed check: check \`${scan[0] ?? ''}\` failed`), out).toBe(true);
    expect(out).toContain('nothing reached main');
    expect(out).not.toMatch(/ghp_[0-9A-Za-z]{36}/u);
  });

  it.skipIf(!hasGitleaks)('a token committed, then removed -> failed check naming the history scan (requires gitleaks)', () => {
    const history = proposedScan().find((line) => line.startsWith('gitleaks git ')) ?? '';
    expect(history).toContain('--redact');
    const { caller, repo, dir } = scanProject('rh', 'Token gone', `${proposedScan().join('\n')}\n`);
    writeFileSync(path.join(dir, 'config.txt'), `name = demo\ntoken = ${syntheticToken()}\n`);
    gitIn(dir, ['add', 'config.txt']);
    gitIn(dir, ['commit', '-q', '-m', 'token']);
    writeFileSync(path.join(dir, 'config.txt'), 'name = demo\n');
    gitIn(dir, ['commit', '-q', '-am', 'no token']);
    const out = h.run(repo, ['check', 'Token gone'], caller).out;
    expect(out.startsWith(`failed check: check \`${history}\` failed`), out).toBe(true);
    expect(out).toContain('nothing reached main');
    expect(out).not.toMatch(/ghp_[0-9A-Za-z]{36}/u);
  });
});
