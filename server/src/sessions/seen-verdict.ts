/**
 * The last verdict of a conversation, received or unread, kept across a restart of the herdr server.
 *
 * A seen mark (`seen-marks.ts`) is bound to a pane's state number, and a herdr server that starts again counts from
 * zero, so no mark matches after it. Claude comes back with `claude --resume` under the same conversation id: the
 * verdict is kept under that id, as the card last showed it, and goes back on the card that stands up without a turn.
 * This module does not import `manager.ts`.
 */
import type { SeenVerdict } from '../herdr/identity.ts';
import type { HerdrAgent } from '../herdr/types.ts';
import { rememberSeenMark, rememberUnseenMark } from './seen-marks.ts';
import type { SeenMarkStore } from './seen-marks.ts';
import type { Session } from './session.ts';
import { inTurn } from './state-sentences.ts';

/**
 * Keeps the verdict the card shows now; the manager calls it with every card it sends, so what comes back after a
 * restart is what the phone showed last. A turn that still runs or waits for a decision counts as unread, also when
 * the card was opened at that decision: a restart breaks the turn, and its end is news.
 *
 * Not kept: a card that is still standing up (it would overwrite the verdict it is about to get back) and a closed
 * card (the verdict before the pane went away is the one to keep).
 *
 * State number 0 is a pane herdr 0.9.5 lists as `idle` before it starts it, or one Rarog has just launched. It only
 * updates a kept verdict and leaves its number, so that the next adoption still sees that the counter went back.
 */
export function keepVerdict(session: Session, store: SeenMarkStore | undefined): void {
  if (store === undefined || session.herdrKey === undefined || session.herdrSeq === undefined) return;
  if (session.awaitingFirstTurn || session.state === 'starting' || session.state === 'done') return;
  const conversation = conversationOf(session);
  if (conversation === undefined) return;
  const stateChangeSeq = session.herdrSeq === 0 ? store.verdict(conversation)?.stateChangeSeq : session.herdrSeq;
  if (stateChangeSeq === undefined) return;
  const seen = session.seen === true && !inTurn(session.state);
  store.keepVerdict(conversation, {
    seen,
    stateChangeSeq,
    ...(seen && session.seenBy !== undefined ? { by: session.seenBy } : {}),
    ...(!seen && session.unseenByHuman === true ? { unseenByHand: true as const } : {}),
  });
}

/**
 * The card stood up with no turn (a pane resumed after a herdr restart, a session resumed or restarted from Rarog):
 * nothing new to read, so its verdict comes back. A standing `done` badge (`seen === false`) is a result and stays,
 * and so is an answer newer than the card: a turn ran, only its `working` never reached Rarog.
 */
export function restoreVerdict(session: Session, store: SeenMarkStore | undefined): void {
  if (store === undefined || session.seen !== undefined || answeredSinceAppeared(session)) return;
  const conversation = conversationOf(session);
  if (conversation === undefined) return;
  const verdict = store.verdict(conversation);
  if (verdict === undefined) return;
  if (verdict.seen) {
    session.seen = true;
    session.seenBy = verdict.by;
    rememberSeenMark(session, store);
  } else if (verdict.unseenByHand === true) {
    session.unseenByHuman = true;
    rememberUnseenMark(session, store);
  }
}

/**
 * The verdict for a pane Rarog finds already `idle`, when it still describes the pane: the number is the same, or the
 * herdr counter went back since (herdr restarted and resumed the pane while Rarog was away). A higher number means
 * that something happened in the pane meanwhile, and `idle` keeps its usual meaning at the adoption (received).
 */
export function verdictAtAdoption(agent: HerdrAgent, store: SeenMarkStore | undefined): SeenVerdict | undefined {
  if (store === undefined || agent.agentSessionId === '') return undefined;
  const verdict = store.verdict(agent.agentSessionId);
  return verdict !== undefined && verdict.stateChangeSeq >= agent.stateChangeSeq ? verdict : undefined;
}

/**
 * The herdr counter went back under a card that stayed (herdr restarted, and its pane was listed again before Rarog
 * saw it gone). What Rarog remembers of the old server no longer holds: the badge memory, by which the first `idle`
 * would pass for a focus of the pane, the receipt that covers a late `done`, and the mark at the old number. What the
 * card shows stays, except that no `done` badge stands in herdr any more and a turn the restart broke is unread.
 */
export function herdrCounterWentBack(session: Session, store: SeenMarkStore | undefined): void {
  session.herdrSeen = undefined;
  session.seenByHuman = undefined;
  if (session.seen === false || inTurn(session.state)) session.seen = undefined;
  if (session.herdrKey !== undefined && session.herdrSeq !== undefined) {
    store?.dropMarkAhead(session.herdrKey, session.herdrSeq);
  }
}

/** Whether an answer was written after this card appeared; imported history keeps the times of the file. */
function answeredSinceAppeared(session: Session): boolean {
  for (const message of session.messagesNewestFirst()) {
    if (message.role === 'assistant') return Date.parse(message.at) > Date.parse(session.createdAt);
  }
  return false;
}

function conversationOf(session: Session): string | undefined {
  const id = session.engineSessionId ?? session.observedSessionId;
  return id === '' ? undefined : id;
}
