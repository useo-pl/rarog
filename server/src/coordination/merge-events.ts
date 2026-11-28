/**
 * Merge events of the live coordinators: the transcript entries a follower reads from a coordinator's conversation go
 * to its {@link MergeEpisodes}, so do the coordinator's messages read from a thread's conversation, and each thread
 * gets the {@link MergeEvent} list the thread state rule reads. One set of episodes per project, from the moment its
 * coordinator took the role; it goes when the role goes. It reads no file and decides no state.
 */
import type { MergeEvent } from './state.ts';
import { isTurnEnd } from '../herdr/jsonl-pending.ts';
import { MergeEpisodes, peerMessageOf } from './merge-prompt.ts';
import { threadNamed, type ThreadFile } from './thread-file.ts';

/** The Merge episodes of one coordinator conversation and each thread's `checked` when its Merge arrived. */
interface Coordinator {
  readonly conversation: string;
  readonly episodes: MergeEpisodes;
  readonly checked: Map<string, string | undefined>;
}

function timeOf(entry: unknown): number | null {
  const raw = typeof entry === 'object' && entry !== null ? (entry as { timestamp?: unknown }).timestamp : undefined;
  if (typeof raw !== 'string') return null;
  const at = Date.parse(raw);
  return Number.isNaN(at) ? null : at;
}

export class MergeEvents {
  readonly #byProject = new Map<string, Coordinator>();
  readonly #now: () => number;

  constructor(now: () => number) {
    this.#now = now;
  }

  /**
   * The coordinator of `project` runs `conversation` from now on: an entry older than this moment is history, so a
   * Merge in it is no request. The same conversation keeps its episodes.
   */
  started(project: string, conversation: string): void {
    if (this.#byProject.get(project)?.conversation === conversation) return;
    this.#byProject.set(project, { conversation, episodes: new MergeEpisodes(this.#now()), checked: new Map() });
  }

  /** The project has no live coordinator: its episodes go with the process that worked on them. */
  ended(project: string): void {
    this.#byProject.delete(project);
  }

  /**
   * One entry of the coordinator's transcript, in file order: a Merge prompt for a thread starts its episode, the end
   * of a turn (also an interrupted one) ends the running ones at the moment the turn ended. Returns the names whose
   * episode changed.
   */
  coordinatorEntry(project: string, conversation: string, entry: unknown, threads: readonly ThreadFile[]): string[] {
    const coordinator = this.#byProject.get(project);
    if (coordinator?.conversation !== conversation) return [];
    const changed: string[] = [];
    const name = coordinator.episodes.note(entry, (one) => threadNamed(threads, one) !== undefined);
    if (name !== null) {
      coordinator.checked.set(name, threadNamed(threads, name)?.checked ?? undefined);
      changed.push(name);
    }
    const end = isTurnEnd(entry) ? timeOf(entry) : null;
    if (end !== null) changed.push(...coordinator.episodes.coordinatorStopped(end));
    return changed;
  }

  /**
   * One entry of the transcript of the thread `name`, in file order: a message from another session whose sender is a
   * live process of the coordinator's conversation sends the thread back. `livePids` gives those processes from the
   * CLI process registry; `null` (unknown) recognises no send-back. Returns true when the entry changed the episode.
   */
  threadEntry(
    project: string, name: string, entry: unknown, livePids: (conversation: string) => readonly number[] | null,
  ): boolean {
    const coordinator = this.#byProject.get(project);
    if (coordinator === undefined) return false;
    const message = peerMessageOf(entry);
    if (message?.pid === undefined || livePids(coordinator.conversation)?.includes(message.pid) !== true) return false;
    return coordinator.episodes.sentBack(name, message.at);
  }

  /** The thread file of `name` records the merge; true when that ended a running episode. */
  merged(project: string, name: string): boolean {
    return this.#byProject.get(project)?.episodes.merged(name, this.#now()) ?? false;
  }

  /** The Merge events of the thread `name`, oldest first; none without a Merge since its coordinator took the role. */
  eventsOf(project: string, name: string): MergeEvent[] {
    const coordinator = this.#byProject.get(project);
    const episode = coordinator?.episodes.episodeOf(name);
    if (coordinator === undefined || episode === undefined) return [];
    const checked = coordinator.checked.get(name);
    const events: MergeEvent[] = [{
      kind: 'merge-delivered', at: new Date(episode.since).toISOString(), ...(checked === undefined ? {} : { checked }),
    }];
    if (episode.phase === 'merging') return events;
    const at = new Date(episode.endedAt).toISOString();
    events.push(episode.how === 'sent-back'
      ? { kind: 'peer-message', at, from: 'coordinator' }
      : { kind: 'coordinator-stopped', at });
    return events;
  }
}
