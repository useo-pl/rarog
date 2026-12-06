/**
 * A card's session stream across a new process under the same card id: a restart on a newer Claude Code and a pane
 * that comes back under the id of its closed card.
 *
 * The oracle is a client that follows the stream the way the app does (`RarogCore/Reducer.swift`,
 * `RarogCore/RarogStore.swift`): a `transcript-snapshot` replaces its messages, a `message` goes in by `seq` (the
 * same number replaces a row, a lower number lands above the rows it has), and the last `id:` it read is the
 * `Last-Event-ID` of its next connection. The new process numbers its events from 1 again, so once it has written
 * its history or its first message, what such a client holds must be the transcript the server holds, whether its
 * stream stayed open across the new process or it comes back later with its cursor.
 */
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { ServerEvent, TranscriptMessage } from '@rarog/shared';
import { PROTOCOL_VERSION, parseServerEvent } from '@rarog/shared';
import { foreign } from '@rarog/shared/sentences';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { SseHub, parseLastEventId, type SseResponse } from '../src/sse.ts';
import type { DriverEvent } from '../src/drivers/types.ts';
import {
  ENGINE_SESSION, FakeDriver, FakeSupervisor, KEY, PROJECT, flush, makeAgent, makeDeps, makeWorld, snapshotOf, until,
} from './helpers/session-restart-atrapy.ts';
import type { World } from './helpers/session-restart-atrapy.ts';

const START = 'start-a';
/** Key of the first pane the fake supervisor starts. */
const NEW_KEY = 'w9:pN1';

interface Frame {
  /** Raw `id:` of the frame, `null` for a frame without one. */
  readonly id: string | null;
  readonly event: ServerEvent;
}

/** One connection: collects what the hub writes and lets the test end it the way a client that left does. */
class Sink implements SseResponse {
  readonly #chunks: string[] = [];
  #onClose: (() => void) | null = null;

  writeHead(): unknown { return this; }
  write(chunk: string): boolean {
    this.#chunks.push(chunk);
    return true;
  }
  end(): unknown { return this; }
  on(_event: 'close', listener: () => void): unknown {
    this.#onClose = listener;
    return this;
  }

  close(): void {
    this.#onClose?.();
  }

  frames(): Frame[] {
    return this.#chunks.join('').split('\n\n').filter((raw) => raw.includes('data: ')).map((raw) => {
      const event = parseServerEvent(/^data: (.*)$/m.exec(raw)?.[1] ?? '');
      if (event === null) throw new Error(`frame does not parse: ${raw}`);
      return { id: /^id: (.*)$/m.exec(raw)?.[1] ?? null, event };
    });
  }
}

/** What the client shows: one line per message, in its order. */
function lines(messages: readonly TranscriptMessage[]): string[] {
  return messages.map((message) => {
    const text = message.blocks.flatMap((block) => (block.type === 'text' ? [block.text] : [])).join(' ');
    return `${String(message.seq)} ${message.role}: ${text}`;
  });
}

/** The client described in the file header. */
class Client {
  messages: TranscriptMessage[] = [];
  /** Ids of the consent cards it shows. */
  permissions: string[] = [];
  cursor: string | null = null;

  apply(frames: readonly Frame[]): void {
    for (const frame of frames) {
      if (frame.id !== null) this.cursor = frame.id;
      const event = frame.event;
      if (event.type === 'transcript-snapshot') {
        this.messages = [...event.messages].sort((a, b) => a.seq - b.seq);
        this.permissions = event.pendingPermissions.map((request) => request.permId);
      } else if (event.type === 'permission-pending') {
        this.permissions.push(event.request.permId);
      } else if (event.type === 'permission-resolved') {
        this.permissions = this.permissions.filter((permId) => permId !== event.permId);
      } else if (event.type === 'message') {
        const message = event.message;
        const same = this.messages.findIndex((known) => known.seq === message.seq);
        const after = this.messages.findIndex((known) => known.seq > message.seq);
        if (same !== -1) this.messages[same] = message;
        else if (after !== -1) this.messages.splice(after, 0, message);
        else this.messages.push(message);
      }
    }
  }

  /** A new connection with the client's cursor; the frames written while it opens are applied. */
  connect(hub: SseHub, sessionId: string): Sink {
    const sink = new Sink();
    hub.openSession(sessionId, sink, parseLastEventId(this.cursor ?? undefined));
    this.apply(sink.frames());
    return sink;
  }
}

function history(prefix: string, count: number): DriverEvent {
  return {
    type: 'history',
    engineSessionId: ENGINE_SESSION,
    messages: Array.from({ length: count }, (_, i) => ({
      role: 'assistant' as const, blocks: [{ type: 'text' as const, text: foreign(`${prefix} ${String(i)}`) }],
      at: '2026-10-19T10:00:00.000Z',
    })),
  };
}

function answer(text: string): DriverEvent {
  return { type: 'message', role: 'assistant', blocks: [{ type: 'text', text: foreign(text) }] };
}

describe('session stream of a card across a new process under the same id', () => {
  let dataDir: string;
  let manager: Manager;
  let supervisor: FakeSupervisor;
  let hub: SseHub;
  let world: World;
  let id: string;
  let driver: FakeDriver;

  beforeEach(async () => {
    dataDir = await mkdtemp(join(tmpdir(), 'rarog-restart-stream-'));
    world = makeWorld();
    supervisor = new FakeSupervisor(world);
    manager = await createManager({
      demo: false,
      dataDir,
      projects: [{ path: PROJECT, name: 'atlas' }],
      projectRoots: [],
      gitStatus: null,
      maxPanes: 6,
      herdrSupervisor: supervisor,
      herdrDeps: makeDeps(),
      herdrRoots: [PROJECT],
      herdrSend: true,
      transcriptRoot: '/store',
      cliVersionReader: () => Promise.resolve(snapshotOf(world)),
      liveSessionsReader: () => Promise.resolve(world.cliLive === null ? null : new Set(world.cliLive)),
      restartTiming: { exitTimeoutMs: 300, pollMs: 5 },
      launchThrottle: { minIntervalMs: 0 },
    });
    await manager.ready;
    hub = new SseHub({ manager, serverStartId: START, protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0 });
    hub.start();
    supervisor.appear(makeAgent());
    await flush();
    id = manager.list().find((session) => session.paneId !== undefined)?.id ?? '';
    expect(id).not.toBe('');
    driver = supervisor.driver(KEY);
    // The fake `/exit` does what a real process does: it leaves the CLI registry, `claude agents` and herdr.
    driver.onExit = endProcess;
  });

  afterEach(async () => {
    hub.closeAll();
    await manager.dispose();
    supervisor.dispose();
    await rm(dataDir, { recursive: true, force: true });
  });

  function endProcess(): void {
    world.registry?.delete(ENGINE_SESSION);
    world.cliLive?.delete(ENGINE_SESSION);
    supervisor.gone(KEY);
  }

  function serverLines(): string[] {
    return lines(manager.transcript(id, { peek: true }).messages);
  }

  /**
   * The process before: a long life on the card, so its numbers are far above what a new process reaches with the
   * history it reads from the conversation file.
   */
  async function longLifeBefore(): Promise<void> {
    driver.queue.push(history('before', 5));
    for (let i = 0; i < 40; i += 1) driver.queue.push(answer(`live before ${String(i)}`));
    await flush(8);
  }

  /** The new process: the history from the conversation file, then a prompt sent from Rarog and its answer. */
  async function turnInNewProcess(fresh: FakeDriver): Promise<void> {
    fresh.queue.push(history('file', 10));
    await flush();
    await manager.sendMessage(id, 'prompt after the new process');
    fresh.queue.push(answer('answer after the new process'));
    await flush();
  }

  async function restart(): Promise<FakeDriver> {
    await manager.restart(id);
    await until(() => supervisor.closedShellTabs.length === 1);
    await flush();
    return supervisor.driver(NEW_KEY);
  }

  it('a stream held open across a restart shows the transcript of the restarted card', async () => {
    const client = new Client();
    const sink = client.connect(hub, id);
    await longLifeBefore();
    client.apply(sink.frames().slice(1));
    expect(lines(client.messages)).toEqual(serverLines());
    const read = sink.frames().length;

    await turnInNewProcess(await restart());
    client.apply(sink.frames().slice(read));

    expect(lines(client.messages)).toEqual(serverLines());
    expect(lines(client.messages).slice(-2).map((line) => line.replace(/^\d+ /, ''))).toEqual([
      'user: prompt after the new process', 'assistant: answer after the new process',
    ]);

    // Back with the cursor the open stream left: nothing may come that the client cannot place.
    sink.close();
    client.connect(hub, id);
    expect(lines(client.messages)).toEqual(serverLines());
  });

  it('a client that left after any frame comes back with its cursor to the restarted card', async () => {
    const watcher = new Sink();
    hub.openSession(id, watcher, null);
    await longLifeBefore();
    await turnInNewProcess(await restart());
    const all = watcher.frames();
    watcher.close();
    const expected = serverLines();

    // The app went to the background or lost the connection after any frame, of the process before or of the new one.
    const mismatched: string[] = [];
    for (let seen = 1; seen <= all.length; seen += 1) {
      const client = new Client();
      client.apply(all.slice(0, seen));
      const left = client.cursor;
      client.connect(hub, id).close();
      if (JSON.stringify(lines(client.messages)) === JSON.stringify(expected)) continue;
      mismatched.push(`${String(seen)}: ${String(left)}`);
    }
    expect(mismatched).toEqual([]);
  });

  it('a client that reconnects between the start of the new process and its history gets that history', async () => {
    const client = new Client();
    const sink = client.connect(hub, id);
    await longLifeBefore();
    client.apply(sink.frames().slice(1));
    const read = sink.frames().length;

    // The frames of the new process move the cursor of the open stream into its numbering; then the stream ends (the
    // card left the list for a moment) and opens again with that cursor, which is valid in the new process.
    const fresh = await restart();
    client.apply(sink.frames().slice(read));
    sink.close();
    const again = client.connect(hub, id);
    const opened = again.frames().length;

    await turnInNewProcess(fresh);
    client.apply(again.frames().slice(opened));

    expect(lines(client.messages)).toEqual(serverLines());
    expect(lines(client.messages).slice(-2).map((line) => line.replace(/^\d+ /, ''))).toEqual([
      'user: prompt after the new process', 'assistant: answer after the new process',
    ]);
  });

  it('an open stream gets one snapshot, with the history of the new process and right after it', async () => {
    const sink = new Sink();
    hub.openSession(id, sink, null);
    await longLifeBefore();
    const read = sink.frames().length;

    // The note of the restart alone leaves the rows of the process before: the history has not come yet.
    const fresh = await restart();
    const untilNote = sink.frames().slice(read).map((frame) => frame.event);
    expect(untilNote.some((event) => event.type === 'message' && event.message.role === 'system')).toBe(true);
    expect(untilNote.filter((event) => event.type === 'transcript-snapshot')).toEqual([]);

    fresh.queue.push(history('file', 10));
    await flush();
    // The frame is the one a stream opened at this moment gets.
    const opened = new Sink();
    hub.openSession(id, opened, null);
    const reset = sink.frames().slice(read).map((frame) => frame.event)
      .filter((event) => event.type === 'transcript-snapshot');
    expect(reset).toEqual([opened.frames()[0]?.event]);
    opened.close();

    await manager.sendMessage(id, 'prompt after the new process');
    fresh.queue.push(answer('answer after the new process'));
    await flush();
    const after = sink.frames().slice(read).map((frame) => frame.event);
    const at = after.findIndex((event) => event.type === 'transcript-snapshot');
    const snapshot = after[at];
    expect(after.filter((event) => event.type === 'transcript-snapshot')).toHaveLength(1);
    // The whole history is in the one frame, so no archived message comes after a list cut short.
    const held = snapshot?.type === 'transcript-snapshot' ? lines(snapshot.messages) : [];
    expect(held.filter((line) => /assistant: file \d$/.test(line))).toHaveLength(10);
    const later = after.slice(at + 1).flatMap((event) => (event.type === 'message' ? lines([event.message]) : []));
    expect(later.map((line) => line.replace(/^\d+ /, ''))).toEqual([
      'user: prompt after the new process', 'assistant: answer after the new process',
    ]);
  });

  it('a send from the app before the history of the new process does not bring the snapshot forward', async () => {
    const sink = new Sink();
    hub.openSession(id, sink, null);
    await longLifeBefore();
    const read = sink.frames().length;

    // A snapshot here would cut the client's list short while the archived prompts are still to come, and the app
    // would take one of them with the same text for the echo of a send that waits.
    const fresh = await restart();
    await manager.sendMessage(id, 'prompt before the history');
    await flush();
    const untilHistory = sink.frames().slice(read).map((frame) => frame.event);
    expect(untilHistory.filter((event) => event.type === 'transcript-snapshot')).toEqual([]);
    expect(untilHistory.flatMap((event) => (event.type === 'message' ? [event.message.role] : [])))
      .toContain('user');

    fresh.queue.push(history('file', 10));
    await flush();
    const after = sink.frames().slice(read).map((frame) => frame.event);
    const snapshots = after.filter((event) => event.type === 'transcript-snapshot');
    expect(snapshots).toHaveLength(1);
    expect(after.at(-1)).toBe(snapshots[0]);
    const held = snapshots[0]?.type === 'transcript-snapshot' ? lines(snapshots[0].messages) : [];
    expect(held).toEqual(serverLines());
    expect(held.filter((line) => /assistant: file \d$/.test(line))).toHaveLength(10);
    expect(held.some((line) => line.endsWith('user: prompt before the history'))).toBe(true);
  });

  it('a new process with no history: the snapshot goes out before the first message its driver reads', async () => {
    const sink = new Sink();
    hub.openSession(id, sink, null);
    await longLifeBefore();
    const read = sink.frames().length;

    const fresh = await restart();
    fresh.queue.push(answer('the first answer'));
    await flush();
    const after = sink.frames().slice(read).map((frame) => frame.event);
    const at = after.findIndex((event) => event.type === 'transcript-snapshot');
    const snapshot = after[at];
    expect(snapshot?.type === 'transcript-snapshot' ? snapshot.messages.map((message) => message.role) : [])
      .toEqual(['system']);
    const next = after[at + 1];
    expect(next?.type === 'message' ? lines([next.message]) : []).toEqual([
      expect.stringMatching(/assistant: the first answer$/),
    ]);
  });

  it('a consent card that stands on the new pane before its first message stays on the open stream', async () => {
    const client = new Client();
    const sink = client.connect(hub, id);
    await longLifeBefore();
    const fresh = await restart();
    fresh.queue.push({
      type: 'permission-request', reqId: 'tool-1', toolName: 'Bash', input: { command: 'ls' }, displayText: 'ls',
    });
    await flush();
    fresh.queue.push(history('file', 10));
    await flush();
    client.apply(sink.frames().slice(1));

    expect(lines(client.messages)).toEqual(serverLines());
    const standing = manager.transcript(id, { peek: true }).pendingPermissions.map((request) => request.permId);
    expect(standing).toHaveLength(1);
    expect(client.permissions).toEqual(standing);
  });

  it('a client that left before the first message of the new process comes back to its transcript', async () => {
    const client = new Client();
    const sink = client.connect(hub, id);
    // A short life before: the new process is past these numbers before its first message.
    driver.queue.push(answer('the only answer before'));
    await flush();
    client.apply(sink.frames().slice(1));
    const before = parseLastEventId(client.cursor ?? undefined)?.seq ?? 0;
    const read = sink.frames().length;

    const fresh = await restart();
    client.apply(sink.frames().slice(read));
    sink.close();
    expect(parseLastEventId(client.cursor ?? undefined)?.seq).toBeGreaterThan(before);
    expect(lines(client.messages).some((line) => line.endsWith('assistant: the only answer before'))).toBe(true);

    fresh.queue.push(answer('the only answer after'));
    await flush();
    client.connect(hub, id);

    expect(lines(client.messages)).toEqual(serverLines());
  });

  it('a stream held open while the pane of a closed card comes back shows the transcript of the new card', async () => {
    const client = new Client();
    const sink = client.connect(hub, id);
    await longLifeBefore();
    endProcess();
    await flush();
    expect(manager.get(id)?.state).toBe('done');
    client.apply(sink.frames().slice(1));
    const read = sink.frames().length;

    // The same pane key gives the same card id.
    supervisor.appear(makeAgent());
    await flush();
    expect(manager.get(id)?.paneId).toBe(KEY);
    const fresh = supervisor.driver(KEY);
    fresh.queue.push(history('file', 10));
    fresh.queue.push(answer('answer in the pane that came back'));
    await flush();
    client.apply(sink.frames().slice(read));

    expect(lines(client.messages)).toEqual(serverLines());
    expect(lines(client.messages).at(-1)).toMatch(/assistant: answer in the pane that came back$/);
  });
});
