/**
 * The closed threads of a project (`server/src/coordination/closed-threads.ts`) and their route
 * `GET /api/sessions/:id/closed-threads`: which threads, in which order, the artifacts of each conversation file read
 * at its exact address, the kept reads, the archive the overlay's project reads feed and the route falls back on, and
 * the device check after the read. A synthetic project, conversation store and git runner stand in the run's
 * temporary directory.
 */
import { execFileSync } from 'node:child_process';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import {
  appendFile, chmod, copyFile, mkdir, mkdtemp, open, readFile, realpath, rm, stat, unlink, utimes, writeFile,
} from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { PROTOCOL_VERSION } from '@rarog/shared';
import { closedThreadsResponseSchema } from '@rarog/shared/rest';
import type { ClosedThreadsResponse } from '@rarog/shared/rest';
import { createClosedThreads, wireClosedThreadsArchive } from '../src/bootstrap/coordination.ts';
import { createPrStatus } from '../src/bootstrap/pr-status.ts';
import { projectSlug } from '../src/cli-store.ts';
import { loadConfig } from '../src/config.ts';
import {
  CLOSED_THREAD_PRS_IDLE_MS, type ClosedThreadPullRequestsOptions, createClosedThreadPullRequests,
} from '../src/coordination/closed-thread-prs.ts';
import {
  ClosedThreads, type ClosedThreadsOptions, type ClosedThreadsSessionPort, type TranscriptIo,
} from '../src/coordination/closed-threads.ts';
import { CLOSED_THREADS_ARCHIVE_FILENAME, ClosedThreadsArchiveFile } from '../src/coordination/closed-threads-archive.ts';
import { openCoordinatorRegistry } from '../src/coordination/registry.ts';
import { SessionCoordination } from '../src/coordination/summary.ts';
import { readProjectThreads } from '../src/coordination/thread-file.ts';
import { systemScheduler } from '../src/drivers/runtime.ts';
import type { WorkAreaDisk } from '../src/folder-gate/disk.ts';
import type { GitArgsRunner } from '../src/git-status.ts';
import { createPullRequestFilesReader } from '../src/herdr/background/index.ts';
import type { PullRequestFilesReader } from '../src/herdr/background/index.ts';
import { NEW_URL_DELAY_MS, createFixedPrStateSource, createPrStatusTracker } from '../src/pr-status/index.ts';
import type { PrReadResult, PrStateSource, PrStatusTracker } from '../src/pr-status/index.ts';
import { createRouter } from '../src/router.ts';
import type { BranchDiffPort } from '../src/sessions/branch-diff.ts';
import { Session } from '../src/sessions/session.ts';
import { SseHub } from '../src/sse.ts';
import { FakeManager, makeSummary } from './fake-manager.ts';
import {
  artifactGoneLine, artifactPublishedLine, lineTime, pullRequestLinkLine, turnLines, userLine,
} from './helpers/plik-rozmowy.ts';
import { createTestDevice } from './helpers/urzadzenie.ts';

let root = '';
let projects = 0;

const SHA_BASE = 'b'.repeat(40);
const art = (id: string): string => `https://claude.ai/artifact/${id}`;

interface ThreadSpec {
  readonly slug: string;
  readonly name: string;
  readonly session: string;
  readonly merged?: string;
  readonly abandoned?: string;
}

/** A session UUID from a number. */
const uuid = (n: number): string => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
/** A merged commit SHA from a number. */
const sha = (n: number): string => n.toString(16).padStart(40, 'c');

interface Project {
  readonly main: string;
  readonly store: string;
  /** Writes the thread file. */
  thread(spec: ThreadSpec): Promise<void>;
  /**
   * Writes the conversation file of a thread's session under the store directory of `storeOf` (its own worktree),
   * starting with an entry whose `cwd` is `cwd` (its own worktree; `null` = no entry with a `cwd`).
   */
  conversation(spec: ThreadSpec, text: string, opts?: { storeOf?: string; cwd?: string | null }): Promise<string>;
  worktree(slug: string): string;
}

/** The opening entry of a conversation, with the directory Claude Code ran in. */
const cwdLine = (cwd: string): string => userLine('start', 0, { cwd });

async function project(opts: { main?: string; store?: string } = {}): Promise<Project> {
  projects += 1;
  const base = join(root, `p${String(projects)}`);
  const main = opts.main ?? join(base, 'atlas');
  const store = opts.store ?? join(base, 'store');
  await mkdir(join(main, '.rarog', 'threads'), { recursive: true });
  await mkdir(store, { recursive: true });
  const worktree = (slug: string): string => join(main, '.claude', 'worktrees', slug);
  return {
    main, store, worktree,
    async thread(spec) {
      const text = [
        '---', 'format: 1', `name: ${spec.name}`, `session: ${spec.session}`, `branch: ${spec.slug}`,
        `worktree: ${worktree(spec.slug)}`, `base: ${SHA_BASE}`, 'checked:', `merged: ${spec.merged ?? ''}`,
        ...(spec.abandoned === undefined ? [] : [`abandoned: ${spec.abandoned}`]), '---', '',
      ].join('\n');
      await writeFile(join(main, '.rarog', 'threads', `${spec.slug}.md`), text);
    },
    async conversation(spec, text, opts = {}) {
      const dir = join(store, projectSlug(opts.storeOf ?? worktree(spec.slug)));
      await mkdir(dir, { recursive: true });
      const file = join(dir, `${spec.session}.jsonl`);
      const cwd = opts.cwd === undefined ? worktree(spec.slug) : opts.cwd;
      await writeFile(file, (cwd === null ? '' : cwdLine(cwd)) + text);
      return file;
    },
  };
}

/** A git runner that answers `log -1 --format=%cI <sha>` from `times` and counts its calls. */
function gitTimes(times: Readonly<Record<string, string>>): { run: GitArgsRunner; calls: () => number } {
  let calls = 0;
  const run: GitArgsRunner = (command) => {
    calls += 1;
    const asked = command.rest.find((arg) => /^[0-9a-f]{40}$/u.test(arg)) ?? '';
    const time = times[asked];
    return Promise.resolve(time === undefined ? { ok: false, stdout: '' } : { ok: true, stdout: `${time}\n` });
  };
  return { run, calls: () => calls };
}

/**
 * File I/O that counts opens of conversation files, and the most files open at once, and can hold an open until
 * released.
 */
function countedIo(): TranscriptIo & {
  opens: () => number;
  stats: () => number;
  mostOpen: () => number;
  hold: () => { reached: Promise<void>; release: () => void };
} {
  let opens = 0;
  let stats = 0;
  let live = 0;
  let most = 0;
  let gate: { reached: () => void; wait: Promise<void> } | null = null;
  return {
    async stat(file) {
      stats += 1;
      try {
        const found = await stat(file);
        return found.isFile() ? { size: found.size, mtimeMs: found.mtimeMs } : null;
      } catch {
        return null;
      }
    },
    async open(file) {
      opens += 1;
      live += 1;
      most = Math.max(most, live);
      if (gate !== null) {
        gate.reached();
        await gate.wait;
      }
      const handle = await open(file, 'r');
      return {
        read: (buffer, offset, length, position) => handle.read(buffer, offset, length, position),
        close: async () => { live -= 1; await handle.close(); },
      };
    },
    opens: () => opens,
    stats: () => stats,
    mostOpen: () => most,
    hold: () => {
      let reached = (): void => {};
      let release = (): void => {};
      const reachedP = new Promise<void>((resolve) => { reached = resolve; });
      const wait = new Promise<void>((resolve) => { release = resolve; });
      gate = { reached, wait };
      return { reached: reachedP, release: () => { gate = null; release(); } };
    },
  };
}

function portFor(cwd: string, run: GitArgsRunner, opts: { demo?: boolean; roots?: readonly string[]; disk?: WorkAreaDisk } = {}):
ClosedThreadsSessionPort {
  return {
    require: (id) => {
      if (id !== 't') throw Object.assign(new Error('no session'), { code: 'NOT_FOUND' });
      return { cwd };
    },
    config: { demo: opts.demo ?? false },
    run, roots: opts.roots ?? [root], home: root,
    ...(opts.disk === undefined ? {} : { disk: opts.disk }),
  };
}

const reader = (p: Project, opts: Partial<ClosedThreadsOptions> = {}): ClosedThreads =>
  new ClosedThreads({ storeRoot: p.store, ...opts });

beforeAll(async () => {
  root = await realpath(await mkdtemp(join(tmpdir(), 'rarog-closed-threads-')));
});

afterAll(async () => {
  await rm(root, { recursive: true, force: true });
});

describe('closed threads of a project', () => {
  it('a merged thread with 2 artifacts -> merged, newest artifact first, closedAt from the merged commit', async () => {
    const p = await project();
    const spec = { slug: 'widgets', name: 'Widgets', session: uuid(1), merged: sha(1) };
    await p.thread(spec);
    await p.conversation(spec, turnLines(1, 1) + artifactPublishedLine(art('Alpha01'), 'Mockups', 2)
      + artifactPublishedLine(art('Beta02'), 'Design', 5) + turnLines(2, 6));
    const git = gitTimes({ [sha(1)]: '2026-11-20T12:30:00+01:00' });
    const answer = await reader(p).forSession('t', portFor(p.main, git.run));
    expect(closedThreadsResponseSchema.parse(answer)).toEqual(answer);
    expect(answer).toEqual({
      threads: [{
        name: 'Widgets', state: 'merged', closedAt: '2026-11-20T11:30:00.000Z', history: 'full', pullRequests: [],
        artifacts: [
          { url: art('Beta02'), title: 'Design', publishedAt: '2026-11-20T10:05:00.000Z' },
          { url: art('Alpha01'), title: 'Mockups', publishedAt: '2026-11-20T10:02:00.000Z' },
        ],
      }],
    });
  });

  it('an artifact removed on claude.ai ("artifact not found") -> gone: true', async () => {
    const p = await project();
    const spec = { slug: 'notes', name: 'Notes', session: uuid(2), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Gamma03'), 'Report', 1) + artifactGoneLine(art('Gamma03'), 'Report', 4));
    const answer = await reader(p).forProject(p.main, { run: gitTimes({}).run });
    expect(answer.threads[0]?.artifacts).toEqual([
      { url: art('Gamma03'), title: 'Report', publishedAt: '2026-11-20T10:01:00.000Z', gone: true },
    ]);
  });

  it('an abandoned thread -> closedAt is its abandoned time; a note written after the close keeps the order', async () => {
    const p = await project();
    const older = { slug: 'old', name: 'Old', session: uuid(3), abandoned: '2026-11-19T08:00:00.000Z' };
    const newer = { slug: 'new', name: 'New', session: uuid(4), merged: sha(4) };
    await p.thread(older);
    await p.thread(newer);
    const git = gitTimes({ [sha(4)]: '2026-11-20T08:00:00Z' });
    const ids = (a: ClosedThreadsResponse): (string | undefined)[][] => a.threads.map((t) => [t.name, t.closedAt]);
    const r = reader(p);
    expect(ids(await r.forProject(p.main, { run: git.run }))).toEqual([
      ['New', '2026-11-20T08:00:00.000Z'], ['Old', '2026-11-19T08:00:00.000Z'],
    ]);
    // `note` rewrites the file of the older thread after its close: a newer file time is no newer close.
    await p.thread(older);
    const later = new Date('2026-11-25T00:00:00Z');
    await utimes(join(p.main, '.rarog', 'threads', 'old.md'), later, later);
    expect(ids(await r.forProject(p.main, { run: git.run }))).toEqual([
      ['New', '2026-11-20T08:00:00.000Z'], ['Old', '2026-11-19T08:00:00.000Z'],
    ]);
    expect(git.calls()).toBe(1);
  });

  it('an open thread is not listed', async () => {
    const p = await project();
    await p.thread({ slug: 'live', name: 'Live', session: uuid(5) });
    await p.thread({ slug: 'done', name: 'Done', session: uuid(6), abandoned: '2026-11-20T09:00:00.000Z' });
    const answer = await reader(p).forProject(p.main, { run: gitTimes({}).run });
    expect(answer.threads.map((t) => t.name)).toEqual(['Done']);
  });

  it('no conversation file -> history none and empty lists, the other threads stay; a failed git read -> no closedAt', async () => {
    const p = await project();
    const lost = { slug: 'lost', name: 'Lost', session: uuid(7), merged: sha(7) };
    const kept = { slug: 'kept', name: 'Kept', session: uuid(8), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(lost);
    await p.thread(kept);
    await p.conversation(kept, artifactPublishedLine(art('Delta04'), 'Plan', 1));
    const answer = await reader(p).forProject(p.main, { run: gitTimes({}).run });
    expect(answer.threads).toEqual([
      {
        name: 'Kept', state: 'abandoned', closedAt: '2026-11-20T09:00:00.000Z', history: 'full', pullRequests: [],
        artifacts: [{ url: art('Delta04'), title: 'Plan', publishedAt: '2026-11-20T10:01:00.000Z' }],
      },
      { name: 'Lost', state: 'merged', history: 'none', artifacts: [], pullRequests: [] },
    ]);
  });

  it('the session file only under the store directory of another project -> history none', async () => {
    const p = await project();
    const spec = { slug: 'moved', name: 'Moved', session: uuid(9), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Eps05'), 'Elsewhere', 1), { storeOf: join(root, 'demo') });
    const answer = await reader(p).forProject(p.main, { run: gitTimes({}).run });
    expect(answer.threads[0]).toMatchObject({ name: 'Moved', history: 'none', artifacts: [] });
  });

  it('a store directory name over 200 characters -> history none, without a read', async () => {
    const p = await project();
    const slug = `a${'b'.repeat(39)}`;
    const deep = join(root, 'd'.repeat(120), 'e'.repeat(80));
    await mkdir(join(deep, '.rarog', 'threads'), { recursive: true });
    const spec = { slug, name: 'Deep', session: uuid(10), abandoned: '2026-11-20T09:00:00.000Z' };
    const worktree = join(deep, '.claude', 'worktrees', slug);
    await writeFile(join(deep, '.rarog', 'threads', `${slug}.md`), [
      '---', 'format: 1', 'name: Deep', `session: ${spec.session}`, `branch: ${slug}`, `worktree: ${worktree}`,
      `base: ${SHA_BASE}`, 'checked:', 'merged:', `abandoned: ${spec.abandoned}`, '---', '',
    ].join('\n'));
    expect(projectSlug(worktree).length).toBeGreaterThan(200);
    const io = countedIo();
    const answer = await reader(p, { io }).forProject(deep, { run: gitTimes({}).run });
    expect(answer.threads[0]).toMatchObject({ name: 'Deep', history: 'none', artifacts: [] });
    expect(io.opens()).toBe(0);
  });

  it('a read cut short (file over the read ceiling) -> history partial, empty lists', async () => {
    const p = await project();
    const spec = { slug: 'huge', name: 'Huge', session: uuid(11), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Zeta06'), 'Big', 1));
    const answer = await reader(p, { scanMaxBytes: 16 }).forProject(p.main, { run: gitTimes({}).run });
    expect(answer.threads[0]).toMatchObject({ history: 'partial', artifacts: [] });
  });

  it('25 closed threads -> the 20 newest', async () => {
    const p = await project();
    for (let i = 0; i < 25; i += 1) {
      await p.thread({
        slug: `t${String(i)}`, name: `T${String(i)}`, session: uuid(100 + i),
        abandoned: new Date(Date.UTC(2026, 10, 1 + i)).toISOString(),
      });
    }
    const answer = await reader(p).forProject(p.main, { run: gitTimes({}).run });
    expect(answer.threads.map((t) => t.name)).toEqual(Array.from({ length: 20 }, (_, i) => `T${String(24 - i)}`));
  });

  it('a second request without a change to the file reads nothing again; a changed file is read again', async () => {
    const p = await project();
    const spec = { slug: 'kept', name: 'Kept', session: uuid(12), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    const file = await p.conversation(spec, artifactPublishedLine(art('Eta07'), 'One', 1));
    const io = countedIo();
    const r = reader(p, { io });
    await r.forProject(p.main, { run: gitTimes({}).run });
    const again = await r.forProject(p.main, { run: gitTimes({}).run });
    expect(io.opens()).toBe(1);
    expect(again.threads[0]?.artifacts.map((a) => a.title)).toEqual(['One']);
    await writeFile(file, cwdLine(p.worktree('kept')) + artifactPublishedLine(art('Eta07'), 'One', 1)
      + artifactPublishedLine(art('Theta08'), 'Two', 3));
    const grown = await r.forProject(p.main, { run: gitTimes({}).run });
    expect(io.opens()).toBe(2);
    expect(grown.threads[0]?.artifacts.map((a) => a.title)).toEqual(['Two', 'One']);
  });

  it('two requests at once -> one read of the file, the same answer', async () => {
    const p = await project();
    const spec = { slug: 'both', name: 'Both', session: uuid(13), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Iota09'), 'Shared', 1));
    const io = countedIo();
    const hold = io.hold();
    const r = reader(p, { io });
    const first = r.forProject(p.main, { run: gitTimes({}).run });
    await hold.reached;
    const second = r.forProject(p.main, { run: gitTimes({}).run });
    hold.release();
    const [a, b] = await Promise.all([first, second]);
    expect(io.opens()).toBe(1);
    expect(b).toEqual(a);
    expect(a.threads[0]?.artifacts.map((x) => x.title)).toEqual(['Shared']);
  });

  it('a file that changes during a read -> the next request waits for it and reads again, never two at once', async () => {
    const p = await project();
    const spec = { slug: 'busy', name: 'Busy', session: uuid(16), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    const file = await p.conversation(spec, artifactPublishedLine(art('Mu12'), 'Before', 1));
    const io = countedIo();
    const hold = io.hold();
    const r = reader(p, { io });
    const first = r.forProject(p.main, { run: gitTimes({}).run });
    await hold.reached;
    await appendFile(file, artifactPublishedLine(art('Nu13'), 'After', 5));
    const second = r.forProject(p.main, { run: gitTimes({}).run });
    // Release the first read only once the second request has looked at the changed file and had time to open it.
    for (let i = 0; i < 200 && io.stats() < 2; i += 1) await new Promise((resolve) => setTimeout(resolve, 5));
    await new Promise((resolve) => setTimeout(resolve, 50));
    hold.release();
    const [a, b] = await Promise.all([first, second]);
    expect(io.mostOpen()).toBe(1);
    expect(io.opens()).toBe(2);
    expect(a.threads[0]?.artifacts.map((x) => x.title)).toEqual(['Before']);
    expect(b.threads[0]?.artifacts.map((x) => x.title)).toEqual(['After', 'Before']);
    const third = await r.forProject(p.main, { run: gitTimes({}).run });
    expect(io.opens()).toBe(2);
    expect(third).toEqual(b);
  });

  it('a conversation with no entry that names a directory -> history none', async () => {
    const p = await project();
    const spec = { slug: 'blind', name: 'Blind', session: uuid(17), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Xi14'), 'Unproven', 1), { cwd: null });
    const answer = await reader(p).forProject(p.main, { run: gitTimes({}).run });
    expect(answer.threads[0]).toMatchObject({ name: 'Blind', history: 'none', artifacts: [] });
  });

  it('a session id whose file under the same store name belongs to a project outside the work area -> none', async () => {
    // `/…/in/atlas` and `/…/in-atlas` give the same store directory name, so their thread worktrees share it.
    const base = join(root, 'same-slug');
    const store = join(base, 'store');
    const inside = await project({ main: join(base, 'in', 'atlas'), store });
    const outside = await project({ main: join(base, 'in-atlas'), store });
    expect(projectSlug(inside.worktree('x'))).toBe(projectSlug(outside.worktree('x')));
    const theirs = { slug: 'x', name: 'Theirs', session: uuid(18), abandoned: '2026-11-20T09:00:00.000Z' };
    await outside.thread(theirs);
    await outside.conversation(theirs, artifactPublishedLine(art('Omicron15'), 'Private page', 1));
    await inside.thread({ ...theirs, name: 'Mine' });
    const io = countedIo();
    const r = reader(inside, { io });
    // The rightful project reads the file first, so the next answer comes from the kept read.
    const own = await r.forProject(outside.main, { run: gitTimes({}).run });
    expect(own.threads[0]).toMatchObject({ name: 'Theirs', history: 'full' });
    const answer = await r.forSession('t', portFor(inside.main, gitTimes({}).run, { roots: [join(base, 'in')] }));
    expect(answer.threads).toEqual([
      { name: 'Mine', state: 'abandoned', closedAt: theirs.abandoned, history: 'none', artifacts: [], pullRequests: [] },
    ]);
    expect(io.opens()).toBe(1);
    // A reader that sees the borrowed id first never reads the artifacts for it.
    const fresh = reader(inside);
    const first = await fresh.forSession('t', portFor(inside.main, gitTimes({}).run, { roots: [join(base, 'in')] }));
    expect(first.threads[0]).toMatchObject({ history: 'none', artifacts: [] });
  });

  it('a main checkout outside the work area -> no threads', async () => {
    const p = await project();
    await p.thread({ slug: 'far', name: 'Far', session: uuid(14), abandoned: '2026-11-20T09:00:00.000Z' });
    const answer = await reader(p).forSession('t', portFor(p.main, gitTimes({}).run, { roots: [join(root, 'elsewhere')] }));
    expect(answer).toEqual({ threads: [] });
  });

  it('a worktree session counts for its main checkout', async () => {
    const p = await project();
    await p.thread({ slug: 'mine', name: 'Mine', session: uuid(15), abandoned: '2026-11-20T09:00:00.000Z' });
    const env = { PATH: process.env['PATH'] ?? '', HOME: root, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1' };
    const git = (cwd: string, ...args: string[]): void => {
      execFileSync('git', ['-c', 'user.name=R', '-c', 'user.email=r@example.com', '-c', 'commit.gpgsign=false',
        '-c', 'init.defaultBranch=main', ...args], { cwd, env, stdio: 'ignore' });
    };
    await writeFile(join(p.main, 'keep.txt'), 'x\n');
    git(p.main, 'init', '-q');
    git(p.main, 'add', 'keep.txt');
    git(p.main, 'commit', '-qm', 'Start');
    const live = p.worktree('live');
    git(p.main, 'worktree', 'add', '-q', '-b', 'live', live);
    const answer = await reader(p).forSession('t', portFor(live, gitTimes({}).run));
    expect(answer.threads.map((t) => t.name)).toEqual(['Mine']);
  });

  it('demo -> no threads, and no disk read at all', async () => {
    const p = await project();
    let calls = 0;
    const disk: WorkAreaDisk = {
      sync: () => { calls += 1; throw new Error('no disk in the demo'); },
      call: () => { calls += 1; return Promise.reject(new Error('no disk in the demo')); },
    };
    const io: TranscriptIo = { stat: () => { calls += 1; return Promise.resolve(null); } };
    const answer = await reader(p, { io }).forSession('t', portFor(p.main, gitTimes({}).run, { demo: true, disk }));
    expect(answer).toEqual({ threads: [] });
    expect(calls).toBe(0);
  });
});

describe('the archive of closed threads', () => {
  let data = 0;
  /** A fresh data directory per case. */
  async function dataDir(): Promise<string> {
    data += 1;
    const dir = join(root, `archive${String(data)}`);
    await mkdir(dir, { recursive: true });
    return dir;
  }

  /** The archived threads of `main` as the file holds them. */
  async function archived(dir: string, main: string): Promise<Record<string, unknown>[]> {
    const text = await readFile(join(dir, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8').catch(() => '{"projects":[]}');
    const body = JSON.parse(text) as { projects: { main: string; threads: Record<string, unknown>[] }[] };
    return body.projects.find((project) => project.main === main)?.threads ?? [];
  }

  /** A reader with an archive on `dir`, as a server start builds it; a second call is the next start. */
  const started = (p: Project, dir: string, opts: Partial<ClosedThreadsOptions> = {}): ClosedThreads => new ClosedThreads({
    storeRoot: p.store, archive: new ClosedThreadsArchiveFile({ dataDir: dir, log: () => {} }), ...opts,
  });

  /** The summary overlay with no coordinator and a stand-in watcher, wired to an archive on `dir` as at start. */
  function overlay(p: Project, dir: string, run: GitArgsRunner): {
    coordination: SessionCoordination;
    archive: ClosedThreadsArchiveFile;
    readAtStart: (projects: Iterable<string>) => void;
    watcherEvent: (main: string) => void;
    summary: () => void;
  } {
    let onChange: (main: string) => void = () => undefined;
    const coordination = new SessionCoordination({
      registry: openCoordinatorRegistry({ dataDir: dir, log: () => undefined }), roots: [root], home: root, run,
      watcher: (change) => {
        onChange = change;
        return { watch: () => undefined, unwatch: () => undefined, close: () => undefined };
      },
    });
    coordination.bind({
      session: () => undefined, sessions: () => [], emit: () => undefined, cliPids: () => null,
      cardReleased: () => false, forgetCards: () => undefined,
    });
    const assembly = createClosedThreads(null, {
      archive: { dataDir: dir, log: () => undefined }, closedThreads: { storeRoot: p.store },
    });
    if (assembly.archive === null) throw new Error('no archive was built');
    const readAtStart = wireClosedThreadsArchive(coordination, assembly, { config: { gitEnvBase: {} }, run });
    return {
      coordination, archive: assembly.archive, readAtStart,
      watcherEvent: (main) => { onChange(main); },
      // A summary of a session in the main checkout: the overlay reads the project it has not seen yet.
      summary: () => {
        coordination.overlay(makeSummary({ id: 'c', cwd: p.main }), {
          id: 'c', cwd: p.main, state: 'waiting-input', engineSessionId: undefined, backgroundTasks: undefined,
        });
      },
    };
  }

  it('shutdown waits for the archive: the write a read scheduled is on disk once flush resolves', async () => {
    const p = await project();
    const dir = await dataDir();
    const spec = { slug: 'flush', name: 'Flush', session: uuid(409), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Flush49'), 'Kept', 1));
    const assembly = createClosedThreads(null, {
      archive: { dataDir: dir, log: () => undefined }, closedThreads: { storeRoot: p.store },
    });
    await assembly.closedThreads.forProject(p.main, { run: gitTimes({}).run });
    await assembly.flush();
    expect(await archived(dir, p.main)).toHaveLength(1);
    assembly.close();
  });

  it('a project read with a new closed thread and its conversation -> its entry in the file, with no request', async () => {
    const p = await project();
    const dir = await dataDir();
    const spec = { slug: 'widgets', name: 'Widgets', session: uuid(400), merged: sha(400) };
    await p.thread(spec);
    await p.thread({ slug: 'live', name: 'Live', session: uuid(401) });
    await p.conversation(spec, artifactPublishedLine(art('Alpha40'), 'Mockups', 2));
    const o = overlay(p, dir, gitTimes({ [sha(400)]: '2026-11-20T12:30:00Z' }).run);
    o.summary();
    await vi.waitFor(async () => { expect(await archived(dir, p.main)).toHaveLength(1); }, { timeout: 5_000, interval: 10 });
    expect(await archived(dir, p.main)).toEqual([{
      session: uuid(400), name: 'Widgets', state: 'merged', closedAt: '2026-11-20T12:30:00.000Z',
      artifacts: [{ url: art('Alpha40'), title: 'Mockups', publishedAt: '2026-11-20T10:02:00.000Z' }],
    }]);
    o.coordination.close();
  });

  it('the start pass reads the projects it is given and those the archive holds, with no session', async () => {
    const p = await project();
    const dir = await dataDir();
    const one = { slug: 'one', name: 'One', session: uuid(402), abandoned: '2026-11-20T09:00:00.000Z' };
    const two = { slug: 'two', name: 'Two', session: uuid(403), abandoned: '2026-11-21T09:00:00.000Z' };
    await p.thread(one);
    await p.conversation(one, artifactPublishedLine(art('Beta41'), 'First', 1));
    const first = overlay(p, dir, gitTimes({}).run);
    first.readAtStart([p.main]);
    await vi.waitFor(async () => { expect(await archived(dir, p.main)).toHaveLength(1); }, { timeout: 5_000, interval: 10 });
    first.coordination.close();
    // A thread closed while the server was down; the next start knows the project only from the archive.
    await p.thread(two);
    await p.conversation(two, artifactPublishedLine(art('Gamma42'), 'Second', 1));
    const next = overlay(p, dir, gitTimes({}).run);
    next.readAtStart([]);
    await vi.waitFor(async () => {
      expect((await archived(dir, p.main)).map((t) => t['name'])).toEqual(['One', 'Two']);
    }, { timeout: 5_000, interval: 10 });
    next.coordination.close();
  });

  it('the conversation deleted after the write -> the next start serves the artifacts from the entry, history full', async () => {
    const p = await project();
    const dir = await dataDir();
    const spec = { slug: 'kept', name: 'Kept', session: uuid(404), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    const file = await p.conversation(spec, artifactPublishedLine(art('Delta43'), 'Plan', 1)
      + artifactPublishedLine(art('Eps44'), 'Mockup', 3));
    const before = await started(p, dir).forProject(p.main, { run: gitTimes({}).run });
    await vi.waitFor(async () => { expect(await archived(dir, p.main)).toHaveLength(1); }, { timeout: 5_000, interval: 10 });
    await unlink(file);
    const after = await started(p, dir).forProject(p.main, { run: gitTimes({}).run });
    expect(after).toEqual(before);
    expect(after.threads[0]).toMatchObject({ history: 'full' });
    expect(after.threads[0]?.artifacts.map((a) => a.title)).toEqual(['Mockup', 'Plan']);
  });

  it('the conversation grew after the close (an artifact removed) -> the next project read corrects the entry', async () => {
    const p = await project();
    const dir = await dataDir();
    const spec = { slug: 'grown', name: 'Grown', session: uuid(405), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    const file = await p.conversation(spec, artifactPublishedLine(art('Zeta45'), 'Report', 1));
    const o = overlay(p, dir, gitTimes({}).run);
    o.summary();
    await vi.waitFor(async () => { expect(await archived(dir, p.main)).toHaveLength(1); }, { timeout: 5_000, interval: 10 });
    await appendFile(file, artifactGoneLine(art('Zeta45'), 'Report', 4));
    o.watcherEvent(p.main);
    await vi.waitFor(async () => {
      expect((await archived(dir, p.main))[0]?.['artifacts']).toEqual([
        { url: art('Zeta45'), title: 'Report', publishedAt: '2026-11-20T10:01:00.000Z', gone: true },
      ]);
    }, { timeout: 5_000, interval: 10 });
    o.coordination.close();
  });

  it('a partial scan keeps the full entry and serves its artifacts; the file stays as it was', async () => {
    const p = await project();
    const dir = await dataDir();
    const spec = { slug: 'huge', name: 'Huge', session: uuid(406), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Eta46'), 'Big', 1));
    await started(p, dir).forProject(p.main, { run: gitTimes({}).run });
    await vi.waitFor(async () => { expect(await archived(dir, p.main)).toHaveLength(1); }, { timeout: 5_000, interval: 10 });
    const written = await readFile(join(dir, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8');
    const cut = started(p, dir, { scanMaxBytes: 16 });
    const answer = await cut.forProject(p.main, { run: gitTimes({}).run });
    expect(answer.threads[0]).toMatchObject({ history: 'partial' });
    expect(answer.threads[0]?.artifacts.map((a) => a.title)).toEqual(['Big']);
    await new Promise((resolve) => { setTimeout(resolve, 50); });
    expect(await readFile(join(dir, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8')).toBe(written);
  });

  it('a file now proven to be another thread\'s, or gone, never changes the entry', async () => {
    const p = await project();
    const dir = await dataDir();
    const spec = { slug: 'mine', name: 'Mine', session: uuid(407), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Theta47'), 'Own page', 1));
    await started(p, dir).forProject(p.main, { run: gitTimes({}).run });
    await vi.waitFor(async () => { expect(await archived(dir, p.main)).toHaveLength(1); }, { timeout: 5_000, interval: 10 });
    const written = await readFile(join(dir, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8');
    await p.conversation(spec, artifactPublishedLine(art('Iota48'), 'Foreign page', 1), { cwd: join(root, 'demo') });
    const answer = await started(p, dir).forProject(p.main, { run: gitTimes({}).run });
    expect(answer.threads[0]).toMatchObject({ history: 'full' });
    expect(answer.threads[0]?.artifacts.map((a) => a.title)).toEqual(['Own page']);
    await new Promise((resolve) => { setTimeout(resolve, 50); });
    expect(await readFile(join(dir, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8')).toBe(written);
  });
});

describe('pull requests of closed threads', () => {
  const OWN = 'https://github.com/example/atlas/pull/7';
  const OTHER = 'https://github.com/example/atlas/pull/8';
  const VIEWER = 'atlas-owner';
  /** A minute after the conversation's first entry, so the window lets the PR in. */
  const CREATED_MS = Date.parse(lineTime(1));
  const GITHUB = createFixedPrStateSource({
    viewer: VIEWER,
    prs: new Map([
      [OWN, { author: VIEWER, createdAtMs: CREATED_MS, state: 'merged', title: 'Atlas export' }],
      [OTHER, { author: 'someone-else', createdAtMs: CREATED_MS, state: 'open', title: 'Not mine' }],
    ]),
  });
  const ownRow = { url: OWN, repo: 'example/atlas', number: 7, createdAt: lineTime(2), title: 'Atlas export' };

  beforeEach(() => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'Date'], now: Date.parse('2026-11-21T08:00:00Z') });
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  /** Moves the fake clock, then lets the answers of the reads it started land. */
  async function tick(ms: number): Promise<void> {
    await vi.advanceTimersByTimeAsync(ms);
    await new Promise((resolve) => { setImmediate(resolve); });
  }

  interface Stand {
    readonly tracker: PrStatusTracker;
    readonly closed: ClosedThreads;
    /** URLs of every GitHub read, per read. */
    readonly reads: string[][];
    /** Every linked set and every list of kept-fresh URLs handed to the tracker. */
    readonly linked: string[][];
    readonly kept: string[][];
    ask(): Promise<ClosedThreadsResponse>;
    close(): void;
  }

  /** The real tracker over a GitHub stand-in, a connected client, and the closed threads of `p` with their PRs. */
  function stand(p: Project, opts: {
    source?: PrStateSource; prs?: Partial<ClosedThreadPullRequestsOptions>; threads?: Partial<ClosedThreadsOptions>;
  } = {}): Stand {
    const reads: string[][] = [];
    const inner = opts.source ?? GITHUB;
    const source: PrStateSource = {
      read: (prs, signal) => { reads.push(prs.map((pr) => pr.url)); return inner.read(prs, signal); },
    };
    const real = createPrStatusTracker({ source, scheduler: systemScheduler, log: () => {}, onChange: () => {} });
    real.setClientConnected(true);
    const linked: string[][] = [];
    const kept: string[][] = [];
    const tracker: PrStatusTracker = {
      ...real,
      setSessionLinks: (id, urls) => { const list = [...urls]; linked.push(list); real.setSessionLinks(id, list); },
      setSessionUrls: (id, urls) => { const list = [...urls]; kept.push(list); real.setSessionUrls(id, list); },
    };
    const prs = createClosedThreadPullRequests({ tracker, scheduler: systemScheduler, ...opts.prs });
    const closed = reader(p, { pullRequests: prs, ...opts.threads });
    return {
      tracker: real, closed, reads, linked, kept,
      ask: () => closed.forProject(p.main, { run: gitTimes({}).run }),
      close: () => { prs.close(); real.close(); },
    };
  }

  /** A closed thread whose conversation links `urls`, one a minute from minute 2. */
  async function linkedThread(p: Project, n: number, urls: readonly string[], padding = ''): Promise<string> {
    const spec = { slug: `pr${String(n)}`, name: `PR ${String(n)}`, session: uuid(300 + n), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    return p.conversation(spec, padding + urls.map((url, i) => pullRequestLinkLine(url, 2 + i)).join(''));
  }

  it('a linked PR by the gh login -> pending first, then on the list after its facts, then with its state', async () => {
    const p = await project();
    await linkedThread(p, 1, [OWN]);
    const s = stand(p);
    const first = await s.ask();
    expect(first.pullRequestsPending).toBe(true);
    expect(first.threads[0]?.pullRequests).toEqual([]);
    await tick(NEW_URL_DELAY_MS);
    const second = await s.ask();
    expect(second.threads[0]?.pullRequests).toEqual([ownRow]);
    expect(second.pullRequestsPending).toBe(true);
    await tick(NEW_URL_DELAY_MS);
    const third = await s.ask();
    expect(closedThreadsResponseSchema.parse(third)).toEqual(third);
    expect(third).toEqual({
      threads: [{
        name: 'PR 1', state: 'abandoned', closedAt: '2026-11-20T09:00:00.000Z', history: 'full', artifacts: [],
        pullRequests: [{ ...ownRow, state: 'merged' }],
      }],
    });
    s.close();
  });

  it('a reviewed PR -> on the list with its review from the tracker', async () => {
    const p = await project();
    await linkedThread(p, 13, [OWN]);
    const s = stand(p, {
      source: createFixedPrStateSource({
        viewer: VIEWER,
        prs: new Map([[OWN, {
          author: VIEWER, createdAtMs: CREATED_MS, state: 'open', title: 'Atlas export', review: 'approved',
        }]]),
      }),
    });
    await s.ask();
    await tick(NEW_URL_DELAY_MS);
    await s.ask();
    await tick(NEW_URL_DELAY_MS);
    const answer = await s.ask();
    expect(closedThreadsResponseSchema.parse(answer)).toEqual(answer);
    expect(answer.threads[0]?.pullRequests).toEqual([{ ...ownRow, state: 'open', review: 'approved' }]);
    s.close();
  });

  it('a PR by another author -> not listed, and its URL never enters the state map', async () => {
    const p = await project();
    await linkedThread(p, 2, [OWN, OTHER]);
    const s = stand(p);
    await s.ask();
    await tick(NEW_URL_DELAY_MS);
    await s.ask();
    await tick(NEW_URL_DELAY_MS);
    const answer = await s.ask();
    expect(answer.threads[0]?.pullRequests.map((pr) => [pr.url, pr.state])).toEqual([[OWN, 'merged']]);
    expect(answer.pullRequestsPending).toBeUndefined();
    // It is verified once with the linked set, never kept fresh and never asked about again.
    expect([...(s.linked.at(-1) ?? [])].sort()).toEqual([OWN, OTHER]);
    expect(s.kept.flat()).not.toContain(OTHER);
    expect(s.reads.slice(1).flat()).not.toContain(OTHER);
    expect(s.tracker.stateOf(OTHER)).toBeUndefined();
    s.close();
  });

  it.each([
    ['no gh', { ok: false, failure: 'missing-gh' } as const],
    ['a failure pause', { ok: false, failure: 'error' } as const],
  ])('%s -> no pullRequestsPending, an empty list', async (_name, failure: PrReadResult) => {
    const p = await project();
    await linkedThread(p, 3, [OWN]);
    const s = stand(p, { source: { read: () => Promise.resolve(failure) } });
    // Until GitHub's first answer the server cannot know that none will come.
    expect((await s.ask()).pullRequestsPending).toBe(true);
    await tick(NEW_URL_DELAY_MS);
    expect(await s.ask()).toEqual({
      threads: [{
        name: 'PR 3', state: 'abandoned', closedAt: '2026-11-20T09:00:00.000Z', history: 'full', artifacts: [],
        pullRequests: [],
      }],
    });
    s.close();
  });

  it('RAROG_PR_STATUS=0 -> no pullRequestsPending, an empty list', async () => {
    const p = await project();
    await linkedThread(p, 4, [OWN]);
    const prStatus = await createPrStatus(
      { demo: false, prStatusEnabled: false, prStatusEnvBase: {} }, { info: () => {}, error: () => {} }, null,
    );
    const assembly = createClosedThreads(prStatus, { closedThreads: { storeRoot: p.store } });
    const answer = await assembly.closedThreads.forProject(p.main, { run: gitTimes({}).run });
    expect(answer).toEqual({
      threads: [{
        name: 'PR 4', state: 'abandoned', closedAt: '2026-11-20T09:00:00.000Z', history: 'full', artifacts: [],
        pullRequests: [],
      }],
    });
    assembly.close();
  });

  it('a link past the reader budget -> on the list after reads in portions within one request', async () => {
    const p = await project();
    const padding = [1, 2, 3, 4, 5, 6].map((n) => turnLines(n, 1)).join('');
    const file = await linkedThread(p, 5, [OWN], padding);
    const budgetBytes = 128;
    expect((await stat(file)).size - pullRequestLinkLine(OWN, 2).length).toBeGreaterThan(budgetBytes * 4);
    const s = stand(p, { prs: { reader: { budgetBytes, chunkBytes: 64 }, readsMax: 64 } });
    const first = await s.ask();
    expect(first.threads[0]?.history).toBe('full');
    expect(s.linked).toEqual([[OWN]]);
    await tick(NEW_URL_DELAY_MS);
    expect((await s.ask()).threads[0]?.pullRequests).toEqual([ownRow]);
    s.close();
  });

  it('a file left unread past the reads of one request -> history partial, the next requests read on', async () => {
    const p = await project();
    const padding = [1, 2, 3, 4, 5, 6].map((n) => turnLines(n, 1)).join('');
    await linkedThread(p, 6, [OWN], padding);
    const s = stand(p, { prs: { reader: { budgetBytes: 128, chunkBytes: 64 }, readsMax: 1 } });
    const histories: string[] = [];
    for (let i = 0; i < 30; i += 1) {
      const answer = await s.ask();
      histories.push(answer.threads[0]?.history ?? '');
      if (answer.threads[0]?.history === 'full') break;
    }
    expect(histories[0]).toBe('partial');
    expect(histories.at(-1)).toBe('full');
    expect(s.linked.at(-1)).toEqual([OWN]);
    s.close();
  });

  it('a PR read that fails after a good artifact read -> history partial; the next request lists the PR', async () => {
    const p = await project();
    const file = await linkedThread(p, 9, [OWN]);
    // The artifact read goes to a readable twin of the file, so only the PR reader meets the unreadable original.
    const twin = `${file}.twin`;
    await copyFile(file, twin);
    const io: TranscriptIo = {
      async stat(path) {
        const found = await stat(path === file ? twin : path);
        return { size: found.size, mtimeMs: found.mtimeMs };
      },
      open: (path) => open(path === file ? twin : path, 'r'),
    };
    const s = stand(p, { threads: { io } });
    await chmod(file, 0o000);
    const failed = await s.ask();
    expect(failed.threads[0]).toMatchObject({ history: 'partial', pullRequests: [] });
    await chmod(file, 0o644);
    const first = await s.ask();
    expect(first.threads[0]?.history).toBe('full');
    expect(first.pullRequestsPending).toBe(true);
    await tick(NEW_URL_DELAY_MS);
    expect((await s.ask()).threads[0]?.pullRequests).toEqual([ownRow]);
    s.close();
  });

  /** An archive on a fresh data directory, as a server start builds it. */
  async function archiveIn(dir?: string): Promise<{ dir: string; archive: ClosedThreadsArchiveFile }> {
    const at = dir ?? await mkdtemp(join(root, 'pr-archive-'));
    return { dir: at, archive: new ClosedThreadsArchiveFile({ dataDir: at, log: () => {} }) };
  }

  it('the conversation deleted after the write -> the next start lists the PR from the entry, with its state', async () => {
    const p = await project();
    const file = await linkedThread(p, 10, [OWN, OTHER]);
    const kept = await archiveIn();
    const first = stand(p, { threads: { archive: kept.archive } });
    expect((await first.ask()).threads[0]?.history).toBe('full');
    await kept.archive.idle();
    first.close();
    await unlink(file);
    const next = stand(p, { threads: { archive: (await archiveIn(kept.dir)).archive } });
    const asked = await next.ask();
    expect(asked.threads[0]).toMatchObject({ history: 'full', pullRequests: [] });
    expect(asked.pullRequestsPending).toBe(true);
    await tick(NEW_URL_DELAY_MS);
    expect((await next.ask()).threads[0]?.pullRequests).toEqual([ownRow]);
    await tick(NEW_URL_DELAY_MS);
    expect(await next.ask()).toEqual({
      threads: [{
        name: 'PR 10', state: 'abandoned', closedAt: '2026-11-20T09:00:00.000Z', history: 'full', artifacts: [],
        pullRequests: [{ ...ownRow, state: 'merged' }],
      }],
    });
    // The tracker hears the kept links under the thread's key and keeps only the owner's PR fresh.
    expect([...(next.linked.at(-1) ?? [])].sort()).toEqual([OWN, OTHER]);
    expect(next.kept.flat()).not.toContain(OTHER);
    expect(next.tracker.stateOf(OWN)).toBe('merged');
    next.close();
  });

  it('a PR read left short of the end keeps the full entry with its links, and serves them', async () => {
    const p = await project();
    const padding = [1, 2, 3, 4, 5, 6].map((n) => turnLines(n, 1)).join('');
    await linkedThread(p, 11, [OWN], padding);
    const kept = await archiveIn();
    const first = stand(p, { threads: { archive: kept.archive } });
    expect((await first.ask()).threads[0]?.history).toBe('full');
    await kept.archive.idle();
    first.close();
    const written = await readFile(join(kept.dir, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8');
    expect(written).toContain(OWN);
    const again = await archiveIn(kept.dir);
    const short = stand(p, {
      threads: { archive: again.archive }, prs: { reader: { budgetBytes: 128, chunkBytes: 64 }, readsMax: 1 },
    });
    expect((await short.ask()).threads[0]?.history).toBe('partial');
    await tick(NEW_URL_DELAY_MS);
    expect((await short.ask()).threads[0]?.pullRequests).toEqual([ownRow]);
    await again.archive.idle();
    expect(await readFile(join(kept.dir, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8')).toBe(written);
    short.close();
  });

  it('the conversation deleted between a good artifact read and the PR read -> the entry keeps its links', async () => {
    const p = await project();
    const file = await linkedThread(p, 12, [OWN]);
    const kept = await archiveIn();
    const first = stand(p, { threads: { archive: kept.archive } });
    expect((await first.ask()).threads[0]?.history).toBe('full');
    await kept.archive.idle();
    first.close();
    const written = await readFile(join(kept.dir, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8');
    expect(written).toContain(OWN);
    // A fresh PR reader, as after a restart, whose first read finds the file already gone.
    const vanishing = (opts: Parameters<typeof createPullRequestFilesReader>[0]): PullRequestFilesReader => {
      const inner = createPullRequestFilesReader(opts);
      return {
        read: async () => {
          await unlink(file).catch(() => undefined);
          return inner.read();
        },
        repoint: (id) => { inner.repoint(id); },
        relocated: () => { inner.relocated(); },
        close: () => { inner.close(); },
      };
    };
    const again = await archiveIn(kept.dir);
    const next = stand(p, { threads: { archive: again.archive }, prs: { createReader: vanishing } });
    const asked = await next.ask();
    expect(asked.threads[0]).toMatchObject({ history: 'partial', pullRequests: [] });
    expect(asked.pullRequestsPending).toBe(true);
    await tick(NEW_URL_DELAY_MS);
    expect((await next.ask()).threads[0]?.pullRequests).toEqual([ownRow]);
    await again.archive.idle();
    expect(await readFile(join(kept.dir, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8')).toBe(written);
    next.close();
  });

  it('10 min without a request -> the key leaves the tracker; asking again brings the state back', async () => {
    const p = await project();
    await linkedThread(p, 7, [OWN]);
    const s = stand(p);
    await s.ask();
    await tick(NEW_URL_DELAY_MS);
    await s.ask();
    await tick(NEW_URL_DELAY_MS);
    await s.ask();
    expect(s.tracker.stateOf(OWN)).toBe('merged');
    await tick(CLOSED_THREAD_PRS_IDLE_MS - 1_000);
    expect(s.tracker.stateOf(OWN)).toBe('merged');
    await tick(1_000);
    expect(s.tracker.stateOf(OWN)).toBeUndefined();
    const again = await s.ask();
    expect(again.threads[0]?.pullRequests).toEqual([ownRow]);
    expect(again.pullRequestsPending).toBe(true);
    await tick(NEW_URL_DELAY_MS);
    const back = await s.ask();
    expect(back.threads[0]?.pullRequests).toEqual([{ ...ownRow, state: 'merged' }]);
    expect(back.pullRequestsPending).toBeUndefined();
    s.close();
  });

  it('a file under the same store name that belongs to another project -> no PR, its links never reach the tracker', async () => {
    const base = join(root, 'same-slug-prs');
    const store = join(base, 'store');
    const inside = await project({ main: join(base, 'in', 'atlas'), store });
    const outside = await project({ main: join(base, 'in-atlas'), store });
    const theirs = { slug: 'x', name: 'Theirs', session: uuid(330), abandoned: '2026-11-20T09:00:00.000Z' };
    await outside.thread(theirs);
    await outside.conversation(theirs, pullRequestLinkLine(OWN, 2));
    await inside.thread({ ...theirs, name: 'Mine' });
    const s = stand(inside);
    const answer = await s.ask();
    expect(answer).toEqual({
      threads: [{ name: 'Mine', state: 'abandoned', closedAt: theirs.abandoned, history: 'none', artifacts: [], pullRequests: [] }],
    });
    expect(s.linked.flat()).not.toContain(OWN);
    s.close();
  });

  it('two requests at once -> one read of the file, shared', async () => {
    const p = await project();
    const file = await linkedThread(p, 8, [OWN]);
    let reads = 0;
    let live = 0;
    let most = 0;
    const counted = (opts: Parameters<typeof createPullRequestFilesReader>[0]): PullRequestFilesReader => {
      const inner = createPullRequestFilesReader(opts);
      return {
        read: async () => {
          reads += 1;
          live += 1;
          most = Math.max(most, live);
          try {
            return await inner.read();
          } finally {
            live -= 1;
          }
        },
        repoint: (id) => { inner.repoint(id); },
        relocated: () => { inner.relocated(); },
        close: () => { inner.close(); },
      };
    };
    const tracker = createPrStatusTracker({ source: GITHUB, scheduler: systemScheduler, log: () => {}, onChange: () => {} });
    const prs = createClosedThreadPullRequests({ tracker, scheduler: systemScheduler, createReader: counted });
    const read = await readProjectThreads(p.main);
    const thread = read.ok ? read.threads[0] : undefined;
    if (thread === undefined) throw new Error('the thread file was not read');
    const source = { main: p.main, thread, transcript: file, closedAt: null };
    const [a, b] = await Promise.all([prs.links(source), prs.links(source)]);
    expect([reads, most]).toEqual([1, 1]);
    expect(b).toEqual(a);
    prs.close();
    tracker.close();
  });
});

describe('GET /api/sessions/:id/closed-threads', () => {
  interface Harness {
    base: string;
    auth: string;
    manager: FakeManager;
    revoke(): void;
    close(): Promise<void>;
  }

  async function start(closedThreads: ClosedThreads): Promise<Harness> {
    const config = loadConfig({ RAROG_DEMO: '1', RAROG_DATA_DIR: join(root, `data${String(projects)}`) });
    const device = createTestDevice(config.dataDir, { epoch: config.epoch });
    const manager = new FakeManager([makeSummary({ id: 't' })]);
    const hub = new SseHub({ manager, serverStartId: 's', protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0 });
    hub.start();
    const server = http.createServer(createRouter({
      config, manager, hub, serverStartId: 's', startedAtMs: Date.now(), logger: { info: () => {}, error: () => {} },
      devices: device.identity, closedThreads,
    }));
    await new Promise<void>((resolve, reject) => {
      server.once('error', reject);
      server.listen(0, '127.0.0.1', () => { resolve(); });
    });
    return {
      base: `http://127.0.0.1:${String((server.address() as AddressInfo).port)}`, auth: device.authorization, manager,
      revoke: () => { device.store.revoke(device.id, 'admin'); },
      close: async () => {
        hub.closeAll();
        await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
      },
    };
  }

  /** The branch diff port of the fake manager over a real session in `cwd`. */
  function managerPort(cwd: string, run: GitArgsRunner): BranchDiffPort {
    return {
      require: (id) => {
        if (id !== 't') throw Object.assign(new Error('no session'), { code: 'NOT_FOUND' });
        return new Session({
          id: 't', cwd, title: 'coordinator', state: 'waiting-input', stateSince: '2026-11-20T10:00:00.000Z',
          createdAt: '2026-11-20T10:00:00.000Z', lastActivityAt: '2026-11-20T10:00:00.000Z',
        });
      },
      config: { demo: false, herdrRoots: [root], home: root },
      run, runNumstat: run, roots: [root], home: root,
      demoList: () => { throw new Error('not the demo'); }, demoFile: () => null,
    };
  }

  it('200 with the threads; unknown session 404; POST 405; no device key 401; the demo has none', async () => {
    const p = await project();
    const spec = { slug: 'shown', name: 'Shown', session: uuid(20), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Kappa10'), 'Page', 1));
    const h = await start(reader(p));
    try {
      const get = (path: string): Promise<Response> => fetch(`${h.base}${path}`, { headers: { Authorization: h.auth } });
      const demo = await get('/api/sessions/t/closed-threads');
      expect([demo.status, await demo.json()]).toEqual([200, { threads: [] }]);
      h.manager.branchDiffPortValue = managerPort(p.main, gitTimes({}).run);
      const res = await get('/api/sessions/t/closed-threads');
      expect(res.status).toBe(200);
      expect(((await res.json()) as ClosedThreadsResponse).threads.map((t) => [t.name, t.artifacts.length]))
        .toEqual([['Shown', 1]]);
      const unknown = await get('/api/sessions/none/closed-threads');
      expect([unknown.status, ((await unknown.json()) as { error: string }).error]).toEqual([404, 'session-not-found']);
      const post = await fetch(`${h.base}/api/sessions/t/closed-threads`, {
        method: 'POST', body: '{}',
        headers: { Authorization: h.auth, 'Content-Type': 'application/json', Origin: 'http://localhost:8930' },
      });
      expect(post.status).toBe(405);
      expect((await fetch(`${h.base}/api/sessions/t/closed-threads`)).status).toBe(401);
    } finally {
      await h.close();
    }
  });

  it('a device revoked during the read -> 401 and none of the threads in the answer', async () => {
    const p = await project();
    const spec = { slug: 'secret', name: 'Secret', session: uuid(21), abandoned: '2026-11-20T09:00:00.000Z' };
    await p.thread(spec);
    await p.conversation(spec, artifactPublishedLine(art('Lambda11'), 'Hidden page', 1));
    const io = countedIo();
    const hold = io.hold();
    const h = await start(reader(p, { io }));
    try {
      h.manager.branchDiffPortValue = managerPort(p.main, gitTimes({}).run);
      const reply = fetch(`${h.base}/api/sessions/t/closed-threads`, { headers: { Authorization: h.auth } });
      await hold.reached;
      h.revoke();
      hold.release();
      const res = await reply;
      const text = await res.text();
      expect([res.status, (JSON.parse(text) as { error: string }).error]).toEqual([401, 'device-revoked']);
      expect(text).not.toContain('Hidden page');
      expect(text).not.toContain('Secret');
    } finally {
      await h.close();
    }
  });
});
