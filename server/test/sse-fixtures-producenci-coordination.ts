/**
 * Golden SSE frames, producers of the coordination fields of a session summary (`projectRoot`, `coordination`):
 * `sse-fixtures-producenci.test.ts` runs them next to its other producers and checks each frame against
 * `shared/fixtures/sse/`. The summaries are fixed here, as in the Inbox producer; the frames come from a real `SseHub`
 * global stream, read back from the `data:` field as a client gets them.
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

const PROJECT = '/Users/demo/Projects/atlas';
const WORKTREES = `${PROJECT}/.claude/worktrees`;
const AT = '2026-10-03T09:00:00.000Z';

function session(id: string, cwd: string, state: SessionSummary['state'], extra: Partial<SessionSummary>):
  SessionSummary {
  return makeSummary({
    id, cwd, title: cwd.split('/').at(-1) ?? id, state, stateSince: AT, createdAt: '2026-10-03T08:00:00.000Z',
    lastActivityAt: AT, ...extra,
  });
}

/** The coordinator of `atlas` with three open threads. */
const coordinator = session('herdr-w3-p4', PROJECT, 'running', {
  label: 'coordinator', coordination: { role: 'coordinator', threads: 3 },
});

/** A thread ready to merge after a Merge that did not merge: three commits, six files, a 24-character name. */
const ready = session('herdr-w3-p5', `${WORKTREES}/export-invoices`, 'waiting-input', {
  label: '[A] Export invoice CSV files', branch: 'export-invoices', projectRoot: PROJECT,
  coordination: {
    role: 'thread', name: 'Export invoice CSV files', coordinatorId: coordinator.id,
    merge: { state: 'ready', commits: 3, files: 6, since: AT, outcome: 'not-merged' },
  },
});

/** A thread the coordinator merges now. */
const merging = session('herdr-w3-p6', `${WORKTREES}/fix-checkout`, 'waiting-input', {
  label: '[A] Fix checkout', branch: 'fix-checkout', projectRoot: PROJECT,
  coordination: {
    role: 'thread', name: 'Fix checkout', coordinatorId: coordinator.id,
    merge: { state: 'merging', commits: 1, files: 2, since: AT },
  },
});

/** A merged thread whose coordinator was closed: no `coordinatorId`, the merge stays. */
const merged = session('herdr-w3-p7', `${WORKTREES}/retry-sync`, 'done', {
  label: '[A] Retry sync', branch: 'retry-sync', projectRoot: PROJECT,
  coordination: { role: 'thread', name: 'Retry sync', merge: { state: 'merged', commits: 2, files: 3, since: AT } },
});

/** A thread at work: no `merge`, the session state speaks. */
const working = session('herdr-w3-p8', `${WORKTREES}/docs-pass`, 'running', {
  label: '[A] Docs pass', branch: 'docs-pass', projectRoot: PROJECT,
  coordination: { role: 'thread', name: 'Docs pass', coordinatorId: coordinator.id },
});

/** An ordinary session in a worktree of the same project: `projectRoot` without a role. */
const plain = session('herdr-w3-p9', `${WORKTREES}/spike`, 'waiting-input', {
  label: 'spike', branch: 'spike', projectRoot: PROJECT,
});

/**
 * `sessions-snapshot` with the coordinator, its threads in every merge state and an ordinary worktree session, then
 * `session-changed` for the coordinator and for the thread ready to merge.
 */
export function produceCoordination(out: Produced): void {
  const manager = new FakeManager([coordinator, ready, merging, merged, working, plain]);
  const hub = new SseHub({
    manager, serverStartId: '3c8e1f52-9d4a-4b07-8e6f-2a5d7c9b1e40', protocolVersion: PROTOCOL_VERSION,
    heartbeatMs: 0,
  });
  try {
    hub.start();
    const stream = new Sink();
    hub.openGlobal(stream);
    out.set('sessions-snapshot.coordination.json', stream.last('sessions-snapshot'));
    manager.emit('global', null, { type: 'session-changed', session: coordinator });
    out.set('session-changed.coordinator.json', stream.last('session-changed'));
    manager.emit('global', null, { type: 'session-changed', session: ready });
    out.set('session-changed.thread-ready.json', stream.last('session-changed'));
  } finally {
    hub.closeAll();
  }
}
