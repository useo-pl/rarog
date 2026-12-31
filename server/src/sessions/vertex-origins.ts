/**
 * Whether a conversation took content over from a Vertex one: from the conversation it goes on from, the one before
 * that, and so on. After a compaction the new file may hold only a summary, and a fork has no file before its first
 * prompt, so the Vertex answer stands only in a file before.
 *
 * {@link VertexOrigins.fromVertex} answers from memory, {@link VertexOrigins.read} reads. One memory serves every
 * session: a file is read to its end once, and opened again only when its size changed. It is kept to the end of the
 * server, a small cursor per file.
 */
import { VertexTranscript } from '../herdr/vertex-transcript.ts';
import type { VertexMarkers } from './vertex-store.ts';

export interface VertexOriginsConfig {
  readonly markers: VertexMarkers;
  /** Marks a conversation as from Vertex; never throws. */
  readonly mark: (conversation: string) => void;
  /** Root of the Claude Code store; by default `~/.claude/projects`. */
  readonly storeRoot?: string | undefined;
}

export class VertexOrigins {
  readonly #config: VertexOriginsConfig;
  readonly #files = new Map<string, VertexTranscript>();

  constructor(config: VertexOriginsConfig) {
    this.#config = config;
  }

  /**
   * Whether a conversation before `conversation` is from Vertex; every one between the two is marked then. `parents`:
   * the ones it goes on from itself. `undefined` = a file before is not read to its end yet or cannot be read; one
   * that is gone holds nothing.
   */
  fromVertex(conversation: string, parents: Iterable<string>): boolean | undefined {
    const namedBy = new Map<string, string>();
    let answer: false | undefined = false;
    for (const before of this.#before(conversation, parents, namedBy)) {
      const file = this.#files.get(before);
      const marked = this.#config.markers.has(before);
      if (marked === true || file?.vertex === true) {
        for (let at: string | undefined = before; at !== undefined && at !== conversation; at = namedBy.get(at)) {
          this.#config.mark(at);
        }
        return true;
      }
      if (marked === undefined || file === undefined || !(file.complete || file.missing)) answer = undefined;
    }
    return answer;
  }

  /**
   * Reads the files before `conversation` with `read`, up to the first one from Vertex. `cwd`: where the files are
   * looked for first.
   */
  async read(
    conversation: string, parents: Iterable<string>, cwd: string, read: (file: VertexTranscript) => Promise<void>,
  ): Promise<void> {
    const { markers, storeRoot: root } = this.#config;
    for (const before of this.#before(conversation, parents, new Map())) {
      if (markers.has(before) === true) return;
      const file = this.#files.get(before)
        ?? new VertexTranscript({ root, cwd, conversation: before, skipUnchanged: true });
      this.#files.set(before, file);
      await read(file);
      if (file.vertex) return;
    }
  }

  /**
   * The conversations before `conversation` as far as the files read so far name them, the nearest first. Each comes
   * once, so a cycle ends, and `conversation` itself never: a compaction names the file it stands in. `namedBy` takes
   * the conversation that goes on from each.
   */
  *#before(conversation: string, parents: Iterable<string>, namedBy: Map<string, string>): Generator<string> {
    const name = (ids: Iterable<string>, by: string): void => {
      for (const id of ids) if (id !== conversation && !namedBy.has(id)) namedBy.set(id, by);
    };
    name(parents, conversation);
    // A map also iterates over the keys added on the way.
    for (const before of namedBy.keys()) {
      yield before;
      name(this.#files.get(before)?.forkedFrom ?? [], before);
    }
  }
}
