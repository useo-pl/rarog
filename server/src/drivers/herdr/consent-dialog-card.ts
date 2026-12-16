/**
 * Card of a CLI consent dialog herdr does not report as a block (`herdr/dialogs/policy/consent.ts`), a module of the
 * herdr driver: which such dialog stands, the card without the approve button for it (again once the dialog stands
 * after a refused decision cleared the card), and the fresh read before a send that notes it. It sends no key; the card
 * goes out through the facade `drivers/herdr-driver.ts`, which it does not import.
 */
import {
  SCREEN_DIALOG_TOOL, cliDialogOnScreen, dialogShapeOf, standingConsentDialog,
} from '../../herdr/dialogs/index.ts';
import type { ActiveReq, CardOrigin, ScreenConsentDialogId } from '../../herdr/dialogs/index.ts';
import type { HerdrRefuseReason } from '../../herdr/audit.ts';
import { auditRefusal } from './refusals.ts';
import type { RefusalPort } from './refusals.ts';

/** What the module needs from the driver facade. */
export interface ConsentDialogCardPort {
  disposed(): boolean;
  /** A `detection` read of the pane past the screen cache; rejects when the read fails. */
  readScreen(): Promise<string>;
  /** A successful `detection` read for the start dialog gate. */
  noteStartDialog(text: string): void;
  /** The driver's dialog read (`force` past the screen cache); `null` = the read failed. */
  readDialog(force: boolean): Promise<string | null>;
  /** A screen read elsewhere enters the screen cache and the pause trace, as every dialog read does. */
  cacheScreen(text: string): void;
  /** The refusal log of the driver. */
  readonly refusals: RefusalPort;
  clearActive(reason: string): void;
  /** Publishes a screen card without buttons (the facade's `#showScreenDialog`). */
  showScreenDialog(reqId: string, reason: HerdrRefuseReason, screen: string | null, origin: CardOrigin): void;
  /** Tells the manager the state of the pane now. */
  emitState(): void;
  /** The screen excerpt for a card; `null` = none. */
  snippet(text: string): string | null;
  /** The card the driver holds for the pane; `null` = none. */
  activeReq(): ActiveReq | null;
  /**
   * `text` shows a dialog decided within the live card's re-issue block (`LiveDialogCards.decidedOn`), on a screen not
   * repainted yet: no card for it. No read.
   */
  decided(text: string): boolean;
}

export class ConsentDialogCard {
  /**
   * The consent dialog standing in the pane that herdr does not report as a block. While it is set, the session state
   * goes out as `blocked`, its card stands and sends are held. It goes when the screen stops showing it (the
   * supervisor, or the read before a send once it shows no dialog: {@link consentDialogStands}), after an Esc that
   * went to a screen showing it ({@link escapeSent}), and when the pane enters a turn.
   */
  consentDialog: ScreenConsentDialogId | null = null;
  #consentSeq = 0;
  /**
   * The dialog whose card went out since {@link consentDialog} last changed; `null` while its first card is still
   * being built. A card cleared after that (a refused decision) does not count as standing: {@link restoreCard}.
   */
  #shownFor: ScreenConsentDialogId | null = null;
  readonly #port: ConsentDialogCardPort;

  constructor(port: ConsentDialogCardPort) {
    this.#port = port;
  }

  /**
   * Czy w panelu stoi dialog ZGODY CLI — świeży odczyt ekranu przed KAŻDĄ wysyłką.
   *
   * Bez tej bramki tekst wpadałby w kolejkę CLI za dialogiem: herdr widzi `idle`, `agent.prompt`
   * z `wait` kończy się timeoutem, watchdog melduje „utknęła", a wiadomość wychodzi sama po
   * zgodzie przy biurku (zmierzone na dwóch sesjach). Błąd odczytu = `false`: wysyłka
   * i tak zaraz odbije się o to samo gniazdo, a stała odmowa przy chwilowej awarii zostawiłaby
   * telefon bez wysyłki na dobre.
   *
   * The read notes what it shows ({@link #seenOn}): a consent dialog, or none once it shows no dialog at all. A read
   * that shows another dialog in the place of the dialog noted (the pause "Session paused", say) leaves it noted and
   * holds the send, as the supervisor reports a dialog again only when the dialog it reads changes: noted gone under
   * the pause, it would get no card back once the pause goes.
   *
   * @param onScreen gets the text of a successful read (a control command keeps it as the screen before its send)
   */
  async consentDialogStands(onScreen?: (text: string) => void): Promise<boolean> {
    let text: string;
    try {
      text = await this.#port.readScreen();
    } catch {
      return false;
    }
    if (this.#port.disposed()) return false;
    this.#port.noteStartDialog(text);
    onScreen?.(text);
    const seen = this.#seenOn(text);
    if (seen === 'covered') return this.consentDialog !== null;
    await this.noteConsentDialog(seen, text);
    return seen !== null;
  }

  /**
   * A change of the CLI consent dialog that stands: its card without the approve button, or the card cleared.
   * Idempotent: the same dialog twice gives no second card. A screen that shows a dialog decided within the live
   * card's re-issue block gets no card yet ({@link #publish}).
   *
   * @param screen the screen the dialog was recognized on (the excerpt for the card); without it (the supervisor's
   *   event carries the id alone) it is read here, fresh.
   */
  async noteConsentDialog(
    dialog: ScreenConsentDialogId | null,
    screen: string | null = null,
  ): Promise<void> {
    if (this.#port.disposed() || dialog === this.consentDialog) return;
    this.consentDialog = dialog;
    this.#shownFor = null;
    if (dialog === null) {
      this.#port.clearActive('dialog zgody CLI zniknął z ekranu');
      this.#port.emitState();
      return;
    }
    let text: string | null;
    if (screen === null) {
      text = await this.#port.readDialog(true);
    } else {
      // Ekran z bramki wysyłki wchodzi do cache'u jak każdy odczyt dialogu — zrzut odmowy
      // (`refusalDump`) bierze go stamtąd.
      this.#port.cacheScreen(screen);
      text = screen;
    }
    if (this.#port.disposed() || this.consentDialog !== dialog) return;
    this.#publish(dialog, text);
    this.#port.emitState();
  }

  /**
   * An Esc went to the pane: the dialog noted closes with it only when `screen`, the fresh read the Esc was judged on,
   * showed that dialog ({@link #seenOn}), or when there was no such read (`null`). A dialog over it on that screen (the
   * pause "Session paused", say) took the Esc instead: the dialog stays noted, so the pane keeps waiting and the
   * evaluations bring its card back once the screen shows it again ({@link restoreCard}).
   */
  async escapeSent(screen: string | null): Promise<void> {
    const dialog = this.consentDialog;
    if (dialog === null || (screen !== null && this.#seenOn(screen) !== dialog)) return;
    await this.noteConsentDialog(null);
  }

  /**
   * What a fresh `screen` shows of the dialog noted, the one judgement of a screen for it: the consent dialog it shows
   * by the rule that notes one (`standingConsentDialog`); `null` = no dialog at all, the prompt field in view
   * (`cliDialogOnScreen`); `covered` = another dialog in its place (the pause "Session paused", say) or a screen that
   * proves neither, which tells nothing of a dialog under it.
   */
  #seenOn(screen: string): ScreenConsentDialogId | null | 'covered' {
    const dialog = standingConsentDialog(screen);
    if (dialog !== null) return dialog;
    return cliDialogOnScreen(screen) === 'none' ? null : 'covered';
  }

  /**
   * Today's card comes back once its dialog stands on screen again. A refused decision clears the card while the
   * dialog stays noted (a Deny over the pause "Session paused" that took the dialog's place), and herdr reports the
   * pane idle, so no evaluation of a block builds the card again. An evaluation of such a pane with no card held for a
   * dialog whose card went out reads the screen (the cache while it is fresh) and publishes the card again when that
   * screen shows the dialog by the rule that noted it (`standingConsentDialog`); the pause or no dialog publishes none.
   * Nor does a dialog decided within the live card's re-issue block ({@link #publish}). The evaluations go on, so once
   * the block is over a dialog still standing gets its card back.
   */
  async restoreCard(): Promise<void> {
    const dialog = this.consentDialog;
    if (this.#port.disposed() || dialog === null || this.#shownFor !== dialog) return;
    if (this.#port.activeReq() !== null) return;
    const text = await this.#port.readDialog(false);
    if (text === null || this.#port.disposed() || this.consentDialog !== dialog || this.#shownFor !== dialog) return;
    if (this.#port.activeReq() !== null || standingConsentDialog(text) !== dialog) return;
    if (this.#publish(dialog, text)) this.#port.emitState();
  }

  /**
   * The card of `dialog` from the screen `text` replaces the card that stands. The one check of a decided dialog for
   * this card: a screen not repainted yet that still shows a dialog decided within the live card's re-issue block (a
   * live Enter or Esc that ended it, a decision of today's card) gets no card, which would take no key, as the dialog
   * gets no live card then. The dialog counts as shown all the same, so the evaluations bring its card back once the
   * block is over and it still stands ({@link restoreCard}). `false` = no card went out.
   */
  #publish(dialog: ScreenConsentDialogId, text: string | null): boolean {
    this.#shownFor = dialog;
    if (text !== null && this.#port.decided(text)) {
      this.#port.clearActive('consent dialog decided within the re-issue block');
      return false;
    }
    this.#consentSeq += 1;
    const reqId = `consent:${dialog}:${String(this.#consentSeq)}`;
    const origin: CardOrigin = { source: 'screen' };
    // Karta bez zatwierdzania = odmowa w dzienniku: suma odmów ma ją policzyć
    // razem z resztą „odpowiedz w terminalu", a zrzut ekranu wyjaśnia, co stało.
    auditRefusal(this.#port.refusals, 'consent-dialog', `${SCREEN_DIALOG_TOOL}:${dialog}`, 'degrade', undefined, {
      reqId, origin, diagnosis: { mismatchReason: null, ...dialogShapeOf(text) },
    });
    this.#port.clearActive('dialog zgody CLI');
    this.#port.showScreenDialog(
      reqId,
      'consent-dialog',
      text === null ? null : this.#port.snippet(text),
      origin,
    );
    return true;
  }
}
