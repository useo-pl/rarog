/**
 * The owner's turn on the full path: a conversation file line → the real follower → the real herdr driver → the
 * session manager → `summary()` and the `session-changed` frame on a real `SseHub` stream. Only the cases the rule's
 * function cannot see (`owner-turn.test.ts` holds its table): the server-only "not from the owner" mark of a message
 * from another session and of the app's echo of a local command, live and from history; a prompt blocked by a hook
 * live and after a restart; a prompt held as a deferred echo; a move to another conversation in both orders of
 * `init` and history, without coordination. Fakes: the herdr socket client and the supervisor.
 */
import { appendFile, mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { PROTOCOL_VERSION } from '@rarog/shared';
import { foreign } from '@rarog/shared/sentences';
import type { HerdrStatus, SessionSummary } from '@rarog/shared';
import { projectSlug } from '../src/cli-store.ts';
import { createHerdrDriver } from '../src/drivers/herdr-driver.ts';
import { AsyncEventQueue } from '../src/drivers/runtime.ts';
import type { DriverEvent, QueueTakeBackResult, SessionDriver, TakenEntry } from '../src/drivers/types.ts';
import { assertSendable, createSendThrottle } from '../src/herdr/commands/guard.ts';
import { sessionIdFor } from '../src/herdr/identity.ts';
import { createJsonlFollower } from '../src/herdr/jsonl-follow.ts';
import type {
  HerdrAgent, HerdrAgentHandle, HerdrClient, HerdrLifecycleEvent, HerdrPaneEvent, HerdrScreen, HerdrSupervisor,
} from '../src/herdr/types.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { SseHub, type SseResponse } from '../src/sse.ts';
import { blockedLine, localCommandLines, userLine } from './helpers/plik-rozmowy.ts';
import { AtrapaDrivera, AtrapaNadzorcy } from './helpers/atrapa-sesji.ts';

const PANE = 'w9:p72';
const SESSION = '7d2dd80f-012c-5c17-b97d-cf436a305158';
const NEW = '8e3f1c2a-1111-4c5d-9e6f-0a1b2c3d4e5f';
const ID = sessionIdFor(PANE);
const TIMING = { batchMs: 10, statTickMs: 8, missingFastMs: 8, missingWindowMs: 200, missingSlowMs: 16 };
const QUESTION = 'The layout is done.\n\n**To you:** move the lists to the grid now, or keep the old layout?';
const COORDINATOR = 'uds:/tmp/cc-socks/4242.sock';

/** An agent message with a model, so the follower's meta gives the driver an `init`. */
const agentLine = (text: string, minute = 1): string => `${JSON.stringify({
  type: 'assistant', timestamp: `2026-11-20T10:${String(minute).padStart(2, '0')}:00.000Z`,
  message: { role: 'assistant', model: 'claude-fable-5', content: [{ type: 'text', text }] },
})}\n`;

/** A message from another session as Claude Code writes it to the receiver's file. */
const peerLine = (text: string, minute = 2): string => userLine(
  `Another Claude session sent a message:\n<cross-session-message>${text}`, minute,
  { isMeta: true, origin: { kind: 'peer', from: COORDINATOR, name: '[C] Atlas', body: text, verifiedLocal: true } },
);

/** Everything that would go to the pane lands in `calls`; nothing reaches a terminal. */
class FakeClient implements HerdrClient {
  readonly calls: { method: string; text?: string }[] = [];
  listAgents(): Promise<never> { return Promise.reject(new Error('unused')); }
  getAgent(): Promise<never> { return Promise.reject(new Error('unused')); }
  readScreen(): Promise<HerdrScreen> { return Promise.resolve({ text: '' }); }
  readPaneHistory(): Promise<{ text: string; truncated: boolean }> {
    return Promise.resolve({ text: '', truncated: false });
  }
  prompt(_paneId: string, text: string): Promise<void> {
    this.calls.push({ method: 'prompt', text });
    return Promise.resolve();
  }
  sendFormSubmit(): Promise<void> { return Promise.resolve(); }
  sendModeCycle(): Promise<void> { return Promise.resolve(); }
  pasteText(_paneId: string, text: string): Promise<void> {
    this.calls.push({ method: 'prompt', text });
    return Promise.resolve();
  }
  sendPromptSubmit(): Promise<void> { return Promise.resolve(); }
  sendTrustStep(): Promise<void> { return Promise.resolve(); }
  sendDialogKey(): Promise<void> { return Promise.resolve(); }
  sendTakeBackKey(): Promise<void> { return Promise.resolve(); }
  sendKeys(): Promise<void> { return Promise.resolve(); }
  focus(): Promise<void> { return Promise.resolve(); }
  ping(): Promise<{ version: string; protocol: number }> { return Promise.resolve({ version: '0.8.2', protocol: 20 }); }
}

/** Collects what the hub writes to one stream: the raw text and the data frames read back. */
class Sink implements SseResponse {
  readonly chunks: string[] = [];
  writeHead(): unknown { return this; }
  write(chunk: string): boolean { this.chunks.push(chunk); return true; }
  end(): unknown { return this; }
  on(): unknown { return this; }
  get raw(): string { return this.chunks.join(''); }
  frames(): Record<string, unknown>[] {
    return this.raw.split('\n\n')
      .map((block) => block.split('\n').find((line) => line.startsWith('data: '))?.slice(6))
      .filter((data): data is string => data !== undefined)
      .map((data) => JSON.parse(data) as Record<string, unknown>);
  }
  /** `ownerTurn` of every `session-changed` frame of the session, in order (`false` = field absent). */
  turns(): boolean[] {
    return this.frames()
      .filter((f) => f.type === 'session-changed' && (f.session as SessionSummary).id === ID)
      .map((f) => (f.session as SessionSummary).ownerTurn === true);
  }
}

const waitFor = async (predicate: () => boolean, label: string): Promise<void> => {
  const deadline = Date.now() + 3000;
  while (!predicate()) {
    if (Date.now() > deadline) throw new Error(`timeout: ${label}`);
    await new Promise((resolve) => setTimeout(resolve, 4));
  }
};
const quiet = (): Promise<void> => new Promise((resolve) => setTimeout(resolve, 80));

let base = '';
let dataDir = '';
let storeRoot = '';
let cwd = '';
let transcript = '';
let client: FakeClient;
let lifecycle: AsyncEventQueue<HerdrLifecycleEvent>;
let listeners: Set<(ev: HerdrPaneEvent) => void>;
const open: { manager: Manager; hub?: SseHub }[] = [];
/** The agent the next attach gets: the pane as herdr reports it in the last lifecycle event. */
let current: HerdrAgent;

function agentOf(agentSessionId = SESSION): HerdrAgent {
  return {
    key: PANE, paneId: PANE, agentSessionId, cwd, status: 'idle', title: 'atlas', stateChangeSeq: 1, mode: 'auto',
    modeReadAt: 0, inScope: true, engine: 'claude', termId: null, tabId: 'w9:t3', launchedByRarog: false,
    interactiveReady: true,
  };
}

/** The supervisor hands over the REAL driver, as `server/src/index.ts` does. */
function supervisorOf(): HerdrSupervisor {
  return {
    events: lifecycle,
    status: (): HerdrStatus => ({ available: true, agentCount: 1, readOnly: false, canLaunch: false }),
    attach: (): SessionDriver => {
      const handle: HerdrAgentHandle = {
        agent: current,
        subscribe: (listener) => {
          listeners.add(listener);
          return () => listeners.delete(listener);
        },
      };
      return createHerdrDriver(handle, {
        client, audit: { log: () => undefined }, guard: assertSendable, yoloRoots: [], now: () => Date.now(),
        sessionId: ID,
        follow: (o) => createJsonlFollower({
          ...o, root: storeRoot, watch: false, timing: TIMING, crossSessionPrompts: () => true,
        }),
      });
    },
    markSent: () => undefined,
    logCommandRefusal: () => undefined,
    ensureFreshMode: () => Promise.resolve('auto'),
    focus: () => Promise.resolve(),
    launch: () => Promise.reject(new Error('unused')),
    closeTab: () => Promise.reject(new Error('unused')),
    rarogPaneCount: () => 0,
    liveEngineSessions: () => Promise.resolve(new Set([SESSION])),
    dispose: () => { lifecycle.close(); },
  };
}

/** A manager without coordination over the pane, and the global stream of its hub; resolves after the history. */
async function build(waitText: string): Promise<{ manager: Manager; global: Sink }> {
  lifecycle = new AsyncEventQueue<HerdrLifecycleEvent>();
  listeners = new Set();
  const throttle = createSendThrottle({ now: () => Date.now() });
  const manager = await createManager({
    demo: false, dataDir, projects: [{ path: cwd, name: 'atlas' }], projectRoots: [], gitStatus: null,
    herdrSupervisor: supervisorOf(), herdrRoots: [cwd], herdrSend: true, queueEcho: true,
    liveSessionsReader: () => Promise.resolve(null),
    herdrDeps: {
      sessionIdFor, aliasFor: () => undefined, rememberAlias: () => undefined, assertSendable,
      takeSendSlot: (key, opts) => throttle.takeSendSlot(key, opts),
      writeUploads: () => Promise.resolve([]), writeUploadFiles: () => Promise.resolve([]),
      sweepUploads: () => Promise.resolve(),
    },
  });
  const hub = new SseHub({
    manager, serverStartId: '2f6c1d84-5a3e-4b9f-8c07-e1d2a3b4c5d6', protocolVersion: PROTOCOL_VERSION,
    heartbeatMs: 0,
  });
  open.push({ manager, hub });
  await manager.ready;
  hub.start();
  const global = new Sink();
  hub.openGlobal(global);
  current = agentOf();
  lifecycle.push({ type: 'appeared', agent: current });
  await waitFor(() => texts(manager).includes(waitText), `history with ${waitText}`);
  return { manager, global };
}

async function closeAll(): Promise<void> {
  for (const { manager, hub } of open.splice(0)) {
    hub?.closeAll();
    await manager.dispose();
  }
}

const texts = (manager: Manager): string[] => manager.transcript(ID).messages
  .map((m) => m.blocks.map((b) => (b.type === 'text' ? b.text : '')).join(''));
const turn = (manager: Manager): boolean | undefined => manager.get(ID)?.ownerTurn;
const paneEvent = (ev: HerdrPaneEvent): void => { for (const listener of listeners) listener(ev); };

beforeEach(async () => {
  base = await mkdtemp(join(tmpdir(), 'rarog-owner-turn-'));
  dataDir = join(base, 'data');
  storeRoot = join(base, 'store');
  cwd = join(base, 'atlas');
  await mkdir(dataDir, { recursive: true });
  await mkdir(cwd, { recursive: true });
  await mkdir(join(storeRoot, projectSlug(cwd)), { recursive: true });
  transcript = join(storeRoot, projectSlug(cwd), `${SESSION}.jsonl`);
  await writeFile(transcript, userLine('rewrite the panel', 0) + agentLine(QUESTION, 1));
  client = new FakeClient();
});

afterEach(async () => {
  await closeAll();
  await rm(base, { recursive: true, force: true });
});

describe('owner turn: a message from another session does not clear it', () => {
  it('live: the peer bubble stands in the transcript and the turn stays', async () => {
    const { manager, global } = await build(QUESTION);
    expect(turn(manager)).toBe(true);
    await appendFile(transcript, peerLine('merge done'));
    await waitFor(() => texts(manager).includes('merge done'), 'peer bubble');
    expect(manager.transcript(ID).messages.at(-1)?.role).toBe('user');
    await quiet();
    expect(turn(manager)).toBe(true);
    expect(global.turns().at(-1)).toBe(true);
  });

  it('from history: the peer bubble after the question leaves the turn on', async () => {
    await appendFile(transcript, peerLine('merge done'));
    const { manager } = await build('merge done');
    expect(manager.transcript(ID).messages.at(-1)?.role).toBe('user');
    expect(turn(manager)).toBe(true);
  });
});

describe('owner turn: the app\'s local command does not clear it', () => {
  it('`/rename demo` from the app: true live, and after a restart from the file', async () => {
    const first = await build(QUESTION);
    expect(turn(first.manager)).toBe(true);
    await first.manager.sendMessage(ID, '/rename demo');
    await waitFor(() => client.calls.some((c) => c.text === '/rename demo'), 'command to the pane');
    expect(texts(first.manager).at(-1)).toBe('/rename demo');
    expect(turn(first.manager)).toBe(true);
    // The command entries reach the file: the invocation goes out as the echo, the output is a note.
    await appendFile(transcript, localCommandLines('rename demo', 'Session renamed to: demo', 3));
    await quiet();
    expect(turn(first.manager)).toBe(true);
    expect(first.global.turns().at(-1)).toBe(true);
    await closeAll();
    const second = await build(QUESTION);
    await quiet();
    expect(turn(second.manager)).toBe(true);
  });
});

describe('owner turn: a prompt blocked by a hook clears it', () => {
  it('live: true, then the blocked prompt\'s note gives false and a frame without the field', async () => {
    const { manager, global } = await build(QUESTION);
    expect(turn(manager)).toBe(true);
    await appendFile(transcript, blockedLine('go on', 3));
    await waitFor(() => manager.transcript(ID).messages.some((m) => m.promptBlocked !== undefined), 'block note');
    expect(turn(manager)).toBeUndefined();
    expect(global.turns().slice(-1)).toEqual([false]);
    expect(global.turns()).toContain(true);
  });

  it('after a restart: the question alone is true, with the blocked prompt after it false', async () => {
    const before = await build(QUESTION);
    expect(turn(before.manager)).toBe(true);
    await closeAll();
    await appendFile(transcript, blockedLine('go on', 3));
    const after = await build('rewrite the panel');
    await waitFor(() => after.manager.transcript(ID).messages.some((m) => m.promptBlocked !== undefined), 'note');
    expect(turn(after.manager)).toBeUndefined();
  });
});

describe('owner turn: a prompt sent from the app during a turn', () => {
  it('clears it from the send, while the prompt waits as a deferred echo', async () => {
    const { manager, global } = await build(QUESTION);
    expect(turn(manager)).toBe(true);
    paneEvent({ type: 'status', status: 'working', stateChangeSeq: 2, title: 'atlas' });
    await waitFor(() => manager.get(ID)?.state === 'running', 'turn');
    const ack = await manager.sendMessage(ID, 'go on', undefined, undefined, 'c0a8e2f4-1b3d-4c5e-8f70-9a1b2c3d4e5f', {
      queueAware: true,
    });
    expect(ack.queued).toBe(true);
    expect(texts(manager)).not.toContain('go on');
    expect(turn(manager)).toBeUndefined();
    expect(global.turns()).toContain(true);
    expect(global.turns().at(-1)).toBe(false);
  });
});

describe('owner turn: a move to another conversation, without coordination', () => {
  it('`/clear` live (`init`, then the new file\'s history): the field leaves with a frame', async () => {
    const { manager, global } = await build(QUESTION);
    expect(turn(manager)).toBe(true);
    await writeFile(join(storeRoot, projectSlug(cwd), `${NEW}.jsonl`), localCommandLines('clear', '', 4));
    paneEvent({ type: 'session-changed', agentSessionId: NEW });
    await waitFor(() => manager.companionTarget(ID)?.agentSessionId === NEW, 'new conversation');
    await quiet();
    expect(turn(manager)).toBeUndefined();
    expect(global.turns()).toContain(true);
    expect(global.turns().at(-1)).toBe(false);
  });

  it('a driver attached to a pane that moved (the new file\'s history, then its `init`): the field leaves',
    async () => {
      const { manager, global } = await build(QUESTION);
      expect(turn(manager)).toBe(true);
      await writeFile(
        join(storeRoot, projectSlug(cwd), `${NEW}.jsonl`),
        localCommandLines('clear', '', 4) + agentLine('Fresh start, nothing to ask.', 5),
      );
      current = agentOf(NEW);
      lifecycle.push({ type: 're-attached', agent: current });
      await waitFor(() => texts(manager).includes('Fresh start, nothing to ask.'), 'new history');
      await waitFor(() => manager.companionTarget(ID)?.agentSessionId === NEW, 'init of the new conversation');
      await quiet();
      expect(turn(manager)).toBeUndefined();
      expect(global.turns().at(-1)).toBe(false);
    });
});

describe('owner turn: the mark stays on the server', () => {
  it('`message` and `transcript-snapshot` frames carry no mark', async () => {
    await appendFile(transcript, peerLine('merge done'));
    const { manager } = await build('merge done');
    const hub = open.at(-1)?.hub;
    if (hub === undefined) throw new Error('no hub');
    const stream = new Sink();
    hub.openSession(ID, stream, null);
    await manager.sendMessage(ID, '/rename demo');
    await appendFile(transcript, peerLine('second note', 3));
    await waitFor(() => texts(manager).includes('second note'), 'live peer bubble');
    const types = new Set(stream.frames().map((f) => f.type));
    expect(types).toContain('transcript-snapshot');
    expect(types).toContain('message');
    expect(stream.raw).not.toContain('notFromOwner');
    expect(stream.raw).not.toContain('"peer"');
  });
});

class PushDriver extends AtrapaDrivera {
  /** What the next queue take-back gives back from Rarog's queue. */
  takeable: TakenEntry[] = [];
  push(...events: DriverEvent[]): void { for (const event of events) this.queue.push(event); }
  defersEcho(): boolean { return true; }
  takeBackQueue(): Promise<QueueTakeBackResult> {
    return Promise.resolve({ cli: [], rarog: this.takeable, fieldCleanup: 'done' });
  }
}

class PushSupervisor extends AtrapaNadzorcy<PushDriver> {
  override status(): HerdrStatus { return { available: true, agentCount: 1, readOnly: false, canLaunch: false }; }
  protected nowyDriver(key: string): PushDriver { return new PushDriver(key); }
}

/*
 * The real driver follows a move with more frames of its own, so the two orders also run on a driver that sends
 * exactly the `init` and the history: the frame that ends the turn has to come from the move itself.
 */
describe('owner turn: the move alone sends the frame', () => {
  const at = '2026-11-20T10:00:00.000Z';
  const text = (value: string) => [{ type: 'text' as const, text: foreign(value) }];

  async function pushRig(queueEcho = false): Promise<{ manager: Manager; driver: PushDriver; turns: boolean[] }> {
    const supervisor = new PushSupervisor();
    const manager = await createManager({
      demo: false, dataDir, herdrSupervisor: supervisor, herdrRoots: [cwd], gitStatus: null, gitWatcher: null,
      liveSessionsReader: () => Promise.resolve(null), herdrSend: true, queueEcho,
      herdrDeps: {
        sessionIdFor, aliasFor: () => undefined, rememberAlias: () => undefined,
        assertSendable: (value) => ({ text: value, slash: null }), takeSendSlot: () => true,
        writeUploads: () => Promise.resolve([]), writeUploadFiles: () => Promise.resolve([]),
        sweepUploads: () => Promise.resolve(),
      },
    });
    open.push({ manager });
    await manager.ready;
    const turns: boolean[] = [];
    // The global stream only: the same frame also goes to the session's own stream.
    manager.onEvent((scope, _seq, event) => {
      if (scope !== 'global' || event.type !== 'session-changed' || event.session.id !== ID) return;
      turns.push(event.session.ownerTurn === true);
    });
    supervisor.lifecycle.push({ type: 'appeared', agent: agentOf() });
    await waitFor(() => supervisor.drivers.has(PANE), 'attach');
    const driver = supervisor.driver(PANE);
    driver.push(
      { type: 'init', engineSessionId: SESSION, model: 'claude-fable-5' },
      { type: 'history', engineSessionId: SESSION, messages: [
        { role: 'user', blocks: text('rewrite the panel'), at },
        { role: 'assistant', blocks: text(QUESTION), at },
      ] },
    );
    await waitFor(() => manager.get(ID)?.ownerTurn === true, 'question');
    return { manager, driver, turns };
  }

  it('`init` of another conversation with nothing after it', async () => {
    const { manager, driver, turns } = await pushRig();
    driver.push({ type: 'init', engineSessionId: NEW, model: 'claude-fable-5' });
    await waitFor(() => manager.companionTarget(ID)?.agentSessionId === NEW, 'init');
    await quiet();
    expect(manager.get(ID)?.ownerTurn).toBeUndefined();
    expect(turns.at(-1)).toBe(false);
  });

  it('the new conversation\'s history first, then its `init`', async () => {
    const { manager, driver, turns } = await pushRig();
    driver.push({
      type: 'history', engineSessionId: NEW,
      messages: [{ role: 'assistant', blocks: text('Fresh start, nothing to ask.'), at }],
    });
    await waitFor(() => texts(manager).includes('Fresh start, nothing to ask.'), 'new history');
    expect(turns.at(-1)).toBe(true);
    driver.push({ type: 'init', engineSessionId: NEW, model: 'claude-fable-5' });
    await waitFor(() => manager.companionTarget(ID)?.agentSessionId === NEW, 'init');
    await quiet();
    expect(manager.get(ID)?.ownerTurn).toBeUndefined();
    expect(turns.at(-1)).toBe(false);
  });

  it('a take-back of the held prompt gives the turn back, with a frame', async () => {
    const { manager, driver, turns } = await pushRig(true);
    driver.push({ type: 'agent-state', state: 'working', seen: false, mode: 'auto', stateChangeSeq: 2 });
    await waitFor(() => manager.get(ID)?.state === 'running', 'turn');
    const ack = await manager.sendMessage(ID, 'go on', undefined, undefined, 'b1c2d3e4-f5a6-4b7c-8d9e-0f1a2b3c4d5e', {
      queueAware: true,
    });
    expect(ack.queued).toBe(true);
    expect(manager.get(ID)?.ownerTurn).toBeUndefined();
    const echo = driver.sendOpts.at(-1)?.echo;
    if (echo === undefined) throw new Error('the send carried no echo token');
    driver.takeable = [{ text: 'go on', echo }];
    const before = turns.length;
    const taken = await manager.takeBackQueue(ID, 'a0b1c2d3-e4f5-4a6b-8c7d-9e0f1a2b3c4d');
    expect(taken.items).toEqual([{ text: 'go on', clientMessageId: 'b1c2d3e4-f5a6-4b7c-8d9e-0f1a2b3c4d5e' }]);
    expect(manager.get(ID)?.ownerTurn).toBe(true);
    expect(turns.slice(before)).toEqual([true]);
  });
});
