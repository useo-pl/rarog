/**
 * The task list swap of a session card (`sessions/conversation-lists.ts`) and the stalled wait alarm behind it: list
 * after list, how many `stalled` pushes go out. The chain is real (the swap, `stuckWaits` from `work.ts`, the session
 * facts from `bootstrap/push.ts` and `notify/stalled-wait.ts`); the APNs sink is a fake that delivers. The edge table
 * is in `herdr-background-work.test.ts`, the tries and the memory of one wait in `notify-stalled-wait.test.ts`.
 */
import { describe, expect, it } from 'vitest';
import type { BackgroundTask, OwnCommandWait, SessionState } from '@rarog/shared';
import { stalledWaitListener } from '../src/bootstrap/push.ts';
import type { AgentFileReader } from '../src/herdr/background/agent-file.ts';
import { TASKS_POLL_MS, createTasksState, noteTasks } from '../src/herdr/background/merge.ts';
import type { TasksDeps } from '../src/herdr/background/merge.ts';
import { WAIT_STUCK_MS, tasksHoldingDonePush } from '../src/herdr/background/work.ts';
import { stalledTopicFor, topicFor } from '../src/notify/content.ts';
import type { PushContent, SendOutcome } from '../src/notify/content.ts';
import { Notifier, PUSH_QUIET_LOG, sessionLook } from '../src/notify/index.ts';
import { Presence } from '../src/notify/presence.ts';
import { createStalledWaitAlert } from '../src/notify/stalled-wait.ts';
import { applyConversationList, quietAfterStateChange } from '../src/sessions/conversation-lists.ts';
import type { ConversationListsPort } from '../src/sessions/conversation-lists.ts';
import { applyInitEvent } from '../src/sessions/driver-events.ts';
import type { InitPort } from '../src/sessions/driver-events.ts';
import { Session } from '../src/sessions/session.ts';

const AT = '2026-11-20T09:00:00.000Z';
const STANDBY = '2026-11-20T10:00:00.000Z';
const COMMAND = "until ! pgrep -f 'vitest run'; do sleep 30; done";

/** A subagent in standby on its own command, at a stage (`undefined`: before its file was read, no command known). */
function agent(stage: OwnCommandWait | undefined, extra: Partial<BackgroundTask> = {}): BackgroundTask {
  const base: BackgroundTask = { id: 'a7', kind: 'agent', description: 'Final tests', waitingSince: STANDBY, ...extra };
  return stage === undefined
    ? base
    : { ...base, ownTasks: [{ id: 'b0000007', command: COMMAND }], ownCommandWait: stage };
}

const settle = async (): Promise<void> => {
  for (let i = 0; i < 5; i += 1) await new Promise((resolve) => { setImmediate(resolve); });
};

function rig(state: SessionState = 'waiting-input', testSession = false) {
  const sent: PushContent[] = [];
  const quiets: string[] = [];
  const send = (content: PushContent): Promise<SendOutcome> => {
    sent.push(content);
    return Promise.resolve('delivered');
  };
  const alert = createStalledWaitAlert({
    send, presence: { active: () => false }, log: () => undefined,
    scheduler: { setTimeout: () => 0, clearTimeout: () => undefined, now: () => 0 },
  });
  const listener = stalledWaitListener(alert, () => testSession);
  const session = new Session({
    id: 's1', cwd: '/home/demo/atlas', title: 'atlas', label: 'tests', state, stateSince: AT, createdAt: AT,
    lastActivityAt: AT,
  });
  const port: ConversationListsPort = {
    emitSessionChanged: () => undefined,
    quiet: (id) => { quiets.push(id); },
    stuckWaits: listener.stuckWaits,
    prStatus: { applyList: () => undefined, clear: () => undefined },
  };
  const list = async (...tasks: BackgroundTask[]): Promise<void> => {
    applyConversationList(session, { type: 'background-tasks', tasks }, port);
    await settle();
  };
  return { session, sent, quiets, send, port, list, stalled: () => sent.filter((c) => c.kind === 'stalled').length };
}

describe('task list swap → `stalled` pushes', () => {
  it.each([
    { name: '`long`, then the same wait `stuck`', lists: [[agent('long')], [agent('stuck')]], pushes: 1 },
    { name: '`short`, then `stuck`', lists: [[agent('short')], [agent('stuck')]], pushes: 1 },
    { name: '`stuck` on the next lists', lists: [[agent('long')], [agent('stuck')], [agent('stuck')]], pushes: 1 },
    { name: 'clock set back: `stuck` → `long` → `stuck`',
      lists: [[agent('long')], [agent('stuck')], [agent('long')], [agent('stuck')]], pushes: 1 },
    { name: 'agent before its file was read, then `stuck`', lists: [[agent(undefined)], [agent('stuck')]], pushes: 0 },
    { name: 'the first list of the session already `stuck`', lists: [[agent('stuck')]], pushes: 0 },
    { name: 'driver swap: `long`, the new driver\'s first list without commands, then `stuck`',
      lists: [[agent('long')], [agent(undefined)], [agent('stuck')]], pushes: 0 },
    { name: 'two agents on the edge in one list',
      lists: [[agent('long'), agent('short', { id: 'a8' })], [agent('stuck'), agent('stuck', { id: 'a8' })]], pushes: 1 },
    { name: 'the same agent, a new standby, `long` → `stuck` again',
      lists: [[agent('long')], [agent('stuck')], [agent('short', { waitingSince: '2026-11-20T12:00:00.000Z' })],
        [agent('long', { waitingSince: '2026-11-20T12:00:00.000Z' })],
        [agent('stuck', { waitingSince: '2026-11-20T12:00:00.000Z' })]],
      pushes: 2 },
  ])('$name → $pushes', async ({ lists, pushes }) => {
    const r = rig();
    for (const tasks of lists) await r.list(...tasks);
    expect(r.stalled()).toBe(pushes);
  });

  it.each([
    { state: 'running', pushes: 1 },
    { state: 'waiting-permission', pushes: 1 },
    { state: 'done', pushes: 0 },
    { state: 'resumable', pushes: 0 },
  ] as const)('session $state → $pushes', async ({ state, pushes }) => {
    const r = rig(state);
    await r.list(agent('long'));
    await r.list(agent('stuck'));
    expect(r.stalled()).toBe(pushes);
  });

  it('a test session → 0', async () => {
    const r = rig('waiting-input', true);
    await r.list(agent('long'));
    await r.list(agent('stuck'));
    expect(r.stalled()).toBe(0);
  });

  it('the push names the subagent, never its command, and has its own key, not the session topic', async () => {
    const r = rig();
    await r.list(agent('long'));
    await r.list(agent('stuck'));
    const [push] = r.sent;
    expect(push).toMatchObject({ kind: 'stalled', sessionId: 's1', topic: stalledTopicFor('s1') });
    expect(push?.topic).not.toBe(topicFor('s1'));
    expect(push?.bodyRef?.args).toEqual(['Final tests']);
    expect(push?.titleRef?.args, 'the project is the session title').toEqual(['atlas']);
    expect(JSON.stringify(push)).not.toContain('pgrep');
  });

  it('a pending decision banner still goes out next to the alarm', async () => {
    const r = rig('waiting-permission');
    const timers: (() => void)[] = [];
    const notifier = new Notifier({
      presence: new Presence(),
      sink: { send: (content) => r.send(content).then((outcome) => ({ channels: { apns: outcome } })) },
      look: () => ({ state: 'waiting-permission', seen: false, backgroundTasks: 0 }),
      setTimeout: (fn) => { timers.push(fn); return timers.length; },
      clearTimeout: () => undefined,
    });
    notifier.note({ sessionId: 's1', event: { type: 'permission-requested' }, backgroundTasks: 0, project: 'atlas' });
    await r.list(agent('long'));
    await r.list(agent('stuck'));
    for (const fire of timers.splice(0)) fire();
    await settle();
    expect(r.sent.map((c) => c.kind)).toEqual(['stalled', 'permission']);
    expect(new Set(r.sent.map((c) => c.topic)).size).toBe(2);
  });

  it('an owed "done": `quiet` does not fire on the edge, and once after the wait ends', async () => {
    const r = rig();
    await r.list(agent('long'));
    await r.list(agent('stuck'));
    expect(r.quiets).toEqual([]);
    await r.list(agent(undefined));
    await r.list(agent(undefined));
    expect(r.quiets).toEqual(['s1']);
    expect(r.stalled()).toBe(1);
  });

  it('a new conversation in the pane (`init` with another engine session) drops the alarm of the previous one', () => {
    const forgotten: string[] = [];
    const session = new Session({
      id: 's1', cwd: '/home/demo/atlas', title: 'atlas', state: 'waiting-input', stateSince: AT, createdAt: AT,
      lastActivityAt: AT, engineSessionId: '00000000-0000-4000-8000-000000000001',
    });
    const port = {
      config: { stalledWait: { forget: (id: string) => { forgotten.push(id); } } },
      customTitled: new WeakSet(), conversationChanged: () => undefined, indexEngineSession: () => undefined,
      applyTransition: () => false, emitSessionChanged: () => undefined,
      claimWindows: { holdBlocked: () => false, herdrMoved: () => undefined, conversationChanged: () => undefined },
    } as unknown as InitPort;
    applyInitEvent(session, { type: 'init', engineSessionId: '00000000-0000-4000-8000-000000000001', model: '' }, port);
    expect(forgotten).toEqual([]);
    applyInitEvent(session, { type: 'init', engineSessionId: '00000000-0000-4000-8000-000000000002', model: '' }, port);
    expect(forgotten).toEqual(['s1']);
  });

  /*
   * The real emission chain of `merge.ts` (`noteTasks`, then the subagent file read): the first list after an attach
   * (a Rarog restart or a driver swap, a fresh `TasksState`) carries the agent without its own commands, the next
   * one, after the file read, at `stuck`. No missing field before counts as an edge.
   */
  it('the first lists of a fresh attach (`noteTasks`, then the file read) → 0', async () => {
    const r = rig();
    const reader: AgentFileReader = {
      read: () => Promise.resolve({
        lastEntryAt: '2026-11-20T09:59:58.000Z',
        commands: [{ id: 'b0000007', command: COMMAND, startedAt: '2026-11-20T09:40:00.000Z' }],
      }),
      repoint: () => undefined, relocated: () => undefined, close: () => undefined,
    };
    const emitted: BackgroundTask[][] = [];
    const deps: TasksDeps = {
      reader: null, agentReader: reader, pollMs: TASKS_POLL_MS, disposed: () => false,
      scheduler: {
        setTimeout: () => 0, clearTimeout: () => undefined, now: () => Date.parse(STANDBY) + WAIT_STUCK_MS + 60_000,
      },
      emit: (tasks) => {
        emitted.push([...tasks]);
        applyConversationList(r.session, { type: 'background-tasks', tasks }, r.port);
      },
    };
    noteTasks(createTasksState(), deps, { tasks: [agent(undefined)], since: AT });
    await settle();
    expect(emitted.map((tasks) => tasks.map((task) => task.ownCommandWait))).toEqual([[undefined], ['stuck']]);
    expect(r.stalled()).toBe(0);
  });
});

/*
 * A subagent in standby on its own command is background work for the `done` push. The chain is real: the list swap,
 * the work rules, the scheduler with `sessionLook` on the session card, and `quiet` from the swap. A turn with a result
 * that ends while the subagent waits arms nothing; the result stays owed and goes out once the subagent finishes and
 * the background is quiet. At `stuck` the `done` stays held and the stalled alarm goes out as before.
 */
describe('a subagent waiting on its own command holds the `done` push', () => {
  const doneRig = () => {
    const r = rig();
    const timers: { at: number; fn: () => void }[] = [];
    let now = 0;
    const logs: string[] = [];
    const notifier = new Notifier({
      presence: new Presence({ now: () => now }),
      sink: { send: (content) => r.send(content).then((outcome) => ({ channels: { apns: outcome } })) },
      look: () => sessionLook(r.session.summary()),
      log: (line) => { logs.push(line); },
      setTimeout: (fn, ms) => { timers.push({ at: now + ms, fn }); return timers.length; },
      clearTimeout: () => undefined,
    });
    const port: ConversationListsPort = { ...r.port, quiet: (id) => { notifier.quiet(id); } };
    const list = async (...tasks: BackgroundTask[]): Promise<void> => {
      applyConversationList(r.session, { type: 'background-tasks', tasks }, port);
      await settle();
    };
    const turnEnd = (): void => {
      notifier.note({
        sessionId: 's1', event: { type: 'agent-idle' }, project: 'atlas',
        backgroundTasks: tasksHoldingDonePush(r.session.state, r.session.backgroundTasks),
        turnInput: { standbyNotices: 0, artifactWatch: 0, other: 1, toolCalls: 1, compactions: 0 },
      });
    };
    const wait = async (ms: number): Promise<void> => {
      now += ms;
      for (const timer of timers.filter((t) => t.at <= now)) {
        timers.splice(timers.indexOf(timer), 1);
        timer.fn();
      }
      await settle();
    };
    const done = (): number => r.sent.filter((c) => c.kind === 'done').length;
    return { ...r, list, turnEnd, wait, done, logs, pending: () => notifier.pending };
  };

  it('a turn with a result arms nothing; the owed `done` goes out after the subagent finishes', async () => {
    const r = doneRig();
    await r.list(agent('short'));
    r.turnEnd();
    expect(r.pending(), 'no `done` armed while the subagent waits on its own command').toBe(0);
    await r.wait(60_000);
    expect(r.done()).toBe(0);
    // The subagent finishes: off the list, the background is quiet, the owed result goes out.
    await r.list();
    expect(r.pending()).toBe(1);
    await r.wait(15_000);
    expect(r.done()).toBe(1);
  });

  it('a standby without a known own command holds nothing: the turn arms `done` as before', async () => {
    const r = doneRig();
    await r.list(agent(undefined));
    r.turnEnd();
    await r.wait(15_000);
    expect(r.done()).toBe(1);
  });

  it('at `stuck` the `done` stays held, the stalled alarm goes out, and the owed result follows the end', async () => {
    const r = doneRig();
    await r.list(agent('long'));
    r.turnEnd();
    await r.list(agent('stuck'));
    await r.wait(60_000);
    expect(r.stalled()).toBe(1);
    expect(r.done()).toBe(0);
    await r.list();
    await r.wait(15_000);
    expect(r.done()).toBe(1);
  });

  it('a `done` armed before the own command reached the list is dropped at the check and stays owed', async () => {
    const r = doneRig();
    await r.list(agent(undefined));
    r.turnEnd();
    expect(r.pending()).toBe(1);
    // The subagent file read brings the own command within the 15 s window.
    await r.list(agent('short'));
    await r.wait(15_000);
    expect(r.done()).toBe(0);
    expect(r.logs.at(-1)).toBe(`${PUSH_QUIET_LOG} atlas (done, state=waiting-input, working in the background: 1)`);
    await r.list();
    await r.wait(15_000);
    expect(r.done()).toBe(1);
  });
});

/*
 * A state change can end the hold too: in `done` and `resumable` the subagent wait is a phantom and the card gets no
 * list after it. `quiet` fires on the edge only (held under the old state, not under the new one); the release
 * through the manager and the real scheduler is in `manager-herdr-subagent-wake.test.ts`.
 */
describe('state change → `quiet` for the owed `done`', () => {
  const command: BackgroundTask = { id: 'b0000008', kind: 'command', command: 'pnpm dev' };
  it.each([
    { name: 'a wait on its own command, the session ends', to: 'done', tasks: [agent('short')], quiets: 1 },
    { name: 'a wait on its own command, the session waits for a resume', to: 'resumable', tasks: [agent('short')],
      quiets: 1 },
    { name: 'a wait at `stuck`, the session ends', to: 'done', tasks: [agent('stuck')], quiets: 1 },
    { name: 'a standby without a known own command held nothing', to: 'done', tasks: [agent(undefined)], quiets: 0 },
    { name: 'a command beside the wait still holds', to: 'done', tasks: [agent('short'), command], quiets: 0 },
    { name: 'a new turn', to: 'running', tasks: [agent('short')], quiets: 0 },
  ] as const)('$name → $quiets', async ({ to, tasks, quiets }) => {
    const r = rig();
    await r.list(...tasks);
    r.session.state = to;
    quietAfterStateChange(r.session, 'waiting-input', r.port);
    expect(r.quiets).toHaveLength(quiets);
  });
});
