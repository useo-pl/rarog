/**
 * The verdict of a conversation across a restart of the herdr server (`server/src/sessions/seen-verdict.ts`), through
 * the manager on supervisor and driver fakes and with the real store on disk.
 */
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { SessionSummary } from '@rarog/shared';
import { foreign } from '@rarog/shared/sentences';
import type { DriverEvent } from '../src/drivers/types.ts';
import { createHiddenStore } from '../src/herdr/identity.ts';
import type { HiddenStore } from '../src/herdr/identity.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { HerdrManagerDeps, Manager } from '../src/sessions/manager.ts';
import { ENGINE_SESSION, FakeSupervisor, PROJECT, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';

const KEY = 'w9:p72';

/** One run of Rarog: a manager, its supervisor and the store read from the data directory. */
interface Run { manager: Manager; supervisor: FakeSupervisor; store: HiddenStore }

describe('received and unread results across a herdr restart', () => {
  let dataDir: string;
  let run: Run;

  beforeEach(async () => {
    dataDir = await mkdtemp(join(tmpdir(), 'rarog-verdict-'));
    run = await startRarog();
  });

  afterEach(async () => {
    await stopRarog();
    await rm(dataDir, { recursive: true, force: true });
  });

  async function startRarog(): Promise<Run> {
    const supervisor = new FakeSupervisor();
    supervisor.autoSettle = false;
    const store = createHiddenStore({ dataDir });
    const deps: HerdrManagerDeps = {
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
    const manager = await createManager({
      demo: false, dataDir, projects: [{ path: PROJECT, name: 'atlas' }], projectRoots: [], gitStatus: null,
      maxPanes: 6, herdrSupervisor: supervisor, herdrDeps: deps, herdrRoots: [PROJECT], herdrSend: true,
    });
    await manager.ready;
    return { manager, supervisor, store };
  }

  async function stopRarog(): Promise<void> {
    await run.manager.dispose();
    run.supervisor.dispose();
    await run.store.flush();
  }

  const card = (): SessionSummary => {
    const found = run.manager.list().find((s) => s.paneId !== undefined && s.state !== 'done');
    if (found === undefined) throw new Error('no live card');
    return found;
  };

  async function push(...events: [DriverEvent, ...DriverEvent[]]): Promise<void> {
    for (const event of events) run.supervisor.driver(KEY).queue.push(event);
    await flush();
  }

  /** A pane with a finished turn that nobody has read. */
  async function unreadResult(): Promise<void> {
    run.supervisor.appear(makeAgent({ status: 'working', stateChangeSeq: 500 }));
    await flush();
    await push({ type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 501 });
    expect(card().seen).toBeUndefined();
  }

  async function receivedResult(): Promise<void> {
    await unreadResult();
    run.manager.markSeen(card().id);
    await flush();
    expect(card().seen).toBe(true);
  }

  /** The pane as herdr brings it back: `unknown` with a low number, `init` from the file, then `idle`. */
  async function standsUp(seq = 20): Promise<void> {
    run.supervisor.appear(makeAgent({ status: 'unknown', stateChangeSeq: seq }));
    await flush();
    await push({ type: 'init', engineSessionId: ENGINE_SESSION, model: '' });
    expect(card().state).toBe('running');
    await push({ type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: seq + 40 });
    expect(card().state).toBe('waiting-input');
  }

  async function herdrRestarts(): Promise<void> {
    run.supervisor.emit({ type: 'unavailable', reason: foreign('server is shutting down') });
    run.supervisor.emit({ type: 'available' });
    run.supervisor.emit({ type: 'gone', key: KEY });
    await flush();
    await standsUp();
  }

  /** The first list after the restart already holds the pane: the placeholder reaches the card that stayed. */
  async function herdrRestartsInPlace(): Promise<void> {
    run.supervisor.emit({ type: 'unavailable', reason: foreign('server is shutting down') });
    run.supervisor.emit({ type: 'available' });
    await flush();
    await push({ type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 0 });
    run.supervisor.reattach(makeAgent({ status: 'idle', stateChangeSeq: 0 }));
    await flush();
    await push({ type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 60 });
    expect(card().state).toBe('waiting-input');
  }

  /** The Mac starts again: Rarog comes up first and sees the placeholder pane that herdr has not started yet. */
  async function macRestarts(): Promise<void> {
    await stopRarog();
    run = await startRarog();
    run.supervisor.appear(makeAgent({ status: 'idle', stateChangeSeq: 0 }));
    await flush();
    run.supervisor.emit({ type: 'gone', key: KEY });
    await flush();
    await standsUp();
  }

  const restarts: [string, () => Promise<void>][] = [
    ['herdr restarts under a running Rarog', herdrRestarts],
    ['herdr restarts and lists the pane again before Rarog saw it gone', herdrRestartsInPlace],
    ['the Mac restarts', macRestarts],
    ['the Mac restarts twice', async () => { await macRestarts(); await macRestarts(); }],
  ];

  describe.each(restarts)('%s', (_name, restart) => {
    it('a received result stays received', async () => {
      await receivedResult();
      await restart();
      expect(card().seen).toBe(true);
    });

    it('a result received by a focus of the pane on the Mac stays received', async () => {
      await unreadResult();
      await push({ type: 'agent-state', state: 'idle', seen: false, stateChangeSeq: 502 });
      await push({ type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 503 });
      expect(card().seen).toBe(true);
      await restart();
      expect(card().seen).toBe(true);
    });

    it('an unread result stays unread', async () => {
      await unreadResult();
      await restart();
      expect(card().seen).toBeUndefined();
      expect(card().markedUnseen).toBeUndefined();
    });

    it('an unread result with the `done` badge standing in herdr stays unread', async () => {
      await unreadResult();
      await push({ type: 'agent-state', state: 'idle', seen: false, stateChangeSeq: 502 });
      expect(card().seen).toBe(false);
      await restart();
      expect(card().seen).toBeUndefined();
    });

    it('a new result after a received one stays unread', async () => {
      await receivedResult();
      await push(
        { type: 'agent-state', state: 'working', stateChangeSeq: 510 },
        { type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 511 },
      );
      await restart();
      expect(card().seen).toBeUndefined();
    });

    it('a result marked unread by hand stays marked', async () => {
      await receivedResult();
      run.manager.markUnseen(card().id);
      await flush();
      await restart();
      expect(card().seen).toBeUndefined();
      expect(card().markedUnseen).toBe(true);
    });

    it('a session that worked at the restart comes back unread', async () => {
      await receivedResult();
      await push({ type: 'agent-state', state: 'working', stateChangeSeq: 510 });
      await restart();
      expect(card().seen).toBeUndefined();
    });

    it('a session opened at a decision in the middle of its turn comes back unread', async () => {
      await unreadResult();
      await push({ type: 'agent-state', state: 'working', stateChangeSeq: 510 });
      await push({ type: 'agent-state', state: 'blocked', stateChangeSeq: 511 });
      run.manager.markSeen(card().id);
      await flush();
      await restart();
      expect(card().seen).toBeUndefined();
    });

    it('a turn after the restart gives a new unread result, and its receipt holds at a late `done`', async () => {
      await receivedResult();
      await restart();
      await push(
        { type: 'agent-state', state: 'working', stateChangeSeq: 90 },
        { type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 91 },
      );
      expect(card().seen).toBeUndefined();

      // The number from before the restart (501) must not outrank this receipt.
      run.manager.markSeen(card().id);
      await push({ type: 'agent-state', state: 'idle', seen: false, stateChangeSeq: 92 });
      expect(card().seen).toBe(true);
    });
  });

  it('a pane that herdr resumed while Rarog was away: idle with a lower number keeps the unread result', async () => {
    await unreadResult();
    await stopRarog();
    run = await startRarog();
    run.supervisor.appear(makeAgent({ status: 'idle', stateChangeSeq: 60 }));
    await flush();
    expect(card().seen).toBeUndefined();
  });

  it('Rarog restarts before herdr has started the pane: the placeholder keeps the unread result', async () => {
    await unreadResult();
    await stopRarog();
    run = await startRarog();
    run.supervisor.appear(makeAgent({ status: 'idle', stateChangeSeq: 0 }));
    await flush();
    await stopRarog();
    run = await startRarog();
    run.supervisor.appear(makeAgent({ status: 'idle', stateChangeSeq: 60 }));
    await flush();
    expect(card().seen).toBeUndefined();
  });

  it.each(['launch ready first', 'idle first'])('resumed from Rarog with no prompt, %s: received stays received', async (order) => {
    await receivedResult();
    run.supervisor.emit({ type: 'gone', key: KEY });
    await flush();
    run.supervisor.resumeKeepsId = true;
    const { sessionId } = await run.manager.create({ cwd: PROJECT, resumeFrom: ENGINE_SESSION });
    await flush();
    const key = run.manager.get(sessionId)?.paneId ?? '';
    const idle = (): void => {
      run.supervisor.driver(key).queue.push({ type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 3 });
    };
    if (order === 'idle first') idle();
    await flush();
    run.supervisor.settleLaunch();
    await flush();
    if (order !== 'idle first') idle();
    await flush();
    expect(card().state).toBe('waiting-input');
    expect(card().seen).toBe(true);
  });

  it('Rarog restarts alone, twice: the result shows what it showed', async () => {
    await unreadResult();
    for (let n = 0; n < 2; n += 1) {
      await stopRarog();
      run = await startRarog();
      run.supervisor.appear(makeAgent({ status: 'idle', stateChangeSeq: 501 }));
      await flush();
      expect(card().seen).toBeUndefined();
    }
  });

  it('something happened in the pane while Rarog was away: idle with a higher number is received', async () => {
    await unreadResult();
    await stopRarog();
    run = await startRarog();
    run.supervisor.appear(makeAgent({ status: 'idle', stateChangeSeq: 502 }));
    await flush();
    expect(card().seen).toBe(true);
  });

  it('marked unread by hand on a pane herdr has not numbered yet', async () => {
    await receivedResult();
    run.supervisor.emit({ type: 'gone', key: KEY });
    run.supervisor.appear(makeAgent({ status: 'idle', stateChangeSeq: 0 }));
    await flush();
    run.manager.markUnseen(card().id);
    await macRestarts();
    expect(card().markedUnseen).toBe(true);
  });

  it('an answer that arrives while the card stands up is a new result, also with no `working` before it', async () => {
    await receivedResult();
    run.supervisor.emit({ type: 'gone', key: KEY });
    run.supervisor.appear(makeAgent({ status: 'unknown', stateChangeSeq: 20 }));
    await flush();
    await new Promise((resolve) => { setTimeout(resolve, 5); });
    await push(
      { type: 'init', engineSessionId: ENGINE_SESSION, model: '' },
      { type: 'message', role: 'assistant', blocks: [{ type: 'text', text: foreign('Done.') }] },
      { type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 60 },
    );
    expect(card().seen).toBeUndefined();
  });

  it('a prompt sent while the pane stands up is a turn: its result is unread', async () => {
    await receivedResult();
    run.supervisor.emit({ type: 'gone', key: KEY });
    run.supervisor.appear(makeAgent({ status: 'unknown', stateChangeSeq: 20 }));
    await flush();
    await push(
      { type: 'agent-state', state: 'working', stateChangeSeq: 61 },
      { type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 62 },
    );
    expect(card().seen).toBeUndefined();
  });

  it('another conversation in the pane does not take the verdict', async () => {
    await receivedResult();
    run.supervisor.emit({ type: 'gone', key: KEY });
    run.supervisor.appear(makeAgent({
      status: 'unknown', stateChangeSeq: 20, agentSessionId: '22222222-2222-4222-8222-222222222222',
    }));
    await flush();
    await push({ type: 'agent-state', state: 'idle', seen: true, stateChangeSeq: 60 });
    expect(card().seen).toBeUndefined();
  });
});
