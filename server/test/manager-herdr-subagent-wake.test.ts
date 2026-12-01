/**
 * A turn of the main pane caused by subagent work alone, through the manager on supervisor and driver fakes, with
 * the real notification scheduler.
 *
 * A subagent in standby wakes when its own background command ends and works in the session's pane; herdr then
 * reports the main pane `working` and `idle` although the main agent got no input. The task list shows the wake (the
 * agent loses `waitingSince`). Such a turn end with an empty tally has no result: no `done` push, the received
 * previous result stays received, and the next tally is complete, so the late standby notice makes the next turn a
 * turn after a standby alone. A prompt in that window, or an empty tally without a wake, keeps the ordinary `done`.
 *
 * A subagent in standby on a known own command is background work and holds the `done` push of a turn with a result;
 * when the pane goes away in that wait, the card ends and the wait is a phantom, so the owed `done` goes out.
 */
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { BackgroundTask, TranscriptNotice } from '@rarog/shared';
import { foreign } from '@rarog/shared/sentences';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { Notifier, PUSH_QUIET_LOG, sessionLook } from '../src/notify/index.ts';
import { Presence } from '../src/notify/presence.ts';
import type { PushContent } from '../src/notify/content.ts';
import type { DriverEvent, InternalBlock } from '../src/drivers/types.ts';
import { FakeSupervisor, PROJECT, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';

const STANDBY: TranscriptNotice = { kind: 'agent', outcome: 'waiting', name: 'Stage 0: cleanup refactor' };
const text = (value: string): InternalBlock[] => [{ type: 'text', text: foreign(value) }];
const standbyNotice: DriverEvent = {
  type: 'message', role: 'user', blocks: text('<task-notification>…</task-notification>'), notice: STANDBY,
};
const typed = (value: string): DriverEvent => ({ type: 'message', role: 'user', blocks: text(value) });
const WORKING: DriverEvent = { type: 'agent-state', state: 'working' };
const IDLE: DriverEvent = { type: 'agent-state', state: 'idle', seen: true };
/** A history portion written before the attach: the pane is adopted out of a turn, so the tally starts complete. */
const HISTORY: DriverEvent = {
  type: 'history',
  messages: [
    { role: 'user', blocks: text('run stage 0 in the background'), at: '2026-11-01T11:38:50.000Z' },
    { role: 'assistant', blocks: text('Stage 0 runs in the background.'), at: '2026-11-01T11:38:59.000Z' },
  ],
};

/** The subagent with no own command on the list, so its standby never holds an owed `done` by itself. */
const agentTask = (waitingSince?: string): BackgroundTask => ({
  id: 'a1b2c3', kind: 'agent', description: 'Stage 0: cleanup refactor',
  ...(waitingSince === undefined ? {} : { waitingSince }),
});
const list = (task: BackgroundTask): DriverEvent => ({ type: 'background-tasks', tasks: [task] });
const IN_STANDBY = list(agentTask('2026-11-01T11:39:10.000Z'));
const WOKEN = list(agentTask());
const BACK_IN_STANDBY = list(agentTask('2026-11-01T11:41:30.000Z'));

const QUIET_STANDBY = '(done, turn after a subagent standby alone)';
const QUIET_WORK = '(done, turn after subagent work alone)';

describe('turn caused by subagent work alone', () => {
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
    manager: Manager; id: string; sent: PushContent[]; logs: string[];
    feed(...events: DriverEvent[]): Promise<void>;
    /** Armed pushes waiting for their check. */
    pending(): number;
    /** Runs the checks of the armed pushes. */
    fire(): Promise<void>;
    /** Quiet lines of the scheduler that end with `ending`. */
    quiet(ending: string): string[];
    seen(): boolean | undefined;
    /** The pane goes away in herdr: the card is closed and stays as `done`, with no task list after it. */
    gone(): Promise<void>;
  }

  /** A pane adopted out of a turn, with its history read and a subagent in standby on its list. */
  async function rig(): Promise<Rig> {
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
    const agent = makeAgent();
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
    const r: Rig = {
      manager, id, sent, logs, feed, pending: () => timers.size, fire,
      quiet: (ending) => logs.filter((line) => line.startsWith(PUSH_QUIET_LOG) && line.endsWith(ending)),
      seen: () => manager.get(id)?.seen,
      gone: async () => {
        supervisor.emit({ type: 'gone', key: agent.key });
        await flush();
      },
    };
    await feed(HISTORY, IDLE, IN_STANDBY);
    expect(manager.get(id)?.state).toBe('waiting-input');
    return r;
  }

  /** The previous result was received: no owed `done`, the card is read. */
  async function received(r: Rig): Promise<void> {
    await r.fire();
    r.manager.markSeen(r.id);
    expect(r.seen()).toBe(true);
    r.sent.length = 0;
    r.logs.length = 0;
  }

  it('the subagent wakes, the pane works and goes idle with no input, the standby notice comes late: '
    + 'no `done`, the card stays received', async () => {
    const r = await rig();
    await received(r);

    await r.feed(WOKEN, WORKING, IDLE);
    expect(r.seen()).toBe(true);
    await r.feed(BACK_IN_STANDBY, standbyNotice);
    expect(r.pending()).toBe(0);
    await r.fire();
    expect(r.sent).toEqual([]);
    expect(r.seen()).toBe(true);
  });

  it('the main agent then answers the late standby notice: a turn after a standby alone, the card stays received',
    async () => {
      const r = await rig();
      await received(r);
      await r.feed(WOKEN, WORKING, IDLE, BACK_IN_STANDBY, standbyNotice);

      await r.feed(WORKING, IDLE);
      expect(r.quiet(QUIET_STANDBY)).toHaveLength(1);
      expect(r.pending()).toBe(0);
      await r.fire();
      expect(r.sent).toEqual([]);
      expect(r.seen()).toBe(true);
    });

  it('the subagent is back in standby before the pane goes idle: the quiet line names subagent work', async () => {
    const r = await rig();
    await received(r);

    await r.feed(WOKEN, WORKING, BACK_IN_STANDBY, IDLE);
    expect(r.quiet(QUIET_WORK)).toHaveLength(1);
    expect(r.pending()).toBe(0);
    expect(r.seen()).toBe(true);
  });

  it('a prompt typed in the terminal in that window: the ordinary `done`, the receipt cleared', async () => {
    const r = await rig();
    await received(r);

    await r.feed(WOKEN, WORKING, typed('and the tests?'), IDLE, BACK_IN_STANDBY);
    expect(r.quiet(QUIET_WORK)).toEqual([]);
    expect(r.pending()).toBe(1);
    await r.fire();
    expect(r.sent.map((content) => content.kind)).toEqual(['done']);
    expect(r.seen()).not.toBe(true);
  });

  it('an empty tally with no subagent wake: the ordinary `done`, and the next tally is incomplete', async () => {
    const r = await rig();
    await received(r);

    await r.feed(WORKING, IDLE);
    expect(r.pending()).toBe(1);
    await r.fire();
    expect(r.sent.map((content) => content.kind)).toEqual(['done']);
    expect(r.seen()).not.toBe(true);

    r.manager.markSeen(r.id);
    r.sent.length = 0;
    await r.feed(standbyNotice, WORKING, IDLE);
    expect(r.quiet(QUIET_STANDBY)).toEqual([]);
    expect(r.pending()).toBe(1);
  });

  it('the previous result was not received: it stays unread, and the turn of subagent work sends nothing new',
    async () => {
      const r = await rig();
      await r.fire();
      await r.feed(typed('run stage 1'), WORKING, IDLE);
      await r.fire();
      expect(r.sent.map((content) => content.kind)).toEqual(['done']);
      expect(r.seen()).not.toBe(true);
      r.sent.length = 0;

      await r.feed(WOKEN, WORKING, IDLE, BACK_IN_STANDBY, standbyNotice);
      await r.fire();
      expect(r.sent).toEqual([]);
      expect(r.seen()).not.toBe(true);
    });

  describe('the pane goes away while a subagent waits on its own command', () => {
    const ON_OWN_COMMAND = list({
      ...agentTask('2026-11-01T11:39:10.000Z'), ownTasks: [{ id: 'b4e5f6a7b', command: 'pnpm test' }],
    });

    it('the `done` held by the wait goes out once the card is closed, with no task list after it', async () => {
      const r = await rig();
      await received(r);

      await r.feed(ON_OWN_COMMAND, typed('and the docs?'), WORKING, IDLE);
      expect(r.pending(), 'the wait holds the `done` of a turn with a result').toBe(0);
      await r.fire();
      expect(r.sent).toEqual([]);

      await r.gone();
      expect(r.manager.get(r.id)?.state).toBe('done');
      await r.fire();
      expect(r.sent.map((content) => content.kind)).toEqual(['done']);
    });

    it('a standby without a known own command holds nothing: the `done` goes out at the turn end, the close adds none',
      async () => {
        const r = await rig();
        await received(r);

        await r.feed(typed('and the docs?'), WORKING, IDLE);
        expect(r.pending()).toBe(1);
        await r.fire();
        expect(r.sent.map((content) => content.kind)).toEqual(['done']);

        await r.gone();
        expect(r.manager.get(r.id)?.state).toBe('done');
        await r.fire();
        expect(r.sent.map((content) => content.kind)).toEqual(['done']);
      });
  });
});
