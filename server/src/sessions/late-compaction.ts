/**
 * A compaction boundary that reaches the manager after the end of the turn it belongs to. herdr reports the turn end
 * and the follower reads the conversation file independently, so an idle compaction can end with an empty turn tally
 * and its boundary arrive a moment later. This module keeps such a turn end for {@link LATE_TOOL_CALL_MS} and, when
 * the boundary comes in that window, corrects it: the receipt carried over the turn and the scheduler's turn end.
 * It does not decide silence (`noResultTurn` in `notify/policy.ts`) and does not import `manager.ts`.
 */
import type { SeenBy } from '@rarog/shared/rest';
import { restoreCarriedSeen, type SeenMarksDeps } from './seen-marks.ts';
import type { Session, TurnTally } from './session.ts';
import type { SmEvent } from './state-machine.ts';
import { LATE_TOOL_CALL_MS, inTurn } from './state-sentences.ts';
import { noInputYet, tallyTurnInput } from './turn-tally.ts';

/** What the manager hands the scheduler again: the corrected turn end. */
export interface CorrectedTurnEnd {
  readonly event: SmEvent;
  readonly turn: TurnTally;
  /** When the turn ended: a tool call read later still belongs to that turn inside the same window. */
  readonly atMs: number;
}

/**
 * The value of `Session.emptyTurnEnd` at a turn exit. Kept only for a "done"-class end of a real turn (not a card
 * standing up) whose tally was complete and had no input and no subagent wake: an incomplete tally gives the ordinary
 * "done" by rule, and any input or wake means the turn was judged on what the manager saw. `carried` is the receipt
 * armed at the turn start that this end did not restore (`carrySeenAcrossTurn` in `seen-marks.ts`).
 */
export function emptyTurnEnd(
  turn: Session['turnInput'], event: SmEvent, started: boolean, carried: { readonly by: SeenBy | undefined } | undefined,
  nowMs: number,
): Session['emptyTurnEnd'] {
  if (started || turn === undefined || !noInputYet(turn) || (turn.subagentWakes ?? 0) > 0) return undefined;
  if (event.type !== 'agent-idle' && !(event.type === 'result' && event.subtype === 'success')) return undefined;
  return { event, turn, atMs: nowMs, ...(carried === undefined ? {} : { carriedBy: carried }) };
}

/**
 * A compaction boundary of the main thread reached the manager. When the session stands out of a turn and the last
 * turn end was empty ({@link emptyTurnEnd}) at most {@link LATE_TOOL_CALL_MS} ago, the boundary belongs to that turn:
 * the receipt carried from its start comes back (with a frame and the durable mark), the scheduler retracts the turn
 * end it got, and the caller hands it the corrected one. Returns `undefined` when the boundary is not late; the caller
 * then counts it as usual.
 */
export function lateCompactionBoundary(
  session: Session, nowMs: number, deps: Pick<SeenMarksDeps, 'store' | 'notifier' | 'logger' | 'emitSessionChanged'>,
): CorrectedTurnEnd | undefined {
  const ended = session.emptyTurnEnd;
  session.emptyTurnEnd = undefined;
  if (ended === undefined || inTurn(session.state) || nowMs - ended.atMs > LATE_TOOL_CALL_MS) return undefined;
  if (ended.carriedBy !== undefined && restoreCarriedSeen(session, ended.carriedBy.by, deps.store)) {
    deps.logger?.(`seen: ${session.id} receipt carried over the turn after a late compaction boundary`);
    deps.emitSessionChanged(session);
  }
  deps.notifier?.retractTurnEnd?.(session.id, 'compaction boundary arrived after the turn end');
  deps.logger?.(
    `push: ${session.title} — compaction boundary arrived after the turn end that had no input; `
    + 'turn end handed to the scheduler again',
  );
  return { event: ended.event, turn: tallyTurnInput(ended.turn, undefined, true), atMs: ended.atMs };
}
