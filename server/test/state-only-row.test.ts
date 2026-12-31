/**
 * The state-only row of a Codex or Antigravity CLI (`agy`) pane when herdr reports no engine session for it (herdr
 * 0.9.5 with Codex CLI 0.171.0 never sends `agent_session`; with Antigravity CLI 1.5.18 it comes with the first
 * `working`).
 *
 * Input is the recorded `agent.list` records (`fixtures/herdr/agent-records-codex-0.171.0.json`,
 * `fixtures/herdr/agent-records-agy-1.5.18.json`) through the real
 * input filter and the real supervisor (client and event stream are stand-ins); the manager gets the agent the
 * supervisor announced and the real seen-mark store on disk, so a mark written under the pane address has to survive
 * a reload of the file. Driver events come from the driver's own status mapping (`driverStateFor`).
 */
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { mkdtemp, rm } from 'node:fs/promises';
import { readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { AsyncEventQueue } from '../src/drivers/runtime.ts';
import type { DecisionOutcome, DriverEvent, SessionDriver } from '../src/drivers/types.ts';
import { driverStateFor } from '../src/drivers/herdr-driver.ts';
import { normalizeAgentInfo, parseAgentList } from '../src/herdr/client.ts';
import { createHiddenStore } from '../src/herdr/identity.ts';
import type { HiddenStore } from '../src/herdr/identity.ts';
import { HERDR_RESYNC_MS, RESUBSCRIBE_DEBOUNCE_MS, createHerdrSupervisor } from '../src/herdr/supervisor.ts';
import type { HerdrSupervisorHandle, HerdrTransport } from '../src/herdr/supervisor.ts';
import type { HerdrStreamEvent, HerdrSubscription } from '../src/herdr/socket.ts';
import type {
  HerdrAgent, HerdrAgentInfo, HerdrAgentStatus, HerdrLifecycleEvent, HerdrPaneEvent,
} from '../src/herdr/types.ts';
import { aggregateState } from '../src/notify/live-activity-state.ts';
import { classify } from '../src/notify/policy.ts';
import type { NoteInput, NotifierLike } from '../src/notify/index.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { HerdrManagerDeps, Manager } from '../src/sessions/manager.ts';
import { FakeSupervisor, makeDeps } from './helpers/manager-herdr-atrapy.ts';
import { StaticAgentClient, VirtualScheduler } from './helpers/supervisor-tab-label-harness.ts';

const FIXTURES = join(import.meta.dirname, 'fixtures', 'herdr');

interface Moment {
  moment: string;
  record: Record<string, unknown>;
}

function momentsOf(file: string): Moment[] {
  return (JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as { moments: Moment[] }).moments;
}

const CODEX_MOMENTS = momentsOf('agent-records-codex-0.171.0.json');
const AGY_MOMENTS = momentsOf('agent-records-agy-1.5.18.json');

const CLAUDE_RECORD = (JSON.parse(readFileSync(join(FIXTURES, 'agent-list.json'), 'utf8')) as {
  result: { agents: Record<string, unknown>[] };
}).result.agents[0] as Record<string, unknown>;

/** A Codex rollout ID in the shape herdr reports for a session (UUID v7). */
const ROLLOUT = '0198f0c4-1f2a-7c31-9a44-6f2b5d0e7a10';
const ROLLOUT_2 = '0198f0c4-9b71-7f02-8c19-4d7e3a115c88';
/** The agy session ID of the recorded turn. */
const AGY_SESSION = '00000000-0000-4000-9000-000000000001';
const FLAGS = { codexStatus: true, agyStatus: true };

function recordIn(moments: Moment[], moment: string, patch: Record<string, unknown>): Record<string, unknown> {
  const found = moments.find((m) => m.moment === moment);
  if (found === undefined) throw new Error(`no recorded moment ${moment}`);
  return { ...found.record, ...patch };
}

/** The recorded Codex record of one moment, with an optional patch. */
function record(moment: string, patch: Record<string, unknown> = {}): Record<string, unknown> {
  return recordIn(CODEX_MOMENTS, moment, patch);
}

/** The recorded agy record of one moment, with an optional patch. */
function agyRecord(moment: string, patch: Record<string, unknown> = {}): Record<string, unknown> {
  return recordIn(AGY_MOMENTS, moment, patch);
}

function sessionOf(value: string, kind: 'id' | 'path' = 'id'): Record<string, unknown> {
  return { agent_session: { agent: 'codex', kind, source: 'herdr:codex', value } };
}

/** A recorded record through the real input filter, with both state-only flags on. */
function infoOf(raw: Record<string, unknown>): HerdrAgentInfo {
  const [info] = parseAgentList({ agents: [raw] }, FLAGS);
  if (info === undefined) throw new Error('the input filter dropped the record');
  return info;
}

/**
 * The events of these notes that the notifier would push: the facts `Notifier.note` hands to `classify` (start of a
 * card, herdr restore, test session, turn tally), without its timers, presence and owed memory.
 */
function pushedEvents(notes: readonly NoteInput[]): string[] {
  return notes.filter((n) => classify({
    event: n.event, backgroundTasks: n.backgroundTasks,
    ...(n.afterStart === true ? { afterStart: true } : {}),
    ...(n.afterHerdrRestore === true ? { afterHerdrRestore: true } : {}),
    ...(n.testSession === true ? { testSession: true } : {}),
    ...(n.turnInput === undefined ? {} : { turnInput: n.turnInput }),
  }) !== null).map((n) => n.event.type);
}

async function flush(rounds = 6): Promise<void> {
  for (let i = 0; i < rounds; i += 1) {
    await new Promise<void>((resolve) => { setImmediate(resolve); });
  }
}

// ---------------------------------------------------------------------------
// Input filter
// ---------------------------------------------------------------------------

describe('input filter: the session is optional for a state-only engine only', () => {
  it.each([
    ['codex, no session (recorded)', record('working'), FLAGS, { engine: 'codex', agentSessionId: '' }],
    ['codex, session ID', record('working', sessionOf(ROLLOUT)), FLAGS, { engine: 'codex', agentSessionId: ROLLOUT }],
    ['codex, session path', record('working', sessionOf(ROLLOUT, 'path')), FLAGS, { engine: 'codex', agentSessionId: '' }],
    ['codex, flag off', record('working'), { codexStatus: false, agyStatus: true }, null],
    ['agy, no session (recorded, before the first prompt)', agyRecord('before-prompt'), FLAGS, {
      engine: 'agy', agentSessionId: '', title: '', interactiveReady: false,
    }],
    ['agy, session ID (recorded, working)', agyRecord('working'), FLAGS, {
      engine: 'agy', agentSessionId: AGY_SESSION, title: '', interactiveReady: false,
    }],
    ['agy, flag off', agyRecord('working'), { codexStatus: true, agyStatus: false }, null],
    ['agy, after the agent left the pane (recorded)', agyRecord('exited'), FLAGS, null],
    ['gemini', record('working', { agent: 'gemini' }), FLAGS, null],
    ['future-agent', record('working', { agent: 'future-agent' }), FLAGS, null],
    ['claude, no session', { ...CLAUDE_RECORD, agent_session: null }, FLAGS, null],
    ['claude, session path', {
      ...CLAUDE_RECORD, agent_session: { ...(CLAUDE_RECORD['agent_session'] as object), kind: 'path' },
    }, FLAGS, null],
  ] as const)('%s', (_name, raw, flags, expected) => {
    const info = normalizeAgentInfo(raw, flags);
    if (expected === null) expect(info).toBeNull();
    else expect(info).toMatchObject(expected);
  });

  it('every recorded Codex moment enters without a session ID', () => {
    for (const { moment, record: raw } of CODEX_MOMENTS) {
      expect(normalizeAgentInfo(raw, FLAGS), moment).toMatchObject({ engine: 'codex', agentSessionId: '' });
    }
  });
});

// ---------------------------------------------------------------------------
// Supervisor
// ---------------------------------------------------------------------------

/** An event stream the test feeds; it keeps the subscriptions the supervisor asked for. */
class FeedTransport implements HerdrTransport {
  queue = new AsyncEventQueue<HerdrStreamEvent>();
  subs: string[] = [];

  subscribe(subs: readonly { type: string; pane_id?: string }[]): HerdrSubscription {
    this.subs = subs.filter((s) => s.pane_id === undefined).map((s) => s.type);
    this.queue = new AsyncEventQueue<HerdrStreamEvent>();
    const queue = this.queue;
    return { events: queue, close: (): void => { queue.close(); } };
  }

  status(): { available: true; readOnly: false; version: string; protocol: number } {
    return { available: true, readOnly: false, version: '0.9.5', protocol: 20 };
  }

  dispose(): void {
    // nothing to release
  }
}

interface SupervisorRig {
  supervisor: HerdrSupervisorHandle;
  /** The list herdr answers with; a test replaces its content. */
  agents: HerdrAgentInfo[];
  transport: FeedTransport;
  scheduler: VirtualScheduler;
  lifecycle: HerdrLifecycleEvent[];
  paneEvents: Map<string, HerdrPaneEvent[]>;
  setList(next: HerdrAgentInfo[]): void;
  tick(ms?: number): Promise<void>;
}

const rigs: SupervisorRig[] = [];

afterEach(() => {
  for (const rig of rigs.splice(0)) rig.supervisor.dispose();
});

async function startSupervisor(initial: HerdrAgentInfo[]): Promise<SupervisorRig> {
  const agents = [...initial];
  const scheduler = new VirtualScheduler();
  const transport = new FeedTransport();
  const lifecycle: HerdrLifecycleEvent[] = [];
  const paneEvents = new Map<string, HerdrPaneEvent[]>();
  const supervisor = createHerdrSupervisor(
    {
      socketPath: '/unused.sock', roots: ['/Users/u'], yoloRoots: [], sendEnabled: true, launchEnabled: false,
      dataDir: join(FIXTURES, 'unused'), now: () => scheduler.now(), logger: () => {},
    },
    {
      createDriver: (ctx): SessionDriver => {
        const events: HerdrPaneEvent[] = [];
        paneEvents.set(ctx.handle.agent.key, events);
        ctx.handle.subscribe((ev) => { events.push(ev); });
        return {
          ownsProcess: false,
          events: new AsyncEventQueue(),
          send: () => {},
          respondPermission: () => Promise.resolve<DecisionOutcome>({ kind: 'applied' }),
          answerQuestion: () => Promise.resolve<DecisionOutcome>({ kind: 'applied' }),
          interrupt: () => Promise.resolve(true),
          dispose: () => {},
        };
      },
      client: new StaticAgentClient(agents),
      transport,
      scheduler,
      audit: { log: () => {}, flush: () => Promise.resolve() },
      hidden: {
        flush: () => Promise.resolve(),
        aliasFor: () => undefined, rememberAlias: () => Promise.resolve(),
        seenSeq: () => undefined, markSeen: () => Promise.resolve(), seenBy: () => undefined,
        unseenSeq: () => undefined, markUnseen: () => Promise.resolve(),
        dropMarkAhead: async () => {}, verdict: () => undefined, keepVerdict: async () => {},
      },
    },
  );
  void (async () => {
    for await (const ev of supervisor.events) lifecycle.push(ev);
  })();
  await supervisor.ready;
  await flush();
  const rig: SupervisorRig = {
    supervisor, agents, transport, scheduler, lifecycle, paneEvents,
    setList: (next) => { agents.splice(0, agents.length, ...next); },
    tick: async (ms = HERDR_RESYNC_MS) => {
      scheduler.advance(ms);
      await flush();
    },
  };
  rigs.push(rig);
  return rig;
}

function appeared(rig: SupervisorRig): HerdrAgent[] {
  return rig.lifecycle.flatMap((ev) => (ev.type === 'appeared' ? [ev.agent] : []));
}

function gone(rig: SupervisorRig): string[] {
  return rig.lifecycle.flatMap((ev) => (ev.type === 'gone' ? [ev.key] : []));
}

/** The agent the real supervisor announces for these recorded records. */
async function announced(raws: Record<string, unknown>[]): Promise<HerdrAgent[]> {
  const rig = await startSupervisor(raws.map(infoOf));
  return appeared(rig).map((agent) => ({ ...agent }));
}

describe('supervisor: an entry without a session ID is indexed by its pane', () => {
  it('a recorded Codex pane becomes an entry, and two such panes stay two entries across a resync', async () => {
    const second = record('before-prompt', {
      pane_id: 'w70:p2', tab_id: 'w70:t2', terminal_id: 'term_0000000000000002',
    });
    const rig = await startSupervisor([infoOf(record('before-prompt')), infoOf(second)]);
    expect(appeared(rig).map((a) => [a.paneId, a.engine, a.agentSessionId])).toEqual([
      ['w70:p1', 'codex', ''], ['w70:p2', 'codex', ''],
    ]);
    const keys = appeared(rig).map((a) => a.key);
    expect(new Set(keys).size).toBe(2);

    // Each pane keeps its own state: one starts working, the other stays done.
    rig.setList([infoOf(record('working')), infoOf(second)]);
    await rig.tick();
    expect(appeared(rig)).toHaveLength(2);
    expect(gone(rig)).toEqual([]);
    expect(rig.supervisor.agentFor?.('w70:p1')?.status).toBe('working');
    expect(rig.supervisor.agentFor?.('w70:p2')?.status).toBe('done');
  });

  it('a session ID that appears, changes and goes in the same pane keeps the entry', async () => {
    const rig = await startSupervisor([infoOf(record('before-prompt'))]);
    const [agent] = appeared(rig);
    if (agent === undefined) throw new Error('no entry');
    rig.supervisor.attach(agent.key);
    const steps = [
      record('working', sessionOf(ROLLOUT)),
      record('blocked', sessionOf(ROLLOUT_2)),
      record('after-turn'),
    ];
    for (const step of steps) {
      rig.setList([infoOf(step)]);
      await rig.tick();
    }
    expect(appeared(rig)).toHaveLength(1);
    expect(gone(rig)).toEqual([]);
    expect(rig.paneEvents.get(agent.key)?.filter((ev) => ev.type === 'session-changed')).toEqual([
      { type: 'session-changed', agentSessionId: ROLLOUT },
      { type: 'session-changed', agentSessionId: ROLLOUT_2 },
      { type: 'session-changed', agentSessionId: '' },
    ]);
  });

  it('a move to a new tab keeps the entry; a move to a new workspace (new pane ID) makes a new one', async () => {
    const rig = await startSupervisor([infoOf(record('after-turn'))]);
    const [agent] = appeared(rig);
    rig.setList([infoOf(record('moved-new-tab'))]);
    await rig.tick();
    expect(appeared(rig)).toHaveLength(1);
    expect(rig.supervisor.agentFor?.(agent?.key ?? '')?.tabId).toBe('w70:t2');
    rig.setList([infoOf(record('moved-new-workspace'))]);
    await rig.tick();
    expect(gone(rig)).toEqual([agent?.key]);
    expect(appeared(rig).map((a) => a.paneId)).toEqual(['w70:p1', 'w81:p1']);
  });

  it('the agent leaving the pane removes the entry at the next list', async () => {
    const rig = await startSupervisor([infoOf(record('after-turn'))]);
    const [agent] = appeared(rig);
    rig.setList([]);
    await rig.tick();
    expect(gone(rig)).toEqual([agent?.key]);
  });

  it('the recorded agy turn is one entry: the first `working` brings the session ID, leaving the pane removes it',
    async () => {
      const rig = await startSupervisor([infoOf(agyRecord('trust-dialog'))]);
      const [agent] = appeared(rig);
      if (agent === undefined) throw new Error('no entry');
      expect(agent).toMatchObject({ engine: 'agy', agentSessionId: '', status: 'blocked', title: '', inScope: false });
      rig.supervisor.attach(agent.key);
      for (const moment of ['before-prompt', 'working', 'blocked', 'after-turn']) {
        rig.setList([infoOf(agyRecord(moment))]);
        await rig.tick();
      }
      expect(appeared(rig)).toHaveLength(1);
      expect(gone(rig)).toEqual([]);
      expect(rig.paneEvents.get(agent.key)?.filter((ev) => ev.type === 'session-changed')).toEqual([
        { type: 'session-changed', agentSessionId: AGY_SESSION },
      ]);
      expect(rig.supervisor.agentFor?.(agent.key)).toMatchObject({ status: 'done', title: '' });

      // The pane is a shell again: herdr reports no `agent` for it, so the input filter drops it.
      expect(normalizeAgentInfo(agyRecord('exited'), FLAGS)).toBeNull();
      rig.setList([]);
      await rig.tick();
      expect(gone(rig)).toEqual([agent.key]);
    });

  it.each(['tab_closed', 'workspace_closed'])('`%s` refreshes the list after the subscription debounce', async (kind) => {
    const rig = await startSupervisor([infoOf(record('after-turn'))]);
    const [agent] = appeared(rig);
    expect(rig.transport.subs).toEqual(expect.arrayContaining(['tab.closed', 'workspace.closed']));
    rig.setList([]);
    rig.transport.queue.push({ type: 'event', kind, data: {} });
    await flush();
    await rig.tick(RESUBSCRIBE_DEBOUNCE_MS);
    expect(gone(rig)).toEqual([agent?.key]);
  });
});

// ---------------------------------------------------------------------------
// Manager: card, pushes, seen mark, Live Activity
// ---------------------------------------------------------------------------

describe('manager: the card of a state-only pane without a session ID', () => {
  let dataDir: string;
  const managers: Manager[] = [];
  const stores: HiddenStore[] = [];

  beforeEach(async () => {
    dataDir = await mkdtemp(join(tmpdir(), 'rarog-so-'));
  });

  afterEach(async () => {
    for (const manager of managers.splice(0)) await manager.dispose();
    for (const store of stores.splice(0)) await store.flush();
    await rm(dataDir, { recursive: true, force: true });
  });

  /** The seen store as `index.ts` wires it: a fresh instance reads the file again, like a Rarog restart. */
  function depsOver(store: HiddenStore): HerdrManagerDeps {
    return {
      ...makeDeps(),
      seen: {
        seq: (key, id) => store.seenSeq(key, id),
        mark: (key, id, seq, by) => { void store.markSeen(key, id, seq, by); },
        seenBy: (key, id) => store.seenBy(key, id),
        unseenSeq: (key, id) => store.unseenSeq(key, id),
        markUnseen: (key, id, seq) => { void store.markUnseen(key, id, seq); },
        dropMarkAhead: (key, seq) => { void store.dropMarkAhead(key, seq); },
        verdict: (id) => store.verdict(id),
        keepVerdict: (id, verdict) => { void store.keepVerdict(id, verdict); },
      },
    };
  }

  interface Rig {
    manager: Manager;
    supervisor: FakeSupervisor;
    store: HiddenStore;
    notes: NoteInput[];
    key: string;
    /** The driver event the real driver emits for this herdr status and state number. */
    state(status: HerdrAgentStatus, stateChangeSeq: number): Promise<void>;
    push(event: DriverEvent): Promise<void>;
  }

  async function start(agent: HerdrAgent): Promise<Rig> {
    const store = createHiddenStore({ dataDir });
    stores.push(store);
    const notes: NoteInput[] = [];
    const notifier: NotifierLike = {
      note: (input) => { notes.push(input); }, seen: () => {}, forget: () => {}, quiet: () => undefined,
    };
    const supervisor = new FakeSupervisor();
    supervisor.autoSettle = false;
    const manager = await createManager({
      demo: false, dataDir, projects: [], projectRoots: [], gitStatus: null, gitWatcher: null,
      herdrSupervisor: supervisor, herdrDeps: depsOver(store), herdrRoots: ['/Users/u'], herdrSend: true, notifier,
    });
    managers.push(manager);
    await manager.ready;
    supervisor.emit({ type: 'appeared', agent });
    await flush();
    const push = async (event: DriverEvent): Promise<void> => {
      supervisor.driver(agent.key).queue.push(event);
      await flush();
    };
    return {
      manager, supervisor, store, notes, key: agent.key, push,
      state: async (status, stateChangeSeq) => {
        const mapped = driverStateFor(status);
        if (mapped === null) throw new Error(`no driver state for ${status}`);
        await push({ type: 'agent-state', ...mapped, stateChangeSeq });
      },
    };
  }

  async function restart(rig: Rig, agent: HerdrAgent): Promise<Rig> {
    await rig.store.flush();
    await rig.manager.dispose();
    managers.splice(managers.indexOf(rig.manager), 1);
    return start(agent);
  }

  const card = (rig: Rig): ReturnType<Manager['list']>[number] | undefined => rig.manager.list()[0];

  it.each([
    ['started', 'waiting-input', true],
    ['before-prompt', 'waiting-input', false],
    ['trust-dialog', 'waiting-permission', undefined],
  ] as const)('a pane found in `%s` becomes a card without a push', async (moment, state, seen) => {
    const [agent] = await announced([record(moment)]);
    if (agent === undefined) throw new Error('no entry');
    const rig = await start(agent);
    // The driver reports the pane state right after attaching, and the resync tick repeats it.
    await rig.state(agent.status, agent.stateChangeSeq);
    await rig.state(agent.status, agent.stateChangeSeq);
    expect(rig.manager.list()).toHaveLength(1);
    expect(card(rig)).toMatchObject({ engine: 'codex', outOfScope: true, state });
    expect(card(rig)?.seen).toBe(seen);
    expect(rig.notes.filter((n) => classify({ event: n.event, backgroundTasks: 0 }) !== null)).toEqual([]);
  });

  it('pushes come from state changes: working to done, to idle and to blocked', async () => {
    const [agent] = await announced([record('working')]);
    if (agent === undefined) throw new Error('no entry');
    const rig = await start(agent);
    expect(card(rig)?.state).toBe('running');
    await rig.state('blocked', 8849);
    await rig.state('working', 8850);
    await rig.state('done', 8851);
    await rig.state('working', 8852);
    await rig.state('idle', 8853);
    const pushed = rig.notes.filter((n) => classify({ event: n.event, backgroundTasks: 0 }) !== null);
    expect(pushed.map((n) => n.event.type)).toEqual(['agent-blocked', 'agent-idle', 'agent-idle']);
  });

  it('the seen mark holds through a resync and a Rarog restart, and a later result still lights the dot', async () => {
    const [agent] = await announced([record('after-turn')]);
    if (agent === undefined) throw new Error('no entry');
    let rig = await start(agent);
    const id = card(rig)?.id ?? '';
    expect(card(rig)?.seen).toBe(false);

    rig.manager.markSeen(id);
    expect(card(rig)?.seen).toBe(true);
    expect(rig.store.seenSeq(rig.key, '')).toBe(8851);

    // The resync tick repeats the same `done`.
    await rig.state('done', 8851);
    expect(card(rig)?.seen).toBe(true);

    rig = await restart(rig, agent);
    expect(card(rig)?.seen, 'the dot came back after a restart').toBe(true);

    // A result Rarog has not shown yet (a higher state number) stays unreceived across a restart.
    const [later] = await announced([record('resumed-after-turn')]);
    if (later === undefined) throw new Error('no entry');
    rig = await restart(rig, later);
    expect(card(rig)?.seen).toBe(false);
  });

  it('a session ID that appears and goes keeps the card and its seen mark address', async () => {
    const [agent] = await announced([record('after-turn')]);
    if (agent === undefined) throw new Error('no entry');
    const rig = await start(agent);
    const id = card(rig)?.id;
    await rig.push({ type: 'init', engineSessionId: ROLLOUT, model: '' });
    await rig.push({ type: 'init', engineSessionId: '', model: '' });
    expect(rig.manager.list().map((s) => s.id)).toEqual([id]);
    expect(rig.notes).toEqual([]);
    rig.manager.markSeen(id ?? '');
    expect(rig.store.seenSeq(rig.key, '')).toBe(8851);
  });

  /** The agent the real supervisor announces for one recorded moment with a patch. */
  async function agentOf(moment: string, patch: Record<string, unknown> = {}): Promise<HerdrAgent> {
    const [agent] = await announced([record(moment, patch)]);
    if (agent === undefined) throw new Error('no entry');
    return agent;
  }

  it('a later result in the same pane without a session ID lights the dot again after a restart', async () => {
    let rig = await start(await agentOf('after-turn'));
    rig.manager.markSeen(card(rig)?.id ?? '');
    rig = await restart(rig, await agentOf('after-turn', { state_change_seq: 8862 }));
    expect(card(rig)?.seen).toBe(false);
  });

  it('a receipt after the herdr state counter went back replaces the old mark of the same pane', async () => {
    const rig = await start(await agentOf('after-turn'));
    rig.manager.markSeen(card(rig)?.id ?? '');
    // A herdr server restart: the pane comes back under the same key, its state number starts again.
    rig.supervisor.emit({ type: 'gone', key: rig.key });
    await flush();
    const restarted = await agentOf('after-turn', { state_change_seq: 2 });
    rig.supervisor.emit({ type: 'appeared', agent: restarted });
    await flush();
    expect(card(rig)?.seen).toBe(false);

    rig.manager.markSeen(card(rig)?.id ?? '');
    await rig.state('done', 2);
    expect(card(rig)?.seen, 'the resync lit the dot again').toBe(true);
    const revived = await restart(rig, restarted);
    expect(card(revived)?.seen, 'the dot came back after a Rarog restart').toBe(true);
  });

  it.each([
    ['appears', {}, sessionOf(ROLLOUT)],
    ['goes', sessionOf(ROLLOUT), {}],
  ] as const)('a session ID that %s at the same state number keeps the receipt across a restart', async (
    _name, before, after,
  ) => {
    let rig = await start(await agentOf('after-turn', before));
    rig.manager.markSeen(card(rig)?.id ?? '');
    rig = await restart(rig, await agentOf('after-turn', after));
    expect(card(rig)?.seen).toBe(true);
  });

  it('a session ID that appears at the same state number keeps a manual "unread"', async () => {
    let rig = await start(await agentOf('started'));
    expect(card(rig)?.seen).toBe(true);
    rig.manager.markUnseen(card(rig)?.id ?? '');
    rig = await restart(rig, await agentOf('started', sessionOf(ROLLOUT)));
    expect(card(rig)?.seen).toBeUndefined();
    expect(card(rig)?.markedUnseen).toBe(true);
  });

  it('a receipt does not move between two different session IDs', async () => {
    let rig = await start(await agentOf('after-turn', sessionOf(ROLLOUT)));
    rig.manager.markSeen(card(rig)?.id ?? '');
    rig = await restart(rig, await agentOf('after-turn', sessionOf(ROLLOUT_2)));
    expect(card(rig)?.seen).toBe(false);
  });

  it('Live Activity counts the card: working, waiting, finished, and not finished once seen', async () => {
    const [agent] = await announced([record('working')]);
    if (agent === undefined) throw new Error('no entry');
    const rig = await start(agent);
    const counts = (): { working: number; waiting: number; finished: number } => {
      const { working, waiting, finished } = aggregateState(rig.manager.list(), Date.now());
      return { working, waiting, finished };
    };
    expect(counts()).toEqual({ working: 1, waiting: 0, finished: 0 });
    await rig.state('blocked', 8849);
    // `waiting-permission` is also what the app icon badge counts (`badge` in `server/src/bootstrap/push.ts`).
    expect(card(rig)?.state).toBe('waiting-permission');
    expect(counts()).toEqual({ working: 0, waiting: 1, finished: 0 });
    await rig.state('done', 8851);
    expect(counts()).toEqual({ working: 0, waiting: 0, finished: 1 });
    rig.manager.markSeen(card(rig)?.id ?? '');
    expect(counts()).toEqual({ working: 0, waiting: 0, finished: 0 });
  });

  describe('a dialog closed without work is no result', () => {
    it('Codex found in a dialog after `codex resume` (update dialog), then idle: no push, the card is received', async () => {
      const rig = await start(await agentOf('resumed', { agent_status: 'blocked', state_change_seq: 8861 }));
      expect(card(rig)?.state).toBe('waiting-permission');
      await rig.state('idle', 8862);
      expect(pushedEvents(rig.notes)).toEqual([]);
      expect(card(rig)).toMatchObject({ state: 'waiting-input', seen: true });
    });

    it('Codex working, then an approval dismissed with Esc (blocked, then idle): "waiting" only, no "done"', async () => {
      const rig = await start(await agentOf('working'));
      await rig.state('blocked', 8849);
      await rig.state('idle', 8850);
      expect(pushedEvents(rig.notes)).toEqual(['agent-blocked']);
      expect(card(rig)).toMatchObject({ state: 'waiting-input', seen: true });
    });

    it('a herdr `done` straight after a dialog stays a result: "done" push and an unreceived card', async () => {
      const rig = await start(await agentOf('working'));
      await rig.state('blocked', 8849);
      await rig.state('done', 8851);
      expect(pushedEvents(rig.notes)).toEqual(['agent-blocked', 'agent-idle']);
      expect(card(rig)).toMatchObject({ state: 'waiting-input', seen: false });
    });

    it('work after the dialog is a result again: blocked, working, idle pushes "done"', async () => {
      const rig = await start(await agentOf('working'));
      await rig.state('blocked', 8849);
      await rig.state('working', 8850);
      await rig.state('idle', 8851);
      expect(pushedEvents(rig.notes)).toEqual(['agent-blocked', 'agent-idle']);
    });

    it('a Claude card keeps its rule: blocked, then idle pushes "done"', async () => {
      const [agent] = await announced([{ ...CLAUDE_RECORD, agent_status: 'working' }]);
      if (agent === undefined) throw new Error('no entry');
      const rig = await start(agent);
      await rig.state('blocked', agent.stateChangeSeq + 1);
      await rig.state('idle', agent.stateChangeSeq + 2);
      expect(pushedEvents(rig.notes)).toEqual(['agent-blocked', 'agent-idle']);
    });
  });

  describe('an agy pane', () => {
    /** The agent the real supervisor announces for one recorded agy moment. */
    async function agyAgent(moment: string): Promise<HerdrAgent> {
      const [agent] = await announced([agyRecord(moment)]);
      if (agent === undefined) throw new Error('no entry');
      return agent;
    }

    const pushes = (rig: Rig): string[] => pushedEvents(rig.notes);

    it.each([
      ['before-prompt', 'waiting-input', true],
      ['trust-dialog', 'waiting-permission', undefined],
    ] as const)('found in `%s` it becomes a card named after its directory, without a push', async (
      moment, state, seen,
    ) => {
      const agent = await agyAgent(moment);
      const rig = await start(agent);
      await rig.state(agent.status, agent.stateChangeSeq);
      await rig.state(agent.status, agent.stateChangeSeq);
      expect(rig.manager.list()).toHaveLength(1);
      expect(card(rig)).toMatchObject({ engine: 'agy', outOfScope: true, state, label: 'project' });
      expect(card(rig)?.seen).toBe(seen);
      expect(pushes(rig)).toEqual([]);
    });

    it('the first `working` brings the session ID to the same card; blocked and the end of the turn push', async () => {
      const rig = await start(await agyAgent('before-prompt'));
      const id = card(rig)?.id;
      await rig.state('working', 8900);
      await rig.push({ type: 'init', engineSessionId: AGY_SESSION, model: '' });
      expect(rig.manager.list().map((s) => s.id)).toEqual([id]);
      expect(pushes(rig)).toEqual([]);
      await rig.state('blocked', 8901);
      expect(card(rig)?.state).toBe('waiting-permission');
      await rig.state('working', 8902);
      await rig.state('done', 8903);
      expect(pushes(rig)).toEqual(['agent-blocked', 'agent-idle']);
      expect(rig.manager.list().map((s) => s.id)).toEqual([id]);
      expect(card(rig)).toMatchObject({ label: 'project', seen: false });
    });

    it('the recorded start in an untrusted directory: one "waiting" push, no "done", and the card is received', async () => {
      const rig = await start(await agyAgent('launching'));
      expect(card(rig)?.state).toBe('starting');
      for (const moment of ['trust-dialog', 'before-prompt']) {
        const { status, stateChangeSeq } = await agyAgent(moment);
        await rig.state(status, stateChangeSeq);
      }
      expect(pushes(rig)).toEqual(['agent-blocked']);
      expect(card(rig)).toMatchObject({ state: 'waiting-input', seen: true });

      // The first real turn after the closed dialog is a result again.
      await rig.state('working', 8900);
      await rig.state('blocked', 8901);
      await rig.state('working', 8902);
      await rig.state('done', 8903);
      expect(pushes(rig)).toEqual(['agent-blocked', 'agent-blocked', 'agent-idle']);
      expect(card(rig)).toMatchObject({ state: 'waiting-input', seen: false });
    });

    it('Live Activity counts the card: working, waiting, finished, and not finished once seen', async () => {
      const rig = await start(await agyAgent('working'));
      const counts = (): { working: number; waiting: number; finished: number } => {
        const { working, waiting, finished } = aggregateState(rig.manager.list(), Date.now());
        return { working, waiting, finished };
      };
      expect(counts()).toEqual({ working: 1, waiting: 0, finished: 0 });
      await rig.state('blocked', 8901);
      expect(counts()).toEqual({ working: 0, waiting: 1, finished: 0 });
      await rig.state('done', 8903);
      expect(counts()).toEqual({ working: 0, waiting: 0, finished: 1 });
      rig.manager.markSeen(card(rig)?.id ?? '');
      expect(counts()).toEqual({ working: 0, waiting: 0, finished: 0 });
    });
  });
});
