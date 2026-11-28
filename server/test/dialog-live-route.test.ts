/**
 * The key route of the live dialog card (`POST /api/sessions/:id/dialog-key`, `docs/implementation-spec.md`,
 * "Sessions"): the driver's outcome as a status, the manager's gates before the driver, and one key per session at a
 * time across the key route and today's `deny` (`/permission` and `/permissions/:permId`), also from two devices.
 *
 * A real session manager on the herdr supervisor and driver fakes (`helpers/manager-herdr-atrapy.ts`), the real router
 * on an ephemeral port and two paired devices. The key step itself (the checks before the key, the read after it)
 * stands in the driver tests; here the driver fake answers what the test sets and records what reached it.
 */
import { mkdir, mkdtemp, rm } from 'node:fs/promises';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { PROTOCOL_VERSION, decisionRefusedBodySchema, dialogKeyResponseSchema } from '@rarog/shared';
import type { DialogKeyBody, HerdrDialogLive } from '@rarog/shared';
import { deviceAuthorization, hashSecret, pushKeyId } from '../src/auth/index.ts';
import { loadConfig } from '../src/config.ts';
import type { DialogKeyOutcome, DialogKeyRefusal, DriverEvent } from '../src/drivers/types.ts';
import type { HerdrAgent } from '../src/herdr/types.ts';
import { type Logger, createRouter } from '../src/router.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { ManagerConfig } from '../src/sessions/manager.ts';
import { SseHub } from '../src/sse.ts';
import { FakeSupervisor, PROJECT, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';
import type { FakeHerdrDriver } from './helpers/manager-herdr-atrapy.ts';
import { createTestDevice } from './helpers/urzadzenie.ts';

const ORIGIN = 'http://localhost:8930';
const SECOND_ID = 'f0e1d2c3'.repeat(4);
const SECOND_SECRET = Buffer.alloc(32, 9).toString('base64url');
const silent: Logger = { info: () => {}, error: () => {} };

const LIVE: HerdrDialogLive = {
  id: 'lv:0123456789ab', rev: 2, text: ' Do you want to proceed?\n ❯ 1. Yes\n   2. No\n\n Esc to cancel',
  cursorLabel: 'Yes', keys: ['escape', 'up', 'down', 'enter'],
};
const ENTER: DialogKeyBody = { id: LIVE.id, rev: LIVE.rev, key: 'enter' };
const PERMISSION: DriverEvent = {
  type: 'permission-request', reqId: 'tool-1', toolName: 'Bash', input: { command: 'pnpm test' },
  displayText: 'pnpm test',
};

interface Reply {
  readonly status: number;
  readonly body: Record<string, unknown>;
}

type Device = 'first' | 'second';

interface Rig {
  readonly id: string;
  readonly driver: FakeHerdrDriver;
  post(path: string, body: unknown, device?: Device): Promise<Reply>;
  key(body: unknown, device?: Device): Promise<Reply>;
}

let base = '';
const closers: (() => Promise<void>)[] = [];

beforeEach(async () => {
  base = await mkdtemp(join(tmpdir(), 'rarog-dk-'));
});

afterEach(async () => {
  for (const close of closers.splice(0)) await close();
  await rm(base, { recursive: true, force: true });
});

/** One herdr pane at `PROJECT` whose dialog has no buttons (`waiting-permission` without a pending card). */
async function build(overrides: Partial<ManagerConfig> = {}, agent: Partial<HerdrAgent> = {}): Promise<Rig> {
  const supervisor = new FakeSupervisor();
  const manager = await createManager({
    demo: false, dataDir: join(base, 'manager'), projects: [{ path: PROJECT, name: 'atlas' }], projectRoots: [],
    gitStatus: null, gitWatcher: null, liveSessionsReader: () => Promise.resolve(null), herdrSupervisor: supervisor,
    herdrDeps: makeDeps(), herdrRoots: [PROJECT], herdrSend: true, ...overrides,
  });
  const dataDir = join(base, 'router');
  await mkdir(dataDir, { recursive: true });
  const config = loadConfig({ RAROG_ORIGINS: ORIGIN, RAROG_PROJECT_ROOTS: PROJECT, RAROG_DATA_DIR: dataDir });
  const device = createTestDevice(config.dataDir, { epoch: config.epoch });
  const at = new Date().toISOString();
  const pushKey = Buffer.alloc(32, 5).toString('base64url');
  device.store.add({
    id: SECOND_ID, secretHash: hashSecret(SECOND_SECRET), pushKey, kid: pushKeyId(pushKey), label: 'iPad·test',
    build: null, createdAt: at, lastSeenAt: at, epoch: config.epoch, creator: 'admin',
  });
  const auth = { first: device.authorization, second: deviceAuthorization(SECOND_ID, SECOND_SECRET) };
  const hub = new SseHub({ manager, serverStartId: 'dk', protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0 });
  hub.start();
  const server = http.createServer(createRouter({
    config, manager, hub, serverStartId: 'dk', startedAtMs: Date.now(), logger: silent, devices: device.identity,
  }));
  await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  const port = (server.address() as AddressInfo).port;
  closers.push(async () => {
    hub.closeAll();
    server.closeAllConnections();
    await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
    await manager.dispose();
    supervisor.dispose();
  });
  await manager.ready;
  supervisor.appear(makeAgent(agent));
  await flush();
  const id = manager.list().find((s) => s.paneId !== undefined)?.id ?? '';
  expect(id).not.toBe('');
  const driver = supervisor.driver(makeAgent().key);
  driver.queue.push({ type: 'screen-dialog', reason: 'unreadable' });
  driver.queue.push({ type: 'dialog-live', live: LIVE });
  await flush();
  expect(manager.get(id)?.herdrDialogLive?.id).toBe(LIVE.id);
  const post = async (path: string, body: unknown, who: Device = 'first'): Promise<Reply> => {
    const res = await fetch(`http://127.0.0.1:${String(port)}${path}`, {
      method: 'POST', headers: { Authorization: auth[who], Origin: ORIGIN, 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    return { status: res.status, body: await res.json() as Record<string, unknown> };
  };
  const path = `/api/sessions/${encodeURIComponent(id)}`;
  return { id, driver, post, key: (body, who) => post(`${path}/dialog-key`, body, who) };
}

describe('dialog-key route: the outcome of the key as a status', () => {
  it('matching id and rev: 200 with the card read after the key, one key to the driver', async () => {
    const rig = await build();
    const after: HerdrDialogLive = { ...LIVE, rev: 3, cursorLabel: 'No' };
    rig.driver.keyOutcome = { kind: 'sent', live: after };
    const reply = await rig.key({ ...ENTER, key: 'down' });
    expect(reply.status).toBe(200);
    expect(dialogKeyResponseSchema.parse(reply.body)).toEqual({ live: after });
    expect(rig.driver.calls.filter((c) => c.method === 'dialogKey'))
      .toEqual([{ method: 'dialogKey', key: makeAgent().key, body: { ...ENTER, key: 'down' } }]);
  });

  it('the dialog closed after the key: 200 with `live: null`', async () => {
    const rig = await build();
    rig.driver.keyOutcome = { kind: 'sent', live: null };
    const reply = await rig.key(ENTER);
    expect(reply).toEqual({ status: 200, body: { live: null } });
  });

  it.each<[string, DialogKeyOutcome, number, string]>([
    ['no live card', { kind: 'not-shown' }, 409, 'no-live-card'],
    ['another or a used id', { kind: 'stale' }, 410, 'stale-card'],
    ['herdr sending off at the client', { kind: 'send-off' }, 503, 'herdr-send-off'],
  ])('%s: %i `%s`', async (_, outcome, status, error) => {
    const rig = await build();
    rig.driver.keyOutcome = outcome;
    const reply = await rig.key(ENTER);
    expect(reply.status).toBe(status);
    expect(reply.body['error']).toBe(error);
    expect(typeof reply.body['message']).toBe('string');
  });

  it.each<DialogKeyRefusal>(['screen-changed', 'in-flight', 'terminal-only', 'consent-dialog', 'send-failed'])(
    'a refusal `%s`: 422 with the refusal body of a decision',
    async (reason) => {
      const rig = await build();
      rig.driver.keyOutcome = { kind: 'refused', reason };
      const reply = await rig.key(ENTER);
      expect(reply.status).toBe(422);
      expect(decisionRefusedBodySchema.parse(reply.body)).toMatchObject({ error: 'refused', reason });
    },
  );

  it.each<[string, unknown]>([
    ['a key outside the list', { ...ENTER, key: 'tab' }],
    ['no rev', { id: LIVE.id, key: 'enter' }],
    ['a negative rev', { ...ENTER, rev: -1 }],
    ['an empty id', { ...ENTER, id: '' }],
  ])('%s: 400 before the manager, nothing reaches the driver', async (_, body) => {
    const rig = await build();
    const reply = await rig.key(body);
    expect(reply.status).toBe(400);
    expect(rig.driver.dziennik.of('dialogKey')).toEqual([]);
  });

  it('an unknown session: 404', async () => {
    const rig = await build();
    const reply = await rig.post('/api/sessions/nope/dialog-key', ENTER);
    expect(reply.status).toBe(404);
    expect(rig.driver.dziennik.of('dialogKey')).toEqual([]);
  });
});

describe('dialog-key route: the manager gates before the driver', () => {
  it('`RAROG_HERDR_SEND=0`: 503 `herdr-send-off`, not the 400 of other writes; no key reaches the driver', async () => {
    const rig = await build({ herdrSend: false });
    rig.driver.keyOutcome = { kind: 'sent', live: null };
    const reply = await rig.key(ENTER);
    expect(reply.status).toBe(503);
    expect(reply.body['error']).toBe('herdr-send-off');
    expect(rig.driver.dziennik.of('dialogKey')).toEqual([]);
  });

  it('a pane outside the work area: 400, no key reaches the driver', async () => {
    const rig = await build({}, { inScope: false });
    rig.driver.keyOutcome = { kind: 'sent', live: null };
    const reply = await rig.key(ENTER);
    expect(reply.status).toBe(400);
    expect(rig.driver.dziennik.of('dialogKey')).toEqual([]);
  });
});

describe('dialog-key route: one key per session at a time', () => {
  it('a second key while one is in flight: 422 `in-flight`, also from the other device; one key reaches the driver',
    async () => {
      const rig = await build();
      rig.driver.holdKey = true;
      rig.driver.keyOutcome = { kind: 'sent', live: null };
      const first = rig.key(ENTER);
      await flush();
      const again = await rig.key({ ...ENTER, key: 'escape' });
      const other = await rig.key(ENTER, 'second');
      expect([again.status, again.body['reason']]).toEqual([422, 'in-flight']);
      expect([other.status, other.body['reason']]).toEqual([422, 'in-flight']);
      rig.driver.settleKey();
      expect((await first).status).toBe(200);
      expect(rig.driver.dziennik.sterowanie()).toEqual(['dialogKey:enter']);
      rig.driver.holdKey = false;
      expect((await rig.key({ ...ENTER, key: 'up' })).status).toBe(200);
    });

  it('a live Enter in flight, then today\'s deny of the card without buttons from the other device: the deny gets 422 '
    + '`in-flight`, one key', async () => {
    const rig = await build();
    rig.driver.holdKey = true;
    rig.driver.keyOutcome = { kind: 'sent', live: null };
    const enter = rig.key(ENTER);
    await flush();
    const path = `/api/sessions/${encodeURIComponent(rig.id)}/permission`;
    const deny = await rig.post(path, { decision: 'deny' }, 'second');
    expect([deny.status, deny.body['reason']]).toEqual([422, 'in-flight']);
    rig.driver.settleKey();
    expect((await enter).status).toBe(200);
    expect(rig.driver.dziennik.sterowanie()).toEqual(['dialogKey:enter']);
  });

  it('today\'s deny in flight, then a live Enter from the other device: the Enter gets 422 `in-flight`, one key',
    async () => {
      const rig = await build();
      rig.driver.holdDecision = true;
      const deny = rig.post(`/api/sessions/${encodeURIComponent(rig.id)}/permission`, { decision: 'deny' });
      await flush();
      const enter = await rig.key(ENTER, 'second');
      expect([enter.status, enter.body['reason']]).toEqual([422, 'in-flight']);
      rig.driver.settleDecision();
      expect((await deny).status).toBe(200);
      expect(rig.driver.dziennik.sterowanie()).toEqual(['respondPermission:deny']);
    });

  it('the deny of a card with `permId` goes under the same lock, in both orders', async () => {
    const rig = await build();
    rig.driver.queue.push(PERMISSION);
    await flush();
    const permission = `/api/sessions/${encodeURIComponent(rig.id)}/permissions/tool-1`;
    rig.driver.holdKey = true;
    rig.driver.keyOutcome = { kind: 'sent', live: null };
    const enter = rig.key(ENTER);
    await flush();
    const deny = await rig.post(permission, { decision: 'deny' }, 'second');
    expect([deny.status, deny.body['reason']]).toEqual([422, 'in-flight']);
    rig.driver.settleKey();
    await enter;

    rig.driver.holdKey = false;
    rig.driver.holdDecision = true;
    const late = rig.post(permission, { decision: 'deny' });
    await flush();
    const key = await rig.key(ENTER, 'second');
    expect([key.status, key.body['reason']]).toEqual([422, 'in-flight']);
    rig.driver.settleDecision();
    expect((await late).status).toBe(200);
    expect(rig.driver.dziennik.sterowanie()).toEqual(['dialogKey:enter', 'respondPermission:deny']);
  });

  it('the lock goes with the outcome: a key after a refused key and after a deny reaches the driver', async () => {
    const rig = await build();
    rig.driver.keyOutcome = { kind: 'refused', reason: 'send-failed' };
    expect((await rig.key(ENTER)).status).toBe(422);
    expect((await rig.post(`/api/sessions/${encodeURIComponent(rig.id)}/permission`, { decision: 'deny' })).status)
      .toBe(200);
    rig.driver.keyOutcome = { kind: 'sent', live: null };
    expect((await rig.key(ENTER)).status).toBe(200);
    expect(rig.driver.dziennik.sterowanie()).toEqual(['dialogKey:enter', 'respondPermission:deny', 'dialogKey:enter']);
  });
});
