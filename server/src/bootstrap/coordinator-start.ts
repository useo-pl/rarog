/**
 * Server start: the coordinator registry opened once, the plugin fact the coordination overlay asks, the coordinator
 * decision the session manager takes at every start (`sessions/coordinator-start.ts`) and the plugin of panes found
 * after a server start (`sessions/plugin-recovery.ts`). The overlay and the decision share the one registry, so the
 * role a start confirms is the role a summary shows. The demo gets none.
 */
import type { RarogConfig } from '../config.ts';
import { openCoordinatorRegistry, type CoordinatorRegistry } from '../coordination/registry.ts';
import type { SessionCoordination } from '../coordination/summary.ts';
import { ensurePluginCopy, pluginCopyRoot } from '../herdr/plugin-copy.ts';
import { CoordinatorStart } from '../sessions/coordinator-start.ts';
import type { ManagerApi } from '../sessions/manager-api.ts';
import type { PaneProcessesRead } from '../sessions/pane-process.ts';
import type { PluginRecoveryConfig } from '../sessions/plugin-recovery.ts';

/** The registry of this start, or `null` in the demo. */
export function openCoordinators(
  config: Pick<RarogConfig, 'demo' | 'dataDir'>, log: (line: string) => void,
): CoordinatorRegistry | null {
  return config.demo ? null : openCoordinatorRegistry({ dataDir: config.dataDir, log });
}

/**
 * Whether a session's process runs with the coordinator plugin: a fact the server produced when it started the
 * process, or read from the argv of the pane's own process for a pane it found (`ManagerApi.pluginDirOf`), never a
 * client's word. The manager exists after the overlay, so it is read late; before it exists no session has the plugin.
 */
export function pluginFact(manager: () => Pick<ManagerApi, 'pluginDirOf'> | null): (sessionId: string) => boolean {
  return (sessionId) => manager()?.pluginDirOf(sessionId) != null;
}

export interface CoordinatorStartDeps {
  readonly registry: CoordinatorRegistry;
  readonly coordination: Pick<SessionCoordination, 'conversationChanged'>;
  readonly log: (line: string) => void;
  /** Tests: the root with `package.json` and `plugin/rarog/`; by default this installation. */
  readonly installRoot?: string;
}

/** The decision the manager gets in its configuration: plugin copies in the data directory, roles in the registry. */
export function createCoordinatorStart(config: Pick<RarogConfig, 'dataDir'>, deps: CoordinatorStartDeps):
CoordinatorStart {
  return new CoordinatorStart({
    registry: deps.registry,
    pluginCopy: (inUse) => ensurePluginCopy({
      dataDir: config.dataDir, inUse, ...(deps.installRoot === undefined ? {} : { installRoot: deps.installRoot }),
    }),
    // A confirmed role reaches the summaries the same way as a new conversation in a pane.
    roleChanged: (sessionId) => { deps.coordination.conversationChanged(sessionId); },
    log: deps.log,
  });
}

/**
 * The plugin of panes found rather than started: copies under this data directory only, herdr `pane.process_info` of
 * the pane for the argv (`readPaneProcessArgv`), and a recovered or lost plugin reaches the summaries the same way as
 * a confirmed role.
 */
export function pluginRecoveryConfig(
  config: Pick<RarogConfig, 'dataDir'>,
  deps: Pick<CoordinatorStartDeps, 'coordination'> & { readonly readProcesses: PaneProcessesRead },
): PluginRecoveryConfig {
  return {
    copyRoot: pluginCopyRoot(config.dataDir),
    readProcesses: deps.readProcesses,
    changed: (sessionId) => { deps.coordination.conversationChanged(sessionId); },
  };
}
