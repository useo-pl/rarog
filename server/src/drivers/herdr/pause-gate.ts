/**
 * Esc gate of the "Session paused" dialog (`docs/dialogs.md`, "CLI dialogs answered in the terminal"): the pause trace
 * that every dialog screen read leaves in the blocked state, and the fresh read right before an Esc that refuses
 * the key on a pause. It only judges; the driver facade sends or refuses the key. It does not import the facade.
 */
import { SESSION_PAUSED_DIALOG, parseOptions, sessionPausedDialog } from '../../herdr/dialogs/index.ts';
import type { TerminalDialogId } from '../../herdr/dialogs/index.ts';

/** What the gate needs from the driver facade. */
export interface PauseGatePort {
  /** `terminalDialog` of the card standing now; `undefined` = no card or not a listed dialog. */
  activeTerminalDialog(): TerminalDialogId | undefined;
  /** Number of the current blocked state. */
  blockedSeq(): number;
  /** Whether the pane is blocked now. */
  blockedNow(): boolean;
  /** A fresh dialog screen read past the cache; `null` = the read failed. */
  readFresh(): Promise<string | null>;
}

export class PauseGate {
  /**
   * Numer blokady, w której ostatni odczyt ekranu pokazał pauzę „Session paused” (`pauseBlocksEscape`);
   * `null` = żaden. Przeżywa odmowę Esc, zgaszoną kartę i odczyt bez dialogu (przemalowanie); zdejmuje go
   * dopiero odczyt z INNYM czytelnym dialogiem, a koniec blokady albo nowa blokada go unieważniają.
   */
  #pauseSeq: number | null = null;
  readonly #port: PauseGatePort;

  constructor(port: PauseGatePort) {
    this.#port = port;
  }

  /**
   * Czy `escape` trafiłby w pauzę „Session paused"?
   *
   * Esc zmierzono tylko na pauzie wywołanej atrapą API (CLI 2.1.322), bo prawdziwej pauzy nie wolno wywołać celowo
   * (to mechanizm bezpieczeństwa modelu), a pauza nie ma stopki, która by go nazywała. Dlatego „Odrzuć" i przerwanie
   * nie wysyłają na nią klawisza.
   *
   * Ekran czytamy ŚWIEŻO, tuż przed klawiszem (`readFresh` — ten sam ekran trafia do zrzutu odmowy),
   * przy każdej blokadzie (`blockedNow`): karta i ostatni odczyt nie dowodzą, że pauzy nie ma — dialog
   * potrafi się podmienić w miejscu, zanim ocena przeczyta ekran. Bez blokady
   * i bez podejrzenia Esc idzie jak dotąd, bez odczytu (przerwanie zwykłej tury). Podejrzenie pauzy to karta
   * pauzy albo ślad pauzy z odczytu w tej blokadzie (`#pauseSeq`, przeżywa odmowę i zgaszoną kartę).
   * Odmowa, gdy:
   * - pauza stoi na świeżym ekranie (`sessionPausedDialog` — każdy wariant, także spoza listy);
   * - przy podejrzeniu: odczyt się nie udał albo ekran nie pokazuje żadnego dialogu (przemalowanie) —
   *   nie wiadomo, czy pauza zeszła.
   * Inny czytelny dialog = pauza zeszła (ślad gaśnie w `notePause`), Esc idzie jak dotąd.
   *
   * @param force read the fresh screen also with no block and no suspicion: a `deny` bound to the live card of a pane
   *        herdr reports idle (a CLI consent dialog herdr does not block on) judges its Esc by this one read, so a
   *        pause that took the dialog's place refuses it as on a blocked pane
   * @returns `blocks` = odmowa; `text` = świeży ekran tej bramki (`null` bez odczytu albo po nieudanym), z którego
   *          „Odrzuć” po klawiszu poznaje zamknięty dialog (driver, `#clearHookAfterDecision`);
   *          `read`: the fresh read ran, so `text: null` with it means the read failed, without it that no read was
   *          made (no block, no suspicion and no `force`)
   */
  async pauseBlocksEscape(force = false): Promise<{ blocks: boolean; text: string | null; read: boolean }> {
    const suspected = this.#port.activeTerminalDialog() === SESSION_PAUSED_DIALOG
      || (this.#pauseSeq === this.#port.blockedSeq() && this.#port.blockedNow());
    if (!force && !suspected && !this.#port.blockedNow()) return { blocks: false, text: null, read: false };
    const text = await this.#port.readFresh();
    if (text === null) return { blocks: suspected, text: null, read: true };
    const fresh = parseOptions(text);
    return { blocks: fresh === null ? suspected : sessionPausedDialog(fresh), text, read: true };
  }

  /**
   * Ślad pauzy z KAŻDEGO odczytu ekranu dialogu (`#pauseSeq`): pauza zapisuje numer blokady, inny czytelny
   * dialog go zdejmuje, ekran bez dialogu (przemalowanie, odczyt w pół klatki) zostawia go bez zmian.
   */
  notePause(text: string): void {
    const dialog = parseOptions(text);
    if (dialog === null) return;
    this.#pauseSeq = sessionPausedDialog(dialog) ? this.#port.blockedSeq() : null;
  }
}
