/**
 * Transcript reset of a card whose session object was replaced under the same id. A card id outlives the object:
 * Resume and restart start a new process under the same id, and a pane that comes back takes the id of its closed
 * card. The new object numbers its events from 1 again under the same `serverStartId`, while the session streams of
 * the id stay open and a client keeps its rows and its cursor by `seq`. So the listeners (the SSE hub) are told to
 * send the open streams a `transcript-snapshot` of the new object, after its history or before the first message
 * its driver reads when it has none, and a cursor that may come from before that snapshot is refused. Does not
 * create or forget sessions, does not build the frame and does not change the numbering.
 */
import type { TranscriptMessage } from '@rarog/shared';
import type { Session } from './session.ts';

export class TranscriptReset {
  /** Card id → the last `seq` given out under it by an object that left the session map. */
  readonly #taken = new Map<string, number>();
  /** New objects under an id with numbers taken, before their reset went out. */
  readonly #awaiting = new WeakSet<Session>();
  /** Object → the lowest cursor that surely comes from after its reset. */
  readonly #floors = new WeakMap<Session, number>();
  readonly #listeners: ((sessionId: string) => void)[] = [];

  /** `cb` gets the card id when the open streams of the card need a snapshot of its transcript as it is then. */
  onReset(cb: (sessionId: string) => void): void {
    this.#listeners.push(cb);
  }

  /** The object leaves the session map (hidden, closed, about to be recreated): its numbers stay taken. */
  retire(session: Session): void {
    this.#taken.set(session.id, Math.max(this.#taken.get(session.id) ?? 0, session.ring.lastSeq));
  }

  /**
   * Puts an object into the session map, in place of `sessions.set`. An object that has given out no number yet,
   * under an id that had numbers given out, waits for its reset; an object that comes back as it was does not.
   */
  place(sessions: Map<string, Session>, session: Session): void {
    const standing = sessions.get(session.id);
    if (standing !== undefined && standing !== session) this.retire(standing);
    sessions.set(session.id, session);
    if ((this.#taken.get(session.id) ?? 0) > 0 && session.ring.lastSeq === 0) this.#awaiting.add(session);
  }

  /**
   * Writes one portion of the history read from the conversation file (`write` appends it, synchronously). The reset
   * goes out after the portion, as one frame with the whole of it, and not before it. The app tells the echo of a
   * waiting send from an archived prompt with the same text by the highest `seq` it holds: the frames of the portion
   * land among the rows of the object before, and after the snapshot nothing archived of this portion is left to
   * come. A list cut short before the history would let an archived prompt clear a waiting send whenever the history
   * comes; with the rows before in place it can only where the history numbers pass theirs, as without a reset.
   */
  history(session: Session, write: () => void): void {
    const before = session.ring.lastSeq;
    write();
    if (session.ring.lastSeq > before) this.#send(session);
  }

  /**
   * Call before a message read by the driver, outside a history portion, goes into the transcript of `session`. The
   * driver reads live messages only after its history read, so the first one that is not a server note (`system`)
   * means no history is left to come and sends the reset before itself. A message the server writes on its own (a
   * note, the echo of a send from the app) does not: the history may still come, and a snapshot before it would cut
   * the list short as described above.
   */
  liveMessage(session: Session, role: TranscriptMessage['role']): void {
    if (role !== 'system') this.#send(session);
  }

  #send(session: Session): void {
    if (!this.#awaiting.delete(session)) return;
    // A cursor at or below the last number of the objects before may be theirs, and one at or below the last number
    // given out here is from before this snapshot: neither says which rows its client holds.
    this.#floors.set(session, Math.max(this.#taken.get(session.id) ?? 0, session.ring.lastSeq) + 1);
    for (const listener of this.#listeners) {
      try {
        listener(session.id);
      } catch {
        // A listener that fails (a closed stream) must not stop the message that is being written.
      }
    }
  }

  /** Whether a cursor into `session` may come from before its reset; such a client gets a snapshot, not a replay. */
  stale(session: Session, seq: number): boolean {
    return seq < (this.#floors.get(session) ?? 0);
  }
}
