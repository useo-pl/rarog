/**
 * Cards of closed threads (`coordination/closed-cards.ts`, read by the summary overlay in `coordination/summary.ts`).
 *
 * The rule, on a successful read of a project's thread files: a card whose conversation is the `session` of a merged
 * or abandoned thread, and that nothing holds any more (the manager's `cardReleased`), leaves the list; all such
 * cards of one read go in one forget, so the phones get one fresh list. A failed read, a missing file, a damaged file
 * (in `rejected`), an open thread, another conversation in the card (`/clear`) and a card something still holds keep
 * the card.
 *
 * The wiring, with real thread files and a counting disk: the pane of a card is gone → its project is read again,
 * also with no coordinator in the registry and with the thread's worktree already removed; a watcher event reads the
 * project again too. A card that stays waits for proof that the read ran, so the case cannot pass before the read.
 */
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import type { SessionState } from '@rarog/shared';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { forgetClosedThreadCards, goneCardProjects } from '../src/coordination/closed-cards.ts';
import { openCoordinatorRegistry } from '../src/coordination/registry.ts';
import { SessionCoordination, type CoordinatedSession } from '../src/coordination/summary.ts';
import type { ProjectThreads, ThreadFile } from '../src/coordination/thread-file.ts';
import { DIRECT_DISK, type WorkAreaDisk } from '../src/folder-gate/disk.ts';

const CONVERSATION = 'a1a1a1a1-0000-4000-8000-000000000002';
const OTHER = 'b2b2b2b2-0000-4000-8000-000000000003';
const BASE = '0123456789abcdef0123456789abcdef01234567';
const MERGED = 'fedcba9876543210fedcba9876543210fedcba98';
const ABANDONED = '2026-11-28T10:00:00.000Z';

const threadOf = (over: Partial<ThreadFile> = {}): ThreadFile => ({
  slug: 'fix-checkout', name: 'Fix checkout', session: CONVERSATION, branch: 'fix-checkout',
  worktree: '/w/atlas/.claude/worktrees/fix-checkout', base: BASE, checked: null, merged: null, abandoned: null,
  ...over,
});
const readOf = (threads: ThreadFile[], rejected: { file: string; reason: string }[] = []): ProjectThreads => ({
  ok: true, threads, rejected,
});

describe('closed thread cards (rule)', () => {
  type Card = { id: string; engineSessionId: string | undefined };
  const cards: Card[] = [{ id: 's-thread', engineSessionId: CONVERSATION }, { id: 's-other', engineSessionId: OTHER }];

  function run(read: ProjectThreads, opts: { held?: string[]; sessions?: Card[] } = {}): string[][] {
    const calls: string[][] = [];
    forgetClosedThreadCards(read, {
      sessions: () => opts.sessions ?? cards,
      cardReleased: (id) => !(opts.held ?? []).includes(id),
      forgetCards: (ids) => { calls.push([...ids]); },
    });
    return calls;
  }

  it('a merged thread whose session is the card\'s conversation forgets the card', () => {
    expect(run(readOf([threadOf({ merged: MERGED })]))).toEqual([['s-thread']]);
  });

  it('an abandoned thread forgets the card the same way', () => {
    expect(run(readOf([threadOf({ abandoned: ABANDONED })]))).toEqual([['s-thread']]);
  });

  it('two closed threads of one read go in one forget', () => {
    const read = readOf([threadOf({ merged: MERGED }), threadOf({
      slug: 'login-copy', name: 'Login copy', branch: 'login-copy', session: OTHER, abandoned: ABANDONED,
    })]);
    expect(run(read)).toEqual([['s-thread', 's-other']]);
  });

  it.each<[string, ProjectThreads, { held?: string[]; sessions?: Card[] }]>([
    ['an open thread', readOf([threadOf({ checked: MERGED })]), {}],
    ['a failed read', { ok: false, reason: 'cannot list threads (EACCES)' }, {}],
    ['no thread file', readOf([]), {}],
    ['a damaged thread file', readOf([], [{ file: 'fix-checkout.md', reason: 'session is not a lowercase UUID' }]), {}],
    ['another conversation in the card (`/clear`)', readOf([threadOf({ merged: MERGED })]),
      { sessions: [{ id: 's-thread', engineSessionId: OTHER }] }],
    ['a card with no conversation', readOf([threadOf({ merged: MERGED })]),
      { sessions: [{ id: 's-thread', engineSessionId: undefined }] }],
    ['a card something still holds', readOf([threadOf({ merged: MERGED })]), { held: ['s-thread'] }],
  ])('%s keeps the card, and nothing is forgotten', (_label, read, opts) => {
    expect(run(read, opts)).toEqual([]);
  });

  it('the projects to read for a gone card: the known ones, then the main checkout its worktree path names', () => {
    const cwd = '/w/atlas/.claude/worktrees/fix-checkout';
    expect(goneCardProjects(cwd, ['/w/atlas', undefined, cwd])).toEqual(['/w/atlas', cwd]);
    expect(goneCardProjects(`${cwd}/server`, [undefined])).toEqual(['/w/atlas']);
    expect(goneCardProjects('/w/atlas', ['/w/atlas'])).toEqual(['/w/atlas']);
    expect(goneCardProjects('/w/other', [])).toEqual([]);
  });
});

describe('closed thread cards (summary overlay wiring)', () => {
  let root = '';
  let main = '';
  let worktree = '';
  let dataDir = '';
  const closers: (() => void)[] = [];

  beforeEach(() => {
    root = realpathSync(mkdtempSync(path.join(tmpdir(), 'ccc-')));
    main = path.join(root, 'atlas');
    worktree = path.join(main, '.claude', 'worktrees', 'fix-checkout');
    mkdirSync(main);
    dataDir = realpathSync(mkdtempSync(path.join(tmpdir(), 'ccc-data-')));
  });

  afterEach(() => {
    for (const close of closers.splice(0)) close();
    rmSync(root, { recursive: true, force: true });
    rmSync(dataDir, { recursive: true, force: true });
  });

  function writeThread(lines: { session?: string; merged?: string; abandoned?: string } = {}): void {
    const dir = path.join(main, '.rarog', 'threads');
    mkdirSync(dir, { recursive: true });
    writeFileSync(path.join(dir, 'fix-checkout.md'), ['---', 'format: 1', 'name: Fix checkout',
      `session: ${lines.session ?? CONVERSATION}`, 'branch: fix-checkout', `worktree: ${worktree}`, `base: ${BASE}`,
      'checked:', `merged: ${lines.merged ?? ''}`.trimEnd(),
      ...(lines.abandoned === undefined ? [] : [`abandoned: ${lines.abandoned}`]), '---', 'Goal: fix it.', ''].join('\n'));
  }

  interface Wired {
    coordination: SessionCoordination;
    forgotten: string[][];
    /** Every disk call on a path of the coordinator directory, as `<op> <path>`. */
    touched: string[];
    watcherEvent: (project: string) => void;
    card: CoordinatedSession & { state: SessionState; engineSessionId: string | undefined };
  }

  /** A closed thread card the manager no longer holds, and a registry with no coordinator. */
  function wire(opts: { worktreeExists?: boolean; released?: boolean } = {}): Wired {
    if (opts.worktreeExists ?? true) mkdirSync(worktree, { recursive: true });
    const touched: string[] = [];
    const disk: WorkAreaDisk = {
      sync: (op, args) => DIRECT_DISK.sync(op, args),
      call: (op, args) => {
        const target = (args as { path?: unknown }).path;
        if (typeof target === 'string' && target.includes('.rarog')) touched.push(`${op} ${target}`);
        return DIRECT_DISK.call(op, args);
      },
    };
    let onChange: (project: string) => void = () => undefined;
    const coordination = new SessionCoordination({
      registry: openCoordinatorRegistry({ dataDir, log: () => undefined }),
      roots: [root], home: root, run: () => Promise.reject(new Error('no git in this test')), disk,
      watcher: (change) => {
        onChange = change;
        return { watch: () => undefined, unwatch: () => undefined, close: () => undefined };
      },
    });
    closers.push(() => { coordination.close(); });
    const card = { id: 's-thread', cwd: worktree, state: 'done' as SessionState, engineSessionId: CONVERSATION as
      string | undefined, backgroundTasks: undefined };
    const forgotten: string[][] = [];
    coordination.bind({
      session: (id) => (id === card.id ? card : undefined), sessions: () => [card], emit: () => undefined,
      cliPids: () => null, cardReleased: () => opts.released ?? true,
      forgetCards: (ids) => { forgotten.push([...ids]); },
    });
    return { coordination, forgotten, touched, watcherEvent: (project) => { onChange(project); }, card };
  }

  const threadFile = (): string => path.join(main, '.rarog', 'threads', 'fix-checkout.md');

  /** Waits until a read of the project reached `needle`, then lets the read settle. */
  async function readReached(touched: readonly string[], needle: string): Promise<void> {
    await vi.waitFor(() => { expect(touched.some((line) => line.endsWith(needle))).toBe(true); },
      { timeout: 5_000, interval: 10 });
    await new Promise((resolve) => { setTimeout(resolve, 50); });
  }

  it('a gone pane with a merged thread file forgets the card, with no coordinator in the registry', async () => {
    writeThread({ merged: MERGED });
    const { coordination, forgotten } = wire();
    coordination.paneGone('s-thread');
    await vi.waitFor(() => { expect(forgotten).toEqual([['s-thread']]); }, { timeout: 5_000, interval: 10 });
  });

  it('a gone pane whose worktree is already removed reads the main checkout its path names', async () => {
    writeThread({ abandoned: ABANDONED });
    const { coordination, forgotten } = wire({ worktreeExists: false });
    coordination.paneGone('s-thread');
    await vi.waitFor(() => { expect(forgotten).toEqual([['s-thread']]); }, { timeout: 5_000, interval: 10 });
  });

  it('a pane gone before the merge is written: the watcher event that follows the write forgets the card', async () => {
    writeThread();
    const { coordination, forgotten, touched, watcherEvent } = wire();
    coordination.paneGone('s-thread');
    await readReached(touched, threadFile());
    expect(forgotten).toEqual([]);
    writeThread({ merged: MERGED });
    watcherEvent(main);
    await vi.waitFor(() => { expect(forgotten).toEqual([['s-thread']]); }, { timeout: 5_000, interval: 10 });
  });

  it.each<[string, () => void, string]>([
    ['no thread file', () => { mkdirSync(path.join(main, '.rarog', 'threads'), { recursive: true }); },
      path.join('.rarog', 'threads')],
    ['a thread directory that cannot be listed (a file)', () => {
      mkdirSync(path.join(main, '.rarog'), { recursive: true });
      writeFileSync(path.join(main, '.rarog', 'threads'), 'not a directory\n');
    }, path.join('.rarog', 'threads')],
    ['a damaged thread file', () => { writeThread({ session: 'not-a-uuid', merged: MERGED }); },
      path.join('threads', 'fix-checkout.md')],
    ['a thread of another conversation', () => { writeThread({ session: OTHER, merged: MERGED }); },
      path.join('threads', 'fix-checkout.md')],
  ])('%s keeps the card after the read', async (_label, prepare, needle) => {
    prepare();
    const { coordination, forgotten, touched } = wire();
    coordination.paneGone('s-thread');
    await readReached(touched, needle);
    expect(forgotten).toEqual([]);
  });

  it('a card the manager still holds stays after the read', async () => {
    writeThread({ merged: MERGED });
    const { coordination, forgotten, touched } = wire({ released: false });
    coordination.paneGone('s-thread');
    await readReached(touched, threadFile());
    expect(forgotten).toEqual([]);
  });
});
