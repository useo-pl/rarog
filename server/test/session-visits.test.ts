/**
 * Visits of a session card (`server/src/sessions/session-visits.ts`) through the manager and the route, on the
 * supervisor and driver fakes of `helpers/manager-herdr-atrapy.ts`: the strictly newer time of a later visit, what a
 * visit leaves alone, the time after a server restart, a pane under the same id with another conversation, `/clear`,
 * a card with no conversation id, an unreadable store file and `POST /api/sessions/:id/visit`.
 */
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { PROTOCOL_VERSION, type ServerEvent } from '@rarog/shared';
import { loadConfig } from '../src/config.ts';
import type { HerdrAgent } from '../src/herdr/types.ts';
import type { NotifierLike } from '../src/notify/index.ts';
import { createRouter } from '../src/router.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { SseHub } from '../src/sse.ts';
import { FakeSupervisor, PROJECT, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';
import { createTestDevice } from './helpers/urzadzenie.ts';

const KEY = 'w9:p72';
const OTHER_KEY = 'w9:p73';
/** The engine conversation the pane writes after `/clear`, or another pane's conversation. */
const OTHER_CONVERSATION = '33333333-3333-4333-8333-333333333333';
const T = Date.parse('2026-12-01T10:00:00.000Z');

describe('session visits', () => {
  let dataDir: string;
  let clock: number;
  let managers: Manager[];
  let supervisors: FakeSupervisor[];
  /** Every notifier call: a visit sends no push and dismisses none. */
  let pushes: string[];
  let logs: string[];

  beforeEach(async () => {
    dataDir = await mkdtemp(join(tmpdir(), 'rarog-visits-'));
    clock = T;
    managers = [];
    supervisors = [];
    pushes = [];
    logs = [];
  });

  afterEach(async () => {
    for (const manager of managers.splice(0)) await manager.dispose();
    for (const supervisor of supervisors.splice(0)) supervisor.dispose();
    await rm(dataDir, { recursive: true, force: true });
  });

  const notifier: NotifierLike = {
    note: (id) => { pushes.push(`note ${id}`); },
    seen: (id) => { pushes.push(`seen ${id}`); },
    forget: (id) => { pushes.push(`forget ${id}`); },
    quiet: (id) => { pushes.push(`quiet ${id}`); },
  };

  /** A server with the given panes; `tick` = the clock moves a second at every reading. */
  async function start(
    agents: HerdrAgent[] = [makeAgent()], tick = false,
  ): Promise<{ manager: Manager; supervisor: FakeSupervisor; idOf: (key: string) => string }> {
    const supervisor = new FakeSupervisor();
    // The pane's driver brings no state of its own, so a `done` pane stays a result nobody received.
    supervisor.autoSettle = false;
    supervisors.push(supervisor);
    const deps = makeDeps();
    const manager = await createManager({
      demo: false, dataDir, projects: [{ path: PROJECT, name: 'atlas' }], projectRoots: [], gitStatus: null,
      maxPanes: 6, herdrSupervisor: supervisor, herdrDeps: deps, herdrRoots: [PROJECT], herdrSend: true, notifier,
      now: () => (tick ? (clock += 1000) : clock), logger: (line) => { logs.push(line); },
    });
    managers.push(manager);
    await manager.ready;
    for (const agent of agents) supervisor.appear(agent);
    await flush();
    return { manager, supervisor, idOf: (key) => deps.sessionIdFor(key) };
  }

  /** Stops the server and waits for its writes, as a restart does. */
  async function stop(): Promise<void> {
    for (const manager of managers.splice(0)) await manager.dispose();
    for (const supervisor of supervisors.splice(0)) supervisor.dispose();
  }

  const second = makeAgent({ key: OTHER_KEY, paneId: OTHER_KEY, agentSessionId: OTHER_CONVERSATION });

  it('a later visit is strictly newer than an earlier one, also when the clock went back', async () => {
    const { manager, idOf } = await start([makeAgent(), second]);
    manager.markVisited(idOf(KEY));
    clock = T - 60_000;
    manager.markVisited(idOf(OTHER_KEY));

    expect(manager.get(idOf(KEY))?.visitedAt).toBe('2026-12-01T10:00:00.000Z');
    expect(manager.get(idOf(OTHER_KEY))?.visitedAt).toBe('2026-12-01T10:00:00.001Z');
  });

  it('a visit brings the new time in `session-changed` and moves nothing else: no push, no `agent.focus`', async () => {
    // A standing result nobody received, on a clock that moves at every reading.
    const { manager, supervisor, idOf } = await start([makeAgent({ status: 'done', stateChangeSeq: 12 })], true);
    const id = idOf(KEY);
    const before = manager.get(id);
    expect(before?.seen).toBe(false);
    const events: ServerEvent[] = [];
    manager.onEvent((scope, _seq, event) => { if (scope === 'global') events.push(event); });

    manager.markVisited(id);
    await flush();

    const after = manager.get(id);
    const { visitedAt, ...rest } = after ?? { visitedAt: undefined };
    expect(visitedAt).toMatch(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/u);
    expect(rest).toEqual(before);
    const frames = events.flatMap((e) => (e.type === 'session-changed' ? [e.session] : []));
    expect(frames.map((card) => card.visitedAt)).toEqual([visitedAt]);
    expect(pushes).toEqual([]);
    expect(supervisor.focusCalls).toEqual([]);
  });

  it('a server restart brings the time back, and the next visit is newer than it on a clock set back', async () => {
    const first = await start([makeAgent(), second]);
    first.manager.markVisited(first.idOf(KEY));
    await stop();

    clock = T - 3_600_000;
    const { manager, idOf } = await start([makeAgent(), second]);
    expect(manager.get(idOf(KEY))?.visitedAt).toBe('2026-12-01T10:00:00.000Z');
    expect(manager.get(idOf(OTHER_KEY))?.visitedAt).toBeUndefined();
    manager.markVisited(idOf(OTHER_KEY));
    expect(manager.get(idOf(OTHER_KEY))?.visitedAt).toBe('2026-12-01T10:00:00.001Z');
  });

  it('a pane with another conversation under the same card id gets no visit time', async () => {
    const first = await start();
    first.manager.markVisited(first.idOf(KEY));
    await stop();

    // A herdr restart gave the key, and so the card id, to another pane.
    const { manager, idOf } = await start([makeAgent({ agentSessionId: OTHER_CONVERSATION })]);
    expect(manager.get(idOf(KEY))?.visitedAt).toBeUndefined();
  });

  it('a herdr restart under a running server: the pane back with another conversation loses the time, the same keeps it', async () => {
    const { manager, supervisor, idOf } = await start([makeAgent(), second]);
    manager.markVisited(idOf(KEY));
    manager.markVisited(idOf(OTHER_KEY));

    supervisor.lifecycle.push({ type: 're-attached', agent: makeAgent({ agentSessionId: 'another-conversation' }) });
    supervisor.lifecycle.push({ type: 're-attached', agent: second });
    await flush();

    expect(manager.get(idOf(KEY))?.visitedAt).toBeUndefined();
    expect(manager.get(idOf(OTHER_KEY))?.visitedAt).toBe('2026-12-01T10:00:00.001Z');
  });

  it('`/clear` in the live pane keeps the time, also after a server restart', async () => {
    const first = await start();
    first.manager.markVisited(first.idOf(KEY));
    first.supervisor.driver(KEY).queue.push({ type: 'init', engineSessionId: OTHER_CONVERSATION, model: '' });
    await flush();
    await stop();

    const { manager, idOf } = await start([makeAgent({ agentSessionId: OTHER_CONVERSATION })]);
    expect(manager.get(idOf(KEY))?.visitedAt).toBe('2026-12-01T10:00:00.000Z');
  });

  it('a card with no conversation id keeps the time until the server stops', async () => {
    const first = await start([makeAgent({ agentSessionId: '' })]);
    first.manager.markVisited(first.idOf(KEY));
    expect(first.manager.get(first.idOf(KEY))?.visitedAt).toBe('2026-12-01T10:00:00.000Z');
    await stop();

    const { manager, idOf } = await start([makeAgent({ agentSessionId: '' })]);
    expect(manager.get(idOf(KEY))?.visitedAt).toBeUndefined();
  });

  it('an unreadable store file: the server starts with no visit, logs one line, and the next visit is kept', async () => {
    await writeFile(join(dataDir, 'session-visits.json'), '{"format":1,"visits":[{"id":', 'utf8');
    const first = await start();
    expect(first.manager.get(first.idOf(KEY))?.visitedAt).toBeUndefined();
    expect(logs.filter((line) => line.includes('session-visits.json'))).toHaveLength(1);
    first.manager.markVisited(first.idOf(KEY));
    await stop();

    const { manager, idOf } = await start();
    expect(manager.get(idOf(KEY))?.visitedAt).toBe('2026-12-01T10:00:00.000Z');
  });

  it('`POST /api/sessions/:id/visit` answers `{ok: true}` and stamps the card; an unknown session is 404', async () => {
    const { manager, idOf } = await start();
    const config = loadConfig({ RAROG_DEMO: '1', RAROG_DATA_DIR: dataDir });
    const device = createTestDevice(config.dataDir, { epoch: config.epoch });
    const hub = new SseHub({ manager, serverStartId: 'start-1', protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0 });
    const server = http.createServer(createRouter({
      config, manager, hub, serverStartId: 'start-1', startedAtMs: T,
      logger: { info: () => {}, error: () => {} }, devices: device.identity,
    }));
    await new Promise<void>((resolve, reject) => {
      server.once('error', reject);
      server.listen(0, '127.0.0.1', () => { resolve(); });
    });
    const { port } = server.address() as AddressInfo;
    const post = (id: string): Promise<Response> => fetch(`http://127.0.0.1:${String(port)}/api/sessions/${id}/visit`, {
      method: 'POST', headers: { Authorization: device.authorization, Origin: 'http://localhost:8930' },
    });
    try {
      const res = await post(idOf(KEY));
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ ok: true });
      expect(manager.get(idOf(KEY))?.visitedAt).toBe('2026-12-01T10:00:00.000Z');
      expect((await post('no-such-session')).status).toBe(404);
    } finally {
      await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
    }
  });
});
