/**
 * Terminal name given by the user: `PATCH /api/term/:id {name}` and the `name` field of `GET /api/term`.
 *
 * A real `createTermFeature` behind a real router, over the herdr socket fake (`fake-term-herdr.ts`). A Rarog restart
 * is a second feature on the same data directory and the same fake herdr: the name comes back through adoption.
 * Sandbox: `listen()`, so run outside it.
 */
import { mkdir, mkdtemp, readFile, realpath, rm } from 'node:fs/promises';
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
  const root = await realpath(await mkdtemp(join(tmpdir(), 'rarog-term-rename-')));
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

type ListEntry = { id: string; name?: string };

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

async function stateFile(w: World): Promise<string> {
  try {
    return await readFile(join(w.config.dataDir, TERM_HERDR_STATE_FILENAME), 'utf8');
  } catch {
    return '';
  }
}

describe('PATCH /api/term/:id — a name the user gives a terminal', () => {
  it('a set name is listed, trimmed, and only on that terminal', async () => {
    const w = await world();
    const server = await w.start();
    const id = await open(server, w.project);
    const other = await open(server, w.project, 'next');

    const res = await server.call('PATCH', `/api/term/${id}`, { name: '  build  ' });
    expect(res).toEqual({ status: 200, body: { id, name: 'build' } });

    const list = await listed(server);
    expect(list.find((entry) => entry.id === id)?.name).toBe('build');
    // Absent, never `null`, on a terminal without a name.
    expect(list.find((entry) => entry.id === other)).not.toHaveProperty('name');
  });

  it.each([
    ['null', null],
    ['only spaces', '   '],
  ])('clearing with %s removes the name from the list', async (_label, value) => {
    const w = await world();
    const server = await w.start();
    const id = await open(server, w.project);
    await server.call('PATCH', `/api/term/${id}`, { name: 'logs' });

    const res = await server.call('PATCH', `/api/term/${id}`, { name: value });
    expect(res).toEqual({ status: 200, body: { id } });
    expect((await listed(server)).find((entry) => entry.id === id)).not.toHaveProperty('name');
  });

  it('counts the limit in Unicode scalars: 40 emoji pass, 41 are 400', async () => {
    const w = await world();
    const server = await w.start();
    const id = await open(server, w.project);

    const forty = '😀'.repeat(40);
    expect(await server.call('PATCH', `/api/term/${id}`, { name: forty }))
      .toEqual({ status: 200, body: { id, name: forty } });
    expect((await server.call('PATCH', `/api/term/${id}`, { name: 'x'.repeat(41) })).status).toBe(400);
    expect((await server.call('PATCH', `/api/term/${id}`, { name: '😀'.repeat(41) })).status).toBe(400);
    // A refused body leaves the name as it was.
    expect((await listed(server)).find((entry) => entry.id === id)?.name).toBe(forty);
  });

  it.each([
    ['an inner newline', 'a\nb'],
    ['a trailing newline', 'build\n'],
    ['a tab', 'a\tb'],
    ['an escape', 'a\u001b[31mb'],
    ['a line separator', 'a\u2028b'],
    ['a number', 7],
    ['a missing field', undefined],
  ])('%s is 400 with the validation error', async (_label, value) => {
    const w = await world();
    const server = await w.start();
    const id = await open(server, w.project);

    const res = await server.call('PATCH', `/api/term/${id}`, value === undefined ? {} : { name: value });
    expect(res.status).toBe(400);
    expect(res.body).toMatchObject({ error: 'bad-request' });
    expect((await listed(server)).find((entry) => entry.id === id)).not.toHaveProperty('name');
  });

  it('an unknown id is 404 like the other terminal routes', async () => {
    const w = await world();
    const server = await w.start();

    const res = await server.call('PATCH', '/api/term/0123456789abcdef', { name: 'build' });
    expect(res.status).toBe(404);
    expect(res.body).toMatchObject({ error: 'not-found', messageRef: say('term.not-found').ref });
  });

  it('without the terminal feature the route is 404 `term.disabled`', async () => {
    const w = await world();
    const server = await w.start({ term: false });

    const res = await server.call('PATCH', '/api/term/0123456789abcdef', { name: 'build' });
    expect(res.status).toBe(404);
    expect(res.body).toMatchObject({ error: 'not-found', messageRef: say('term.disabled').ref });
  });

  it('a foreign Origin is refused before the route, and the name stays unset', async () => {
    const w = await world();
    const server = await w.start();
    const id = await open(server, w.project);

    const res = await server.call('PATCH', `/api/term/${id}`, { name: 'build' }, { Origin: 'https://evil.example' });
    expect(res.status).toBe(403);
    expect((await listed(server)).find((entry) => entry.id === id)).not.toHaveProperty('name');
  });

  it('the name survives a Rarog restart: the adopted terminal gets it back', async () => {
    const w = await world();
    const first = await w.start();
    const id = await open(first, w.project);
    const second = await open(first, w.project, 'next');
    await paneReady(w, id);
    await paneReady(w, second);
    await first.call('PATCH', `/api/term/${id}`, { name: 'build' });
    await waitUntil('name in the state file', async () => (await stateFile(w)).includes('build'));
    await first.stop();

    const restarted = await w.start();
    const list = await listed(restarted);
    expect(list.map((entry) => entry.id).sort()).toEqual([id, second].sort());
    expect(list.find((entry) => entry.id === id)?.name).toBe('build');
    expect(list.find((entry) => entry.id === second)).not.toHaveProperty('name');
  });

  it('a name given before the pane stands is still persisted once it does', async () => {
    const w = await world();
    // herdr holds the pane creation, so the PATCH lands while the terminal handle is still resolving.
    let release = (): void => {};
    const held = new Promise<void>((resolve) => { release = resolve; });
    const create = w.herdr.createWorkspace.bind(w.herdr);
    w.herdr.createWorkspace = async (params) => { await held; return await create(params); };
    const first = await w.start();
    const id = await open(first, w.project);
    expect(await first.call('PATCH', `/api/term/${id}`, { name: 'early' }))
      .toEqual({ status: 200, body: { id, name: 'early' } });
    expect(await stateFile(w)).not.toContain('early');
    release();
    await paneReady(w, id);
    await waitUntil('name in the state file', async () => (await stateFile(w)).includes('early'));
    await first.stop();

    const restarted = await w.start();
    expect((await listed(restarted)).find((entry) => entry.id === id)?.name).toBe('early');
  });

  it('closing the terminal drops its name, also on disk', async () => {
    const w = await world();
    const server = await w.start();
    const id = await open(server, w.project);
    await paneReady(w, id);
    await server.call('PATCH', `/api/term/${id}`, { name: 'build' });
    await waitUntil('name in the state file', async () => (await stateFile(w)).includes('build'));

    expect((await server.call('DELETE', `/api/term/${id}`)).status).toBe(200);
    await waitUntil('name gone from the state file', async () => !(await stateFile(w)).includes('build'));
    // The same project slot opened again is a terminal without a name.
    expect(await open(server, w.project)).toBe(id);
    expect((await listed(server)).find((entry) => entry.id === id)).not.toHaveProperty('name');
  });
});

describe('the stored name follows the terminal, not the pane address', () => {
  it('a name cleared while the adopted terminal is still resolving stays cleared after a restart', async () => {
    const w = await world();
    const first = await w.start();
    const id = await open(first, w.project);
    await paneReady(w, id);
    await first.call('PATCH', `/api/term/${id}`, { name: 'build' });
    await waitUntil('name in the state file', async () => (await stateFile(w)).includes('build'));
    await first.stop();

    // herdr holds the token stamp of the pane adoption finds, so the PATCH lands before the handle resolves.
    let release = (): void => {};
    const held = new Promise<void>((resolve) => { release = resolve; });
    const stamp = w.herdr.reportPaneMetadata.bind(w.herdr);
    w.herdr.reportPaneMetadata = async (params) => { await held; await stamp(params); };
    const second = await w.start();
    expect((await listed(second)).find((entry) => entry.id === id)?.name).toBe('build');
    expect(await second.call('PATCH', `/api/term/${id}`, { name: null })).toEqual({ status: 200, body: { id } });
    release();
    await waitUntil('name gone from the state file', async () => !(await stateFile(w)).includes('build'));
    await second.stop();

    const third = await w.start();
    expect((await listed(third)).find((entry) => entry.id === id)).not.toHaveProperty('name');
  });

  it('a stale handle on a reused pane address leaves the name of the terminal now there', async () => {
    const w = await world();
    const first = await w.start();
    const a = await open(first, w.project);
    await paneReady(w, a);
    // The pane goes behind Rarog's back; herdr hands its address to the next pane.
    await w.herdr.closePane('w1:p1');
    const b = await open(first, w.project, 'next');
    await paneReady(w, b);
    expect((await w.herdr.listPanes()).find((pane) => pane.tokens[RAROG_TERM_TOKEN] === b)?.paneId).toBe('w1:p1');

    await first.call('PATCH', `/api/term/${b}`, { name: 'logs' });
    await first.call('PATCH', `/api/term/${a}`, { name: 'build' });
    // Name writes run in order, so once a later one is on disk the two above have been handled.
    const c = await open(first, w.project, 'next');
    await paneReady(w, c);
    await first.call('PATCH', `/api/term/${c}`, { name: 'barrier' });
    await waitUntil('barrier name in the state file', async () => (await stateFile(w)).includes('barrier'));
    expect(await stateFile(w)).not.toContain('build');
    await first.stop();

    const restarted = await w.start();
    expect((await listed(restarted)).find((entry) => entry.id === b)?.name).toBe('logs');
  });

  it('closing a terminal whose address another terminal now holds leaves that terminal its name', async () => {
    const w = await world();
    const server = await w.start();
    const a = await open(server, w.project);
    await paneReady(w, a);
    await w.herdr.closePane('w1:p1');
    const b = await open(server, w.project, 'next');
    await paneReady(w, b);
    await server.call('PATCH', `/api/term/${b}`, { name: 'logs' });
    await waitUntil('name in the state file', async () => (await stateFile(w)).includes('logs'));

    expect((await server.call('DELETE', `/api/term/${a}`)).status).toBe(200);
    await waitUntil('terminal closed', async () => !(await listed(server)).some((entry) => entry.id === a));
    expect(await stateFile(w)).toContain('logs');
  });
});

describe('a name write and a close of the same terminal', () => {
  it('a name write queued before the close never lands after it', async () => {
    const w = await world();
    const server = await w.start();
    const a = await open(server, w.project);
    const b = await open(server, w.project, 'next');
    await paneReady(w, a);
    await paneReady(w, b);
    const address = (await w.herdr.listPanes()).find((pane) => pane.tokens[RAROG_TERM_TOKEN] === a)?.paneId ?? '';
    expect(address).not.toBe('');
    const stored = async (): Promise<Record<string, unknown>> => {
      const text = await stateFile(w);
      return text === '' ? {} : JSON.parse(text) as Record<string, unknown>;
    };

    // herdr answers the name write's `pane.list` late: the snapshot is taken now, with the pane and its token.
    let release = (): void => {};
    const held = new Promise<void>((resolve) => { release = resolve; });
    let calls = 0;
    const list = w.herdr.listPanes.bind(w.herdr);
    w.herdr.listPanes = async () => {
      const snapshot = await list();
      calls += 1;
      if (calls === 1) await held;
      return snapshot;
    };
    await server.call('PATCH', `/api/term/${a}`, { name: 'build' });
    await waitUntil('name write waiting on pane.list', () => calls === 1);

    expect((await server.call('DELETE', `/api/term/${a}`)).status).toBe(200);
    await waitUntil('pane closed and its state forgotten', async () =>
      !(await list()).some((pane) => pane.paneId === address) && !(address in await stored()));
    release();
    // Name writes run in order, so once a later one is on disk the delayed one has been handled.
    await server.call('PATCH', `/api/term/${b}`, { name: 'barrier' });
    await waitUntil('barrier name in the state file', async () => (await stateFile(w)).includes('barrier'));

    expect(await stored()).not.toHaveProperty([address]);
    expect(await stateFile(w)).not.toContain('build');
  });
});
