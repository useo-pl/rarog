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

/** One foreground process of a pane: its pid and its argv, one element per argument; `null` = herdr gave none. */
export interface PaneProcess {
  readonly pid: number;
  readonly argv: readonly string[] | null;
}

/** herdr `pane.process_info` of one pane (`readPaneProcessArgv` in `herdr/client.ts`); rejects on a herdr error. */
export type PaneProcessesRead = (paneId: string) => Promise<readonly PaneProcess[]>;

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
export interface PluginRecoverySession {
  readonly id: string;
  readonly state: SessionState;
  readonly engineSessionId: string | undefined;
  /** `Session.paneId`: the herdr pane the session was found in; the pid match proves its process. */
  readonly paneId: string | undefined;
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

/**
 * An inconclusive read of a pane (a herdr error, no argv, no or two matching processes) is asked again after this
 * delay, at the next registry reading or summary that asks; one hiccup of herdr does not cost the role for good.
 */
export const PLUGIN_RECOVERY_RETRY_MS = 30_000;

export interface PluginRecoveryPort {
  /** `CliRegistryState.cliPidsOf`: the live processes of a conversation; `null` = unknown or none. */
  readonly cliPids: (conversation: string) => readonly number[] | null;
}

/** What one read of the session's pane found: its process of the conversation and that process's copy. */
interface Reading {
  readonly paneId: string;
  readonly conversation: string;
  readonly pid: number;
  /** The copy; `null` = the process runs from none. */
  readonly dir: string | null;
}

/** The plugin fact of found panes; one instance per manager, none in the demo. */
export class PluginRecovery {
  readonly #config: PluginRecoveryConfig;
  readonly #port: PluginRecoveryPort;
  /** Keyed by the session object, so the memory ends with its card. */
  readonly #readings = new WeakMap<PluginRecoverySession, Reading>();
  /**
   * The pane, conversation and registry pids of the last read asked, and when the same ones may be asked again
   * (`Infinity` while the read runs or after a conclusive answer).
   */
  readonly #asked = new WeakMap<PluginRecoverySession, { readonly key: string; readonly retryAt: number }>();
  /** The copy the session was last reported with; missing = none. */
  readonly #reported = new WeakMap<PluginRecoverySession, string>();

  constructor(config: PluginRecoveryConfig, port: PluginRecoveryPort) {
    this.#config = config;
    this.#port = port;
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
    const dir = this.#answer(session);
    this.#report(session, dir);
    return dir;
  }

  /** After a reading of the CLI registry: reads start and lost copies are reported for sessions no summary asked. */
  sweep(sessions: Iterable<PluginRecoverySession>): void {
    for (const session of sessions) this.pluginDirOf(session);
  }

  /**
   * A reading holds while the registry lists its process, or cannot tell (`null`). A registry that lists the
   * conversation without that process drops it to unknown and asks the pane again; an incomplete registry may hide a
   * live process, so the answer is unknown, never `null` or another process's copy.
   */
  #answer(session: PluginRecoverySession): string | null | undefined {
    const { engineSessionId: conversation, paneId } = session;
    if (conversation === undefined || paneId === undefined) return undefined;
    const reading = this.#readings.get(session);
    const current = reading?.conversation === conversation && reading.paneId === paneId ? reading : undefined;
    const pids = this.#port.cliPids(conversation);
    if (pids === null) return current?.dir;
    if (current !== undefined && pids.includes(current.pid)) return current.dir;
    this.#readings.delete(session);
    this.#read(session, paneId, conversation, pids);
    return undefined;
  }

  /**
   * One `pane.process_info` per pane, conversation and set of registry pids. The answer counts only when exactly one
   * foreground process of the pane is a listed process of the conversation and herdr gives its argv; anything else,
   * a herdr error included, stays unknown and is asked again after {@link PLUGIN_RECOVERY_RETRY_MS}, or at once when
   * the registry lists another set of processes.
   */
  #read(session: PluginRecoverySession, paneId: string, conversation: string, pids: readonly number[]): void {
    const key = [paneId, conversation, ...[...pids].sort((a, b) => a - b)].join(' ');
    const now = this.#config.now ?? Date.now;
    const asked = this.#asked.get(session);
    if (asked?.key === key && now() < asked.retryAt) return;
    const ask = { key, retryAt: Infinity };
    this.#asked.set(session, ask);
    void Promise.resolve()
      .then(() => this.#config.readProcesses(paneId))
      .catch((): null => null)
      .then((processes) => {
        if (this.#asked.get(session) !== ask) return;
        const own = (processes ?? []).filter((proc) => pids.includes(proc.pid));
        const [proc] = own;
        if (own.length !== 1 || proc === undefined || proc.argv === null) {
          this.#asked.set(session, { key, retryAt: now() + PLUGIN_RECOVERY_RETRY_MS });
          return;
        }
        this.#readings.set(session, {
          paneId, conversation, pid: proc.pid, dir: pluginDirInArgv(proc.argv, this.#config.copyRoot),
        });
        this.pluginDirOf(session);
      });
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
    queueMicrotask(() => { this.#config.changed(session.id); });
  }
}
