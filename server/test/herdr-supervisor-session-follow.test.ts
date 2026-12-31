/**
 * Supervisor and the session follow (`server/src/herdr/supervisor.ts`, `server/src/herdr/session-follow.ts`).
 *
 * herdr 0.9.5 keeps `state_change_seq` when a pane's engine session id changes (measured on a report through
 * `pane.report_agent_session`), so a snapshot with the old id can arrive after the switch at the same seq. A read
 * asked before a pane's last switch must not switch the card back: the in-flight `agent.list`, the in-flight
 * `agent.get` and the deferred `working` snapshot. The last test runs the follow end to end through the supervisor:
 * a resync, the report into a recording requester, the confirming read and the card switch. Client, stream, pane
 * processes and drivers are stand-ins; no socket is touched.
 */
import { copyFileSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { projectSlug } from '../src/cli-store.ts';
import type { CliRegistry } from '../src/cli-version.ts';
import { AsyncEventQueue } from '../src/drivers/runtime.ts';
import type { Scheduler, TimerHandle } from '../src/drivers/runtime.ts';
import type { DecisionOutcome, SessionDriver } from '../src/drivers/types.ts';
import type { HerdrAuditEvent } from '../src/herdr/audit.ts';
import {
  HERDR_RESYNC_MS, HERDR_WORKING_GRACE_MS, RESUBSCRIBE_DEBOUNCE_MS, createHerdrSupervisor,
} from '../src/herdr/supervisor.ts';
import type { HerdrSupervisorHandle, HerdrTransport } from '../src/herdr/supervisor.ts';
import type { HerdrStreamEvent } from '../src/herdr/socket.ts';
import type {
  HerdrAgent, HerdrAgentInfo, HerdrAgentStatus, HerdrClient, HerdrLaunchClient, HerdrPaneEvent,
} from '../src/herdr/types.ts';

const R = '5b0c1e2d-3f4a-4b5c-8d6e-7f8091a2b3c4';
const X = '9e8d7c6b-5a49-4382-a716-0f1e2d3c4b5a';
const PANE = 'w1:p1';
const CWD = '/Users/u/Projects/atlas';
const PID = 4242;

class ManualScheduler implements Scheduler {
  #now = 0;
  #seq = 0;
  readonly #timers = new Map<number, { at: number; fn: () => void }>();

  setTimeout(fn: () => void, ms: number): TimerHandle {
    this.#seq += 1;
    this.#timers.set(this.#seq, { at: this.#now + ms, fn });
    return this.#seq;
  }

  clearTimeout(handle: TimerHandle): void {
    this.#timers.delete(handle as number);
  }

  now(): number {
    return this.#now;
  }

  advance(ms: number): void {
    const target = this.#now + ms;
    for (;;) {
      const due = [...this.#timers.entries()].filter(([, t]) => t.at <= target).sort((a, b) => a[1].at - b[1].at)[0];
      if (due === undefined) break;
      this.#timers.delete(due[0]);
      this.#now = due[1].at;
      due[1].fn();
    }
    this.#now = target;
  }
}

/** herdr's view of the one pane; `hold` makes the next read of that kind wait for `release` with its snapshot. */
class Herdr {
  session = R;
  status: HerdrAgentStatus = 'idle';
  seq = 5;
  readonly held: { kind: 'list' | 'get'; snapshot: HerdrAgentInfo; release: () => void }[] = [];
  hold: 'list' | 'get' | null = null;

  info(): HerdrAgentInfo {
    return {
      paneId: PANE, tabId: 'w1:t1', agentSessionId: this.session, engine: 'claude', termId: null, cwd: CWD,
      status: this.status, title: 'atlas', launchedByRarog: false, interactiveReady: true, stateChangeSeq: this.seq,
    };
  }

  read(kind: 'list' | 'get'): Promise<HerdrAgentInfo> {
    const snapshot = this.info();
    if (this.hold !== kind) return Promise.resolve(snapshot);
    this.hold = null;
    return new Promise((resolve) => {
      this.held.push({ kind, snapshot, release: () => { resolve(snapshot); } });
    });
  }
}

/** A stand-in that answers the calls the test names; every other call resolves with nothing. */
function stub<T extends object>(known: Record<string, unknown>): T {
  return new Proxy(known, { get: (target, key: string) => target[key] ?? (() => Promise.resolve()) }) as T;
}

async function flush(times = 6): Promise<void> {
  for (let i = 0; i < times; i += 1) await new Promise<void>((resolve) => { setImmediate(resolve); });
}

interface Rig {
  readonly supervisor: HerdrSupervisorHandle;
  readonly herdr: Herdr;
  readonly scheduler: ManualScheduler;
  readonly events: HerdrPaneEvent[];
  readonly audit: HerdrAuditEvent[];
  readonly sent: Record<string, unknown>[];
  /** The supervisor's entry the attached driver reads. */
  agent(): HerdrAgent;
  push(): void;
  /** A composition event: the resync after the debounce. */
  compose(): void;
  /** The follow's registry reading names X's process from now on (until then it is unknown). */
  openRegistry(): void;
}

const active: Rig[] = [];
const roots: string[] = [];

afterEach(() => {
  for (const rig of active.splice(0)) rig.supervisor.dispose();
  for (const root of roots.splice(0)) rmSync(root, { recursive: true, force: true });
});

async function start(opts: { follow?: boolean } = {}): Promise<Rig> {
  const herdr = new Herdr();
  const scheduler = new ManualScheduler();
  const events: HerdrPaneEvent[] = [];
  const audit: HerdrAuditEvent[] = [];
  const sent: Record<string, unknown>[] = [];
  let queue = new AsyncEventQueue<HerdrStreamEvent>();
  const transport: HerdrTransport = {
    subscribe: () => {
      queue = new AsyncEventQueue<HerdrStreamEvent>();
      return { events: queue, close: () => {} };
    },
    status: () => ({ available: true, readOnly: false, version: '0.9.5', protocol: 22 }),
    dispose: () => {},
  };
  const client = stub<HerdrClient>({
    listAgents: async () => [await herdr.read('list')],
    getAgent: () => herdr.read('get'),
    readScreen: () => Promise.resolve({ text: '' }),
    readPaneHistory: () => Promise.resolve({ text: '', truncated: false }),
    ping: () => Promise.resolve({ version: '0.9.5', protocol: 22 }),
  });
  let sessionFollow = {};
  let registryOpen = false;
  let attached: HerdrAgent | null = null;
  if (opts.follow === true) {
    const root = mkdtempSync(join(tmpdir(), 'sf-'));
    roots.push(root);
    mkdirSync(join(root, projectSlug(CWD)));
    copyFileSync(join(import.meta.dirname, 'fixtures', 'session-follow', 'branch-head.jsonl'),
      join(root, projectSlug(CWD), `${X}.jsonl`));
    const registry: CliRegistry = new Map([[X, [{ pid: PID, version: '2.1.337', status: 'idle' }]]]);
    sessionFollow = {
      sessionFollow: {
        readRegistry: () => Promise.resolve({ registry: registryOpen ? registry : null }),
        projectsRoot: root,
        requester: {
          request: (_method: string, params: Record<string, unknown>) => {
            sent.push(params);
            herdr.session = String(params['agent_session_id']);
            return Promise.resolve({ type: 'ok' });
          },
        },
      },
    };
  }
  const supervisor = createHerdrSupervisor({
    socketPath: '/unused.sock', roots: ['/Users/u/Projects'], home: '/Users/u', yoloRoots: [], sendEnabled: true,
    dataDir: '/unused', now: () => scheduler.now() + 1_000_000,
  }, {
    client,
    transport,
    scheduler,
    launchClient: stub<HerdrLaunchClient>({
      readPaneProcess: () => Promise.resolve({ processes: [{ pid: PID, name: '2.1.337', argv0: 'claude' }] }),
      listPaneIds: () => Promise.resolve(new Set([PANE])),
      listPanes: () => Promise.resolve([]),
    }),
    audit: { log: (entry) => { audit.push(entry); }, flush: () => Promise.resolve() },
    hidden: stub({ aliasFor: () => undefined, seenSeq: () => undefined, seenBy: () => undefined,
      unseenSeq: () => undefined }),
    createDriver: (ctx): SessionDriver => {
      attached = ctx.handle.agent;
      ctx.handle.subscribe((ev) => { events.push(ev); });
      return {
        ownsProcess: false, events: new AsyncEventQueue(), send: () => {},
        respondPermission: () => Promise.resolve<DecisionOutcome>({ kind: 'applied' }),
        answerQuestion: () => Promise.resolve<DecisionOutcome>({ kind: 'applied' }),
        interrupt: () => Promise.resolve(true), dispose: () => {},
      };
    },
    ...sessionFollow,
  });
  void (async () => { for await (const _ of supervisor.events) { /* drain */ } })();
  await supervisor.ready;
  await flush();
  supervisor.attach(PANE);
  const rig: Rig = {
    supervisor, herdr, scheduler, events, audit, sent,
    agent: () => {
      if (attached === null) throw new Error('no driver attached');
      return attached;
    },
    push: () => { queue.push({ type: 'event', kind: 'pane_agent_status_changed', data: { pane_id: PANE } }); },
    compose: () => { queue.push({ type: 'event', kind: 'pane_moved', data: {} }); },
    openRegistry: () => { registryOpen = true; },
  };
  active.push(rig);
  return rig;
}

const switches = (rig: Rig): string[] => rig.events
  .filter((ev): ev is Extract<HerdrPaneEvent, { type: 'session-changed' }> => ev.type === 'session-changed')
  .map((ev) => ev.agentSessionId);

describe('supervisor: a read asked before the session switch does not switch the card back', () => {
  it('an `agent.list` asked before the switch and answered after it, with R at the same seq', async () => {
    const rig = await start();
    rig.herdr.hold = 'list';
    rig.scheduler.advance(HERDR_RESYNC_MS);
    await flush();
    expect(rig.herdr.held).toHaveLength(1);

    rig.herdr.session = X;
    rig.push();
    await flush();
    expect(switches(rig)).toEqual([X]);

    rig.herdr.held[0]?.release();
    await flush();

    expect(switches(rig)).toEqual([X]);
    expect(rig.agent().agentSessionId).toBe(X);
  });

  it('an `agent.get` asked before the switch and answered after it, with R at the same seq', async () => {
    const rig = await start();
    rig.herdr.hold = 'get';
    rig.push();
    await flush();
    expect(rig.herdr.held).toHaveLength(1);

    rig.herdr.session = X;
    rig.scheduler.advance(HERDR_RESYNC_MS);
    await flush();
    expect(switches(rig)).toEqual([X]);

    rig.herdr.held[0]?.release();
    await flush();

    expect(switches(rig)).toEqual([X]);
  });

  it('a `working` snapshot deferred before the switch and applied after it', async () => {
    const rig = await start();
    rig.herdr.status = 'working';
    rig.herdr.seq = 6;
    rig.push();
    await flush();

    // A composition event brings the resync forward, so the switch lands inside the `working` grace.
    rig.herdr.session = X;
    rig.compose();
    await flush();
    rig.scheduler.advance(RESUBSCRIBE_DEBOUNCE_MS);
    await flush();
    expect(switches(rig)).toEqual([X]);

    rig.scheduler.advance(HERDR_WORKING_GRACE_MS);
    await flush();

    expect(switches(rig)).toEqual([X]);
  });

  it('a read asked after the switch still switches the pane to the id herdr gives', async () => {
    const rig = await start();
    rig.herdr.session = X;
    rig.push();
    await flush();
    rig.herdr.session = R;
    rig.push();
    await flush();

    expect(switches(rig)).toEqual([X, R]);
  });
});

describe('supervisor: the session follow end to end', () => {
  it('a resync reports the registry\'s X for the pane, and the confirmed read switches the card', async () => {
    const rig = await start({ follow: true });
    expect(rig.sent).toEqual([]);

    rig.openRegistry();
    rig.scheduler.advance(HERDR_RESYNC_MS);
    // The follow reads the transcript store with real file I/O, so a number of loop turns does not cover it.
    await vi.waitFor(() => { expect(switches(rig)).toEqual([X]); }, { timeout: 10_000, interval: 5 });

    expect(rig.sent).toEqual([expect.objectContaining({
      pane_id: PANE, source: 'herdr:claude', agent_session_id: X, session_start_source: 'resume',
    })]);
    expect(rig.audit).toContainEqual(expect.objectContaining({
      method: 'report_session', paneId: PANE, engineSessionId: X, fromSessionId: R,
    }));
    expect(switches(rig)).toEqual([X]);
    expect(rig.agent().agentSessionId).toBe(X);
  });
});
