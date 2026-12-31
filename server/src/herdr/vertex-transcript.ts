/**
 * What one conversation file says about Vertex: whether a Vertex answer stands in it, when the newest answer from
 * elsewhere came, and which conversation it was forked from. A copied entry names its conversation in `forkedFrom`;
 * the file of `--fork-session` has none and names it in one `derived-from` entry (seen in the files of CLI 2.1.337).
 * The file is read once from its start and then by what was appended (`background/incremental-read.ts`).
 *
 * "No Vertex answer" is worth something only when {@link VertexTranscript.complete}: the last read reached the end of
 * the file, no line was skipped as too long, and no unfinished line stands at the end. A missing file is told apart
 * from one that could not be read.
 */
import { readdir, stat } from 'node:fs/promises';
import { join } from 'node:path';
import { ENGINE_SESSION_ID_PATTERN, defaultStoreRoot, projectSlug } from '../cli-store.ts';
import { cursorAt, readIncrement } from './background/incremental-read.ts';
import type { FileCursor } from './background/incremental-read.ts';
import { parseJsonlEntry } from './jsonl-pending.ts';
import { TRANSCRIPT_EXT, locateTranscript } from './transcript-path.ts';
import { answeredBy, tornVertexAnswer } from './vertex-cli.ts';

export interface VertexTranscriptLimits {
  readonly chunkBytes: number;
  /** At most this many bytes in one {@link VertexTranscript.read}. */
  readonly budgetBytes: number;
  /** A longer line is skipped, and the file never counts as complete. */
  readonly lineMaxBytes: number;
}

const LIMITS: VertexTranscriptLimits = {
  chunkBytes: 1024 * 1024, budgetBytes: 16 * 1024 * 1024, lineMaxBytes: 64 * 1024 * 1024,
};

export interface VertexTranscriptOptions {
  /** Root of the Claude Code store; by default `~/.claude/projects`. */
  readonly root?: string | undefined;
  /** Directory of the session: the first place the file is looked for. */
  readonly cwd: string;
  readonly conversation: string;
  /** Whether a read leaves a file unopened while it is as long as the last read to its end left it; by default not. */
  readonly skipUnchanged?: boolean;
  readonly limits?: Partial<VertexTranscriptLimits>;
}

const ANSWER_MARK = '"assistant"';
const COPY_MARK = '"forkedFrom"';
const FORK_MARK = '"derived-from"';

type Outcome = 'end' | 'more' | 'missing' | 'failed';

const isRecord = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value);

/**
 * Ways to a new conversation without the content of the one before: `/clear`, and a Claude Code process a command of
 * the conversation started. Any other way counts as carrying the content on, a future one included: after a compaction
 * the new file may hold only a summary, with no copied answer.
 */
const WITHOUT_CONTENT: readonly unknown[] = ['clear', 'subprocess'];

/** The conversations a `derived-from` entry says its file came from in a way `via` accepts; none for other entries. */
function derivedFrom(entry: Readonly<Record<string, unknown>>, via: (way: unknown) => boolean): string[] {
  const { type, sessions } = entry;
  if (type !== 'derived-from' || !Array.isArray(sessions)) return [];
  return sessions.filter(isRecord).filter((from) => from['type'] === 'claude_code_session' && via(from['via']))
    .map((from) => from['id']).filter((id) => typeof id === 'string');
}

/** The conversations one entry says its file goes on from, with their content. */
function parentsIn(entry: Readonly<Record<string, unknown>>): string[] {
  const copiedFrom = isRecord(entry['forkedFrom']) ? entry['forkedFrom']['sessionId'] : undefined;
  const derived = derivedFrom(entry, (way) => !WITHOUT_CONTENT.includes(way));
  return typeof copiedFrom === 'string' ? [copiedFrom, ...derived] : derived;
}

/** Whether nothing stands under `file`; rejects when that cannot be told, for example in a directory without access. */
async function absent(file: string): Promise<boolean> {
  try {
    await stat(file);
    return false;
  } catch (error) {
    const code = (error as { code?: unknown }).code;
    if (code === 'ENOENT' || code === 'ENOTDIR') return true;
    throw error;
  }
}

export class VertexTranscript {
  readonly #root: string;
  readonly #cwd: string;
  readonly #conversation: string;
  readonly #skipUnchanged: boolean;
  readonly #limits: VertexTranscriptLimits;
  #path: string | null = null;
  #cursor: FileCursor | undefined;
  /** How the last read ended; `null` before the first one. */
  #outcome: Outcome | null = null;
  #vertex = false;
  #otherAnswerAt: number | undefined;
  #forkedFrom = new Set<string>();
  #clearedFrom: string | undefined;
  /** Reads run one after another: they share the cursor. */
  #tail: Promise<void> = Promise.resolve();

  constructor(opts: VertexTranscriptOptions) {
    this.#root = opts.root ?? defaultStoreRoot();
    this.#cwd = opts.cwd;
    this.#conversation = opts.conversation;
    this.#skipUnchanged = opts.skipUnchanged === true;
    this.#limits = { ...LIMITS, ...opts.limits };
  }

  /** A Vertex answer stands in the part read so far. */
  get vertex(): boolean {
    return this.#vertex || this.#torn();
  }

  /** Every line of the file up to its end at the last read was seen. */
  get complete(): boolean {
    const cursor = this.#cursor;
    return this.#outcome === 'end' && cursor !== undefined && !cursor.dropping && cursor.dropped === 0
      && cursor.partial.length === 0;
  }

  /** The last read found no file of the conversation in the store. */
  get missing(): boolean {
    return this.#outcome === 'missing';
  }

  /** Time of the newest answer without the Vertex id (epoch ms, `Infinity` when a line has none); missing = none. */
  get otherAnswerAt(): number | undefined {
    return this.#otherAnswerAt;
  }

  /** Conversations whose content the entries say this one goes on with: a fork, a branch, a compaction, a resume. */
  get forkedFrom(): ReadonlySet<string> {
    return this.#forkedFrom;
  }

  /** The conversation `/clear` ended when it began this one in the same process; missing = the file names none. */
  get clearedFrom(): string | undefined {
    return this.#clearedFrom;
  }

  /** Reads what was appended since the last read, up to the budget. Never rejects. */
  read(): Promise<void> {
    this.#tail = this.#tail.then(() => this.#pass());
    return this.#tail;
  }

  /** Reads until the end of the file, or until a read finds no file or fails. Never rejects. */
  async readToEnd(): Promise<void> {
    do await this.read(); while (this.#outcome === 'more');
  }

  #torn(): boolean {
    const partial = this.#cursor?.partial;
    return partial !== undefined && tornVertexAnswer(partial);
  }

  /** Whether the file is still as long as the last read to its end left it. */
  async #unchanged(): Promise<boolean> {
    const path = this.#path;
    const cursor = this.#cursor;
    if (path === null || cursor === undefined || this.#outcome !== 'end') return false;
    try {
      const { size, ino, dev } = await stat(path);
      return size === cursor.offset && ino === cursor.ino && dev === cursor.dev;
    } catch {
      return false;
    }
  }

  async #pass(): Promise<void> {
    if (this.#skipUnchanged && await this.#unchanged()) return;
    const known = this.#path;
    this.#path ??= await locateTranscript(this.#root, this.#cwd, this.#conversation);
    this.#outcome = this.#path === null ? await this.#nothingFound() : await this.#readFrom(this.#path);
    if (this.#outcome !== 'missing' || known === null) return;
    // The file moved to another directory of the store.
    this.#path = null;
    await this.#pass();
  }

  /**
   * The lookup answers the same for "no file" and for a store or a project directory it had no access to; only the
   * first is `missing`. A file that came meanwhile is `failed` too: the next read finds it.
   */
  async #nothingFound(): Promise<Outcome> {
    if (!ENGINE_SESSION_ID_PATTERN.test(this.#conversation)) return 'failed';
    let dirs: string[];
    try {
      dirs = (await readdir(this.#root, { withFileTypes: true }))
        .filter((entry) => entry.isDirectory()).map((entry) => entry.name);
    } catch (error) {
      return (error as { code?: unknown }).code === 'ENOENT' ? 'missing' : 'failed';
    }
    try {
      const everywhere = [...new Set([projectSlug(this.#cwd), ...dirs])]
        .map((dir) => absent(join(this.#root, dir, `${this.#conversation}${TRANSCRIPT_EXT}`)));
      return (await Promise.all(everywhere)).every((gone) => gone) ? 'missing' : 'failed';
    } catch {
      return 'failed';
    }
  }

  async #readFrom(path: string): Promise<Outcome> {
    const result = await readIncrement<FileCursor>(path, {
      cursor: this.#cursor,
      restart: (identity) => {
        this.#vertex = false;
        this.#otherAnswerAt = undefined;
        this.#forkedFrom = new Set();
        this.#clearedFrom = undefined;
        this.#cursor = cursorAt(identity);
        return this.#cursor;
      },
      ...this.#limits,
      stale: () => false,
      onLines: (lines) => { for (const line of lines) this.#note(line); },
    });
    if (result.missing === true) return 'missing';
    if (result.failed === true) return 'failed';
    return result.more ? 'more' : 'end';
  }

  #note(line: Buffer): void {
    // Every copied entry names the same conversation, so only one that names another is parsed.
    const fork = line.includes(FORK_MARK)
      || (line.includes(COPY_MARK) && ![...this.#forkedFrom].some((parent) => line.includes(parent)));
    const torn = tornVertexAnswer(line);
    if (!fork && !torn && !line.includes(ANSWER_MARK)) return;
    const entry = parseJsonlEntry(line.toString('utf8'));
    if (!isRecord(entry)) {
      // A line a crash cut, with the next process's line appended to it.
      if (torn) this.#vertex = true;
      return;
    }
    for (const parent of parentsIn(entry)) this.#forkedFrom.add(parent);
    this.#clearedFrom ??= derivedFrom(entry, (way) => way === 'clear')[0];
    const provider = answeredBy(entry);
    if (provider === 'vertex') this.#vertex = true;
    if (provider !== 'other') return;
    const at = typeof entry['timestamp'] === 'string' ? Date.parse(entry['timestamp']) : NaN;
    this.#otherAnswerAt = Math.max(this.#otherAnswerAt ?? 0, Number.isNaN(at) ? Infinity : at);
  }
}
