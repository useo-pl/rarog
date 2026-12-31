/**
 * The coordinator plugin of a pane the server found rather than started (after a server restart): the `--plugin-dir`
 * in the argv of the pane's own Claude Code process, read with herdr `pane.process_info` of the session's pane. That
 * process is the one foreground process of the pane whose pid the CLI process registry lists for the session's
 * conversation, and only a version directory right under the server's own copy root is accepted. The module answers
 * the plugin fact of such a session from memory and reports every change of it; it stores no registry entry, decides
 * no role, starts no session, and keeps nothing of argv but the one directory it compared.
 */
import path from 'node:path';
import type { SessionState } from '@rarog/shared';
import { assertAllowedArgs } from '../herdr/argv.ts';
import { isVersionName } from '../herdr/plugin-copy.ts';
import { GONE } from './coordinator-start.ts';
import { PaneProcesses } from './pane-process.ts';
import type { PaneProcessPort, PaneProcessReader, PaneProcessSession, PaneProcessesRead } from './pane-process.ts';

const PLUGIN_DIR_FLAG = '--plugin-dir';

/**
 * The plugin copy in one process's argv: the value of `--plugin-dir` equal to `<copyRoot>/<version>` with a copy name
 * as `<version>` (`isVersionName`). The arguments after the program must be ones the server itself builds for a
 * Claude Code start (`assertAllowedArgs`: its closed set of flags, each value in its own element), so the flag's text
 * inside a prompt, after `--` or as the value of another flag is no flag, and any argv the server would not write
 * gives none. A value with more segments, `.`, `..` or under another root is none. The directory need not exist.
 */
export function pluginDirInArgv(argv: readonly string[], copyRoot: string): string | null {
  const args = argv.slice(1);
  try {
    assertAllowedArgs(args);
  } catch {
    return null;
  }
  const at = args.indexOf(PLUGIN_DIR_FLAG);
  const value = at === -1 ? undefined : args[at + 1];
  const prefix = `${copyRoot}/`;
  if (value?.startsWith(prefix) !== true) return null;
  const version = value.slice(prefix.length);
  return isVersionName(version) ? path.join(copyRoot, version) : null;
}

/** What the recovery reads of a session (`Session`). */
export interface PluginRecoverySession extends PaneProcessSession {
  readonly id: string;
  readonly state: SessionState;
  /** `Session.pluginDir`; only `undefined` (a found pane) is recovered. */
  readonly pluginDir: string | null | undefined;
}

export interface PluginRecoveryConfig {
  /** `<dataDir>/plugins/coordinator` (`pluginCopyRoot`). */
  readonly copyRoot: string;
  readonly readProcesses: PaneProcessesRead;
  /** The session's plugin copy was found, lost or replaced by another: its role may have changed. */
  readonly changed: (sessionId: string) => void;
  /** Tests: the clock of the retry delay; by default `Date.now`. */
  readonly now?: () => number;
}

/** The plugin's fact of one argv: the copy; `null` = the process runs from none. */
export interface PluginFact {
  readonly pluginDir: string | null;
}

/** The plugin fact of found panes; one instance per manager, none in the demo. */
export class PluginRecovery {
  readonly #changed: (sessionId: string) => void;
  readonly #processes: PaneProcessReader<PluginRecoverySession, PluginFact>;
  /** The copy the session was last reported with; missing = none. */
  readonly #reported = new WeakMap<PluginRecoverySession, string>();

  /** `processes`: the reader shared with the other facts of the process; by default one of its own. */
  constructor(
    config: PluginRecoveryConfig, port: PaneProcessPort,
    processes: PaneProcessReader<PluginRecoverySession, PluginFact> = new PaneProcesses({
      readProcesses: config.readProcesses, now: config.now,
      factsOf: (argv) => ({ pluginDir: pluginDirInArgv(argv, config.copyRoot) }),
    }, port),
  ) {
    this.#changed = config.changed;
    this.#processes = processes;
    processes.onTaken((session) => { this.pluginDirOf(session); });
  }

  /**
   * The `--plugin-dir` of the session's process: the launch fact when the server started it, else the copy read from
   * the pane's own process; `null` = it runs from none, `undefined` = not known (no read yet, no registry reading of
   * the conversation, or a read that could not tell). A change of a found pane's copy is reported after this returns.
   */
  pluginDirOf(session: PluginRecoverySession): string | null | undefined {
    if (session.pluginDir !== undefined || GONE.has(session.state)) {
      // Started here, or the process is gone: the session's own state change already rebuilds its summary.
      this.#reported.delete(session);
      return session.pluginDir;
    }
    const dir = this.#processes.readingOf(session)?.facts.pluginDir;
    this.#report(session, dir);
    return dir;
  }

  /** After a reading of the CLI registry: reads start and lost copies are reported for sessions no summary asked. */
  sweep(sessions: Iterable<PluginRecoverySession>): void {
    for (const session of sessions) this.pluginDirOf(session);
  }

  /**
   * A copy found, lost or replaced goes to `changed` on a later microtask, never inside `pluginDirOf`: the report
   * rebuilds the summary, which asks `pluginDirOf` again. `null` and unknown are the same to the role.
   */
  #report(session: PluginRecoverySession, dir: string | null | undefined): void {
    const now = typeof dir === 'string' ? dir : undefined;
    if (this.#reported.get(session) === now) return;
    if (now === undefined) this.#reported.delete(session);
    else this.#reported.set(session, now);
    queueMicrotask(() => { this.#changed(session.id); });
  }
}
