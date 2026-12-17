/**
 * Visits of a terminal: `POST /api/term/:id/visit` and the `visitedAt` field of `GET /api/term`.
 *
 * A real `createTermFeature` behind a real router, over the herdr socket fake (`fake-term-herdr.ts`). A Rarog restart
 * is a second feature on the same data directory and the same fake herdr.
 * Sandbox: `listen()`, so run outside it.
 */
import { mkdir, mkdtemp, readFile, realpath, rm, writeFile } from 'node:fs/promises';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { PROTOCOL_VERSION, termListResponseSchema } from '@rarog/shared';
import { say } from '@rarog/shared/sentences';
import { type RarogConfig, loadConfig } from '../src/config.ts';
import { type Logger, createRouter } from '../src/router.ts';
import { SseHub } from '../src/sse.ts';
import { RAROG_TERM_TOKEN, TERM_HERDR_STATE_FILENAME } from '../src/term/herdr-backend.ts';
import { createTermFeature } from '../src/term/index.ts';
import { TERMINAL_VISITS_FILENAME, TERMINAL_VISITS_MAX_ENTRIES, TerminalVisits } from '../src/term/terminal-visits.ts';
import { FakeManager } from './fake-manager.ts';
import { FakeController, FakeHerdr } from './fake-term-herdr.ts';
import { createTestDevice } from './helpers/urzadzenie.ts';

const ORIGIN = 'https://rarog.example';

const cleanups: (() => Promise<void>)[] = [];
afterEach(async () => {
  while (cleanups.length > 0) await cleanups.pop()?.();
});

async function waitUntil(what: string, predicate: () => boolean | Promise<boolean>): Promise<void> {
  for (let i = 0; i < 400; i += 1) {
    if (await predicate()) return;
    await new Promise<void>((resolve) => { setTimeout(resolve, 5); });
  }
  throw new Error(`timed out waiting for: ${what}`);
}

interface Server {
  call(method: string, route: string, body?: unknown, headers?: Record<string, string>): Promise<{
    status: number; body: unknown;
  }>;
  /** Stops the server and disposes the terminal feature; panes in the fake herdr stay, as after a Rarog restart. */
  stop(): Promise<void>;
}

interface World {
  config: RarogConfig;
  herdr: FakeHerdr;
  project: string;
  /** Starts Rarog over this world's data directory and herdr; `term: false` = the feature is off. */
  start(opts?: { term?: boolean }): Promise<Server>;
}

async function world(): Promise<World> {
  const root = await realpath(await mkdtemp(join(tmpdir(), 'rarog-term-visits-')));
  const project = join(root, 'atlas');
  await mkdir(project);
  const config = loadConfig({
    RAROG_ORIGINS: ORIGIN,
    RAROG_PROJECT_ROOTS: root,
    RAROG_TERM: '1',
    RAROG_HERDR_LAUNCH: '1',
    RAROG_HERDR_BIN: '/usr/bin/true',
    RAROG_DATA_DIR: join(root, '.data'),
    HOME: root,
    PATH: '/usr/bin:/bin',
    TMPDIR: '/tmp',
  });
  const herdr = new FakeHerdr();
  const device = createTestDevice(config.dataDir, { epoch: config.epoch });
  const silent: Logger = { info: () => {}, error: () => {} };
  cleanups.push(async () => { await rm(root, { recursive: true, force: true }); });
  return {
    config, herdr, project,
    start: async (opts = {}) => {
      const term = opts.term === false ? null : await createTermFeature(config, silent, {
        herdrLaunchClient: () => herdr,
        herdrSpawn: () => new FakeController(),
      });
      if (opts.term !== false && term === null) throw new Error('the terminal feature did not start');
      await term?.ready;
      const manager = new FakeManager([]);
      const hub = new SseHub({ manager, serverStartId: 'start', protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0 });
      const server = http.createServer(createRouter({
        config, manager, hub, serverStartId: 'start', startedAtMs: Date.now(), logger: silent,
        devices: device.identity, ...(term === null ? {} : { term }),
      }));
      await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', resolve); });
      const base = `http://127.0.0.1:${String((server.address() as AddressInfo).port)}`;
      let stopped = false;
      const stop = async (): Promise<void> => {
        if (stopped) return;
        stopped = true;
        term?.dispose();
        hub.closeAll();
        server.closeAllConnections();
        await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
      };
      cleanups.push(stop);
      return {
        stop,
        call: async (method, route, body, headers = {}) => {
          const res = await fetch(`${base}${route}`, {
            method,
            headers: {
              ...device.headers,
              ...(method === 'GET' ? {} : { Origin: ORIGIN, 'Content-Type': 'application/json' }),
              ...headers,
            },
            ...(body === undefined ? {} : { body: JSON.stringify(body) }),
          });
          return { status: res.status, body: await res.json() as unknown };
        },
      };
    },
  };
}

type ListEntry = { id: string; visitedAt?: string };

async function listed(server: Server): Promise<ListEntry[]> {
  const res = await server.call('GET', '/api/term');
  expect(res.status).toBe(200);
  expect(termListResponseSchema.safeParse(res.body).success).toBe(true);
  return (res.body as { terminals: ListEntry[] }).terminals;
}

async function open(server: Server, cwd: string, slot: number | 'next' = 1): Promise<string> {
  const res = await server.call('POST', '/api/term', { cwd, slot });
  expect(res.status).toBe(200);
  return (res.body as { id: string }).id;
}

/** The pane of this terminal stands in herdr with its token (the handle has resolved). */
async function paneReady(w: World, id: string): Promise<void> {
  await waitUntil('pane with the terminal token', async () => {
    const panes = await w.herdr.listPanes();
    return panes.some((pane) => pane.tokens[RAROG_TERM_TOKEN] === id);
  });
}

async function visitsFile(w: World): Promise<string> {
  try {
    return await readFile(join(w.config.dataDir, TERMINAL_VISITS_FILENAME), 'utf8');
  } catch {
    return '';
  }
}

async function visit(server: Server, id: string): Promise<string> {
  const res = await server.call('POST', `/api/term/${id}/visit`);
  expect(res.status).toBe(200);
  return (res.body as { visitedAt: string }).visitedAt;
}

describe('POST /api/term/:id/visit — a person opened the terminal', () => {
  it('the time of the answer is listed, only on that terminal, and a later visit is later', async () => {
    const w = await world();
    const server = await w.start();
    const first = await open(server, w.project);
    const second = await open(server, w.project, 'next');
    const never = await open(server, w.project, 'next');

    const firstAt = await visit(server, first);
    const secondAt = await visit(server, second);
    expect(Date.parse(secondAt)).toBeGreaterThan(Date.parse(firstAt));

    const list = await listed(server);
    expect(list.find((entry) => entry.id === first)?.visitedAt).toBe(firstAt);
    expect(list.find((entry) => entry.id === second)?.visitedAt).toBe(secondAt);
    expect(list.find((entry) => entry.id === never)).not.toHaveProperty('visitedAt');
  });

  it('an unknown id and a server without terminals are 404', async () => {
    const w = await world();
    const on = await w.start();
    expect(await on.call('POST', '/api/term/0123456789abcdef/visit'))
      .toMatchObject({ status: 404, body: { messageRef: say('term.not-found').ref } });
    const off = await w.start({ term: false });
    expect(await off.call('POST', '/api/term/0123456789abcdef/visit'))
      .toMatchObject({ status: 404, body: { messageRef: say('term.disabled').ref } });
  });

  it('the visit survives a Rarog restart', async () => {
    const w = await world();
    const first = await w.start();
    const id = await open(first, w.project);
    await paneReady(w, id);
    const at = await visit(first, id);
    await waitUntil('visit on disk', async () => (await visitsFile(w)).includes(at));
    await first.stop();

    const restarted = await w.start();
    expect((await listed(restarted)).find((entry) => entry.id === id)?.visitedAt).toBe(at);
  });

  it('closing the terminal forgets the visit: the next shell of the same slot has none', async () => {
    const w = await world();
    const server = await w.start();
    const id = await open(server, w.project);
    await paneReady(w, id);
    const at = await visit(server, id);
    await waitUntil('visit on disk', async () => (await visitsFile(w)).includes(at));

    expect((await server.call('DELETE', `/api/term/${id}`)).status).toBe(200);
    await waitUntil('visit gone from disk', async () => !(await visitsFile(w)).includes(at));
    expect(await open(server, w.project)).toBe(id);
    expect((await listed(server)).find((entry) => entry.id === id)).not.toHaveProperty('visitedAt');
  });

  it('a pane the idle reaper closed at start forgets the visit', async () => {
    const w = await world();
    const first = await w.start();
    const id = await open(first, w.project);
    await paneReady(w, id);
    const at = await visit(first, id);
    await waitUntil('visit on disk', async () => (await visitsFile(w)).includes(at));
    await first.stop();

    const stateFile = join(w.config.dataDir, TERM_HERDR_STATE_FILENAME);
    const state = JSON.parse(await readFile(stateFile, 'utf8')) as Record<string, { seen: number }>;
    const monthAgo = Date.now() - 30 * 24 * 3600 * 1000;
    for (const pane of Object.values(state)) pane.seen = monthAgo;
    await writeFile(stateFile, JSON.stringify(state));

    const restarted = await w.start();
    expect(await w.herdr.listPanes()).toEqual([]);
    expect(await open(restarted, w.project)).toBe(id);
    expect((await listed(restarted)).find((entry) => entry.id === id)).not.toHaveProperty('visitedAt');
  });
});

describe('Close Project (`closeAndWait`) and the visit', () => {
  it.each([[true, false], [false, true]])('closed: %s → the visit stays: %s', async (closes, stays) => {
    const w = await world();
    const server = await w.start();
    const id = await open(server, w.project);
    await paneReady(w, id);
    const at = await visit(server, id);
    await waitUntil('visit on disk', async () => (await visitsFile(w)).includes(at));
    await server.stop();

    if (!closes) w.herdr.closePane = async () => { throw new Error('refused'); };
    const silent: Logger = { info: () => {}, error: () => {} };
    const term = await createTermFeature(w.config, silent, {
      herdrLaunchClient: () => w.herdr, herdrSpawn: () => new FakeController(),
    });
    if (term === null) throw new Error('the terminal feature did not start');
    cleanups.push(async () => { term.dispose(); });
    await term.ready;
    expect(await term.closeAndWait(id, 300)).toBe(closes);
    const again = term.open(w.project, 1);
    expect(again.ok && again.id).toBe(id);
    expect(term.list().find((entry) => entry.id === id)?.visitedAt).toBe(stays ? at : undefined);
  });
});

describe('TerminalVisits', () => {
  const idOf = (n: number): string => n.toString(16).padStart(16, '0');

  it('a clock that went back still gives a later visit a later time', () => {
    let now = 1_000_000;
    const visits = new TerminalVisits({ now: () => now, log: () => {} });
    const first = visits.visit(idOf(1));
    now = 500_000;
    expect(Date.parse(visits.visit(idOf(2)))).toBeGreaterThan(Date.parse(first));
  });

  it('past the cap the oldest visit leaves', () => {
    const visits = new TerminalVisits({ now: () => 1_000, log: () => {} });
    for (let n = 0; n <= TERMINAL_VISITS_MAX_ENTRIES; n += 1) visits.visit(idOf(n));
    expect(visits.at(idOf(0))).toBeUndefined();
    expect(visits.at(idOf(1))).toBeDefined();
  });

  it.each(['not json', '{"format":2,"visits":[]}', '{"format":1,"visits":[{"id":"../x","at":"2030-01-01T00:00:00.000Z"}]}',
    '{"format":1,"visits":[{"id":"0000000000000001","at":"+275760-09-13T00:00:00.000Z"}]}'])(
    'an unreadable file (%s) gives an empty store and one log line', async (text) => {
      const w = await world();
      await mkdir(w.config.dataDir, { recursive: true });
      await writeFile(join(w.config.dataDir, TERMINAL_VISITS_FILENAME), text);
      const lines: string[] = [];
      const visits = new TerminalVisits({ dataDir: w.config.dataDir, now: () => 1_000, log: (line) => { lines.push(line); } });
      expect(visits.at(idOf(1))).toBeUndefined();
      expect(lines).toHaveLength(1);
    },
  );
});
