/**
 * The open projects on the global stream (`SseHub` with `openProjects`): `open-projects` right after
 * `sessions-snapshot`, also empty, a live frame on every change of the list and none for a change that keeps it, a
 * project with no session in `notesCwds` and a `notes` bit for a project new to the streams. A hub without the open
 * projects sends no frame.
 */
import type { ServerEvent } from '@rarog/shared';
import { PROTOCOL_VERSION, parseServerEvent } from '@rarog/shared';
import { describe, expect, it } from 'vitest';
import { openProjectStore } from '../src/projects/store.ts';
import { SseHub, type SseResponse } from '../src/sse.ts';
import { FakeManager, makeSummary } from './fake-manager.ts';

const ROOT = '/Users/demo/Projects';

/** One stream: what the hub wrote, read back as frames. */
class Sink implements SseResponse {
  readonly chunks: string[] = [];
  writeHead(): unknown { return this; }
  write(chunk: string): boolean { this.chunks.push(chunk); return true; }
  end(): unknown { return this; }
  on(): unknown { return this; }

  frames(): { id: boolean; event: ServerEvent }[] {
    return this.chunks.join('').split('\n\n').filter((raw) => raw.includes('data: ')).map((raw) => {
      const event = parseServerEvent(/^data: (.*)$/m.exec(raw)?.[1] ?? '');
      if (event === null) throw new Error(`unreadable frame: ${raw}`);
      return { id: /^id: /m.test(raw), event };
    });
  }

  types(): string[] {
    return this.frames().map((frame) => frame.event.type);
  }
}

function hubWith(opts: { projects?: boolean; notes?: (cwds: readonly string[]) => readonly string[] } = {}) {
  const store = openProjectStore({ log: () => undefined, seed: [{ identity: `${ROOT}/harbor`, key: `${ROOT}/harbor` }] });
  const hub = new SseHub({
    manager: new FakeManager([makeSummary({ id: 's1', cwd: `${ROOT}/quill` })]), serverStartId: 'start-1',
    protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0,
    ...(opts.projects === false ? {} : { openProjects: store }),
    ...(opts.notes === undefined ? {} : { notesFor: opts.notes }),
  });
  hub.start();
  return { hub, store };
}

describe('open-projects on the global stream', () => {
  it('a global stream opens with hello, sessions-snapshot, then open-projects with the full list', () => {
    const { hub } = hubWith();
    const res = new Sink();
    hub.openGlobal(res);
    expect(res.types()).toEqual(['hello', 'sessions-snapshot', 'open-projects']);
    expect(res.frames()[2]).toEqual({ id: false, event: { type: 'open-projects', projects: [{ key: `${ROOT}/harbor` }] } });
  });

  it('an empty list goes too, so a reconnect clears projects the app kept', () => {
    const store = openProjectStore({ log: () => undefined });
    const hub = new SseHub({
      manager: new FakeManager([]), serverStartId: 'start-1', protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0,
      openProjects: store,
    });
    hub.start();
    const res = new Sink();
    hub.openGlobal(res);
    expect(res.frames().at(-1)?.event).toEqual({ type: 'open-projects', projects: [] });
  });

  it('a change of the list goes to every global stream without `id:`, a change that keeps it sends nothing', () => {
    const { hub, store } = hubWith();
    const first = new Sink();
    const second = new Sink();
    const session = new Sink();
    hub.openGlobal(first);
    hub.openGlobal(second);
    hub.openSession('s1', session, null);
    store.open({ identity: `${ROOT}/atlas`, key: `${ROOT}/atlas` });
    store.setClosing(`${ROOT}/atlas`, false);
    for (const res of [first, second]) {
      const frames = res.frames().filter((frame) => frame.event.type === 'open-projects');
      expect(frames.map((frame) => frame.event)).toEqual([
        { type: 'open-projects', projects: [{ key: `${ROOT}/harbor` }] },
        { type: 'open-projects', projects: [{ key: `${ROOT}/atlas` }, { key: `${ROOT}/harbor` }] },
      ]);
      expect(frames.every((frame) => !frame.id)).toBe(true);
    }
    expect(session.types()).not.toContain('open-projects');
  });

  it('`notesCwds` covers an open project without sessions, and a new project gets its `notes` bit', () => {
    const noted = new Set([`${ROOT}/harbor`, `${ROOT}/atlas`]);
    const { hub, store } = hubWith({ notes: (cwds) => cwds.filter((cwd) => noted.has(cwd)) });
    const res = new Sink();
    hub.openGlobal(res);
    const snapshot = res.frames()[1]?.event;
    expect(snapshot?.type === 'sessions-snapshot' ? snapshot.notesCwds : null).toEqual([`${ROOT}/harbor`]);
    store.open({ identity: `${ROOT}/atlas`, key: `${ROOT}/atlas` });
    expect(res.types().slice(-2)).toEqual(['open-projects', 'notes']);
    expect(res.frames().at(-1)?.event).toEqual({ type: 'notes', cwd: `${ROOT}/atlas`, empty: false });
  });

  it('a hub without the open projects sends no open-projects frame', () => {
    const { hub } = hubWith({ projects: false });
    const res = new Sink();
    hub.openGlobal(res);
    expect(res.types()).toEqual(['hello', 'sessions-snapshot']);
  });
});
