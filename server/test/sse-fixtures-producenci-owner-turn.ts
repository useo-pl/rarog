/**
 * Golden SSE frames, producer of the owner's turn of a session summary (`ownerTurn`): `sse-fixtures-producenci.test.ts`
 * runs it next to its other producers and checks each frame against `shared/fixtures/sse/`. A real manager over a pane
 * whose driver hands over the history of a synthetic conversation file (a prompt, then an agent question); the frames
 * come from a real `SseHub` global stream, read back from the `data:` field as a client gets them.
 */
import { PROTOCOL_VERSION } from '@rarog/shared';
import type { HerdrStatus } from '@rarog/shared';
import type { DriverEvent } from '../src/drivers/types.ts';
import type { HerdrAgent } from '../src/herdr/types.ts';
import { createManager } from '../src/sessions/manager.ts';
import { SseHub, type SseResponse } from '../src/sse.ts';
import { parseTranscriptTail } from '../src/transcript-import.ts';
import { AtrapaDrivera, AtrapaNadzorcy } from './helpers/atrapa-sesji.ts';
import { agentLine, userLine } from './helpers/plik-rozmowy.ts';

/** Produced frames: file name in `shared/fixtures/sse/` → frame as the client gets it. */
type Produced = Map<string, unknown>;

const KEY = 'w8:p21';
const ID = 'herdr-w8-p21';
const CLOCK = Date.parse('2026-11-20T10:30:00.000Z');
const QUESTION = 'The layout is done.\n\n**To you:** move the lists to the grid now, or keep the old layout?';

/** Collects what the hub writes to one stream and reads the data frames back. */
class Sink implements SseResponse {
  readonly chunks: string[] = [];
  writeHead(): unknown { return this; }
  write(chunk: string): boolean { this.chunks.push(chunk); return true; }
  end(): unknown { return this; }
  on(): unknown { return this; }

  /** The last frame of the type that matches, or a hard error (the scenario went astray). */
  last(type: string, match: (frame: Record<string, unknown>) => boolean = () => true): Record<string, unknown> {
    const found = this.chunks.join('').split('\n\n')
      .map((raw) => raw.split('\n').find((line) => line.startsWith('data: '))?.slice(6))
      .filter((data): data is string => data !== undefined)
      .map((data) => JSON.parse(data) as Record<string, unknown>)
      .filter((frame) => frame.type === type && match(frame)).at(-1);
    if (found === undefined) throw new Error(`no ${type} frame on the stream`);
    return found;
  }
}

class HistoryDriver extends AtrapaDrivera {
  push(...events: DriverEvent[]): void { for (const event of events) this.queue.push(event); }
}

class HistorySupervisor extends AtrapaNadzorcy<HistoryDriver> {
  override status(): HerdrStatus { return { available: true, agentCount: 1, readOnly: false, canLaunch: false }; }
  protected nowyDriver(key: string): HistoryDriver { return new HistoryDriver(key); }
}

const agent: HerdrAgent = {
  key: KEY, paneId: KEY, tabId: 'w8:t5', agentSessionId: '5c1e9a3f-7b2d-4e8a-9f60-1d2c3b4a5e6f', engine: 'claude',
  termId: null, cwd: '/Users/demo/Projects/atlas', status: 'idle', title: 'panel layout', stateChangeSeq: 3,
  mode: 'auto', modeReadAt: 0, inScope: true, launchedByRarog: true, interactiveReady: true,
};

const flush = async (rounds = 6): Promise<void> => {
  for (let i = 0; i < rounds; i += 1) await new Promise<void>((resolve) => { setImmediate(resolve); });
};

/** `session-changed` of a pane whose last agent message asks the owner, and `sessions-snapshot` with that pane. */
export async function produceOwnerTurn(out: Produced, dataDir: string): Promise<void> {
  const supervisor = new HistorySupervisor();
  const manager = await createManager({
    demo: false, dataDir, herdrSupervisor: supervisor, herdrRoots: ['/Users/demo/Projects'], now: () => CLOCK,
    gitStatus: null, gitWatcher: null, liveSessionsReader: () => Promise.resolve(null),
    herdrDeps: {
      sessionIdFor: (key) => `herdr-${key.replace(/[^a-z0-9]/gi, '-')}`, aliasFor: () => undefined,
      rememberAlias: () => undefined, assertSendable: (text) => ({ text, slash: null }), takeSendSlot: () => true,
      writeUploads: () => Promise.resolve([]), writeUploadFiles: () => Promise.resolve([]),
      sweepUploads: () => Promise.resolve(),
    },
  });
  const hub = new SseHub({
    manager, serverStartId: '9d4b2e71-3c6a-4f85-b0e9-7a1c2d3e4f50', protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0,
  });
  try {
    await manager.ready;
    hub.start();
    const live = new Sink();
    hub.openGlobal(live);
    supervisor.lifecycle.push({ type: 'appeared', agent });
    await flush();
    const imported = parseTranscriptTail(userLine('Rewrite the panel layout.', 10) + agentLine(QUESTION, 20), {
      dropFirstLine: false,
    });
    supervisor.driver(KEY).push(
      { type: 'agent-state', state: 'idle', seen: true, mode: 'auto', stateChangeSeq: 3 },
      { type: 'history', messages: imported.messages },
    );
    await flush();
    const session = (frame: Record<string, unknown>): Record<string, unknown> => (
      frame.session as Record<string, unknown>
    );
    out.set('session-changed.owner-turn.json', live.last('session-changed', (f) => (
      session(f).id === ID && session(f).ownerTurn === true
    )));
    const list = new Sink();
    hub.openGlobal(list);
    out.set('sessions-snapshot.owner-turn.json', list.last('sessions-snapshot'));
  } finally {
    hub.closeAll();
    await manager.dispose();
    supervisor.dispose();
  }
}
