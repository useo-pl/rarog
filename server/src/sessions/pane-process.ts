/**
 * What the process of a session's pane runs, read once from its argv with herdr `pane.process_info` and shared by
 * everything that asks: the coordinator plugin of a found pane (`plugin-recovery.ts`) and Vertex (`vertex.ts`).
 *
 * The argv holds prompts and paths, so it stays in this module: `factsOf` turns it into the answers right after the
 * read and only those are kept. The process of a session is the one foreground process of its pane whose pid the CLI
 * process registry lists for the session's conversation.
 */

/** One live process of a conversation, as the CLI process registry lists it. */
export interface CliProcess {
  readonly pid: number;
  /** Start of the process, epoch ms; missing when the registry gives none. */
  readonly startedAt?: number | undefined;
}

/** One run of a process: the system gives the pid of an ended one to another. */
export const instanceOf = ({ pid, startedAt }: CliProcess): string => `${String(pid)}@${String(startedAt)}`;

/** One foreground process of a pane: its pid and its argv, one element per argument; `null` = herdr gave none. */
export interface PaneProcess {
  readonly pid: number;
  readonly argv: readonly string[] | null;
}

/** herdr `pane.process_info` of one pane (`readPaneProcessArgv` in `herdr/client.ts`); rejects on a herdr error. */
export type PaneProcessesRead = (paneId: string) => Promise<readonly PaneProcess[]>;

/** What the reader needs of a session (`Session`). */
export interface PaneProcessSession {
  readonly engineSessionId: string | undefined;
  /** `Session.paneId`: the herdr pane the session runs in; the pid match proves its process. */
  readonly paneId: string | undefined;
}

/** The facts of the session's process, and which run of it they are of. */
export interface ProcessReading<F> extends CliProcess {
  readonly facts: F;
}

export interface PaneProcessConfig<F> {
  readonly readProcesses: PaneProcessesRead;
  /** The answers of one argv; a rejection counts as an inconclusive read. */
  readonly factsOf: (argv: readonly string[]) => F | Promise<F>;
  /** Tests: the clock of the retry delay; by default `Date.now`. */
  readonly now?: (() => number) | undefined;
}

export interface PaneProcessPort {
  /** `CliRegistryState.cliProcessesOf`: the live processes of a conversation; `null` = unknown or none. */
  readonly cliProcesses: (conversation: string) => readonly CliProcess[] | null;
}

/** The part of {@link PaneProcesses} a consumer of some of its facts takes. */
export interface PaneProcessReader<S extends PaneProcessSession, F> {
  readingOf(session: S): ProcessReading<F> | undefined;
  onTaken(listener: (session: S) => void): void;
  settled(session: S): Promise<void>;
  forget(session: S): void;
}

/**
 * An inconclusive read of a pane (a herdr error, no argv, no or two matching processes) is asked again after this
 * delay, at the next question; one hiccup of herdr does not cost the answer for good.
 */
export const PANE_PROCESS_RETRY_MS = 30_000;

interface Held<F> {
  readonly paneId: string;
  readonly conversation: string;
  readonly reading: ProcessReading<F>;
}

export class PaneProcesses<S extends PaneProcessSession, F> implements PaneProcessReader<S, F> {
  readonly #config: PaneProcessConfig<F>;
  readonly #port: PaneProcessPort;
  readonly #listeners: ((session: S) => void)[] = [];
  /** Keyed by the session object, so the memory ends with its card. */
  readonly #readings = new WeakMap<S, Held<F>>();
  /**
   * The pane, conversation and registry processes of the last read asked, and when the same ones may be asked again
   * (`Infinity` while the read runs or after a conclusive answer).
   */
  readonly #asked = new WeakMap<S, { readonly key: string; readonly retryAt: number }>();
  /** The read of a session in flight or the last one that ended. */
  readonly #running = new WeakMap<S, Promise<void>>();

  constructor(config: PaneProcessConfig<F>, port: PaneProcessPort) {
    this.#config = config;
    this.#port = port;
  }

  /** `listener` runs after every conclusive read of a session's process. */
  onTaken(listener: (session: S) => void): void {
    this.#listeners.push(listener);
  }

  /**
   * The facts of the session's process; `undefined` = not known, and a read starts when it may tell more. The caller
   * asks only about a session whose process is alive.
   *
   * A reading holds while the registry lists its process, or cannot tell (`null`). A registry that lists the
   * conversation without that process, or its pid with another start, drops it to unknown and asks the pane again; an
   * incomplete registry may hide a live process, so the answer is unknown, never another process's facts.
   */
  readingOf(session: S): ProcessReading<F> | undefined {
    const { engineSessionId: conversation, paneId } = session;
    if (conversation === undefined || paneId === undefined) return undefined;
    const held = this.#readings.get(session);
    const current = held?.conversation === conversation && held.paneId === paneId ? held.reading : undefined;
    const listed = this.#port.cliProcesses(conversation);
    if (listed === null) return current;
    if (current !== undefined && listed.some((proc) => instanceOf(proc) === instanceOf(current))) return current;
    this.#readings.delete(session);
    this.#read(session, paneId, conversation, listed);
    return undefined;
  }

  /**
   * The pane may hold another process than the registry lists, which knows the one of its last reading: the reading and
   * a read under way count no more, and the next question asks the pane.
   */
  forget(session: S): void {
    this.#readings.delete(session);
    this.#asked.delete(session);
  }

  /** Resolves when the read of the session's process that runs now, if any, has ended. */
  async settled(session: S): Promise<void> {
    await this.#running.get(session);
  }

  /**
   * One `pane.process_info` per pane, conversation and set of registry processes. The answer counts only when exactly
   * one foreground process of the pane is a listed process of the conversation and herdr gives its argv; anything
   * else, a herdr error included, stays unknown and is asked again after {@link PANE_PROCESS_RETRY_MS}, or at once
   * when the registry lists another set of processes.
   */
  #read(session: S, paneId: string, conversation: string, listed: readonly CliProcess[]): void {
    const key = [paneId, conversation, ...listed.map(instanceOf).sort()].join(' ');
    const now = this.#config.now ?? Date.now;
    const asked = this.#asked.get(session);
    if (asked?.key === key && now() < asked.retryAt) return;
    const ask = { key, retryAt: Infinity };
    this.#asked.set(session, ask);
    // The read starts after this returns: the question often comes from the middle of a summary.
    const read = Promise.resolve().then(() => this.#factsOfPane(paneId, listed)).catch((): null => null);
    this.#running.set(session, read.then((reading) => {
      if (this.#asked.get(session) !== ask) return;
      if (reading === null) {
        this.#asked.set(session, { key, retryAt: now() + PANE_PROCESS_RETRY_MS });
        return;
      }
      this.#readings.set(session, { paneId, conversation, reading });
      for (const listener of this.#listeners) listener(session);
    }));
  }

  async #factsOfPane(paneId: string, listed: readonly CliProcess[]): Promise<ProcessReading<F> | null> {
    const own = (await this.#config.readProcesses(paneId)).filter(({ pid }) => listed.some((one) => one.pid === pid));
    const [proc] = own;
    if (own.length !== 1 || proc === undefined || proc.argv === null) return null;
    const startedAt = listed.find((one) => one.pid === proc.pid)?.startedAt;
    return { pid: proc.pid, startedAt, facts: await this.#config.factsOf(proc.argv) };
  }
}
