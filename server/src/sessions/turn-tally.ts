/**
 * Turn tally of the session manager (`Session.turnInput`, `Session.turnTallyAttach`): the input a turn gets from one
 * turn end to the next, when the tally is incomplete, and how a driver attach and its history start it from zero.
 * Pure functions on the session record and the tally, without I/O; the manager and its modules call them.
 */
import type { TranscriptNotice } from '@rarog/shared';
import type { SmEvent } from './state-machine.ts';
import type { Session, TurnTally } from './session.ts';
import { inTurn } from './state-sentences.ts';

/** A complete tally with no input yet. */
const ZERO_TALLY: TurnTally = { standbyNotices: 0, artifactWatch: 0, other: 0, toolCalls: 0, compactions: 0 };

/**
 * Rachunek wiadomości tury PO jej końcu (`Session.turnInput`).
 *
 * Zwykle zaczyna od zera. Wyjątek: tura skończyła się z PUSTYM rachunkiem. Każda tura ma
 * wejście, więc pusty rachunek znaczy, że manager go nie zobaczył — albo jeszcze nie: plik
 * rozmowy czyta follower (zwykle 0,1 s po zapisie, przy zgubionym zdarzeniu systemu plików do
 * 2 s), a koniec tury melduje herdr, niezależnie. Spóźniona notka o postoju doliczyłaby się do
 * NASTĘPNEJ tury i wyciszyła jej „gotowe". Rachunek po takim końcu jest więc niepełny
 * (`undefined`) do kolejnego końca tury: jedna tura bez wnioskowania, czyli zwykłe „gotowe".
 * Not so when a subagent woke from standby in that window (`subagentWakes`): the turn was the woken subagent's work
 * in the pane, its standby notice usually arrives a second after the turn end, and it must count towards the next
 * turn, so the tally starts from zero.
 *
 * Second exception: a session that is standing up (`started` in `#applyTransition`: the first exit from a turn of
 * a card created in `starting`, the zero turn included). That is no turn end but a pane that came up, so the tally
 * stays as the attach left it; {@link closeTurnTally} starts it from zero only when the attach history was read
 * (otherwise the start prompt of a session created from Rarog would count nowhere).
 */
export function nextTurnInput(ended: Session['turnInput'], started: boolean): Session['turnInput'] {
  if (started) return undefined;
  // Pusty = bez wejścia. Wywołania narzędzi wejściem nie są: tura musiała mieć przyczynę.
  const empty = ended !== undefined && noInputYet(ended) && (ended.subagentWakes ?? 0) === 0;
  return empty ? undefined : { ...ZERO_TALLY };
}

/**
 * Subagents that woke from standby on a task list swap (`agentsWoken` in `herdr/background/work.ts`) go into the
 * tally of the current window. Like input, they count from turn end to turn end: the wake shows on the list before
 * herdr reports the pane working. An incomplete tally stays incomplete. A wake that herdr never turned into a turn
 * stays in the tally until the next turn end; a turn with any input is judged by that input alone.
 */
export function noteSubagentWakes(session: Session, wakes: number): void {
  const turn = session.turnInput;
  if (wakes === 0 || turn === undefined) return;
  session.turnInput = { ...turn, subagentWakes: (turn.subagentWakes ?? 0) + wakes };
}

/**
 * A new driver: the tally is incomplete. With the attach time (a pane just adopted, whose card state is the snapshot
 * read for it) its history may start the tally from zero ({@link tallyAfterHistory}). Without it (a pane started from
 * Rarog, a driver attached again after a herdr outage, whose card state may be older than the outage) the tally
 * stays incomplete until the next turn end.
 */
export function tallyOnAttach(session: Session, atMs: number | undefined): void {
  session.turnInput = undefined;
  session.turnTallyAttach = atMs === undefined ? undefined : { atMs, historyRead: false };
}

/**
 * The tally stays incomplete until the next turn end and the attach no longer starts it: the file continuity was
 * lost (the new conversation's history may hold the prompt of a running turn) or a zero turn settled.
 */
export function dropTurnTally(session: Session): void {
  session.turnInput = undefined;
  session.turnTallyAttach = undefined;
  // Nothing is inferred from the file after the drop, a late compaction boundary included (`late-compaction.ts`).
  session.emptyTurnEnd = undefined;
}

/**
 * The tally after a history portion. History is not counted, so the tally is incomplete, except for the attach
 * history of a pane just adopted ({@link tallyOnAttach}) when it is out of a turn: everything before the attach then stands in that history, and
 * the tally starts from zero. A card still standing up (`awaitingFirstTurn`) does not know yet where the pane
 * stands, so its first exit decides ({@link closeTurnTally}). A pane in a turn keeps the tally incomplete, and so
 * does history written after the attach: a pane with no conversation file at attach gets the first prompt of the
 * fresh conversation as history. Known gap: "out of a turn" is the state the card shows, which herdr reports
 * `working` late (the working grace) and which right after the attach is the adoption snapshot, so a turn started
 * in those seconds before the attach looks idle and its prompt, in the history, is not counted.
 */
export function tallyAfterHistory(session: Session, messages: readonly { readonly at: string }[]): void {
  session.turnInput = undefined;
  const attach = session.turnTallyAttach;
  if (attach === undefined) return;
  // An unreadable time counts as written after the attach: nothing is inferred from it.
  const beforeAttach = messages.every((message) => Date.parse(message.at) <= attach.atMs);
  if (!beforeAttach || (inTurn(session.state) && !session.awaitingFirstTurn)) {
    session.turnTallyAttach = undefined;
  } else if (session.awaitingFirstTurn) {
    session.turnTallyAttach = { ...attach, historyRead: true };
  } else {
    session.turnInput = { ...ZERO_TALLY };
  }
}

/**
 * The tally at a turn exit (`leavesTurn` in `#applyTransition`), after the scheduler got the ended one. A real turn
 * end follows {@link nextTurnInput} and ends the attach. The first exit of a card standing up (`started`) starts
 * from zero when the attach history was read while it stood up; before that history the attach waits for it.
 */
export function closeTurnTally(session: Session, started: boolean): void {
  const attach = session.turnTallyAttach;
  if (started && attach !== undefined) {
    session.turnInput = attach.historyRead ? { ...ZERO_TALLY } : undefined;
    if (attach.historyRead) session.turnTallyAttach = undefined;
    return;
  }
  session.turnTallyAttach = undefined;
  session.turnInput = nextTurnInput(session.turnInput, started);
}

/**
 * Koniec tury, w którym o ciszy rozstrzyga BRAK narzędzi: same notki o artefakcie albo granice kompakcji
 * (także z postojem), zero wywołań, zdarzenie klasy „gotowe". Manager nie decyduje o ciszy (`noResultTurn` w
 * `notify/policy.ts`); rozpoznaje tylko rachunek, który spóźnione wywołanie narzędzia może zmienić.
 */
export function toolsDecideSilence(turn: Session['turnInput'], event: SmEvent): turn is TurnTally {
  return turn !== undefined && (turn.artifactWatch > 0 || turn.compactions > 0) && turn.other === 0
    && turn.toolCalls === 0
    && (event.type === 'agent-idle' || (event.type === 'result' && event.subtype === 'success'));
}

/** Rachunek bez żadnego wejścia: tura, do której należy, jeszcze się w nim nie zaczęła. */
export function noInputYet(turn: TurnTally): boolean {
  return turn.standbyNotices === 0 && turn.artifactWatch === 0 && turn.other === 0 && turn.compactions === 0;
}

/**
 * What a turn input adds to the tally: a subagent standby notice, an artifact notification, a compaction
 * boundary of the main thread, or anything else (`other`). The kind of notice comes from `notice.ts`.
 */
export function tallyTurnInput(turn: TurnTally, notice?: TranscriptNotice, compaction = false): TurnTally {
  if (compaction) return { ...turn, compactions: turn.compactions + 1 };
  if (notice?.outcome === 'waiting') return { ...turn, standbyNotices: turn.standbyNotices + 1 };
  if (notice?.kind === 'artifact-watch') return { ...turn, artifactWatch: turn.artifactWatch + 1 };
  return { ...turn, other: turn.other + 1 };
}
