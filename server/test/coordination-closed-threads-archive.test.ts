/**
 * The kept archive of closed threads (`server/src/coordination/closed-threads-archive.ts`), on its own: which readings
 * become an entry, what is served in place of a reading without one, the cap per project and the byte cap, a broken
 * file, and the write itself (mode, atomic rename, a retry after a failed write, the file deleted while a write is under
 * way). The readings are synthetic; the route and the reads that feed the archive are in
 * `coordination-closed-threads.test.ts`.
 */
import { mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { SessionArtifact } from '@rarog/shared';
import {
  CLOSED_THREADS_ARCHIVE_FILENAME, ClosedThreadsArchiveFile, type ClosedThreadsArchiveOptions,
} from '../src/coordination/closed-threads-archive.ts';
import { ARCHIVED_THREADS_MAX, type ClosedThreadSource, type ThreadReading } from '../src/coordination/closed-threads.ts';
import type { ThreadFile } from '../src/coordination/thread-file.ts';
import type { PullRequestLinks } from '../src/herdr/background/index.ts';

/** One-shot hooks run right before the real `writeFile` or `rename`; a test arms one to act while a write is under way. */
const fsHooks = vi.hoisted(() => ({ writeFile: null as (() => void) | null, rename: null as (() => void) | null }));
vi.mock('node:fs/promises', async (importOriginal) => {
  const real = await importOriginal<typeof import('node:fs/promises')>();
  const once = (op: 'writeFile' | 'rename'): void => {
    const hook = fsHooks[op];
    fsHooks[op] = null;
    hook?.();
  };
  const writeFile: typeof real.writeFile = (...args) => { once('writeFile'); return real.writeFile(...args); };
  const rename: typeof real.rename = (...args) => { once('rename'); return real.rename(...args); };
  return { ...real, writeFile, rename };
});

const MAIN = '/w/atlas';
const OTHER_MAIN = '/w/demo';
const SHA = 'b'.repeat(40);
const uuid = (n: number): string => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const art = (id: string, title: string, minute: number, gone = false): SessionArtifact => ({
  url: `https://claude.ai/artifact/${id}`, title, publishedAt: new Date(Date.UTC(2026, 10, 20, 10, minute)).toISOString(),
  ...(gone ? { gone: true as const } : {}),
});
const LINKS: PullRequestLinks = {
  windowStart: '2026-11-20T10:00:00.000Z',
  linked: [{ url: 'https://github.com/example/atlas/pull/7', repo: 'example/atlas', number: 7, createdAt: '2026-11-20T10:02:00.000Z' }],
};

/** The close time of thread `n`: one day per number, so a higher number is a newer close. */
const closeOf = (n: number): string => new Date(Date.UTC(2026, 0, 1) + n * 86_400_000).toISOString();

function thread(n: number, over: Partial<ThreadFile> = {}): ThreadFile {
  return {
    slug: `t${String(n)}`, name: `T${String(n)}`, session: uuid(n), branch: `t${String(n)}`,
    worktree: `${MAIN}/.claude/worktrees/t${String(n)}`, base: SHA, checked: null, merged: null, abandoned: closeOf(n),
    ...over,
  };
}

function source(n: number, opts: { main?: string; closedAt?: string | null; thread?: Partial<ThreadFile> } = {}):
ClosedThreadSource {
  const t = thread(n, opts.thread);
  return {
    main: opts.main ?? MAIN, thread: t, transcript: `/store/x/${t.session}.jsonl`,
    closedAt: opts.closedAt === undefined ? t.abandoned : opts.closedAt,
  };
}

const full = (artifacts: readonly SessionArtifact[], links?: PullRequestLinks): ThreadReading =>
  ({ history: 'full', artifacts, ...(links === undefined ? {} : { links }) });
const PARTIAL: ThreadReading = { history: 'partial', artifacts: [] };
const NONE: ThreadReading = { history: 'none', artifacts: [] };

let dataDir = '';
let logs: string[] = [];

beforeEach(() => {
  dataDir = realpathSync(mkdtempSync(join(tmpdir(), 'cta-')));
  logs = [];
});

afterEach(() => {
  fsHooks.writeFile = null;
  fsHooks.rename = null;
  rmSync(dataDir, { recursive: true, force: true });
});

const file = (): string => join(dataDir, CLOSED_THREADS_ARCHIVE_FILENAME);
const archive = (opts: Partial<ClosedThreadsArchiveOptions> = {}): ClosedThreadsArchiveFile =>
  new ClosedThreadsArchiveFile({ dataDir, log: (line) => { logs.push(line); }, ...opts });
const onDisk = (): { format: number; projects: { main: string; threads: Record<string, unknown>[] }[] } =>
  JSON.parse(readFileSync(file(), 'utf8')) as { format: number; projects: { main: string; threads: Record<string, unknown>[] }[] };
const inode = (): number => statSync(file()).ino;

describe('closed threads archive: entries', () => {
  it('a full reading is written as the entry: no conversation text, no login, PR links with the window', async () => {
    const a = archive();
    const reading = full([art('Alpha01', 'Mockups', 2, true)], LINKS);
    expect(a.settle(source(1, { thread: { merged: SHA, abandoned: null }, closedAt: closeOf(1) }), reading))
      .toEqual(reading);
    await a.idle();
    expect(onDisk()).toEqual({
      format: 1,
      projects: [{
        main: MAIN,
        threads: [{
          session: uuid(1), name: 'T1', state: 'merged', closedAt: closeOf(1),
          artifacts: [{ url: 'https://claude.ai/artifact/Alpha01', title: 'Mockups', publishedAt: '2026-11-20T10:02:00.000Z', gone: true }],
          pullRequestLinks: LINKS,
        }],
      }],
    });
  });

  it('a partial reading keeps the entry and serves its lists as partial; a none reading serves them as full', async () => {
    const a = archive();
    const kept = [art('Beta02', 'Design', 5)];
    a.settle(source(2), full(kept, LINKS));
    await a.idle();
    const before = readFileSync(file(), 'utf8');
    const written = inode();
    expect(a.settle(source(2), PARTIAL)).toEqual({ history: 'partial', artifacts: kept, links: LINKS });
    expect(a.settle(source(2), NONE)).toEqual({ history: 'full', artifacts: kept, links: LINKS });
    await a.idle();
    expect([readFileSync(file(), 'utf8'), inode()]).toEqual([before, written]);
  });

  it('without an entry a partial or none reading is served as it is and writes nothing', async () => {
    const a = archive();
    expect(a.settle(source(3), PARTIAL)).toBe(PARTIAL);
    expect(a.settle(source(3), NONE)).toBe(NONE);
    await a.idle();
    expect(readdirSync(dataDir)).toEqual([]);
  });

  it('an entry belongs to its project: the same conversation in another project has none', async () => {
    const a = archive();
    a.settle(source(4), full([art('Gamma03', 'Report', 1)]));
    expect(a.settle(source(4, { main: OTHER_MAIN }), NONE)).toBe(NONE);
    await a.idle();
  });

  it('a full reading without links (PR status off) keeps the links of the entry', async () => {
    const a = archive();
    a.settle(source(5), full([art('Delta04', 'Plan', 1)], LINKS));
    const next = [art('Eps05', 'Plan v2', 3), art('Delta04', 'Plan', 1)];
    expect(a.settle(source(5), full(next))).toEqual({ history: 'full', artifacts: next, links: LINKS });
    await a.idle();
    expect(onDisk().projects[0]?.threads[0]).toMatchObject({ pullRequestLinks: LINKS });
  });

  it('a merge time that failed to read keeps the one the entry has', async () => {
    const a = archive();
    a.settle(source(19, { thread: { merged: SHA, abandoned: null }, closedAt: closeOf(19) }), full([]));
    a.settle(source(19, { thread: { merged: SHA, abandoned: null }, closedAt: null }), full([]));
    await a.idle();
    expect(onDisk().projects[0]?.threads[0]).toMatchObject({ closedAt: closeOf(19) });
  });

  it('the 201st thread of a project: the oldest close goes; a thread older than all 200 changes nothing', async () => {
    const a = archive();
    for (let n = 1; n <= ARCHIVED_THREADS_MAX + 1; n += 1) a.settle(source(n), full([]));
    await a.idle();
    const sessions = (): string[] => (onDisk().projects[0]?.threads ?? []).map((t) => String(t['session']));
    expect(sessions()).toHaveLength(ARCHIVED_THREADS_MAX);
    expect(sessions()).not.toContain(uuid(1));
    expect(sessions()).toContain(uuid(2));
    expect(a.settle(source(1), NONE)).toBe(NONE);
    const written = inode();
    a.settle(source(1), full([]));
    await a.idle();
    expect(inode()).toBe(written);
    expect(sessions()).not.toContain(uuid(1));
  });
});

describe('closed threads archive: the file', () => {
  it('0600 by a rename over the old file, also over one with another mode; no temporary file stays', async () => {
    writeFileSync(file(), '{"format":1,"projects":[]}\n', { mode: 0o644 });
    const before = inode();
    const a = archive();
    a.settle(source(6), full([art('Zeta06', 'Big', 1)]));
    await a.idle();
    expect(statSync(file()).mode & 0o777).toBe(0o600);
    expect(inode()).not.toBe(before);
    expect(readdirSync(dataDir)).toEqual([CLOSED_THREADS_ARCHIVE_FILENAME]);
  });

  it('the next start reads the entries back', async () => {
    const a = archive();
    const kept = [art('Eta07', 'One', 1)];
    a.settle(source(11), full(kept, LINKS));
    await a.idle();
    const again = archive();
    expect(again.projects()).toEqual([MAIN]);
    expect(again.settle(source(11), NONE)).toEqual({ history: 'full', artifacts: kept, links: LINKS });
    expect(logs).toEqual([]);
  });

  it('deleting the file empties the archive at once; a later reading writes only what it read', async () => {
    const a = archive();
    a.settle(source(17), full([art('Lambda11', 'Old page', 1)]));
    await a.idle();
    rmSync(file());
    expect(a.settle(source(17), NONE)).toBe(NONE);
    expect(a.projects()).toEqual([]);
    await a.idle();
    expect(readdirSync(dataDir)).toEqual([]);
    a.settle(source(18), full([]));
    await a.idle();
    expect(onDisk().projects[0]?.threads.map((t) => t['session'])).toEqual([uuid(18)]);
    // Deleted while a write waits: the write does not bring the archive back from memory.
    a.settle(source(20), full([]));
    rmSync(file());
    await a.idle();
    expect(readdirSync(dataDir)).toEqual([]);
    expect(a.settle(source(18), NONE)).toBe(NONE);
  });

  it.each([
    ['a reading at the same time notices it', 'writeFile', true],
    ['nothing notices it before the rename', 'writeFile', false],
    ['a reading notices it while the rename runs', 'rename', true],
  ] as const)('deleted during a write (%s) -> no file and no temporary file; a later reading is written alone', async (
    _label, op, notice,
  ) => {
    const a = archive();
    a.settle(source(21), full([]));
    await a.idle();
    let noticed: ThreadReading | null = null;
    fsHooks[op] = () => {
      rmSync(file());
      if (notice) noticed = a.settle(source(21), NONE);
    };
    a.settle(source(22), full([]));
    await a.idle();
    if (notice) expect(noticed).toBe(NONE);
    expect(readdirSync(dataDir)).toEqual([]);
    expect(a.projects()).toEqual([]);
    expect(archive().projects()).toEqual([]);
    // Two writes overlap: a reading that comes after the deletion is the only entry on disk once both end.
    a.settle(source(23), full([]));
    await a.idle();
    fsHooks[op] = () => {
      rmSync(file());
      a.settle(source(25), full([]));
    };
    a.settle(source(24), full([]));
    await a.idle();
    await a.idle();
    expect(readdirSync(dataDir)).toEqual([CLOSED_THREADS_ARCHIVE_FILENAME]);
    expect(onDisk().projects[0]?.threads.map((t) => t['session'])).toEqual([uuid(25)]);
  });

  it.each([
    ['text that is no JSON', '{"format":1,"projects":[{'],
    ['another format', '{"format":2,"projects":[]}\n'],
    ['another shape', '[1,2,3]\n'],
  ])('a broken file (%s) reads as empty with one log line; the next write replaces it', async (_label, text) => {
    writeFileSync(file(), text, { mode: 0o600 });
    const a = archive();
    expect(a.projects()).toEqual([]);
    expect(logs).toHaveLength(1);
    expect(logs[0]).not.toContain(dataDir);
    a.settle(source(12), full([art('Theta08', 'Two', 3)]));
    await a.idle();
    expect(onDisk().projects[0]?.threads.map((t) => t['session'])).toEqual([uuid(12)]);
  });

  it('a damaged entry is skipped and the rest of the file stays', () => {
    const good = { session: uuid(13), name: 'T13', state: 'abandoned', artifacts: [] };
    const badUrl = { ...good, session: uuid(14), artifacts: [{ url: 'https://example.com/x', title: 'x', publishedAt: closeOf(1) }] };
    const badPr = {
      ...good, session: uuid(15),
      pullRequestLinks: { windowStart: null, linked: [{ url: 'https://github.com/a/b/pull/1', repo: 'a/c', number: 1, createdAt: closeOf(1) }] },
    };
    writeFileSync(file(), JSON.stringify({ format: 1, projects: [{ main: MAIN, threads: [good, badUrl, badPr] }, { main: 'rel', threads: [good] }] }));
    const a = archive();
    expect(a.projects()).toEqual([MAIN]);
    expect(a.settle(source(13), NONE)).toEqual({ history: 'full', artifacts: [] });
    expect(a.settle(source(14), NONE)).toBe(NONE);
    expect(a.settle(source(15), NONE)).toBe(NONE);
  });

  it('a file the archive wrote always reads back: past the byte cap the oldest closes of all projects go', async () => {
    const maxBytes = 4096;
    const a = archive({ maxBytes });
    const many = Array.from({ length: 6 }, (_, i) => art(`Iota${String(i)}`, 'A long enough title for the cap', i));
    for (let n = 1; n <= 20; n += 1) a.settle(source(n, { main: n % 2 === 0 ? MAIN : OTHER_MAIN }), full(many));
    await a.idle();
    expect(statSync(file()).size).toBeLessThanOrEqual(maxBytes);
    const again = archive({ maxBytes });
    expect(logs).toEqual([]);
    const kept = (n: number): boolean => again.settle(source(n, { main: n % 2 === 0 ? MAIN : OTHER_MAIN }), NONE) !== NONE;
    expect(kept(20)).toBe(true);
    expect(kept(19)).toBe(true);
    expect(kept(1)).toBe(false);
  });

  it('a write that fails is tried again with the next reading, also without a change; one log line', async () => {
    const blocker = join(dataDir, 'blocker');
    writeFileSync(blocker, 'a file where the data directory should be\n');
    const nested = join(blocker, 'data');
    const a = new ClosedThreadsArchiveFile({ dataDir: nested, log: (line) => { logs.push(line); } });
    // The read at start meets the same blocker.
    logs = [];
    const reading = full([art('Kappa10', 'Page', 1)]);
    a.settle(source(16), reading);
    await a.idle();
    a.settle(source(16), reading);
    await a.idle();
    expect(logs).toHaveLength(1);
    expect(logs[0]).not.toContain(dataDir);
    rmSync(blocker);
    a.settle(source(16), reading);
    await a.idle();
    expect(JSON.parse(readFileSync(join(nested, CLOSED_THREADS_ARCHIVE_FILENAME), 'utf8'))).toMatchObject({
      projects: [{ main: MAIN, threads: [{ session: uuid(16) }] }],
    });
  });
});
