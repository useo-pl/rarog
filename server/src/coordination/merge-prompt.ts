/**
 * Merge in the coordinator's transcript: which entry is the owner's Merge prompt for a thread, and how long the
 * thread is `merging` after it. Pure: transcript entries and moments come from the caller, and it reads no file.
 * It yields facts (a Merge request, an episode and how it ended, a message from another session); the thread state
 * that wins over the session state is decided elsewhere.
 *
 * Prompt shapes measured on Claude Code 2.1.331 (a typed prompt: a `user` entry with `origin.kind` `human`; a message
 * from another session: `isMeta` with `origin.kind` `peer`, the sender's address in `origin.from` and its process id
 * in `origin.verifiedPeerPid`).
 */
import { CLI_SHAPES } from '../herdr/background/cli-shapes.ts';
import { queuedHumanPrompt } from '../herdr/background/queued-prompt.ts';
import { THREAD_SESSION_PREFIX, isThreadName } from './thread-file.ts';

const ORIGIN = CLI_SHAPES.queuedPrompt.literals;
const CARRIERS = CLI_SHAPES.notificationCarriers.literals;
const PEER = CLI_SHAPES.crossSessionPeer.literals;
/**
 * The process id in the file name of a sender's socket address: `<pid>.sock` (measured on Claude Code 2.1.331, the
 * number matched the sender's `claude` process).
 */
const SOCKET_PID = /\/([1-9]\d*)\.sock$/;
/** `origin.kind` of a message another session sent with SendMessage. */
const PEER_KIND = 'peer';
const MERGE_PREFIX = 'Merge: ';

function asRecord(value: unknown): Record<string, unknown> | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value) ? value as Record<string, unknown> : null;
}

function timeOf(entry: Record<string, unknown>): number | null {
  const raw = entry['timestamp'];
  if (typeof raw !== 'string') return null;
  const at = Date.parse(raw);
  return Number.isNaN(at) ? null : at;
}

/**
 * The thread name of a Merge prompt, or `null`: the whole prompt, apart from white space around it, is exactly
 * `Merge: <name>` or `Merge: [A] <name>`, with a name in the thread name alphabet. A line inside a longer prompt is
 * a quote, and another spelling (`merge:`) is no Merge.
 */
export function mergeTargetOf(text: string): string | null {
  const prompt = text.trim();
  if (!prompt.startsWith(MERGE_PREFIX)) return null;
  let name = prompt.slice(MERGE_PREFIX.length);
  if (name.startsWith(THREAD_SESSION_PREFIX)) name = name.slice(THREAD_SESSION_PREFIX.length);
  return isThreadName(name) ? name : null;
}

/** The text of a prompt's content: a string, or text blocks only (an image or a tool result makes it no prompt). */
function promptText(content: unknown): string | null {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content) || content.length === 0) return null;
  const parts: string[] = [];
  for (const block of content) {
    const record = asRecord(block);
    if (record?.['type'] !== 'text' || typeof record['text'] !== 'string') return null;
    parts.push(record['text']);
  }
  return parts.join('\n');
}

/**
 * The owner's own prompt in the main conversation, with its moment: a `user` entry that is neither meta nor a
 * subagent's, with `origin.kind` `human`; or such a prompt typed while the session worked and absorbed into the
 * running turn (`queuedHumanPrompt`). A message from another session, a summary and every meta entry are not.
 */
function ownerPrompt(value: unknown): { text: string; at: number } | null {
  const entry = asRecord(value);
  if (entry === null) return null;
  const at = timeOf(entry);
  if (at === null) return null;
  const queued = queuedHumanPrompt(entry);
  if (queued !== null) {
    const text = promptText(queued.prompt);
    return text === null ? null : { text, at };
  }
  if (entry['type'] !== 'user' || entry['isMeta'] === true || entry['isSidechain'] === true) return null;
  if (asRecord(entry[ORIGIN.origin])?.[ORIGIN.kind] !== ORIGIN.human) return null;
  const text = promptText(asRecord(entry['message'])?.['content']);
  return text === null ? null : { text, at };
}

/** The Merge request an entry of the coordinator's transcript carries, or `null`. */
export function mergeRequestOf(entry: unknown): { readonly name: string; readonly at: number } | null {
  const prompt = ownerPrompt(entry);
  if (prompt === null) return null;
  const name = mergeTargetOf(prompt.text);
  return name === null ? null : { name, at: prompt.at };
}

/**
 * The process that sent a message from another session, or `undefined`: only for a socket address in `from`, the
 * verified process id when the entry has one, else the number in the socket's file name. Both present and different
 * is no known sender, because the address would not belong to the process that wrote to the socket.
 */
function senderPid(origin: Record<string, unknown>, from: string): number | undefined {
  if (!from.startsWith(PEER.socket)) return undefined;
  const named = SOCKET_PID.exec(from)?.[1];
  const fromName = named === undefined ? undefined : Number(named);
  const raw = origin[PEER.verifiedPid];
  const verified = typeof raw === 'number' && Number.isSafeInteger(raw) && raw > 0 ? raw : undefined;
  if (verified !== undefined && fromName !== undefined && verified !== fromName) return undefined;
  const pid = verified ?? fromName;
  return pid !== undefined && Number.isSafeInteger(pid) ? pid : undefined;
}

/**
 * A message from another session in a transcript (a thread's, when the coordinator sends it back), with the sender's
 * address, its process ({@link senderPid}, absent when unknown) and the moment, or `null`. Both carriers count: the
 * meta `user` entry and the queue attachment of a message absorbed into a running turn. A subagent's entry, the
 * owner's prompt and a message without a sender are not.
 */
export function peerMessageOf(
  value: unknown,
): { readonly from: string; readonly pid?: number; readonly at: number } | null {
  const entry = asRecord(value);
  if (entry === null || entry['isSidechain'] === true) return null;
  const at = timeOf(entry);
  if (at === null) return null;
  let origin: Record<string, unknown> | null = null;
  if (entry['type'] === 'user') {
    origin = asRecord(entry[ORIGIN.origin]);
  } else if (entry['type'] === CARRIERS.attachmentType) {
    const attachment = asRecord(entry[CARRIERS.attachmentField]);
    if (attachment?.['type'] === CARRIERS.queuedCommand) origin = asRecord(attachment[ORIGIN.origin]);
  }
  if (origin?.[ORIGIN.kind] !== PEER_KIND) return null;
  const from = origin['from'];
  if (typeof from !== 'string' || from === '') return null;
  const pid = senderPid(origin, from);
  return pid === undefined ? { from, at } : { from, pid, at };
}

/**
 * How a Merge episode of one thread stands: `merging` since the Merge prompt, or `ended` with the first of its exits:
 * the coordinator stopped working (end of turn, interrupt, closed, a new process), the coordinator sent the thread
 * back, or the merge was saved in the thread file. A send-back after a stop turns `stopped` into `sent-back`.
 */
export type MergeEpisode =
  | { readonly phase: 'merging'; readonly since: number }
  | {
    readonly phase: 'ended'; readonly since: number; readonly endedAt: number;
    readonly how: 'stopped' | 'sent-back' | 'merged';
  };

/**
 * Merge episodes of one coordinator conversation, one per thread name, fed with the coordinator's transcript entries
 * in file order and with the moments the coordinator stopped working.
 *
 * - **Live point.** An entry older than the live point is history: the conversation before this coordinator process
 *   (a resumed or forked conversation carries the old entries), so a Merge there is no request. The caller starts
 *   with the process start it knows, or the moment it began reading, and moves it with {@link processStarted}.
 * - **Stops.** A stop at or after the Merge's moment ends the episode; a stop seen before the Merge entry was read
 *   still ends it, because the turn that carried the Merge is over. The caller reports a stop when the coordinator
 *   leaves work for idle, an interrupt or its end, never for a dialog: a coordinator waiting on a dialog still works.
 */
export class MergeEpisodes {
  #liveFrom: number;
  #lastStop = Number.NEGATIVE_INFINITY;
  readonly #episodes = new Map<string, MergeEpisode>();
  /** The last send-back per thread that matched no episode yet: its Merge entry may still be unread. */
  readonly #earlySendBack = new Map<string, number>();

  constructor(liveFrom: number) {
    this.#liveFrom = liveFrom;
  }

  episodeOf(name: string): MergeEpisode | undefined {
    return this.#episodes.get(name);
  }

  /**
   * One entry of the coordinator's transcript. Returns the thread name whose episode the entry started, or `null`:
   * no Merge request, a request from the history, or a name `isThread` does not know.
   */
  note(entry: unknown, isThread: (name: string) => boolean): string | null {
    const request = mergeRequestOf(entry);
    if (request === null || request.at < this.#liveFrom || !isThread(request.name)) return null;
    const early = this.#earlySendBack.get(request.name);
    this.#earlySendBack.delete(request.name);
    let episode: MergeEpisode = this.#lastStop >= request.at
      ? { phase: 'ended', since: request.at, endedAt: this.#lastStop, how: 'stopped' }
      : { phase: 'merging', since: request.at };
    if (early !== undefined && early >= request.at) {
      episode = { phase: 'ended', since: request.at, endedAt: episode.phase === 'ended' ? episode.endedAt : early,
        how: 'sent-back' };
    }
    this.#episodes.set(request.name, episode);
    return request.name;
  }

  /**
   * The coordinator stopped working at `at`, the moment its turn ended (not the moment the caller noticed). Returns the
   * names whose episode this ended. Comparing that moment with the Merge entry's `timestamp` holds because a prompt
   * typed during a turn and delivered after it gets its `user` entry at delivery, after that turn's end, and one
   * absorbed into the turn ends with the turn (measured queue transcripts of Claude Code 2.1.328,
   * `server/test/fixtures/herdr/queue/measured/`).
   */
  coordinatorStopped(at: number): string[] {
    this.#lastStop = Math.max(this.#lastStop, at);
    return this.#endWhere((episode) => episode.since <= at, at, 'stopped');
  }

  /**
   * A new process of the coordinator conversation started at `at`: entries before it are history from now on, and an
   * episode it outlived is over, because the process that worked on it is gone.
   */
  processStarted(at: number): string[] {
    this.#liveFrom = Math.max(this.#liveFrom, at);
    return this.#endWhere((episode) => episode.since < at, at, 'stopped');
  }

  /**
   * The coordinator's message reached the thread `name` at `at`; true when it ended that thread's episode or marked
   * its stopped episode as sent back. A message after the coordinator's stop still counts: the coordinator's and the
   * thread's transcripts are read by two followers, so the turn end can be read before the message it sent, and a
   * message held while the thread worked lands after that turn end. For the same reason the message can be read
   * before the Merge entry: a message that matched no episode is kept and counts for a Merge entry not later than it.
   * An episode that ended merged stays merged.
   */
  sentBack(name: string, at: number): boolean {
    const episode = this.#episodes.get(name);
    if (episode?.phase === 'ended' && episode.how === 'stopped' && episode.since <= at) {
      this.#episodes.set(name, { ...episode, how: 'sent-back' });
      return true;
    }
    if (this.#endWhere((one, other) => other === name && one.since <= at, at, 'sent-back').length > 0) return true;
    if (at >= this.#liveFrom) this.#earlySendBack.set(name, Math.max(at, this.#earlySendBack.get(name) ?? at));
    return false;
  }

  /** The thread file of `name` carries the merge, seen at `at`; true when it ended that thread's episode. */
  merged(name: string, at: number): boolean {
    return this.#endWhere((_episode, one) => one === name, at, 'merged').length > 0;
  }

  /** The thread is gone (closed, its file removed). */
  forget(name: string): void {
    this.#episodes.delete(name);
    this.#earlySendBack.delete(name);
  }

  #endWhere(
    match: (episode: MergeEpisode, name: string) => boolean, at: number, how: 'stopped' | 'sent-back' | 'merged',
  ): string[] {
    const ended: string[] = [];
    for (const [name, episode] of this.#episodes) {
      if (episode.phase !== 'merging' || !match(episode, name)) continue;
      this.#episodes.set(name, { phase: 'ended', since: episode.since, endedAt: at, how });
      ended.push(name);
    }
    return ended;
  }
}
