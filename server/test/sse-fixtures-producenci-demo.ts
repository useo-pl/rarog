/**
 * Golden SSE frames, producer of the demo scenario: `sse-fixtures-producenci.test.ts` runs it next to its other
 * producers and checks each frame against `shared/fixtures/sse/`. The frames come from a real `SseHub` over the demo
 * manager, read back from the `data:` field as a client gets them.
 */
import { vi } from 'vitest';
import { PROTOCOL_VERSION } from '@rarog/shared';
import { demoContentPl } from '../src/demo/content/pl.ts';
import { createManager } from '../src/sessions/manager.ts';
import { SseHub, type SseResponse } from '../src/sse.ts';

/** Produced frames: file name in `shared/fixtures/sse/` → frame as the client gets it. */
type Produced = Map<string, unknown>;

/** Collects what the hub writes to one stream and reads the data frames back. */
class FrameSink implements SseResponse {
  readonly chunks: string[] = [];
  writeHead(): unknown { return this; }
  write(chunk: string): boolean { this.chunks.push(chunk); return true; }
  end(): unknown { return this; }
  on(): unknown { return this; }

  /** Data frames in write order; lines split on `\n` only, as the SSE parser does. */
  frames(): Record<string, unknown>[] {
    return this.chunks.join('').split('\n\n')
      .map((raw) => raw.split('\n').find((line) => line.startsWith('data: '))?.slice(6))
      .filter((data): data is string => data !== undefined)
      .map((data) => JSON.parse(data) as Record<string, unknown>);
  }

  /** The last frame of the type that matches, or a hard error (the scenario went astray). */
  last(type: string, match: (frame: Record<string, unknown>) => boolean = () => true): Record<string, unknown> {
    const found = this.frames().filter((frame) => frame.type === type && match(frame)).at(-1);
    if (found === undefined) throw new Error(`no ${type} frame on the stream`);
    return found;
  }

  /** The first frame of the type that matches, or a hard error. */
  first(type: string, match: (frame: Record<string, unknown>) => boolean = () => true): Record<string, unknown> {
    const found = this.frames().find((frame) => frame.type === type && match(frame));
    if (found === undefined) throw new Error(`no ${type} frame on the stream`);
    return found;
  }
}

/** Demo: siedem seedów i mock-driver — tura po zgodzie, pytanie i limit planu. */
export async function produceDemo(out: Produced, dataDir: string): Promise<void> {
  vi.useFakeTimers({ now: Date.parse('2026-10-03T09:00:00.000Z') });
  const manager = await createManager({ demo: true, demoContent: demoContentPl, dataDir });
  const hub = new SseHub({
    manager,
    serverStartId: '6a1d9f3c-2e7b-4b85-9c04-d3f8a2e1b507',
    protocolVersion: PROTOCOL_VERSION,
    heartbeatMs: 0,
    notesFor: (cwds) => cwds.filter((cwd) => cwd.endsWith('/willow')),
  });
  try {
    await manager.ready;
    hub.start();
    const global = new FrameSink();
    hub.openGlobal(global);
    out.set('sessions-snapshot.demo.json', global.first('sessions-snapshot'));
    const willow = new FrameSink();
    hub.openSession('demo-willow', willow, null);
    out.set('transcript-snapshot.demo.json', willow.first('transcript-snapshot'));

    await vi.advanceTimersByTimeAsync(0);
    await manager.resolvePermission('demo-willow', 'demo-perm-willow', 'allow', 'iPhone');
    await vi.advanceTimersByTimeAsync(10_000);
    out.set('activity.min.json', willow.first('activity', (f) => f.kind === 'thinking'));
    out.set('delta.max.json', willow.first('delta'));
    out.set('message.min.json', willow.first('message', (f) => (
      (f.message as { role: string }).role === 'assistant'
    )));

    await manager.sendMessage('demo-willow', 'Mam pytanie o format zapisu rejestru.');
    await vi.advanceTimersByTimeAsync(1_000);
    const question = willow.last('question-pending');
    out.set('question-pending.min.json', question);
    const qId = (question.request as { qId: string }).qId;
    await manager.answerQuestion('demo-willow', qId, [['JSON + rename'], ['Jednostkowe']]);
    await vi.advanceTimersByTimeAsync(10_000);

    await manager.sendMessage('demo-willow', 'Sprawdź limit planu przed kolejną turą.');
    await vi.advanceTimersByTimeAsync(1_000);
    out.set('state.max.json', global.last('state', (f) => f.state === 'limit-reached'));
  } finally {
    hub.closeAll();
    await manager.dispose();
    vi.useRealTimers();
  }
}
