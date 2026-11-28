/**
 * Inbox cards (`server/src/inbox/`) through a real session manager on the herdr supervisor and driver fakes, without
 * push notifications: the card kind by session state, the dialog of a decision card, sessions without a card, and
 * remove and restore with their effect on the receipt of the result. The tracker reads a synthetic conversation file
 * on disk; the driver fake moves the session's state.
 */
import { appendFile, mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import type { SessionCoordination, SessionState, SessionSummary } from '@rarog/shared';
import { startInbox } from '../src/bootstrap/inbox.ts';
import { threadCoordination } from '../src/coordination/state.ts';
import type { DriverEvent } from '../src/drivers/types.ts';
import type { HerdrAgent } from '../src/herdr/types.ts';
import {
  INBOX_FILENAME, Inbox, InboxHeads, composeCard, createSegmentReader, removalKeyOf,
} from '../src/inbox/index.ts';
import type { InboxCard, InboxPort } from '../src/inbox/index.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { ENGINE_SESSION, FakeSupervisor, PROJECT, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';
import type { FakeHerdrDriver } from './helpers/manager-herdr-atrapy.ts';
import {
  agentLine, artifactWatchLine, lineTime, localCommandLines, toolLines, userLine,
} from './helpers/plik-rozmowy.ts';

const PANE = 'w9:p72';
/** The engine conversation the pane writes after `/clear` or `/resume`. */
const OTHER_CONVERSATION = '33333333-3333-4333-8333-333333333333';

let base = '';
let dataDir = '';
let file = '';
/** Conversation files by engine conversation id; a conversation without an entry has no file yet. */
const files = new Map<string, string>();
const closers: (() => Promise<void>)[] = [];

beforeEach(async () => {
  base = await mkdtemp(join(tmpdir(), 'rarog-inbox-'));
  dataDir = join(base, 'data');
  file = join(base, `${ENGINE_SESSION}.jsonl`);
  files.clear();
  files.set(ENGINE_SESSION, file);
  await mkdir(dataDir, { recursive: true });
});

afterEach(async () => {
  for (const close of closers.splice(0)) await close();
  await rm(base, { recursive: true, force: true });
});

interface Rig {
  readonly manager: Manager;
  readonly supervisor: FakeSupervisor;
  readonly driver: FakeHerdrDriver;
  readonly inbox: Inbox;
  readonly id: string;
  /** Feeds driver events and lets the manager digest them. */
  feed(...events: DriverEvent[]): Promise<void>;
  /** Waits until the session's card satisfies `test`; returns it. */
  cardWhere(test: (card: InboxCard | null) => boolean, label: string): Promise<InboxCard | null>;
  /** Waits for at least one more card read of the session than when it was called, then for the reads to settle. */
  nextRead(): Promise<void>;
  /** Stops this server: the Inbox, the manager and the supervisor. */
  stop(): Promise<void>;
  /**
   * Sets what the coordination modules say of the session (its role in the summary, the commit the coordinator's
   * checks passed on) and announces the changed summary, as the server does when a thread file changes.
   */
  coordinate(next: Thread): void;
}

/** What the coordination modules say of a session: its role in the summary and the commit its checks passed on. */
interface Thread {
  readonly coordination?: SessionCoordination;
  readonly checked?: string;
}

async function waitFor(test: () => boolean, label: string): Promise<void> {
  const deadline = Date.now() + 3_000;
  while (!test()) {
    if (Date.now() > deadline) throw new Error(`timeout: ${label}`);
    await new Promise((resolve) => setTimeout(resolve, 3));
  }
}

/**
 * @param coordinated a server with the coordination modules: the summaries carry the session's role and the tracker
 * gets the checked commit, both from {@link Rig.coordinate}; without it the Inbox starts as the server starts it
 */
async function build(agent: HerdrAgent = makeAgent(), coordinated = false): Promise<Rig> {
  const supervisor = new FakeSupervisor();
  const manager = await createManager({
    demo: false, dataDir, projects: [{ path: PROJECT, name: 'atlas' }], projectRoots: [], gitStatus: null,
    gitWatcher: null, liveSessionsReader: () => Promise.resolve(null), herdrSupervisor: supervisor,
    herdrDeps: makeDeps(), herdrRoots: [PROJECT], herdrSend: true,
  });
  let reads = 0;
  let thread: Thread = {};
  const locate = (_cwd: string, conversation: string): Promise<string | null> =>
    Promise.resolve(files.get(conversation) ?? null);
  const withRole = (session: SessionSummary): SessionSummary =>
    (thread.coordination === undefined ? session : { ...session, coordination: thread.coordination });
  const port: InboxPort = {
    get: (id) => { const session = manager.get(id); return session === undefined ? undefined : withRole(session); },
    list: () => manager.list().map(withRole),
    companionTarget: (id) => manager.companionTarget(id),
    markSeen: (id) => { manager.markSeen(id); },
    markUnseen: (id) => { manager.markUnseen(id); },
  };
  let inbox: Inbox;
  if (coordinated) {
    inbox = new Inbox({
      dataDir, log: () => undefined, debounceMs: 5, timing: () => { reads += 1; },
      readSegments: createSegmentReader({ locate, promptBlock: true, limit: 1000, maxBytes: 8 * 1024 * 1024 }),
      checkedOf: () => thread.checked,
    }, port);
    manager.onEvent((scope, _seq, event) => {
      inbox.noteEvent(scope, event.type === 'session-changed' ? { ...event, session: withRole(event.session) } : event);
    });
    manager.onConversationChange((sessionId) => { inbox.noteConversation(sessionId); });
    void manager.ready.then(() => { inbox.refreshAll(); });
  } else {
    inbox = startInbox({
      manager, ready: manager.ready, dataDir, promptBlock: true, log: () => undefined, locate,
      debounceMs: 5, timing: () => { reads += 1; },
    });
  }
  let stopped = false;
  const stop = async (): Promise<void> => {
    if (stopped) return;
    stopped = true;
    inbox.dispose();
    await manager.dispose();
    supervisor.dispose();
  };
  closers.push(stop);
  await manager.ready;
  supervisor.appear(agent);
  await flush();
  const id = manager.list().find((s) => s.paneId === agent.paneId)?.id ?? '';
  expect(id).not.toBe('');
  const driver = supervisor.driver(agent.key);
  return {
    manager, supervisor, driver, inbox, id, stop,
    async feed(...events) {
      for (const event of events) driver.queue.push(event);
      await flush();
    },
    async cardWhere(test, label) {
      await waitFor(() => test(inbox.card(id)), label);
      return inbox.card(id);
    },
    async nextRead() {
      const from = reads;
      await waitFor(() => reads > from, 'a card read');
      await new Promise((resolve) => setTimeout(resolve, 30));
    },
    coordinate(next) {
      thread = next;
      const session = port.get(id);
      if (session !== undefined) inbox.noteEvent('global', { type: 'session-changed', session });
    },
  };
}

const WORKING: DriverEvent = { type: 'agent-state', state: 'working' };
/** herdr reports the end of a turn with the `done` badge standing. */
const DONE: DriverEvent = { type: 'agent-state', state: 'idle', seen: false };

const PERMISSION: DriverEvent = {
  type: 'permission-request', reqId: 'tool-1', toolName: 'Bash', input: { command: 'pnpm test' },
  displayText: 'pnpm test',
};
const QUESTION: DriverEvent = {
  type: 'question-request', reqId: 'q-1',
  questions: [{ question: 'Which file?', header: 'File', multiSelect: false, options: [{ label: 'a.ts' }, { label: 'b.ts' }] }],
};

/** One finished turn with a tool call: the card shows the text after the tool call. */
const FIRST_TURN = userLine('prompt 1', 1) + agentLine('reading the file', 1) + toolLines(2) + agentLine('answer 1', 3);

describe('inbox: card kind by session state', () => {
  it('the end of a turn with a result gives a result card with the text after the last tool call', async () => {
    await writeFile(file, FIRST_TURN);
    const rig = await build();
    await rig.feed(WORKING, DONE);
    const card = await rig.cardWhere((c) => c?.state === 'waiting-input', 'result card');
    expect(card).toMatchObject({ kind: 'result', text: 'answer 1', at: lineTime(3), truncated: false });
    expect(card?.dialog).toBeUndefined();
    expect(rig.inbox.visibleCards().map((c) => c.sessionId)).toEqual([rig.id]);
  });

  it('a decision card carries the dialog the session waits for; the end of the turn makes it a result', async () => {
    await writeFile(file, FIRST_TURN + userLine('run the tests', 4) + agentLine('running the tests', 5));
    const rig = await build();
    await rig.feed(WORKING, PERMISSION);
    const permission = await rig.cardWhere((c) => c?.kind === 'decision', 'permission card');
    expect(permission).toMatchObject({
      state: 'waiting-permission', text: 'running the tests', at: rig.manager.get(rig.id)?.stateSince,
      dialog: { kind: 'permission', waitingFor: { kind: 'permission', tool: 'Bash', text: 'pnpm test' } },
    });

    // The card leaves the screen and a dialog the pane shows without a card stands in its place.
    await rig.feed({ type: 'permission-cleared', reqId: 'tool-1' }, { type: 'screen-dialog', knownDialog: 'trust' });
    const panel = await rig.cardWhere((c) => c?.dialog?.kind === 'panel', 'panel dialog');
    expect(panel?.dialog).toEqual({ kind: 'panel', herdrDialog: 'trust' });
    expect(panel?.turnId).toBe(permission?.turnId);
    expect(panel?.version).not.toBe(permission?.version);

    await rig.feed({ type: 'permission-cleared' }, WORKING, QUESTION);
    const question = await rig.cardWhere((c) => c?.state === 'waiting-question', 'question card');
    expect(question?.dialog).toMatchObject({ kind: 'question', waitingFor: { kind: 'question', text: 'Which file?' } });

    await appendFile(file, toolLines(6) + agentLine('all tests pass', 7));
    await rig.feed({ type: 'permission-cleared' }, WORKING, DONE);
    const result = await rig.cardWhere((c) => c?.kind === 'result', 'result after the decision');
    expect(result).toMatchObject({ turnId: permission?.turnId, text: 'all tests pass', at: lineTime(7) });
  });

  /** The input of an `Edit` permission, whose description is the input as JSON. */
  const EDIT_INPUT = { file_path: '/w/src/a.ts', old_string: 'a', new_string: 'b' };

  it.each([
    ['a shell command', PERMISSION],
    ['an Edit described by its JSON input', {
      type: 'permission-request', reqId: 'tool-e', toolName: 'Edit', input: EDIT_INPUT,
      displayText: JSON.stringify(EDIT_INPUT, null, 2),
    }],
    ['a plan', {
      type: 'permission-request', reqId: 'tool-p', toolName: 'ExitPlanMode', input: { plan: '# Plan\n\nstep one' },
      displayText: '# Plan\n\nstep one',
    }],
    ['a command whose first line is longer than the summary line', {
      ...PERMISSION, reqId: 'tool-l', input: { command: `echo ${'x'.repeat(200)}\nls` },
      displayText: `  echo ${'x'.repeat(200)}  \nls`,
    }],
    ['a card without an allow button', { ...PERMISSION, reqId: 'tool-d', canAllow: false }],
    ['one question', QUESTION],
    ['two questions', {
      ...QUESTION, questions: [...(QUESTION as Extract<DriverEvent, { type: 'question-request' }>).questions, {
        question: 'Why?', header: 'Why', multiSelect: false, options: [{ label: 'a' }, { label: 'b' }],
      }],
    }],
  ] as const)('a decision card for %s carries the id of the card the summary describes', async (_name, event) => {
    await writeFile(file, FIRST_TURN + userLine('run the tests', 4) + agentLine('running the tests', 5));
    const rig = await build();
    await rig.feed(WORKING, event as DriverEvent);
    const card = await rig.cardWhere((c) => c?.kind === 'decision', 'decision card');
    expect(card?.dialog).toMatchObject({ requestId: (event as { reqId: string }).reqId });
  });

  it.each([
    ['error', { type: 'result', subtype: 'error' }],
    ['limit-reached', { type: 'limit-reached' }],
    ['interrupted', { type: 'result', subtype: 'error_max_turns' }],
  ] as const)('%s before the first assistant message gives a failed card', async (state, event) => {
    await writeFile(file, userLine('first prompt', 1));
    const rig = await build();
    await rig.feed(WORKING, event as DriverEvent);
    const card = await rig.cardWhere((c) => c?.state === state, `${state} card`);
    expect(card).toMatchObject({ kind: 'failed', text: '', at: rig.manager.get(rig.id)?.stateSince });
  });

  it.each([
    ['a Codex pane', { engine: 'codex' }],
    ['a pane out of scope', { inScope: false }],
  ] as const)('%s has no card', async (_name, overrides) => {
    await writeFile(file, FIRST_TURN);
    const rig = await build(makeAgent(overrides));
    await rig.feed(WORKING, DONE);
    await rig.nextRead();
    expect(rig.inbox.card(rig.id)).toBeNull();
  });

  it('a closed session has no card', async () => {
    await writeFile(file, FIRST_TURN);
    const rig = await build();
    await rig.feed(WORKING, DONE);
    await rig.cardWhere((c) => c?.kind === 'result', 'result card');
    // The pane's process ended: the session stays in the list, closed.
    rig.supervisor.emit({ type: 'gone', key: makeAgent().key });
    await flush();
    await rig.cardWhere((c) => c === null, 'no card after the close');
    expect(rig.manager.get(rig.id)?.state).toBe('done');
    expect(rig.inbox.visibleCards()).toEqual([]);
  });

  it.each([
    ['/clear before the new conversation has a file', null],
    ['/clear with the command lines in the new file', localCommandLines('clear', '', 10)],
    ['/resume of a conversation whose only prompt got no answer', userLine('prompt from before', 0)],
  ] as const)('%s leaves the session without a card', async (_name, content) => {
    await writeFile(file, FIRST_TURN);
    const rig = await build();
    await rig.feed(WORKING, DONE);
    await rig.cardWhere((c) => c?.kind === 'result', 'card of the first conversation');
    if (content !== null) {
      const other = join(base, `${OTHER_CONVERSATION}.jsonl`);
      await writeFile(other, content);
      files.set(OTHER_CONVERSATION, other);
    }
    // The pane writes another conversation; the state and the model stay as they were.
    await rig.feed({ type: 'init', engineSessionId: OTHER_CONVERSATION, model: '' });
    await rig.cardWhere((c) => c === null, 'no card in the new conversation');
    expect(rig.manager.get(rig.id)?.state).toBe('waiting-input');
  });

  it('a turn with a result and no text, as a manual /compact leaves it, keeps the previous card', async () => {
    await writeFile(file, FIRST_TURN);
    const rig = await build();
    await rig.feed(WORKING, DONE);
    const before = await rig.cardWhere((c) => c?.kind === 'result' && c.state === 'waiting-input', 'result card');
    await rig.feed(WORKING);
    await rig.cardWhere((c) => c?.state === 'running', 'card while the turn runs');
    await appendFile(file, userLine('/compact', 10) + toolLines(10, 'toolu_compact'));
    await rig.feed(DONE);
    const after = await rig.cardWhere((c) => c?.state === 'waiting-input', 'card after the turn');
    expect(after).toEqual(before);
  });

  it('a turn without a result keeps the previous card in place', async () => {
    await writeFile(file, FIRST_TURN);
    const rig = await build();
    await rig.feed(WORKING, DONE);
    const before = await rig.cardWhere((c) => c?.kind === 'result', 'result card');
    await appendFile(file, artifactWatchLine(8) + agentLine('nothing to do', 8));
    await rig.feed(WORKING, DONE);
    await rig.nextRead();
    expect(rig.inbox.card(rig.id)).toEqual(before);
  });
});

describe('inbox: remove and restore', () => {
  async function withResult(): Promise<{ rig: Rig; card: InboxCard }> {
    await writeFile(file, FIRST_TURN);
    const rig = await build();
    await rig.feed(WORKING, DONE);
    const card = await rig.cardWhere((c) => c?.kind === 'result' && c.state === 'waiting-input', 'result card');
    expect(card).not.toBeNull();
    expect(rig.manager.get(rig.id)?.seen).not.toBe(true);
    return { rig, card: card! };
  }

  it('removing a result receives it with the herdr focus; the same request again does nothing more', async () => {
    const { rig, card } = await withResult();
    const ref = { turnId: card.turnId, version: card.version };
    expect(await rig.inbox.remove(rig.id, ref)).toEqual({ kind: 'done', changed: true });
    expect(rig.inbox.removed(rig.id)).toBe(true);
    expect(rig.inbox.visibleCards()).toEqual([]);
    expect(rig.manager.get(rig.id)?.seen).toBe(true);
    expect(rig.supervisor.focusCalls).toEqual([PANE]);

    expect(await rig.inbox.remove(rig.id, ref)).toEqual({ kind: 'done', changed: false });
    expect(rig.supervisor.focusCalls).toEqual([PANE]);
  });

  it('restore after removing a result brings the card back unread; the same request again does nothing more', async () => {
    const { rig, card } = await withResult();
    const ref = { turnId: card.turnId, version: card.version };
    await rig.inbox.remove(rig.id, ref);
    expect(await rig.inbox.restore(rig.id, ref)).toEqual({ kind: 'done', changed: true });
    expect(rig.inbox.removed(rig.id)).toBe(false);
    expect(rig.manager.get(rig.id)).toMatchObject({ markedUnseen: true });
    expect(rig.manager.get(rig.id)?.seen).toBeUndefined();
    expect(await rig.inbox.restore(rig.id, ref)).toEqual({ kind: 'done', changed: false });
  });

  it('restore leaves a result received before the removal received', async () => {
    const { rig, card } = await withResult();
    rig.manager.markSeen(rig.id);
    const ref = { turnId: card.turnId, version: card.version };
    await rig.inbox.remove(rig.id, ref);
    await rig.inbox.restore(rig.id, ref);
    expect(rig.manager.get(rig.id)?.seen).toBe(true);
  });

  it('a request for another turn or an older version is refused without effect', async () => {
    const { rig, card } = await withResult();
    expect(await rig.inbox.remove(rig.id, { turnId: card.turnId, version: 'older' })).toEqual({ kind: 'stale' });
    expect(await rig.inbox.remove(rig.id, { turnId: 'another', version: card.version })).toEqual({ kind: 'stale' });
    expect(await rig.inbox.restore(rig.id, { turnId: 'another', version: card.version })).toEqual({ kind: 'stale' });
    expect(await rig.inbox.remove('unknown', { turnId: card.turnId, version: card.version })).toEqual({ kind: 'stale' });
    expect(rig.inbox.removed(rig.id)).toBe(false);
    expect(rig.manager.get(rig.id)?.seen).not.toBe(true);
  });

  it('removing a decision only hides it; the result of that turn comes unread and visible', async () => {
    await writeFile(file, FIRST_TURN + userLine('run the tests', 4) + agentLine('running the tests', 5));
    const rig = await build();
    await rig.feed(WORKING, PERMISSION);
    const decision = await rig.cardWhere((c) => c?.kind === 'decision', 'decision card');
    const seen = rig.manager.get(rig.id)?.seen;
    expect(await rig.inbox.remove(rig.id, { turnId: decision!.turnId, version: decision!.version }))
      .toEqual({ kind: 'done', changed: true });
    expect(rig.inbox.removed(rig.id)).toBe(true);
    expect(rig.manager.get(rig.id)?.seen).toBe(seen);
    expect(rig.supervisor.focusCalls).toEqual([]);

    await rig.manager.resolvePermission(rig.id, 'tool-1', 'allow', 'iPhone');
    await appendFile(file, toolLines(6) + agentLine('all tests pass', 7));
    await rig.feed(WORKING, DONE);
    const result = await rig.cardWhere((c) => c?.kind === 'result', 'result after the approval');
    expect(result?.turnId).toBe(decision?.turnId);
    expect(rig.inbox.removed(rig.id)).toBe(false);
    expect(rig.manager.get(rig.id)?.seen).not.toBe(true);
  });

  it('a removed result hides neither a later failure nor a later decision that show its text', async () => {
    const { rig, card } = await withResult();
    await rig.inbox.remove(rig.id, { turnId: card.turnId, version: card.version });
    await appendFile(file, userLine('second prompt', 9));
    await rig.feed(WORKING, PERMISSION);
    const decision = await rig.cardWhere((c) => c?.kind === 'decision', 'decision card');
    expect(decision?.turnId).toBe(card.turnId);
    expect(rig.inbox.removed(rig.id)).toBe(false);

    await rig.feed({ type: 'result', subtype: 'error' });
    const failed = await rig.cardWhere((c) => c?.kind === 'failed', 'failed card');
    expect(failed?.turnId).toBe(card.turnId);
    expect(rig.inbox.removed(rig.id)).toBe(false);
  });

  it('two permissions in a row with the same command are two decisions: removing the first keeps the second', async () => {
    await writeFile(file, FIRST_TURN + userLine('run the tests', 4) + agentLine('running the tests', 5));
    const rig = await build();
    // Both cards stand at once; the session summary describes the first one, and then the second, the same way.
    await rig.feed(WORKING, PERMISSION, { ...PERMISSION, reqId: 'tool-2' });
    const first = await rig.cardWhere((c) => c?.kind === 'decision', 'first decision');
    expect(await rig.inbox.remove(rig.id, { turnId: first!.turnId, version: first!.version }))
      .toEqual({ kind: 'done', changed: true });

    await rig.manager.resolvePermission(rig.id, 'tool-1', 'allow', 'iPhone');
    expect(rig.manager.get(rig.id)).toMatchObject({ state: 'waiting-permission', stateSince: first?.at });
    const second = await rig.cardWhere((c) => c !== null && c.version !== first?.version, 'second decision');
    expect(second).toMatchObject({ kind: 'decision', turnId: first?.turnId, text: first?.text });
    expect(rig.inbox.removed(rig.id)).toBe(false);
  });

  it('two pane dialogs without a card in a row are two decisions: removing the first keeps the second', async () => {
    await writeFile(file, FIRST_TURN + userLine('run the tests', 4) + agentLine('running the tests', 5));
    const rig = await build();
    await rig.feed(WORKING, PERMISSION, { type: 'permission-cleared', reqId: 'tool-1' });
    await rig.feed({ type: 'screen-dialog', reason: 'multi-select' });
    const first = await rig.cardWhere((c) => c?.dialog?.kind === 'panel', 'first pane dialog');
    expect(await rig.inbox.remove(rig.id, { turnId: first!.turnId, version: first!.version }))
      .toEqual({ kind: 'done', changed: true });

    await rig.feed({ type: 'screen-dialog', reason: 'no-digit' });
    const second = await rig.cardWhere((c) => c !== null && c.version !== first?.version, 'second pane dialog');
    expect(second).toMatchObject({ kind: 'decision', turnId: first?.turnId, dialog: { kind: 'panel' } });
    expect(rig.inbox.removed(rig.id)).toBe(false);
  });

  it('a removed decision whose dialog still stands after a server restart stays removed', async () => {
    await writeFile(file, FIRST_TURN + userLine('run the tests', 4) + agentLine('running the tests', 5));
    const before = await build();
    await before.feed(WORKING, PERMISSION);
    const decision = await before.cardWhere((c) => c?.kind === 'decision', 'decision before the restart');
    expect(await before.inbox.remove(before.id, { turnId: decision!.turnId, version: decision!.version }))
      .toEqual({ kind: 'done', changed: true });
    await before.inbox.flush();
    await before.stop();
    await new Promise((resolve) => setTimeout(resolve, 5));

    // The new server finds the pane blocked on the same dialog; the session entered its state at another moment.
    const after = await build();
    await after.feed(WORKING, PERMISSION);
    const again = await after.cardWhere((c) => c?.kind === 'decision', 'decision after the restart');
    expect(again?.at).not.toBe(decision?.at);
    expect(again?.turnId).toBe(decision?.turnId);
    expect(after.inbox.removed(after.id)).toBe(true);
  });

  it('a failed write of inbox.json fails the removal: the card stays visible and the result unreceived', async () => {
    const { rig, card } = await withResult();
    const ref = { turnId: card.turnId, version: card.version };
    // A directory where the write's temporary file goes makes the write fail.
    await mkdir(join(dataDir, `${INBOX_FILENAME}.tmp`));
    expect(await rig.inbox.remove(rig.id, ref)).toEqual({ kind: 'write-failed' });
    expect(rig.inbox.removed(rig.id)).toBe(false);
    expect(rig.inbox.visibleCards()).toHaveLength(1);
    expect(rig.manager.get(rig.id)?.seen).not.toBe(true);

    await rm(join(dataDir, `${INBOX_FILENAME}.tmp`), { recursive: true });
    expect(await rig.inbox.remove(rig.id, ref)).toEqual({ kind: 'done', changed: true });
  });
});

describe('inbox: the Merge of a thread that is ready to merge', () => {
  const CHECKED = '4b8e1d6a3f9c2e7b5a0d8f1c6e3b9a2d7f4c0e5b';
  const NEWER = '9c1f0e2d3b4a5968778695a4b3c2d1e0f9a8b7c6';
  const SINCE = '2026-11-20T10:00:00.000Z';
  type MergeState = NonNullable<Extract<SessionCoordination, { role: 'thread' }>['merge']>['state'];
  const thread = (merge?: MergeState, coordinatorId: string | null = 'herdr-w1-p1'): SessionCoordination => ({
    role: 'thread', name: 'Fix checkout',
    ...(coordinatorId === null ? {} : { coordinatorId }),
    ...(merge === undefined ? {} : { merge: { state: merge, commits: 3, files: 6, since: SINCE } }),
  });
  const summary: SessionSummary = {
    id: 'herdr-w9-p72', cwd: PROJECT, title: 'atlas', state: 'waiting-input', stateSince: SINCE,
    createdAt: SINCE, lastActivityAt: SINCE,
  };
  const shown = { turnId: 'turn-1', version: 'turn-1-v1', text: 'Checks passed.', truncated: false, at: SINCE };

  it.each([
    ['a thread that is ready, with a live coordinator and a checked commit', true, {}, CHECKED],
    ['a thread that is merging', false, { coordination: thread('merging') }, CHECKED],
    ['a thread that is merged', false, { coordination: thread('merged') }, CHECKED],
    ['a thread without a merge state', false, { coordination: thread() }, CHECKED],
    ['a ready thread without a live coordinator', false, { coordination: thread('ready', null) }, CHECKED],
    ['a ready thread without a checked commit', false, {}, undefined],
    ['a ready thread whose checked commit is not a full SHA', false, {}, CHECKED.slice(0, 12)],
    ['a ready thread whose card is a decision', false, {
      state: 'waiting-permission', waitingFor: { kind: 'permission', tool: 'Bash', text: 'ls', subject: 'tool' },
    }, CHECKED],
    ['an ordinary session', false, { coordination: undefined }, CHECKED],
  ] as const)('%s: Merge on the card %s', (_name, withMerge, patch, checked) => {
    const session = { ...summary, coordination: thread('ready'), ...patch } as SessionSummary;
    const card = composeCard(session, shown, undefined, checked);
    const merge = { name: 'Fix checkout', coordinatorId: 'herdr-w1-p1', checked };
    expect(card?.merge).toEqual(withMerge ? merge : undefined);
  });

  it('the card carries the Merge exactly where the thread state rule gives ready', () => {
    const states: readonly SessionState[] = [
      'starting', 'running', 'waiting-input', 'waiting-permission', 'waiting-question', 'limit-reached', 'error',
      'interrupted', 'done', 'resumable',
    ];
    const withMerge: SessionState[] = [];
    for (const state of states) {
      const coordination = threadCoordination('Fix checkout', {
        file: { checked: CHECKED },
        session: { state, backgroundWork: false },
        git: { head: CHECKED, clean: true, commits: 3, files: 6 },
        coordinator: { id: 'herdr-w1-p1', state: 'waiting-input' },
        events: [],
      }, SINCE);
      const card = composeCard({ ...summary, state, coordination }, shown, undefined, CHECKED);
      expect(card?.merge !== undefined, state).toBe(coordination.merge?.state === 'ready');
      if (card?.merge !== undefined) withMerge.push(state);
    }
    expect(withMerge).toEqual(['waiting-input']);
  });

  it('the Merge changes the version of the card and its removal key; a card without it keeps both', () => {
    const plain = composeCard({ ...summary, coordination: thread() }, shown, undefined, CHECKED);
    const ordinary = composeCard(summary, shown);
    const merge = composeCard({ ...summary, coordination: thread('ready') }, shown, undefined, CHECKED);
    const newer = composeCard({ ...summary, coordination: thread('ready') }, shown, undefined, NEWER);
    expect(plain?.version).toBe(ordinary?.version);
    expect(removalKeyOf(plain!)).toEqual({ turnId: 'turn-1', card: 'result' });
    expect(merge?.version).not.toBe(plain?.version);
    expect(newer?.version).not.toBe(merge?.version);
    expect(removalKeyOf(merge!)).toEqual({ turnId: 'turn-1', card: 'result', checked: CHECKED });
  });

  async function readyThread(): Promise<{ rig: Rig; plain: InboxCard }> {
    await writeFile(file, FIRST_TURN);
    const rig = await build(makeAgent(), true);
    rig.coordinate({ coordination: thread() });
    await rig.feed(WORKING, DONE);
    const plain = await rig.cardWhere((c) => c?.kind === 'result' && c.state === 'waiting-input', 'result card');
    expect(plain?.merge).toBeUndefined();
    return { rig, plain: plain! };
  }

  it('a thread that is ready gives a result card with its Merge; merged gives the card without it', async () => {
    const { rig, plain } = await readyThread();
    rig.coordinate({ coordination: thread('ready'), checked: CHECKED });
    const ready = await rig.cardWhere((c) => c?.merge !== undefined, 'card with Merge');
    expect(ready).toMatchObject({
      kind: 'result', turnId: plain.turnId, text: 'answer 1',
      merge: { name: 'Fix checkout', coordinatorId: 'herdr-w1-p1', checked: CHECKED },
    });

    rig.coordinate({ coordination: thread('merged'), checked: CHECKED });
    const merged = await rig.cardWhere((c) => c !== null && c.merge === undefined, 'card without Merge');
    expect(merged).toMatchObject({ kind: 'result', turnId: plain.turnId, version: plain.version });
  });

  it('a change of the role alone, the session state unchanged, publishes the head again', async () => {
    const { rig, plain } = await readyThread();
    const heads = new InboxHeads(rig.inbox);
    const merges: (string | undefined)[] = [];
    heads.onEvent((event) => { if (event.type === 'inbox-head') merges.push(event.head.merge?.checked); });
    const stateSince = rig.manager.get(rig.id)?.stateSince;

    rig.coordinate({ coordination: thread('ready'), checked: CHECKED });
    await waitFor(() => merges.includes(CHECKED), 'head with Merge');
    rig.coordinate({ coordination: thread('merged'), checked: CHECKED });
    await waitFor(() => merges.length >= 2 && merges.at(-1) === undefined, 'head without Merge');
    expect(rig.manager.get(rig.id)).toMatchObject({ state: 'waiting-input', stateSince });
    expect(heads.heads().map((head) => [head.turnId, head.merge])).toEqual([[plain.turnId, undefined]]);
  });

  it('a report removed before the check comes back as a Merge card with the new checked commit', async () => {
    const { rig, plain } = await readyThread();
    expect(await rig.inbox.remove(rig.id, { turnId: plain.turnId, version: plain.version }))
      .toEqual({ kind: 'done', changed: true });
    expect(rig.inbox.visibleCards()).toEqual([]);

    rig.coordinate({ coordination: thread('ready'), checked: CHECKED });
    const ready = await rig.cardWhere((c) => c?.merge !== undefined, 'card with Merge');
    expect(rig.inbox.removed(rig.id)).toBe(false);
    expect(rig.inbox.visibleCards().map((c) => c.merge?.checked)).toEqual([CHECKED]);
    // A request built from the plain card does not remove the Merge card.
    expect(await rig.inbox.remove(rig.id, { turnId: plain.turnId, version: plain.version })).toEqual({ kind: 'stale' });

    // With the Merge card removed, a newer checked commit of the same turn shows it again.
    expect(await rig.inbox.remove(rig.id, { turnId: ready!.turnId, version: ready!.version }))
      .toEqual({ kind: 'done', changed: true });
    expect(rig.inbox.removed(rig.id)).toBe(true);
    rig.coordinate({ coordination: thread('ready'), checked: NEWER });
    await rig.cardWhere((c) => c?.merge?.checked === NEWER, 'card with the newer Merge');
    expect(rig.inbox.removed(rig.id)).toBe(false);
  });

  it('a removal stored before the check hides the plain result card, not the card with a checked commit', async () => {
    const before = await readyThread();
    await before.rig.inbox.remove(before.rig.id, { turnId: before.plain.turnId, version: before.plain.version });
    await before.rig.inbox.flush();
    await before.rig.stop();
    await new Promise((resolve) => setTimeout(resolve, 5));

    // The new server reads the stored removal; the thread is ready on a checked commit by now.
    const after = await build(makeAgent(), true);
    after.coordinate({ coordination: thread('ready'), checked: CHECKED });
    await after.feed(WORKING, DONE);
    const ready = await after.cardWhere((c) => c?.merge !== undefined, 'card with Merge after the restart');
    expect(ready?.turnId).toBe(before.plain.turnId);
    expect(after.inbox.removed(after.id)).toBe(false);

    after.coordinate({ coordination: thread() });
    await after.cardWhere((c) => c !== null && c.merge === undefined, 'plain card again');
    expect(after.inbox.removed(after.id)).toBe(true);
  });
});
