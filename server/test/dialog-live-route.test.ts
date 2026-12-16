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

  it.each(['left', 'right'] as const)('the side key `%s`: it reaches the driver, which judges it by the card',
    async (key) => {
      const rig = await build();
      rig.driver.keyOutcome = { kind: 'refused', reason: 'terminal-only' };
      const reply = await rig.key({ ...ENTER, key });
      expect(reply.status).toBe(422);
      expect(decisionRefusedBodySchema.parse(reply.body)).toMatchObject({ error: 'refused', reason: 'terminal-only' });
      expect(rig.driver.calls.filter((c) => c.method === 'dialogKey'))
        .toEqual([{ method: 'dialogKey', key: makeAgent().key, body: { ...ENTER, key } }]);
    });

  it.each<[string, unknown]>([
    ['a key outside both lists', { ...ENTER, key: 'tab' }],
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

describe('answer routes: one answer of a session at a time while the driver issues live cards', () => {
  const QUESTION: DriverEvent = {
    type: 'question-request', reqId: 'q-1',
    questions: [{ question: 'Which flavor?', header: 'Flavor', multiSelect: false, options: [{ label: 'Mint' }] }],
  };
  const FAILED = { kind: 'refused', reason: 'send-failed' } as const;

  /** One route of an answer: what it posts, the hold of the fake driver it reaches, and the call it leaves there. */
  interface Route {
    readonly send: (rig: Rig, device?: Device) => Promise<Reply>;
    readonly hold: (driver: FakeHerdrDriver, on: boolean) => void;
    readonly settle: (driver: FakeHerdrDriver) => void;
    readonly call: string;
  }
  const session = (rig: Rig): string => `/api/sessions/${encodeURIComponent(rig.id)}`;
  const holdDecision = (driver: FakeHerdrDriver, on: boolean): void => { driver.holdDecision = on; };
  const settleDecision = (driver: FakeHerdrDriver): void => { driver.settleDecision(); };
  const ROUTES: Readonly<Record<string, Route>> = {
    'a live card key': {
      send: (rig, device) => rig.key(ENTER, device),
      hold: (driver, on) => { driver.holdKey = on; }, settle: (driver) => { driver.settleKey(); },
      call: 'dialogKey:enter',
    },
    'the consent digit of a card with `permId`': {
      send: (rig, device) => rig.post(`${session(rig)}/permissions/tool-1`, { decision: 'allow' }, device),
      hold: holdDecision, settle: settleDecision, call: 'respondPermission:allow',
    },
    'a question answer': {
      send: (rig, device) => rig.post(`${session(rig)}/answers/q-1`, { answers: [['Mint']] }, device),
      hold: (driver, on) => { driver.holdAnswer = on; }, settle: (driver) => { driver.settleAnswer(); },
      call: 'answerQuestion:q-1',
    },
    'the approval of a dialog addressed by the session': {
      send: (rig, device) => rig.post(`${session(rig)}/permission`, { decision: 'allow' }, device),
      hold: holdDecision, settle: settleDecision, call: 'respondPermission:allow',
    },
    'today\'s deny': {
      send: (rig, device) => rig.post(`${session(rig)}/permission`, { decision: 'deny' }, device),
      hold: holdDecision, settle: settleDecision, call: 'respondPermission:deny',
    },
  };
  const NAMES = Object.keys(ROUTES);
  const PAIRS = NAMES.flatMap((first) => NAMES.map((second) => [first, second] as const));
  const route = (name: string): Route => {
    const found = ROUTES[name];
    if (found === undefined) throw new Error(`no route ${name}`);
    return found;
  };

  /**
   * The pane with a recognized trust dialog, a consent card `tool-1`, a question `q-1` and the live card; every answer
   * the driver gets ends `send-failed`, so the card it answered stands again for the next request.
   */
  async function answering(level: 0 | 1): Promise<Rig> {
    const rig = await build();
    rig.driver.dialogLive = level;
    rig.driver.queue.push({ type: 'screen-dialog', knownDialog: 'trust' });
    rig.driver.queue.push(PERMISSION);
    rig.driver.queue.push(QUESTION);
    await flush();
    rig.driver.keyOutcome = FAILED;
    rig.driver.decisionOutcome = FAILED;
    rig.driver.answerOutcome = FAILED;
    return rig;
  }

  /**
   * Sends `first` held in the driver and waits until it stands there: the request in flight. A test that fails before
   * it settles the request leaves it to the teardown, before the manager goes.
   */
  async function inFlight(rig: Rig, first: Route): Promise<{ readonly reply: Promise<Reply> }> {
    closers.unshift(() => {
      try {
        first.settle(rig.driver);
      } catch {
        // Settled by the test.
      }
      return Promise.resolve();
    });
    first.hold(rig.driver, true);
    const reply = first.send(rig);
    for (let round = 0; round < 200 && rig.driver.dziennik.sterowanie().length === 0; round += 1) await flush(1);
    expect(rig.driver.dziennik.sterowanie()).toEqual([first.call]);
    first.hold(rig.driver, false);
    return { reply };
  }

  it.each(PAIRS)('%s in flight, then %s from the other device: 422 `in-flight`, nothing reaches the driver; '
    + 'once the first settles the second goes', async (firstName, secondName) => {
    const first = route(firstName);
    const second = route(secondName);
    const rig = await answering(1);
    const { reply } = await inFlight(rig, first);
    const refused = await second.send(rig, 'second');
    expect([refused.status, refused.body['reason']]).toEqual([422, 'in-flight']);
    expect(rig.driver.dziennik.sterowanie()).toEqual([first.call]);
    first.settle(rig.driver);
    const settled = await reply;
    expect([settled.status, settled.body['reason']]).toEqual([422, 'send-failed']);
    const after = await second.send(rig, 'second');
    expect([after.status, after.body['reason']]).toEqual([422, 'send-failed']);
    expect(rig.driver.dziennik.sterowanie()).toEqual([first.call, second.call]);
  });

  it.each([
    ['the consent digit of a card with `permId`', 'a live card key'],
    ['a question answer', 'the approval of a dialog addressed by the session'],
    ['the approval of a dialog addressed by the session', 'the consent digit of a card with `permId`'],
    ['today\'s deny', 'a question answer'],
  ] as const)('a driver without live cards: %s in flight, then %s reaches the driver as before', async (a, b) => {
    const first = route(a);
    const second = route(b);
    const rig = await answering(0);
    const { reply } = await inFlight(rig, first);
    expect((await second.send(rig, 'second')).body['reason']).toBe('send-failed');
    expect(rig.driver.dziennik.sterowanie()).toEqual([first.call, second.call]);
    first.settle(rig.driver);
    expect((await reply).body['reason']).toBe('send-failed');
  });
});
