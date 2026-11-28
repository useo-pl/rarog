/**
 * The owner's turn of a session (`SessionSummary.ownerTurn`): in the engine conversation the session writes now, an
 * agent message with a question block stands after the owner's last message. Computed when a summary is built, by a
 * scan from the newest message back that stops at the owner's first message. Whether a message asks is decided when
 * the session appends it, from its blocks before the message size cap ({@link blocksAskOwner}). It reads the session's
 * memory only: a question older than that memory does not count, and the session state plays no part.
 */
import type { TranscriptMessage } from '@rarog/shared';
import { textAsksOwner } from '../asks-owner.ts';
import type { InternalBlock } from '../drivers/types.ts';

/** What the rule reads from a session (`Session` in `session.ts`). */
export interface OwnerTurnSource {
  /** Ring `seq` where the current engine conversation starts in memory; messages at or below it are earlier ones. */
  readonly conversationStartSeq: number;
  /** Prompts sent from the app during a turn, waiting as deferred echoes. */
  readonly heldEchoes: readonly unknown[];
  messagesNewestFirst(): Iterable<TranscriptMessage>;
  /** The server-only mark of a `user` message the owner did not write (another session, the app's local command). */
  notFromOwner(message: TranscriptMessage): boolean;
  /** Whether the message asked the owner when it was appended ({@link blocksAskOwner}). */
  asksOwner(message: TranscriptMessage): boolean;
}

/**
 * Whether a message the session is about to append asks the owner: an agent message with a text block that asks
 * (`asks-owner.ts`). Read before the size cap, because the history merges the agent entries of a long turn into one
 * message whose cut tail would otherwise lose the question.
 */
export function blocksAskOwner(role: TranscriptMessage['role'], blocks: readonly InternalBlock[]): boolean {
  return role === 'assistant' && blocks.some((block) => block.type === 'text' && textAsksOwner(block.text.text));
}

/**
 * The owner's message: a prompt (`user` without a harness notice and without the "not from the owner" mark) or the
 * note of a prompt blocked by a hook, which after a restart is all that stands for the blocked prompt.
 */
export function isOwnerMessage(message: TranscriptMessage, notFromOwner: boolean): boolean {
  if (message.role === 'user') return message.notice === undefined && !notFromOwner;
  return message.role === 'system' && message.promptBlocked !== undefined;
}

/** Whether the session waits for the owner after a question; a prompt held as a deferred echo has answered it. */
export function ownerTurn(session: OwnerTurnSource): boolean {
  if (session.heldEchoes.length > 0) return false;
  for (const message of session.messagesNewestFirst()) {
    if (message.seq <= session.conversationStartSeq) return false;
    if (isOwnerMessage(message, session.notFromOwner(message))) return false;
    if (session.asksOwner(message)) return true;
  }
  return false;
}

/** The mark for the app's echo of a sent text: a local command (`/rename`, `/model`) is no message of the owner. */
export function localCommandMark(slash: { readonly kind: string } | null): { notFromOwner?: true } {
  return slash?.kind === 'local' ? { notFromOwner: true } : {};
}
