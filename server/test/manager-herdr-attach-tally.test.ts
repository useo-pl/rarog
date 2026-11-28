/**
 * The turn input tally right after a driver attaches (a Rarog restart, a new driver), through the manager on
 * supervisor and driver fakes, with the real notification scheduler.
 *
 * A pane that is out of a turn when the driver attaches has its whole past in the history the follower reads first,
 * so the tally can start from zero there. The first turn after the restart, started by a subagent standby notice
 * alone, then has no result: no `done` push, and a received previous result stays received. A pane in a turn, a
 * history portion after a lost file continuity, and history written after the attach (the first prompt of a fresh
 * conversation) leave the tally incomplete, so the next turn end is the ordinary `done`.
 */
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { TranscriptNotice } from '@rarog/shared';
import { foreign } from '@rarog/shared/sentences';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { Notifier, PUSH_QUIET_LOG, sessionLook } from '../src/notify/index.ts';
import { Presence } from '../src/notify/presence.ts';
import type { PushContent } from '../src/notify/content.ts';
import type { DriverEvent, InternalBlock } from '../src/drivers/types.ts';
import type { HerdrAgent } from '../src/herdr/types.ts';
import { FakeSupervisor, PROJECT, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';

const STANDBY: TranscriptNotice = { kind: 'agent', outcome: 'waiting', name: 'Stage 0: cleanup refactor' };
const text = (value: string): InternalBlock[] => [{ type: 'text', text: foreign(value) }];
const standby: DriverEvent = {
  type: 'message', role: 'user', blocks: text('<task-notification>…</task-notification>'), notice: STANDBY,
};
const typed = (value: string): DriverEvent => ({ type: 'message', role: 'user', blocks: text(value) });
const WORKING: DriverEvent = { type: 'agent-state', state: 'working' };
const IDLE: DriverEvent = { type: 'agent-state', state: 'idle', seen: true };
const LOST: DriverEvent = { type: 'turn-input', lost: true };
/** A history portion: the previous turn's prompt and answer, written before the attach. */
const HISTORY: DriverEvent = {
  type: 'history',
  messages: [
    { role: 'user', blocks: text('run stage 0 in the background'), at: '2026-11-01T11:38:50.000Z' },
    { role: 'assistant', blocks: text('Stage 0 runs in the background.'), at: '2026-11-01T11:38:59.000Z' },
  ],
};
const QUIET_STANDBY = '(done, turn after a subagent standby alone)';

describe('turn tally after a driver attaches', () => {
  let dataDir: string;
  const managers: Manager[] = [];
  const supervisors: FakeSupervisor[] = [];

  beforeEach(async () => {
    dataDir = await mkdtemp(join(tmpdir(), 'rarog-herdr-'));
  });

  afterEach(async () => {
    for (const manager of managers.splice(0)) await manager.dispose();
    for (const supervisor of supervisors.splice(0)) supervisor.dispose();
    await rm(dataDir, { recursive: true, force: true });
  });

  interface Rig {
    manager: Manager; supervisor: FakeSupervisor; id: string; sent: PushContent[]; logs: string[];
    feed(...events: DriverEvent[]): Promise<void>;
    /** Armed pushes waiting for their check. */
    pending(): number;
    /** Runs the checks of the armed pushes. */
    fire(): Promise<void>;
    /** Lines of the scheduler that kept a turn end quiet as a turn after a standby alone. */
    quietStandby(): string[];
  }

  /** A pane adopted with `agent` (as after a Rarog restart); the driver reports nothing until the test feeds it. */
  async function rig(agent: HerdrAgent = makeAgent()): Promise<Rig> {
    const sent: PushContent[] = [];
    const logs: string[] = [];
    const timers = new Map<number, () => void>();
    let nextTimer = 1;
    let managerRef: Manager | null = null;
    const notifier = new Notifier({
      presence: new Presence(),
      sink: { send: (content) => { sent.push(content); return Promise.resolve({ channels: { apns: 'delivered' } }); } },
      look: (sessionId) => sessionLook(managerRef?.get(sessionId)),
      log: (line) => { logs.push(line); },
      setTimeout: (cb) => {
        const handle = nextTimer++;
        timers.set(handle, cb);
        return handle;
      },
      clearTimeout: (handle) => { timers.delete(handle as number); },
    });
    const supervisor = new FakeSupervisor();
    supervisor.autoSettle = false;
    supervisors.push(supervisor);
    const manager = await createManager({
      demo: false, dataDir, projects: [{ path: PROJECT, name: 'atlas' }], projectRoots: [], gitStatus: null,
      maxPanes: 6, herdrSupervisor: supervisor, herdrDeps: makeDeps(), herdrRoots: [PROJECT], herdrSend: true,
      notifier,
    });
    managers.push(manager);
    await manager.ready;
    managerRef = manager;
    supervisor.appear(agent);
    await flush();
    const id = manager.list().find((s) => s.paneId !== undefined)?.id ?? '';
    const fire = async (): Promise<void> => {
      const due = [...timers.values()];
      timers.clear();
      for (const cb of due) cb();
      await flush();
    };
    const feed = async (...events: DriverEvent[]): Promise<void> => {
      for (const event of events) {
        supervisor.driver(agent.key).queue.push(event);
        await flush();
      }
    };
    return {
      manager, supervisor, id, sent, logs, feed, pending: () => timers.size, fire,
      quietStandby: () => logs.filter((line) => line.startsWith(PUSH_QUIET_LOG) && line.endsWith(QUIET_STANDBY)),
    };
  }

  /** The previous result was received before the standby notice arrives. */
  async function received(r: Rig): Promise<void> {
    await r.fire();
    r.manager.markSeen(r.id);
    expect(r.manager.get(r.id)?.seen).toBe(true);
    r.sent.length = 0;
    r.logs.length = 0;
  }

  describe.each([
    ['idle', 'waiting-input'],
    ['unknown', 'starting'],
  ] as const)('pane adopted as %s', (status, adopted) => {
    it('history, then the first state from herdr, then a standby notice alone: quiet, the card stays received',
      async () => {
        const r = await rig(makeAgent({ status }));
        expect(r.manager.get(r.id)?.state).toBe(adopted);
        await r.feed(HISTORY, IDLE);
        await received(r);

        await r.feed(standby, WORKING, IDLE);
        expect(r.pending()).toBe(0);
        expect(r.quietStandby()).toHaveLength(1);
        expect(r.manager.get(r.id)?.seen).toBe(true);
      });

    it('the first state from herdr, then history, then a standby notice alone: quiet, the card stays received',
      async () => {
        const r = await rig(makeAgent({ status }));
        await r.feed(IDLE, HISTORY);
        await received(r);

        await r.feed(standby, WORKING, IDLE);
        expect(r.pending()).toBe(0);
        expect(r.quietStandby()).toHaveLength(1);
        expect(r.manager.get(r.id)?.seen).toBe(true);
      });
  });

  it.each([
    ['typed in the terminal', async (r: Rig): Promise<void> => { await r.feed(typed('and the tests?')); }],
    ['sent from Rarog', async (r: Rig): Promise<void> => {
      await r.manager.sendMessage(r.id, 'and the tests?');
      // The CLI wrote the prompt into the file: the follower dropped the echo and reports the bare input.
      await r.feed({ type: 'turn-input' });
    }],
  ])('idle at attach, a prompt %s next to a standby notice: the ordinary `done`, the receipt cleared',
    async (_how, prompt) => {
      const r = await rig();
      await r.feed(HISTORY, IDLE);
      await received(r);

      await r.feed(standby);
      await prompt(r);
      await r.feed(WORKING, IDLE);
      expect(r.quietStandby()).toEqual([]);
      expect(r.pending()).toBe(1);
      await r.fire();
      expect(r.sent.map((content) => content.kind)).toEqual(['done']);
      expect(r.manager.get(r.id)?.seen).not.toBe(true);
    });

  it('history in two portions, then a standby notice alone: quiet, the card stays received', async () => {
    const r = await rig();
    await r.feed(HISTORY, HISTORY, IDLE);
    await received(r);

    await r.feed(standby, WORKING, IDLE);
    expect(r.pending()).toBe(0);
    expect(r.quietStandby()).toHaveLength(1);
  });

  /*
   * After a herdr outage the supervisor attaches a new driver to a known pane without refreshing the card's state
   * from its snapshot: a turn started during the outage still shows as an idle card, with its prompt in the history.
   */
  it('a driver attached again after a herdr outage: the next turn end is the ordinary `done`', async () => {
    const r = await rig();
    await r.feed(HISTORY, IDLE);
    await received(r);

    r.supervisor.emit({ type: 'unavailable', reason: foreign('herdr closed the stream') });
    await flush();
    r.supervisor.emit({ type: 'available' });
    r.supervisor.reattach(makeAgent({ status: 'working' }));
    await flush();
    await r.feed(HISTORY, standby, WORKING, IDLE);
    expect(r.quietStandby()).toEqual([]);
    expect(r.pending()).toBe(1);
  });

  /*
   * `/clear` or `/resume` in the pane: the follower reports the lost continuity, then reads the new conversation as
   * history. That history can hold the prompt of a turn that has just started.
   */
  it('a lost file continuity, then history of the new conversation: the next turn end is the ordinary `done`',
    async () => {
      const r = await rig();
      await r.feed(HISTORY, IDLE);
      await received(r);

      await r.feed(LOST, HISTORY, standby, WORKING, IDLE);
      expect(r.quietStandby()).toEqual([]);
      expect(r.pending()).toBe(1);
    });

  /*
   * A pane waiting for the first prompt of a fresh conversation has no file at attach. The file appears with the
   * human's first prompt and the follower reads it as history, written after the attach.
   */
  it('history written after the attach (the first prompt of a fresh conversation): the ordinary `done`',
    async () => {
      const r = await rig();
      await r.feed(IDLE);
      await received(r);

      const later = new Date(Date.now() + 60_000).toISOString();
      await r.feed(
        { type: 'history', messages: [{ role: 'user', blocks: text('start the migration'), at: later }] },
        standby, WORKING, IDLE,
      );
      expect(r.quietStandby()).toEqual([]);
      expect(r.pending()).toBe(1);
    });
});
