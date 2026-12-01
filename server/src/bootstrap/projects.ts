/**
 * Server start: the open projects (`projects/`). Outside the demo the store reads `open-projects.json` from the data
 * directory and the project of a session directory comes from the coordination overlay's reads (`resolveProject`).
 * The demo keeps the list in memory and takes the project of a session
 * from the fixed fields of its seeds, with no disk. The observer opens a project for every session loaded and every
 * summary after; call it once the manager is ready, before the SSE hub starts. The project closer
 * (`createProjectCloserFor`) uses the same store, observer and resolution.
 */
import { homedir } from 'node:os';
import path from 'node:path';
import type { RarogConfig } from '../config.ts';
import { inWorkAreaOnDisk } from '../config/work-area.ts';
import type { ProjectResolution, ProjectResolver } from '../project-root.ts';
import type { HerdrSupervisor } from '../herdr/types.ts';
import { type ProjectCloser, createProjectCloser } from '../projects/close.ts';
import { observeOpenProjects, type ObservedSessions, type OpenProjectsObserver } from '../projects/observer.ts';
import { type OpenProjectStore, openProjectStore } from '../projects/store.ts';
import type { SessionCoordination } from '../coordination/summary.ts';
import type { ManagerApi } from '../sessions/manager-api.ts';
import type { TermFeature } from '../term/index.ts';

export interface OpenProjectsDeps {
  readonly sessions: ObservedSessions;
  /** The coordination overlay outside the demo; `null` in the demo. */
  readonly coordination: Pick<SessionCoordination, 'resolveProject'> | null;
  readonly log: (line: string) => void;
  /** Home for the work-area check; the process home when absent. */
  readonly home?: string;
}

/** The open projects of this start, their observer, and the resolution and work-area test they use. */
export interface OpenProjectsAssembly {
  readonly store: OpenProjectStore;
  readonly observer: OpenProjectsObserver;
  readonly resolver: ProjectResolver;
  readonly inWorkArea: (cwd: string) => boolean;
}

/** The demo resolution: a session's `projectRoot` from its seed, else the directory itself; no disk. */
function demoResolver(sessions: ObservedSessions): ProjectResolver {
  return {
    resolve: (cwd): Promise<ProjectResolution> => {
      const root = sessions.list().find((summary) => summary.cwd === cwd && summary.projectRoot !== undefined)
        ?.projectRoot;
      return Promise.resolve(root === undefined
        ? { kind: 'none', real: path.resolve(cwd) }
        : { kind: 'root', root });
    },
  };
}

export function createOpenProjects(
  config: Pick<RarogConfig, 'demo' | 'dataDir' | 'herdrRoots'>, deps: OpenProjectsDeps,
): OpenProjectsAssembly {
  const { coordination } = deps;
  let store: OpenProjectStore;
  let resolver: ProjectResolver;
  if (config.demo || coordination === null) {
    store = openProjectStore({ log: deps.log });
    resolver = demoResolver(deps.sessions);
  } else {
    store = openProjectStore({ dataDir: config.dataDir, log: deps.log });
    resolver = { resolve: (cwd) => coordination.resolveProject(cwd) };
  }
  const home = deps.home ?? homedir();
  // The same work-area rule as a pane's scope in the supervisor, for the state-only engines it marks out of scope.
  const inWorkArea = (cwd: string): boolean => inWorkAreaOnDisk(cwd, config.herdrRoots, home, undefined, { gate: 'ignore' });
  return {
    store, resolver, inWorkArea, observer: observeOpenProjects({ store, resolver, sessions: deps.sessions, inWorkArea }),
  };
}

/** What the project closer takes from the rest of the start. */
export interface ProjectCloserDeps {
  readonly manager: Pick<ManagerApi, 'list' | 'close' | 'isRestarting' | 'herdrKeyOf'>;
  /** The supervisor, or the demo's mock; `null` without a herdr integration. */
  readonly supervisor: Pick<HerdrSupervisor, 'status' | 'closeForProject'> | null;
  /** The terminal feature; `null` without one (`RAROG_TERM=0`, the demo). */
  readonly term: Pick<TermFeature, 'list' | 'closeAndWait' | 'adoptedWithin'> | null;
  readonly log: (line: string) => void;
}

/**
 * Close Project over this start's open projects (`projects/close.ts`). Call it once the terminal feature is loaded.
 * The demo skips the herdr killswitch refusals: its panes are the supervisor mock's, which no switch guards.
 */
export function createProjectCloserFor(
  config: Pick<RarogConfig, 'demo' | 'herdrSend' | 'herdrLaunch'>, projects: OpenProjectsAssembly,
  deps: ProjectCloserDeps,
): ProjectCloser {
  const { manager, term } = deps;
  return createProjectCloser({
    store: projects.store,
    observer: projects.observer,
    resolver: projects.resolver,
    inWorkArea: projects.inWorkArea,
    sessions: {
      list: () => manager.list(),
      close: async (id, opts) => { await manager.close(id, opts); },
      isRestarting: (id) => manager.isRestarting?.(id) ?? false,
      herdrKeyOf: (id) => manager.herdrKeyOf?.(id),
    },
    supervisor: deps.supervisor,
    terminals: term === null ? null : {
      list: () => term.list(),
      closeAndWait: async (id) => await term.closeAndWait(id),
      adoptedWithin: async (ms) => await term.adoptedWithin(ms),
    },
    killswitches: config.demo ? null : { send: config.herdrSend, launch: config.herdrLaunch },
    log: deps.log,
  });
}
