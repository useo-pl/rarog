/**
 * What the session manager knows about the process of a session from its argv: the coordinator plugin of a found pane
 * (`plugin-recovery.ts`) and Vertex (`vertex.ts`). Both come from one read of the pane's process (`pane-process.ts`),
 * and each exists only with its configuration: a server without Vertex reads the same panes as one that never heard
 * of it.
 */
import type { SessionSummary } from '@rarog/shared';
import { PaneProcesses } from './pane-process.ts';
import type { PaneProcessPort } from './pane-process.ts';
import { PluginRecovery, pluginDirInArgv } from './plugin-recovery.ts';
import type { PluginFact, PluginRecoveryConfig, PluginRecoverySession } from './plugin-recovery.ts';
import { VertexSessions, vertexProcessFact } from './vertex.ts';
import type { VertexConfig, VertexFacts, VertexProcessFact, VertexSession } from './vertex.ts';

export interface ProcessFactsConfig {
  /** The plugin of panes found rather than started (`bootstrap/coordinator-start.ts`); missing = never recovered. */
  readonly pluginRecovery?: PluginRecoveryConfig;
  /** Vertex conversations (`bootstrap/vertex.ts`); missing = the protection is off: nothing is read or marked. */
  readonly vertex?: VertexConfig;
}

export type ProcessFactsSession = PluginRecoverySession & VertexSession;

export interface ProcessFactsPort extends PaneProcessPort {
  /** The Vertex facts of a session are other than the devices were told: its summary goes out again. */
  readonly vertexChanged: (sessionId: string) => void;
}

/** The Vertex fields of a summary. */
type VertexFields = Pick<SessionSummary, 'vertex' | 'vertexProcess'>;

export class ProcessFacts {
  readonly #plugin: PluginRecovery | null;
  readonly #vertex: VertexSessions | null;
  readonly #vertexChanged: ProcessFactsPort['vertexChanged'];
  /** The Vertex fields of the last summary sent of a session; missing = none was sent, so no fact was told. */
  readonly #told = new WeakMap<ProcessFactsSession, VertexFields>();

  constructor(config: ProcessFactsConfig, port: ProcessFactsPort) {
    this.#vertexChanged = port.vertexChanged;
    const { pluginRecovery, vertex } = config;
    if (vertex === undefined) {
      this.#vertex = null;
      this.#plugin = pluginRecovery === undefined ? null : new PluginRecovery(pluginRecovery, port);
      return;
    }
    const processes = new PaneProcesses<ProcessFactsSession, PluginFact & VertexProcessFact>({
      readProcesses: vertex.readProcesses,
      now: vertex.now,
      factsOf: async (argv) => ({
        pluginDir: pluginRecovery === undefined ? null : pluginDirInArgv(argv, pluginRecovery.copyRoot),
        ...await vertexProcessFact(argv, vertex),
      }),
    }, port);
    this.#vertex = new VertexSessions(vertex, port, processes);
    // After the listener of `VertexSessions`, which marks the conversation first.
    processes.onTaken((session) => { this.#tellVertex(session); });
    this.#plugin = pluginRecovery === undefined ? null : new PluginRecovery(pluginRecovery, port, processes);
  }

  /** `Session.pluginDir`, or for a found pane the copy its live process runs from (`plugin-recovery.ts`). */
  pluginDirOf(session: ProcessFactsSession): string | null | undefined {
    return this.#plugin === null ? session.pluginDir : this.#plugin.pluginDirOf(session);
  }

  /** The Vertex facts of the session; `null` = the protection is off. */
  vertexOf(session: ProcessFactsSession): VertexFacts | null {
    return this.#vertex?.factsOf(session) ?? null;
  }

  /** The server starts the process of the session on Vertex; `at`: right before that ({@link VertexSessions.started}). */
  startedOnVertex(session: ProcessFactsSession, at: number): void {
    this.#vertex?.started(session, at);
  }

  /** herdr came back and shows the pane of the session again, perhaps with another process. */
  reattached(session: ProcessFactsSession): void {
    this.#vertex?.reattached(session);
  }

  /** Whether the Vertex protection is on; off = every session has `null` facts. */
  get vertexProtection(): boolean {
    return this.#vertex !== null;
  }

  /** The Vertex facts after everything a read can add now ({@link VertexSessions.settle}); `null` as above. */
  async settleVertex(session: ProcessFactsSession): Promise<VertexFacts | null> {
    return this.#vertex === null ? null : this.#vertex.settle(session);
  }

  /** Whether a conversation is from Vertex by its id alone ({@link VertexSessions.ofConversation}); `null` as above. */
  async vertexConversation(conversation: string, cwd: string): Promise<boolean | undefined | null> {
    return this.#vertex === null ? null : this.#vertex.ofConversation(conversation, cwd);
  }

  /** Puts the Vertex facts on a summary; a fact not known yet, or the protection off, leaves its field out. */
  overlay(summary: SessionSummary, session: ProcessFactsSession): void {
    const facts = this.vertexOf(session);
    if (facts?.vertex !== undefined) summary.vertex = facts.vertex;
    if (facts?.vertexProcess !== undefined) summary.vertexProcess = facts.vertexProcess;
  }

  /** `summary` goes out to every device, whatever it was sent for. */
  sent(summary: SessionSummary, session: ProcessFactsSession): void {
    if (this.#vertex === null) return;
    this.#told.set(session, { vertex: summary.vertex, vertexProcess: summary.vertexProcess });
  }

  /** After a reading of the CLI registry. */
  sweep(sessions: Iterable<ProcessFactsSession>): void {
    const all = [...sessions];
    this.#plugin?.sweep(all);
    this.#vertex?.sweep(all);
    for (const session of all) this.#tellVertex(session);
  }

  /** Reports a session whose Vertex facts differ from the last summary sent; the same facts report nothing. */
  #tellVertex(session: ProcessFactsSession): void {
    const facts = this.vertexOf(session);
    if (facts === null) return;
    const told = this.#told.get(session);
    if (facts.vertex === told?.vertex && facts.vertexProcess === told?.vertexProcess) return;
    this.#vertexChanged(session.id);
  }
}
