/**
 * The assembly of the open projects (`bootstrap/projects.ts`): outside the demo a Codex session opens its project
 * only when its directory is in the herdr roots, and the project closer refuses on a herdr killswitch outside the
 * demo only.
 */
import { mkdirSync, mkdtempSync, realpathSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import type { ServerEvent, SessionSummary } from '@rarog/shared';
import { PROJECT_CLOSE_LAUNCH_OFF_ERROR, PROJECT_CLOSE_SEND_OFF_ERROR } from '@rarog/shared/rest';
import { createOpenProjects, createProjectCloserFor } from '../src/bootstrap/projects.ts';
import type { SessionCoordination } from '../src/coordination/summary.ts';
import { ProjectRoots } from '../src/project-root.ts';
import type { ObservedSessions } from '../src/projects/observer.ts';

/** The manager's side: no session loaded, a global stream the test feeds. */
class Sessions implements ObservedSessions {
  readonly #listeners: ((scope: string, seq: number | null, ev: ServerEvent) => void)[] = [];
  list(): SessionSummary[] { return []; }
  onEvent(cb: (scope: string, seq: number | null, ev: ServerEvent) => void): void { this.#listeners.push(cb); }
  changed(session: SessionSummary): void {
    for (const cb of this.#listeners) cb('global', null, { type: 'session-changed', session } as ServerEvent);
  }
}

describe('open projects assembly', () => {
  it('outside the demo a Codex session opens its project only inside the herdr roots', async () => {
    const base = realpathSync(mkdtempSync(join(tmpdir(), 'bprj-')));
    const area = join(base, 'area');
    const inside = join(area, 'quill');
    const outside = join(base, 'elsewhere');
    for (const dir of [inside, outside]) mkdirSync(dir, { recursive: true });
    const roots = new ProjectRoots({ roots: [area], home: base, changed: () => undefined });
    const coordination = { resolveProject: (cwd: string) => roots.resolve(cwd) } as unknown as SessionCoordination;
    const sessions = new Sessions();
    const { store, observer } = createOpenProjects(
      { demo: false, dataDir: join(base, 'data'), herdrRoots: [area] },
      { sessions, coordination, log: () => undefined, home: base },
    );
    sessions.changed({ id: 's1', cwd: outside, engine: 'codex', outOfScope: true } as SessionSummary);
    await observer.settled();
    expect(store.list()).toEqual([]);
    sessions.changed({ id: 's2', cwd: inside, engine: 'codex', outOfScope: true } as SessionSummary);
    await observer.settled();
    expect(store.list()).toEqual([{ key: inside }]);
  });

  it.each([
    [{ demo: false, herdrSend: true, herdrLaunch: false }, PROJECT_CLOSE_LAUNCH_OFF_ERROR],
    [{ demo: false, herdrSend: false, herdrLaunch: true }, PROJECT_CLOSE_SEND_OFF_ERROR],
    [{ demo: true, herdrSend: true, herdrLaunch: false }, null],
  ])('the project closer with %o refuses with %s', async (switches, refusal) => {
    const base = realpathSync(mkdtempSync(join(tmpdir(), 'bprj-')));
    const sessions = new Sessions();
    const projects = createOpenProjects(
      { demo: switches.demo, dataDir: join(base, 'data'), herdrRoots: [base] },
      { sessions, coordination: null, log: () => undefined, home: base },
    );
    const closer = createProjectCloserFor(switches, projects, {
      manager: { list: () => [], close: () => Promise.resolve() },
      supervisor: { status: () => ({ available: true, readOnly: false, agentCount: 0, canLaunch: true }) },
      term: null,
      log: () => undefined,
    });
    const outcome = await closer.close(join(base, 'quill'));
    expect(outcome.ok ? null : outcome.error).toBe(refusal);
  });
});
