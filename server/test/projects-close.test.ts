/**
 * Close Project (`projects/close.ts`) over fakes of the sessions, the supervisor and the terminals, a real open
 * projects store and resolutions given per directory: the refusals before any close, which close each card gets, the
 * counts and `left`, the second sweep, the closing mark and when the key leaves the store. The checked close of one
 * pane is tested in `herdr-project-close.test.ts`, the Codex card's own close refusal in `codex-status.test.ts`, the
 * store's file in `projects-store.test.ts`. The last blocks run the route and the demo's mock panes.
 */
import { mkdtemp } from 'node:fs/promises';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import type { ServerEvent, SessionSummary } from '@rarog/shared';
import {
  PROJECT_CLOSE_HERDR_UNAVAILABLE_ERROR, PROJECT_CLOSE_LAUNCH_OFF_ERROR, PROJECT_CLOSE_SEND_OFF_ERROR,
  PROJECT_CLOSE_TERMS_NOT_READY_ERROR, PROJECT_CLOSING_ERROR, PROJECT_RESTARTING_ERROR, projectCloseResponseSchema,
} from '@rarog/shared/rest';
import { foreign, say } from '@rarog/shared/sentences';
import { createOpenProjects } from '../src/bootstrap/projects.ts';
import { loadConfig } from '../src/config.ts';
import { createMockHerdr } from '../src/demo/mock-herdr.ts';
import { HerdrGoneError, HerdrNotOwnedError } from '../src/herdr/types.ts';
import type { HerdrProjectScope } from '../src/herdr/types.ts';
import type { ProjectResolution } from '../src/project-root.ts';
import {
  type ClosableSessions, type ClosableTerminals, type ProjectCloseOutcome, type ProjectCloser, type ProjectCloserOptions,
  createProjectCloser,
} from '../src/projects/close.ts';
import { observeOpenProjects } from '../src/projects/observer.ts';
import { type OpenProjectStore, openProjectStore } from '../src/projects/store.ts';
import { createRouter } from '../src/router.ts';
import { NotFoundError } from '../src/sessions/errors.ts';
import { createManager } from '../src/sessions/manager.ts';
import { SseHub } from '../src/sse.ts';
import { FakeManager, makeSummary } from './fake-manager.ts';
import { createTestDevice } from './helpers/urzadzenie.ts';
import { demoContentPl } from '../src/demo/content/pl.ts';

const ATLAS = '/Users/demo/Projects/atlas';
const WORKTREE = `${ATLAS}/.claude/worktrees/mockups`;
const QUILL = '/Users/demo/Projects/quill';
const T1 = '0000000000000001';
const T2 = '0000000000000002';
const T3 = '0000000000000003';

/** The project of a directory: a worktree under `.claude/worktrees/` belongs to its main checkout, any other directory
 * is its own project (its real path drops a trailing `/`). */
function resolution(cwd: string): ProjectResolution {
  const at = cwd.indexOf('/.claude/worktrees/');
  return at === -1 ? { kind: 'none', real: cwd.replace(/\/+$/u, '') } : { kind: 'root', root: cwd.slice(0, at) };
}

const tick = (ms = 0): Promise<void> => new Promise((resolve) => { setTimeout(resolve, ms); });

class FakeSessions implements ClosableSessions {
  readonly cards = new Map<string, SessionSummary>();
  readonly restarting = new Set<string>();
  readonly keys = new Map<string, string>();
  readonly closed: { id: string; scope: HerdrProjectScope }[] = [];
  readonly errors = new Map<string, Error>();
  /** Runs inside every close, before it answers (a session that starts meanwhile). */
  onClose: ((id: string) => void) | null = null;

  add(summary: Partial<SessionSummary> & { id: string; cwd: string }): void {
    this.cards.set(summary.id, makeSummary({ state: 'waiting-input', ...summary }));
  }

  list(): SessionSummary[] {
    return [...this.cards.values()];
  }

  close(id: string, opts: { closePanel: true; project: HerdrProjectScope }): Promise<void> {
    this.closed.push({ id, scope: opts.project });
    this.onClose?.(id);
    const err = this.errors.get(id);
    if (err !== undefined) return Promise.reject(err);
    if (!this.cards.delete(id)) return Promise.reject(new NotFoundError(say('rest.session-not-found')));
    return Promise.resolve();
  }

  isRestarting(id: string): boolean {
    return this.restarting.has(id);
  }

  herdrKeyOf(id: string): string | undefined {
    return this.keys.get(id);
  }
}

/** The supervisor's checked close: the card leaves the list later, as the lifecycle `gone` takes it off. */
class FakeSupervisor {
  available = true;
  readOnly = false;
  readonly calls: { key: string; engine: string; scope: HerdrProjectScope }[] = [];
  readonly errors = new Map<string, Error>();
  constructor(private readonly sessions: FakeSessions, private readonly cardOf: (key: string) => string) {}

  status(): { available: boolean; readOnly: boolean; agentCount: number; canLaunch: boolean } {
    return { available: this.available, readOnly: this.readOnly, agentCount: 0, canLaunch: true };
  }

  closeForProject(key: string, scope: HerdrProjectScope): Promise<void> {
    this.calls.push({ key, engine: scope.engine, scope });
    const err = this.errors.get(key);
    if (err === undefined || err instanceof HerdrGoneError) {
      setTimeout(() => { this.sessions.cards.delete(this.cardOf(key)); }, 20);
    }
    return err === undefined ? Promise.resolve() : Promise.reject(err);
  }
}

/** Rarog terminals: a closed pane takes the card running in it off the list a moment later. */
class FakeTerminals implements ClosableTerminals {
  readonly entries = new Map<string, string>();
  readonly survivors = new Set<string>();
  readonly closed: string[] = [];
  readonly adoptionWaits: number[] = [];
  adopted = true;
  /** A close that waits until the test lets it go. */
  hold: Promise<void> | null = null;
  /** Runs inside every close, before it answers (the agent in the terminal exits meanwhile). */
  onClose: ((id: string) => void) | null = null;
  constructor(private readonly sessions: FakeSessions) {}

  list(): { id: string; cwd: string }[] {
    return [...this.entries].map(([id, cwd]) => ({ id, cwd }));
  }

  async closeAndWait(id: string): Promise<boolean> {
    this.closed.push(id);
    this.onClose?.(id);
    if (this.hold !== null) await this.hold;
    this.entries.delete(id);
    if (this.survivors.has(id)) return false;
    setTimeout(() => {
      for (const card of this.sessions.list()) if (card.termId === id) this.sessions.cards.delete(card.id);
    }, 20);
    return true;
  }

  adoptedWithin(ms: number): Promise<boolean> {
    this.adoptionWaits.push(ms);
    return Promise.resolve(this.adopted);
  }
}

interface Harness {
  closer: ProjectCloser;
  store: OpenProjectStore;
  sessions: FakeSessions;
  supervisor: FakeSupervisor;
  terminals: FakeTerminals;
  /** Calls of the observer's `settled`, with the list the store held at that moment. */
  settled: string[][];
  heard: string[][];
  /** Runs inside the observer's `settled` (a session that starts while the last summaries resolve). */
  onSettled: (() => void) | null;
}

function harness(opts: Partial<Pick<ProjectCloserOptions, 'killswitches'>> & {
  open?: string[]; noSupervisor?: boolean; noTerminals?: boolean;
  /** The store's write of a removal fails: `remove` answers `not-written` and keeps the key. */
  removalNotWritten?: boolean;
} = {}): Harness {
  const store = openProjectStore({
    log: () => undefined, seed: (opts.open ?? [ATLAS, QUILL]).map((key) => ({ identity: key, key })),
  });
  const sessions = new FakeSessions();
  const supervisor = new FakeSupervisor(sessions, (key) => [...sessions.keys].find(([, k]) => k === key)?.[0] ?? '');
  const terminals = new FakeTerminals(sessions);
  const settled: string[][] = [];
  const heard: string[][] = [];
  store.onChange(() => { heard.push(store.list().map((p) => `${p.key}${p.closing === true ? ' closing' : ''}`)); });
  const hooks: Pick<Harness, 'onSettled'> = { onSettled: null };
  const closer = createProjectCloser({
    store: opts.removalNotWritten === true
      ? {
        identityOf: (key) => store.identityOf(key),
        setClosing: (key, closing) => store.setClosing(key, closing),
        remove: () => Promise.resolve('not-written' as const),
      }
      : store,
    observer: {
      settled: () => {
        settled.push(store.list().map((p) => p.key));
        hooks.onSettled?.();
        return Promise.resolve();
      },
    },
    resolver: { resolve: (cwd) => Promise.resolve(resolution(cwd)) },
    sessions,
    supervisor: opts.noSupervisor === true ? null : supervisor,
    terminals: opts.noTerminals === true ? null : terminals,
    killswitches: opts.killswitches === undefined ? { send: true, launch: true } : opts.killswitches,
    inWorkArea: (cwd) => cwd.startsWith('/Users/demo/Projects/'),
    log: () => undefined,
    goneWaitMs: 500,
    pollMs: 5,
  });
  // The harness is the object `settled` reads its hook from, so a test sets `onSettled` on it.
  return Object.assign(hooks, { closer, store, sessions, supervisor, terminals, settled, heard });
}

const keys = (store: OpenProjectStore): string[] => store.list().map((p) => `${p.key}${p.closing === true ? ' closing' : ''}`);

async function closeOk(h: Harness, key: string): Promise<{ closed: { sessions: number; terminals: number }; left: unknown[] }> {
  const outcome = await h.closer.close(key);
  if (!outcome.ok) throw new Error(`refused: ${outcome.error}`);
  return projectCloseResponseSchema.parse(outcome.answer);
}

describe('Close Project: what closes and what the answer counts', () => {
  it('3 Claude sessions and 2 terminals: {3, 2}, nothing left, and the key leaves the store', async () => {
    const h = harness();
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.sessions.add({ id: 'a2', cwd: `${ATLAS}/` });
    h.sessions.add({ id: 'a3', cwd: WORKTREE, projectRoot: ATLAS, state: 'done' });
    h.sessions.add({ id: 'q1', cwd: QUILL });
    h.terminals.entries.set(T1, ATLAS);
    h.terminals.entries.set(T2, ATLAS);
    h.terminals.entries.set(T3, QUILL);

    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 3, terminals: 2 }, left: [] });
    expect(h.sessions.closed.map((c) => c.id)).toEqual(['a1', 'a2', 'a3']);
    expect(h.terminals.closed).toEqual([T1, T2]);
    expect(h.sessions.list().map((s) => s.id)).toEqual(['q1']);
    expect(keys(h.store)).toEqual([QUILL]);
    // The closing mark first, then the observer settles while the key is still stored, then the key leaves.
    expect(h.heard).toEqual([[`${ATLAS} closing`, QUILL], [QUILL]]);
    expect(h.settled).toEqual([[ATLAS, QUILL]]);
  });

  it('a project with no session and no terminal: {0, 0}, and the key leaves the store', async () => {
    const h = harness();
    h.sessions.add({ id: 'q1', cwd: QUILL });
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 0, terminals: 0 }, left: [] });
    expect(h.sessions.closed).toEqual([]);
    expect(keys(h.store)).toEqual([QUILL]);
  });

  it('a key off the list with nothing alive: {0, 0}, and a retry after a lost answer gets the same', async () => {
    const h = harness({ open: [QUILL] });
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 0, terminals: 0 }, left: [] });
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 0, terminals: 0 }, left: [] });
    expect(keys(h.store)).toEqual([QUILL]);
    expect(h.heard).toEqual([]);
  });

  it('a key off the list while its sessions and terminals live: all of them close, with the real counts', async () => {
    const h = harness({ open: [QUILL] });
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.sessions.add({ id: 'a2', cwd: WORKTREE, projectRoot: ATLAS });
    h.terminals.entries.set(T1, WORKTREE);
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 2, terminals: 1 }, left: [] });
    expect(keys(h.store)).toEqual([QUILL]);
  });

  it('a Codex in a herdr tab outside Rarog: the supervisor\'s checked close ends it, counted as a session', async () => {
    const h = harness();
    h.sessions.add({ id: 'cx', cwd: ATLAS, engine: 'codex', outOfScope: true });
    h.sessions.keys.set('cx', 'w1:p7');
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 1, terminals: 0 }, left: [] });
    expect(h.supervisor.calls.map(({ key, engine }) => ({ key, engine }))).toEqual([{ key: 'w1:p7', engine: 'codex' }]);
    // The scope proves the pane's directory against the project being closed.
    const scope = h.supervisor.calls[0]?.scope;
    expect(await scope?.belongs(WORKTREE)).toBe(true);
    expect(await scope?.belongs(QUILL)).toBe(false);
    expect(h.sessions.closed).toEqual([]);
    expect(keys(h.store)).toEqual([QUILL]);
  });

  it('a Codex out of the work area opens no project, so a close does not reach it either', async () => {
    const h = harness();
    h.sessions.add({ id: 'cx', cwd: '/Volumes/other/atlas', engine: 'codex', outOfScope: true });
    h.sessions.add({ id: 'far', cwd: '/Volumes/other/atlas', outOfScope: true });
    h.sessions.keys.set('cx', 'w1:p7');
    expect(await closeOk(h, '/Volumes/other/atlas')).toEqual({ closed: { sessions: 0, terminals: 0 }, left: [] });
    expect(h.supervisor.calls).toEqual([]);
    expect(h.sessions.closed).toEqual([]);
  });

  it('a Codex and a Claude in Rarog terminals: closed with their terminals and counted once, as sessions', async () => {
    const h = harness();
    h.sessions.add({ id: 'cx', cwd: ATLAS, engine: 'codex', outOfScope: true, termId: T1 });
    h.sessions.keys.set('cx', 'w1:p7');
    h.sessions.add({ id: 'cl', cwd: ATLAS, termId: T2 });
    h.terminals.entries.set(T1, ATLAS);
    h.terminals.entries.set(T2, ATLAS);
    h.terminals.entries.set(T3, ATLAS);
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 2, terminals: 1 }, left: [] });
    expect(h.terminals.closed).toEqual([T1, T2, T3]);
    expect(h.sessions.closed).toEqual([]);
    expect(h.supervisor.calls).toEqual([]);
  });

  it('a Claude card closes with the project scope: a pane in the tab outside the project is not the project\'s', async () => {
    const h = harness();
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    await closeOk(h, ATLAS);
    const scope = h.sessions.closed[0]?.scope;
    expect(scope?.engine).toBe('claude');
    expect(await scope?.belongs(WORKTREE)).toBe(true);
    expect(await scope?.belongs(QUILL)).toBe(false);
  });

  it('another engine already in the Codex pane (a successor): the pane untouched, `left: failed`, the key stays', async () => {
    const h = harness();
    h.sessions.add({ id: 'cx', cwd: ATLAS, engine: 'codex', outOfScope: true });
    h.sessions.keys.set('cx', 'w1:p7');
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.supervisor.errors.set('w1:p7', new HerdrNotOwnedError(foreign('another engine')));
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 1, terminals: 0 }, left: [{ id: 'cx', reason: 'failed' }] });
    expect(h.sessions.list().map((s) => s.id)).toEqual(['cx']);
    expect(keys(h.store)).toEqual([ATLAS, QUILL]);
    expect(h.settled).toEqual([]);
  });

  it('a session already closed elsewhere (herdr, another device) counts as closed', async () => {
    const h = harness();
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.sessions.add({ id: 'cx', cwd: ATLAS, engine: 'codex', outOfScope: true });
    h.sessions.keys.set('cx', 'w1:p7');
    // The card goes while the close of the other one runs; the Codex pane is gone when the supervisor reads it.
    h.sessions.onClose = () => { h.sessions.cards.delete('a1'); };
    h.supervisor.errors.set('w1:p7', new HerdrGoneError(foreign('no agent at the pane')));
    h.sessions.add({ id: 'a2', cwd: ATLAS });
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 3, terminals: 0 }, left: [] });
    expect(keys(h.store)).toEqual([QUILL]);
  });

  it('a terminal in a worktree with no live session closes with the project', async () => {
    const h = harness();
    h.terminals.entries.set(T1, WORKTREE);
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 0, terminals: 1 }, left: [] });
    expect(keys(h.store)).toEqual([QUILL]);
  });

  it('a terminal pane that outlives its close: `left: failed`, the key stays and loses the closing mark', async () => {
    const h = harness();
    h.terminals.entries.set(T1, ATLAS);
    h.terminals.entries.set(T2, ATLAS);
    h.terminals.survivors.add(T2);
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 0, terminals: 1 }, left: [{ id: T2, reason: 'failed' }] });
    expect(keys(h.store)).toEqual([ATLAS, QUILL]);
    expect(h.heard.at(-1)).toEqual([ATLAS, QUILL]);
  });

  it('a removal the store could not write: 500 internal after the closes, the key stays without the closing mark', async () => {
    const h = harness({ removalNotWritten: true });
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.terminals.entries.set(T1, ATLAS);
    expect(await h.closer.close(ATLAS)).toEqual({ ok: false, status: 500, error: 'internal', sentence: say('rest.internal') });
    expect(h.sessions.closed.map((c) => c.id)).toEqual(['a1']);
    expect(h.terminals.closed).toEqual([T1]);
    expect(keys(h.store)).toEqual([ATLAS, QUILL]);
    expect(h.heard.at(-1)).toEqual([ATLAS, QUILL]);
  });

  it('a card in a terminal that outlives its close is left once, by its session id', async () => {
    const h = harness();
    h.sessions.add({ id: 'cl', cwd: ATLAS, termId: T1 });
    h.terminals.entries.set(T1, ATLAS);
    h.terminals.survivors.add(T1);
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 0, terminals: 0 }, left: [{ id: 'cl', reason: 'failed' }] });
    expect(h.sessions.closed).toEqual([]);
  });

  it('a terminal that outlives its close after the card in it left: the terminal is left and the key stays', async () => {
    const h = harness();
    h.sessions.add({ id: 'cl', cwd: ATLAS, termId: T1 });
    h.terminals.entries.set(T1, ATLAS);
    h.terminals.survivors.add(T1);
    // The agent in the terminal exits while the pane close fails: its card goes, the shell stays.
    h.terminals.onClose = () => { h.sessions.cards.delete('cl'); };
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 1, terminals: 0 }, left: [{ id: T1, reason: 'failed' }] });
    expect(keys(h.store)).toEqual([ATLAS, QUILL]);
  });

  it('without the terminal feature (`RAROG_TERM=0`) terminals are skipped and nothing waits for their adoption', async () => {
    const h = harness({ noTerminals: true });
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.terminals.entries.set(T1, ATLAS);
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 1, terminals: 0 }, left: [] });
    expect(h.terminals.closed).toEqual([]);
    expect(h.terminals.adoptionWaits).toEqual([]);
  });
});

describe('Close Project: sessions that start during the close', () => {
  it('a session started during the first sweep: the second sweep closes it', async () => {
    const h = harness();
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.sessions.onClose = (id) => { if (id === 'a1') h.sessions.add({ id: 'a2', cwd: WORKTREE, projectRoot: ATLAS }); };
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 2, terminals: 0 }, left: [] });
    expect(h.sessions.closed.map((c) => c.id)).toEqual(['a1', 'a2']);
    expect(keys(h.store)).toEqual([QUILL]);
  });

  it('a session started during the second sweep stays in `left` and keeps the project open', async () => {
    const h = harness();
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.sessions.onClose = (id) => {
      if (id === 'a1') h.sessions.add({ id: 'a2', cwd: ATLAS });
      if (id === 'a2') h.sessions.add({ id: 'a3', cwd: ATLAS });
    };
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 2, terminals: 0 }, left: [{ id: 'a3', reason: 'failed' }] });
    expect(keys(h.store)).toEqual([ATLAS, QUILL]);
  });

  it('a session started while the observer settles is left and keeps the key, without the closing mark', async () => {
    const h = harness();
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.onSettled = () => { h.sessions.add({ id: 'late', cwd: WORKTREE, projectRoot: ATLAS }); };
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 1, terminals: 0 }, left: [{ id: 'late', reason: 'failed' }] });
    expect(keys(h.store)).toEqual([ATLAS, QUILL]);
  });
});

describe('Close Project: refusals before any close', () => {
  it.each([
    ['no herdr integration', { noSupervisor: true }, () => undefined, 409, PROJECT_CLOSE_HERDR_UNAVAILABLE_ERROR,
      'project.herdr-unavailable'],
    ['the herdr socket does not answer', {}, (h: Harness) => { h.supervisor.available = false; }, 409,
      PROJECT_CLOSE_HERDR_UNAVAILABLE_ERROR, 'project.herdr-unavailable'],
    ['`RAROG_HERDR_SEND=0`', { killswitches: { send: false, launch: true } }, () => undefined, 400,
      PROJECT_CLOSE_SEND_OFF_ERROR, 'project.send-off'],
    ['a read-only write channel', {}, (h: Harness) => { h.supervisor.readOnly = true; }, 400,
      PROJECT_CLOSE_SEND_OFF_ERROR, 'project.send-off'],
    ['`RAROG_HERDR_LAUNCH=0`', { killswitches: { send: true, launch: false } }, () => undefined, 400,
      PROJECT_CLOSE_LAUNCH_OFF_ERROR, 'project.launch-off'],
    ['a session of the project restarting', {}, (h: Harness) => { h.sessions.restarting.add('a1'); }, 409,
      PROJECT_RESTARTING_ERROR, 'project.restarting'],
    ['terminals not adopted within the wait', {}, (h: Harness) => { h.terminals.adopted = false; }, 409,
      PROJECT_CLOSE_TERMS_NOT_READY_ERROR, 'project.terms-not-ready'],
  ] as const)('%s', async (_name, opts, arrange, status, error, sentence) => {
    const h = harness(opts);
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    h.terminals.entries.set(T1, ATLAS);
    arrange(h);
    const outcome = await h.closer.close(ATLAS);
    expect(outcome).toEqual({ ok: false, status, error, sentence: say(sentence) });
    expect(h.sessions.closed).toEqual([]);
    expect(h.terminals.closed).toEqual([]);
    expect(h.heard).toEqual([]);
    expect(keys(h.store)).toEqual([ATLAS, QUILL]);
  });

  it('a restart in another project refuses nothing', async () => {
    const h = harness();
    h.sessions.add({ id: 'q1', cwd: QUILL });
    h.sessions.restarting.add('q1');
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 0, terminals: 0 }, left: [] });
  });

  it('the demo has no killswitch refusal: its panes are a mock', async () => {
    const h = harness({ killswitches: null });
    h.sessions.add({ id: 'a1', cwd: ATLAS });
    expect(await closeOk(h, ATLAS)).toEqual({ closed: { sessions: 1, terminals: 0 }, left: [] });
  });

  it('a second close while one runs: 409 project-closing, and the first one ends normally', async () => {
    const h = harness();
    h.terminals.entries.set(T1, ATLAS);
    let release = (): void => undefined;
    h.terminals.hold = new Promise((resolve) => { release = resolve; });
    const first = h.closer.close(ATLAS);
    await tick();
    expect(await h.closer.close(ATLAS)).toEqual({
      ok: false, status: 409, error: PROJECT_CLOSING_ERROR, sentence: say('project.closing'),
    });
    expect(keys(h.store)).toEqual([`${ATLAS} closing`, QUILL]);
    release();
    expect(await first).toMatchObject({ ok: true, answer: { closed: { sessions: 0, terminals: 1 }, left: [] } });
    expect(keys(h.store)).toEqual([QUILL]);
  });
});

describe('Close Project: a late summary cannot reopen the key', () => {
  it('the card\'s last summary resolves after the card left the list: the key still leaves the store', async () => {
    const store = openProjectStore({ log: () => undefined, seed: [{ identity: ATLAS, key: ATLAS }] });
    const listeners: ((scope: string, seq: number | null, ev: ServerEvent) => void)[] = [];
    const sessions = new FakeSessions();
    sessions.add({ id: 'cx', cwd: ATLAS, engine: 'codex', outOfScope: true });
    sessions.keys.set('cx', 'w1:p7');
    let slow: (() => void) | null = null;
    const resolver = {
      resolve: (cwd: string): Promise<ProjectResolution> => (slow === null
        ? Promise.resolve(resolution(cwd))
        : new Promise((resolve) => { slow = () => { resolve(resolution(cwd)); }; })),
    };
    const observer = observeOpenProjects({
      store, resolver, sessions: { list: () => sessions.list(), onEvent: (cb) => { listeners.push(cb); } },
      inWorkArea: () => true,
    });
    await observer.settled();
    // The lifecycle `gone` of the Codex pane: the card's closed summary goes out, then the card leaves the list.
    const supervisor = {
      status: () => ({ available: true, readOnly: false, agentCount: 0, canLaunch: true }),
      closeForProject: (): Promise<void> => {
        setTimeout(() => {
          const card = sessions.cards.get('cx');
          slow = () => undefined;
          if (card !== undefined) for (const cb of listeners) cb('global', 1, { type: 'session-changed', session: card });
          sessions.cards.delete('cx');
          setTimeout(() => { slow?.(); }, 30);
        }, 10);
        return Promise.resolve();
      },
    };
    const closer = createProjectCloser({
      store, observer, resolver, sessions, supervisor, terminals: null, killswitches: null, inWorkArea: () => true,
      log: () => undefined, goneWaitMs: 500, pollMs: 5,
    });
    const outcome = await closer.close(ATLAS);
    expect(outcome).toMatchObject({ ok: true, answer: { closed: { sessions: 1, terminals: 0 }, left: [] } });
    await tick(50);
    expect(store.list()).toEqual([]);
  });
});

// ---------------------------------------------------------------------------------------------------------------
// The route
// ---------------------------------------------------------------------------------------------------------------

const ORIGIN = 'http://localhost:8930';
const servers: http.Server[] = [];
afterEach(async () => {
  for (const server of servers.splice(0)) {
    server.closeAllConnections();
    await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
  }
});

async function route(closer: ProjectCloser | undefined): Promise<{ base: string; headers: Record<string, string> }> {
  const dataDir = await mkdtemp(join(tmpdir(), 'rarog-pclose-'));
  const config = loadConfig({ RAROG_DEMO: '1', RAROG_DATA_DIR: dataDir, RAROG_ORIGINS: ORIGIN });
  const device = createTestDevice(dataDir, { epoch: config.epoch });
  const manager = new FakeManager([]);
  const hub = new SseHub({ manager, serverStartId: 'start', protocolVersion: 1, heartbeatMs: 0 });
  const server = http.createServer(createRouter({
    config, manager, hub, serverStartId: 'start', startedAtMs: Date.now(), logger: { info: () => {}, error: () => {} },
    devices: device.identity, ...(closer === undefined ? {} : { projectCloser: closer }),
  }));
  servers.push(server);
  await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  return {
    base: `http://127.0.0.1:${String((server.address() as AddressInfo).port)}`,
    headers: { ...device.headers, Origin: ORIGIN, 'Content-Type': 'application/json' },
  };
}

describe('POST /api/projects/close', () => {
  it('answers the closer\'s outcome: 200 with the counts, a refusal with its code and sentence', async () => {
    const answers: ProjectCloseOutcome[] = [
      { ok: true, answer: { closed: { sessions: 2, terminals: 1 }, left: [] } },
      { ok: false, status: 409, error: PROJECT_CLOSING_ERROR, sentence: say('project.closing') },
    ];
    const asked: string[] = [];
    const { base, headers } = await route({
      close: (key) => { asked.push(key); return Promise.resolve(answers[Math.min(asked.length, 2) - 1] as ProjectCloseOutcome); },
    });
    const post = (body: unknown): Promise<Response> => fetch(`${base}/api/projects/close`, {
      method: 'POST', headers, body: JSON.stringify(body),
    });
    const ok = await post({ key: ATLAS });
    expect(ok.status).toBe(200);
    expect(await ok.json()).toEqual({ closed: { sessions: 2, terminals: 1 }, left: [] });
    const refused = await post({ key: ATLAS });
    expect(refused.status).toBe(409);
    expect(await refused.json()).toMatchObject({
      error: PROJECT_CLOSING_ERROR, message: say('project.closing').text, messageRef: { code: 'project.closing' },
    });
    expect(asked).toEqual([ATLAS, ATLAS]);
    expect((await post({ key: '' })).status).toBe(400);
    expect((await post({ key: ATLAS, extra: 1 })).status).toBe(400);
    expect(asked).toHaveLength(2);
    expect((await fetch(`${base}/api/projects/close`, { headers })).status).toBe(405);
  });

  it('a server without a closer has no such route', async () => {
    const { base, headers } = await route(undefined);
    const res = await fetch(`${base}/api/projects/close`, { method: 'POST', headers, body: JSON.stringify({ key: ATLAS }) });
    expect(res.status).toBe(404);
  });
});

// ---------------------------------------------------------------------------------------------------------------
// The demo: the same close over the mock panes
// ---------------------------------------------------------------------------------------------------------------

describe('Close Project in the demo', () => {
  it('closes every card of a demo project over the mock panes, a card without a pane by forgetting it', async () => {
    const dataDir = await mkdtemp(join(tmpdir(), 'rarog-pclose-demo-'));
    const config = loadConfig({ RAROG_DEMO: '1', RAROG_DATA_DIR: dataDir });
    const mock = createMockHerdr(demoContentPl);
    const manager = await createManager({
      ...config, demoContent: demoContentPl, herdrSupervisor: mock.supervisor, herdrDeps: mock.deps,
    });
    await manager.ready;
    const projects = createOpenProjects(config, { sessions: manager, coordination: null, log: () => undefined });
    await projects.observer.settled();
    const ofAtlas = (): string[] => manager.list().filter((s) => (s.projectRoot ?? s.cwd) === ATLAS).map((s) => s.id);
    const before = ofAtlas().length;
    expect(before).toBeGreaterThan(1);
    const closer = createProjectCloser({
      store: projects.store, observer: projects.observer, resolver: projects.resolver,
      sessions: {
        list: () => manager.list(), close: async (id, opts) => { await manager.close(id, opts); },
        isRestarting: (id) => manager.isRestarting?.(id) ?? false, herdrKeyOf: (id) => manager.herdrKeyOf?.(id),
      },
      supervisor: mock.supervisor, terminals: null, killswitches: null, log: () => undefined,
    });
    expect(await closer.close(ATLAS)).toEqual({
      ok: true, answer: { closed: { sessions: before, terminals: 0 }, left: [] },
    });
    expect(ofAtlas()).toEqual([]);
    expect(projects.store.list().map((p) => p.key)).not.toContain(ATLAS);
    await projects.observer.settled();
    expect(projects.store.list().map((p) => p.key)).not.toContain(ATLAS);
    mock.dispose();
    await manager.dispose();
  });
});
