/**
 * Opens a project for every session the server shows: at start for each session already loaded, then for each
 * summary of the global stream (`session-changed`, `sessions-snapshot`). The project of a session comes from the
 * three-state resolution of its directory (`projectIdOf`); a refused read and a session outside the work area
 * (`outOfScope`) open nothing. A state-only engine (Codex, agy) is always `outOfScope`, so its directory is checked
 * against the work area here instead (`opensProject`). It never closes a project: a project stays open after its last
 * session.
 */
import type { ServerEvent, SessionSummary } from '@rarog/shared';
import { isStateOnlyEngine } from '../herdr/engines.ts';
import type { ProjectResolver } from '../project-root.ts';
import { projectIdOf } from './key.ts';
import type { OpenProjectStore } from './store.ts';

/** What the observer reads of the session manager. */
export interface ObservedSessions {
  list(): SessionSummary[];
  onEvent(cb: (scope: 'global' | string, seq: number | null, ev: ServerEvent) => void): void;
}

export interface OpenProjectsObserverOptions {
  readonly store: Pick<OpenProjectStore, 'open'>;
  readonly resolver: ProjectResolver;
  readonly sessions: ObservedSessions;
  /** Whether a directory lies in the work area; asked only for a state-only engine, whose summary is always out of
   * scope. Without it such a session opens nothing. */
  readonly inWorkArea?: (cwd: string) => boolean;
}

/** The running observer; `settled` resolves when every resolution started so far has opened its project. */
export interface OpenProjectsObserver {
  settled(): Promise<void>;
}

/**
 * Whether a session opens its project: one in scope, or a state-only engine's session in the work area. A project
 * close reaches exactly the sessions this admits.
 */
export function opensProject(summary: SessionSummary, inWorkArea?: (cwd: string) => boolean): boolean {
  return summary.outOfScope !== true
    || (isStateOnlyEngine(summary.engine) && inWorkArea !== undefined && inWorkArea(summary.cwd));
}

/** Starts the observer: the sessions loaded now, then every summary of the global stream. */
export function observeOpenProjects(opts: OpenProjectsObserverOptions): OpenProjectsObserver {
  const { store, resolver, sessions, inWorkArea } = opts;
  /** Directory → its resolution in flight; a summary of the same directory meanwhile adds nothing. */
  const inFlight = new Map<string, Promise<void>>();

  const note = (summary: SessionSummary): void => {
    const { cwd } = summary;
    if (cwd === '' || inFlight.has(cwd) || !opensProject(summary, inWorkArea)) return;
    const done = resolver.resolve(cwd)
      .then((resolution) => {
        const project = projectIdOf(resolution, cwd);
        if (project !== null) store.open(project);
      })
      // A resolution that fails opens nothing; the next summary of the session asks again.
      .catch(() => undefined)
      .finally(() => { inFlight.delete(cwd); });
    inFlight.set(cwd, done);
  };

  for (const summary of sessions.list()) note(summary);
  sessions.onEvent((scope, _seq, event) => {
    if (scope !== 'global') return;
    if (event.type === 'session-changed') note(event.session);
    else if (event.type === 'sessions-snapshot') for (const summary of event.sessions) note(summary);
  });

  return {
    settled: async () => {
      while (inFlight.size > 0) await Promise.all([...inFlight.values()]);
    },
  };
}
