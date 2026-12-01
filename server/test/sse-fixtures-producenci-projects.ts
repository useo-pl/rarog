/**
 * Golden SSE frames, producers of the open projects: `sse-fixtures-producenci.test.ts` runs them next to its other
 * producers and checks each frame against `shared/fixtures/sse/`. The list comes from the real open projects store on
 * a temporary data directory, and the frames from an `SseHub` global stream, read back from the `data:` field as a
 * client gets them.
 */
import { PROTOCOL_VERSION } from '@rarog/shared';
import { openProjectStore } from '../src/projects/store.ts';
import { createManager } from '../src/sessions/manager.ts';
import { SseHub, type SseResponse } from '../src/sse.ts';

/** Produced frames: file name in `shared/fixtures/sse/` → frame as the client gets it. */
type Produced = Map<string, unknown>;

const ROOT = '/Users/demo/Projects';

/** Collects what the hub writes to one stream and reads the `open-projects` frames back. */
class ProjectsSink implements SseResponse {
  readonly chunks: string[] = [];
  writeHead(): unknown { return this; }
  write(chunk: string): boolean { this.chunks.push(chunk); return true; }
  end(): unknown { return this; }
  on(): unknown { return this; }

  /** The last `open-projects` frame, or a hard error (the scenario went astray). */
  last(): Record<string, unknown> {
    const found = this.chunks.join('').split('\n\n')
      .map((raw) => raw.split('\n').find((line) => line.startsWith('data: '))?.slice(6))
      .filter((data): data is string => data !== undefined)
      .map((data) => JSON.parse(data) as Record<string, unknown>)
      .filter((frame) => frame.type === 'open-projects')
      .at(-1);
    if (found === undefined) throw new Error('no open-projects frame on the stream');
    return found;
  }
}

/**
 * A global stream on a server with no open project: the empty `open-projects` right after the list. Then three
 * projects open, one of them in a worktree's main checkout, and a close of one starts: the last frame lists all three,
 * sorted by key, the closing one marked.
 */
export async function produceProjects(out: Produced, dataDir: string): Promise<void> {
  const manager = await createManager({ demo: false, dataDir, gitStatus: null, gitWatcher: null });
  const store = openProjectStore({ dataDir, log: () => undefined });
  const hub = new SseHub({
    manager, serverStartId: '0c5e8a21-7d3f-4b96-9e14-5a2f8c6d1b70', protocolVersion: PROTOCOL_VERSION,
    heartbeatMs: 0, openProjects: store,
  });
  try {
    await manager.ready;
    hub.start();
    const stream = new ProjectsSink();
    hub.openGlobal(stream);
    out.set('open-projects.empty.json', stream.last());

    for (const name of ['quill', 'atlas', 'harbor']) {
      store.open({ identity: `${ROOT}/${name}`, key: `${ROOT}/${name}` });
    }
    store.setClosing(`${ROOT}/harbor`, true);
    out.set('open-projects.max.json', stream.last());
  } finally {
    hub.closeAll();
    await store.idle();
    await manager.dispose();
  }
}
