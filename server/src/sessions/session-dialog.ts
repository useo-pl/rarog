/**
 * Decision on a dialog card addressed by the session itself (`POST /api/sessions/:id/permission` with the session id
 * as `permId`): a dialog Rarog does not know from jsonl, so it has no entry in `PendingInteractions`. One function over
 * the session; the manager keeps the routing to it in `resolvePermission` and passes the port. This module does not
 * import `manager.ts`.
 */
import type { DecisionOutcome } from '../drivers/types.ts';
import { STALE } from '../drivers/types.ts';
import type { ResolveResult } from '../permissions.ts';
import { BadRequestError, BadStateError } from './errors.ts';
import type { Session } from './session.ts';
import { HERDR_ALLOW_MESSAGE, HERDR_OUT_OF_SCOPE_MESSAGE } from './state-sentences.ts';

/** What the decision needs from the manager. */
export interface SessionDialogPort {
  /** Throws when the write channel to panes is closed (`RAROG_HERDR_SEND=0` or a read-only supervisor). */
  assertHerdrWritable(): void;
  /** Sends the session's `session-changed` frame. */
  emitSessionChanged(session: Session): void;
}

/**
 * Dialog, którego Rarog nie zna z jsonl — decyzja adresowana SAMĄ SESJĄ.
 *
 * Taka karta nie ma wpisu w `PendingInteractions` (stan `waiting-permission` bez pending),
 * bo nie ma z czego jej złożyć: `permId` pochodzi z `tool_use.id` w transkrypcie, a tego
 * dialogu w transkrypcie nie ma. Zwykła ścieżka first-wins oddałaby tu `gone`.
 *
 * `deny` (`escape`) wolno ZAWSZE — anuluje, nigdy nie zatwierdza (wyjątki w driverze: pauza „Session
 * paused” i karta warstwy 2 — odmowa `refused` jak każda inna). `allow` wolno WYŁĄCZNIE
 * dla dialogu rozpoznanego z zamkniętej listy sygnatur: dopiero wtedy Rarog
 * wie, co zatwierdza, a cyfrę składa driver z TEKSTU opcji twierdzącej. Dla wszystkiego
 * innego zostaje 409 z radą „zatwierdź w terminalu" — i to jest granica, za którą Rarog
 * przestałby być narzędziem, a stałby się klikaczem w cudze menu.
 */
export async function decideHerdrDialog(
  session: Session, decision: 'allow' | 'allow-always' | 'deny', port: SessionDialogPort,
): Promise<ResolveResult> {
  /*
   * Dialog z zamkniętej listy sygnatur (trust/model) nie niesie `alwaysLabel`, więc UI nie
   * ma skąd wysłać `allow-always` — a gdyby wysłał (stary bundle, ręczny POST), odmowa jest
   * jedyną uczciwą odpowiedzią: nie ma opcji, którą to zatwierdza.
   */
  if (decision === 'allow-always') throw new BadStateError(HERDR_ALLOW_MESSAGE);
  if (decision === 'allow' && session.herdrDialog === undefined) {
    throw new BadStateError(HERDR_ALLOW_MESSAGE);
  }
  // Panel spoza zasięgu odmawia TUTAJ, a nie dopiero w driverze: `HerdrOutOfScopeError`
  // nie ma odpowiednika w `managerErrorStatus`, więc wracałby do telefonu jako 500
  // („Błąd serwera.") zamiast zdania, które mówi, co się stało.
  if (session.outOfScope === true) throw new BadRequestError(HERDR_OUT_OF_SCOPE_MESSAGE);
  port.assertHerdrWritable();
  /*
   * Rozpoznanie gaśnie PRZED wysłaniem cyfry, a nie po przemalowaniu ekranu — i musi zgasnąć
   * przed `await`, bo ta karta nie ma wpisu w `#pending`, więc nie chroni jej blokada
   * równoległych prób stamtąd. Drugie tapnięcie w „Zatwierdź" (dwa urządzenia, powtórzony
   * tap) w oknie, w którym driver czyta ekran, wysłałoby DRUGĄ cyfrę do panelu, który
   * zdążył już ruszyć dalej — czyli w środek następnego dialogu.
   *
   * After `refused` the recognition comes back only when no driver event wrote it while the decision waited; the rule
   * stands at the restore below.
   */
  const dialog = session.herdrDialog;
  if (decision === 'allow') {
    session.herdrDialog = undefined;
    port.emitSessionChanged(session);
  }
  const sets = session.herdrDialogSets;
  // `reqId` jest dla drivera herdr nieznaczący (nie ma prośby o zgodę, jest dialog na
  // ekranie), ale kontrakt `SessionDriver` go wymaga — przekazujemy id sesji. Driver
  // rozpoznaje po tym kartę ekranową i szuka cyfry u siebie, nie po `reqId`.
  const outcome = await (session.driver?.respondPermission(session.id, decision)
    ?? Promise.resolve<DecisionOutcome>(STALE));
  if (outcome.kind === 'refused') {
    /*
     * A refusal sent no key and leaves the decision open, so the card stays (the `DecisionOutcome` contract): the
     * recognition comes back when the driver kept its card, whatever the reason (a failed send, a fresh screen that did
     * not prove the dialog alone, a live card key that decided the dialog a moment ago). A driver that withdrew its card
     * sends `permission-cleared`, whose manager handler clears the field: that write is newer than the snapshot taken
     * before the `await`, so the recognition stays gone and the driver's next evaluation builds the card again. A fresh
     * `screen-dialog` and a state other than `blocked` write the field too. A clearing event handled only after this
     * restore clears the field again.
     */
    if (decision === 'allow' && session.herdrDialogSets === sets) {
      session.herdrDialog = dialog;
      port.emitSessionChanged(session);
    }
    return { outcome: 'refused', reason: outcome.reason };
  }
  if (outcome.kind === 'stale') return { outcome: 'gone' };
  return { outcome: 'ok' };
}
