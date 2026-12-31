/**
 * Golden SSE frames, producer of the Vertex facts of a session summary (`vertex`, `vertexProcess`):
 * `sse-fixtures-producenci.test.ts` runs it next to its other producers and checks each frame against
 * `shared/fixtures/sse/`. The summaries are fixed here, as in the coordination producer; the frames come from a real
 * `SseHub` global stream, read back from the `data:` field as a client gets them. How the server comes to the facts:
 * `vertex-summary.test.ts`.
 */
import { PROTOCOL_VERSION } from '@rarog/shared';
import type { SessionSummary } from '@rarog/shared';
import { SseHub, type SseResponse } from '../src/sse.ts';
import { FakeManager, makeSummary } from './fake-manager.ts';

/** Produced frames: file name in `shared/fixtures/sse/` → frame as the client gets it. */
type Produced = Map<string, unknown>;

/** Collects what the hub writes to one stream and reads the data frames back. */
class Sink implements SseResponse {
  readonly chunks: string[] = [];
  writeHead(): unknown { return this; }
  write(chunk: string): boolean { this.chunks.push(chunk); return true; }
  end(): unknown { return this; }
  on(): unknown { return this; }

  /** The last frame of the type, or a hard error (the scenario went astray). */
  last(type: string): Record<string, unknown> {
    const found = this.chunks.join('').split('\n\n')
      .map((raw) => raw.split('\n').find((line) => line.startsWith('data: '))?.slice(6))
      .filter((data): data is string => data !== undefined)
      .map((data) => JSON.parse(data) as Record<string, unknown>)
      .filter((frame) => frame.type === type).at(-1);
    if (found === undefined) throw new Error(`no ${type} frame on the stream`);
    return found;
  }
}

const AT = '2026-12-23T09:00:00.000Z';

function session(id: string, label: string, facts: Pick<SessionSummary, 'vertex' | 'vertexProcess'>): SessionSummary {
  return makeSummary({
    id, cwd: '/Users/demo/Projects/atlas', title: 'atlas', label, state: 'waiting-input', stateSince: AT,
    createdAt: '2026-12-23T08:00:00.000Z', lastActivityAt: AT, ...facts,
  });
}

/** A conversation from Vertex whose process runs there. */
const onVertex = session('herdr-w5-p1', 'contract draft', { vertex: true, vertexProcess: true });

/** The same kind of conversation resumed without the settings file: its process is on the subscription. */
const offVertex = session('herdr-w5-p2', 'contract draft, resumed', { vertex: true, vertexProcess: false });

/** An ordinary session, proved not to be from Vertex. */
const ordinary = session('herdr-w5-p3', 'panel layout', { vertex: false, vertexProcess: false });

/** A session just found: neither fact is known, so neither field travels. */
const unknown = session('herdr-w5-p4', 'just found', {});

/** `sessions-snapshot` with every state of the two facts, then `session-changed` of the Vertex session. */
export function produceVertex(out: Produced): void {
  const manager = new FakeManager([onVertex, offVertex, ordinary, unknown]);
  const hub = new SseHub({
    manager, serverStartId: '7b0d2c94-5e1f-4a83-9c26-d8f3a1b6e750', protocolVersion: PROTOCOL_VERSION,
    heartbeatMs: 0,
  });
  try {
    hub.start();
    const stream = new Sink();
    hub.openGlobal(stream);
    out.set('sessions-snapshot.vertex.json', stream.last('sessions-snapshot'));
    manager.emit('global', null, { type: 'session-changed', session: onVertex });
    out.set('session-changed.vertex.json', stream.last('session-changed'));
  } finally {
    hub.closeAll();
  }
}
