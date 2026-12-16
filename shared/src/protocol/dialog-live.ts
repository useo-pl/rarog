/**
 * Protocol contract, dialog card area: the closed lists behind the dialog fields of the session summary (known
 * dialogs, CLI dialog classes, refusal reasons, live card keys) and the fields themselves (`herdrDialog`,
 * `herdrDialogReason`, `herdrDialogScreen`, `cliDialog`, `herdrDialogLive`). `SessionSummary` extends
 * {@link SessionDialogFields}, and `sessionSummarySchema` spreads {@link sessionDialogFieldsShape} in the place of these
 * keys. The body and the answer of `POST /api/sessions/:id/dialog-key` live here too.
 *
 * Re-exported unchanged by `shared/src/protocol.ts`; code imports the names from there.
 */
import { z } from 'zod';

/**
 * Dialogi spoza jsonl, które Rarog ROZUMIE na tyle, żeby wystawić przyciski.
 *
 * Lista jest ZAMKNIĘTA i jest odbiciem `KNOWN_DIALOGS` z `server/src/herdr/screen.ts` — nie
 * rośnie „przy okazji". Dialog bez odpowiednika w jsonl to dokładnie ta sytuacja, w której
 * Rarog nie wie, co zatwierdza (zgoda MCP, wyjście z trybu plan), więc wszystko spoza tej
 * listy zostaje przy wycinku ekranu i „Odrzuć dialog" — bez przycisku zatwierdzania.
 */
export const KNOWN_DIALOG_IDS = ['trust', 'model'] as const;
export type KnownDialogId = (typeof KNOWN_DIALOG_IDS)[number];
export const knownDialogIdSchema = z.enum(KNOWN_DIALOG_IDS);

/**
 * Klasa dialogu, który rejestr sesji Claude Code zgłasza jako stojący.
 *
 * Serwer czyta ją z pola `waitingFor` pliku `~/.claude/sessions/<pid>.json` i tłumaczy dosłowne
 * nazwy CLI (`permission prompt`, `input needed`, `sandbox request`…) na te krótkie, własne nazwy
 * Raroga (`server/src/cli-version.ts`) — klient nazw CLI nie zna. `other` = dialog jest, tylko nie
 * wiadomo jaki. Lista stoi w protokole, bo czytają ją obie strony: serwer (czytnik, driver,
 * dziennik odmów) i klient (`SessionSummary.cliDialog`).
 */
export const CLI_DIALOG_CLASSES = [
  'permission', 'input', 'sandbox', 'worker', 'dialog', 'goal', 'other',
] as const;
export type CliDialogClass = (typeof CLI_DIALOG_CLASSES)[number];
export const cliDialogClassSchema = z.enum(CLI_DIALOG_CLASSES);

/**
 * Powody, dla których decyzja z telefonu NIE wyszła do panelu — ZAMKNIĘTA lista.
 *
 * Jedna unia obsługuje trzy rzeczy naraz i to jest cały powód, dla którego mieszka
 * w protokole, a nie po stronie serwera: kontrakt drivera (`DecisionOutcome`), dziennik
 * audytu (`method: "refuse"` — wpisy mają się SUMOWAĆ, `summarizeRefusals` serwera)
 * i ciało odpowiedzi 422 czytane przez klienta. Dwie równoległe listy rozjechałyby się przy
 * pierwszym nowym powodzie, a wtedy licznik odmów przestałby odpowiadać na pytanie
 * „czy ścieżka cyfrowa realnie zawodzi".
 *
 * Powody dzielą się na trzy grupy i tylko dwie ostatnie wracają kodem 422:
 * - **ocena karty** (`mismatch`, `unreadable`, `no-jsonl`) — Rarog nie umiał złożyć karty
 *   z przyciskami; nikt jeszcze o nic nie prosił, więc nie ma żądania, na które odpowiedzieć;
 * - **decyzja** (`multi-select` … `send-failed`) — człowiek tapnął, a klawisz nie wyszedł;
 * - **blokada** (`in-flight`) — powstaje w MANAGERZE, nie w driverze: decyzja o tej karcie
 *   właśnie leci z drugiego urządzenia. Do dziennika audytu nie trafia nigdy (`auditRefusal`
 *   woła wyłącznie driver), więc obietnicy „wpisy się SUMUJĄ" nie narusza.
 *
 * Lista stoi PRZED sekcją schematów, bo `sessionSummarySchema.herdrDialogReason` jej używa,
 * a `z.enum` czyta stałą w chwili budowy schematu.
 */
export const REFUSE_REASONS = [
  'mismatch', 'unreadable', 'no-jsonl', 'multi-select', 'no-digit', 'terminal-only',
  'screen-changed', 'stale-card', 'form-submit', 'send-failed', 'in-flight',
  /** Dialog ZGODY CLI (np. „Teach auto mode…") stoi w panelu, choć herdr widzi `idle`. */
  'consent-dialog',
] as const;

export type RefuseReason = (typeof REFUSE_REASONS)[number];

export const refuseReasonSchema = z.enum(REFUSE_REASONS);

/**
 * Keys the live dialog card sends to the dialog in the pane (`HerdrDialogLive.keys`): a closed list. An app decodes
 * the whole card only when it knows every key of it, so this list does not grow; a new key goes to a list of its own.
 */
export const DIALOG_LIVE_KEYS = ['escape', 'up', 'down', 'enter'] as const;
export type DialogLiveKey = (typeof DIALOG_LIVE_KEYS)[number];
export const dialogLiveKeySchema = z.enum(DIALOG_LIVE_KEYS);

/**
 * Side keys of the live dialog card (`HerdrDialogLive.extraKeys`): the left and right arrows that switch the tab of a
 * question form. A closed list; an app drops a side key it does not know and keeps the card.
 */
export const DIALOG_LIVE_SIDE_KEYS = ['left', 'right'] as const;
export type DialogLiveSideKey = (typeof DIALOG_LIVE_SIDE_KEYS)[number];
export const dialogLiveSideKeySchema = z.enum(DIALOG_LIVE_SIDE_KEYS);

/** Every key `POST /api/sessions/:id/dialog-key` takes: the keys of both lists. */
export const dialogKeyNameSchema = z.enum([...DIALOG_LIVE_KEYS, ...DIALOG_LIVE_SIDE_KEYS]);
export type DialogKeyName = z.infer<typeof dialogKeyNameSchema>;

/**
 * The live dialog card (`SessionSummary.herdrDialogLive`): the dialog region of the pane as text, refreshed while the
 * dialog stands, with the keys the server takes now.
 *
 * The server sends it next to the card without buttons, never in place of it: an app that does not know the field
 * shows that card. `id` names one occurrence of the card (bound to the engine session and the registry episode when the
 * server issued it); `rev` grows with every change of the view inside it. A key request names both, so a key aimed at
 * another view does not reach the pane.
 */
export const herdrDialogLiveSchema = z.object({
  /** The occurrence of the card, opaque to the client (the server issues `lv:` and 12 hex digits). */
  id: z.string().min(1),
  /** The view revision inside the occurrence. */
  rev: z.number().int().nonnegative(),
  /** The dialog region, top rule to the last footer line, capped by the server. */
  text: z.string(),
  /** The full label of the option under the cursor, with its continuation lines; `null` = Enter is not available. */
  cursorLabel: z.string().nullable(),
  /** The keys the server takes now. */
  keys: z.array(dialogLiveKeySchema),
  /** The side keys the server takes now as well; absent = none. */
  extraKeys: z.array(dialogLiveSideKeySchema).optional(),
  /** Why Enter is not available. */
  refuse: refuseReasonSchema.optional(),
  /** The option under the cursor has a lasting effect (settings, a mode). */
  lasting: z.boolean().optional(),
  /** The dialog is cut at the top: the number of hidden lines, `null` = cut, number unknown; absent = not cut. */
  hiddenAbove: z.number().int().min(1).nullable().optional(),
  /** The full operation from the transcript's `tool_use` entry, when Rarog knows it. */
  operation: z.string().optional(),
});
export type HerdrDialogLive = z.infer<typeof herdrDialogLiveSchema>;

/** Body of `POST /api/sessions/:id/dialog-key`: the occurrence and the view revision the device shows, and the key. */
export const dialogKeyBodySchema = z.object({
  id: z.string().min(1).max(64),
  rev: z.number().int().nonnegative(),
  key: dialogKeyNameSchema,
});
export type DialogKeyBody = z.infer<typeof dialogKeyBodySchema>;

/**
 * 200 of `POST /api/sessions/:id/dialog-key`: the key went out; `live` is the card from a fresh read after the key
 * (also when the screen did not change), `null` = the dialog closed.
 */
export const dialogKeyResponseSchema = z.object({
  live: herdrDialogLiveSchema.nullable(),
});
export type DialogKeyResponse = z.infer<typeof dialogKeyResponseSchema>;

/** The dialog fields of `SessionSummary`: a card without buttons and what Rarog knows about its dialog. */
export interface SessionDialogFields {
  /**
   * Dialog spoza jsonl ROZPOZNANY z zamkniętej listy sygnatur (`docs/security-model.md`, „Buttons only for dialogs Rarog UNDERSTANDS”).
   *
   * Sens pola jest wyłącznie taki: „Rarog wie, co stoi w panelu, więc wolno mu wystawić
   * przycisk zatwierdzania". Obecne tylko razem z `state === 'waiting-permission'` i tylko
   * dla dialogu, który NIE ma odpowiednika w jsonl (te mają pełną kartę zgody z `permId`).
   * BRAK pola = dialog nierozpoznany = wycinek ekranu i sam „Odrzuć dialog" — i to jest
   * bezpieczny wariant domyślny, także dla starszego serwera.
   */
  herdrDialog?: KnownDialogId;
  /**
   * DLACZEGO Rarog nie złożył karty z przyciskami — powód z tej samej zamkniętej listy,
   * którą liczy dziennik odmów (`REFUSE_REASONS`).
   *
   * Pole jest ADDYTYWNE i czysto informacyjne: o przyciskach decyduje wyłącznie
   * `herdrDialog`. Sens jest taki, że karta fallbacku ma powiedzieć „wielokrotny wybór
   * zrób w terminalu" zamiast jednego zdania na wszystkie przyczyny (`REFUSE_MESSAGES`).
   * Ustawia je ta sama ocena, która woła `auditRefusal`; znika razem z kartą.
   */
  herdrDialogReason?: RefuseReason;
  /**
   * CO WIDAĆ w panelu — ostatnie linie ekranu dialogu, bez ANSI, przycięte przez `snippet()`.
   *
   * Ta sama treść nie jedzie WIADOMOŚCIĄ SYSTEMOWĄ do transkryptu, bo tam zostawałaby na zawsze
   * — przy stojącym dialogu kilkanaście bloków w pół sekundy — a karta fallbacku nie pokazywałaby
   * z dialogu NICZEGO. Treść należy do karty, żyje tak długo jak ona i znika razem z nią (dokładnie jak `herdrDialogReason`).
   *
   * Pole jest ADDYTYWNE i czysto informacyjne — o przyciskach decyduje wyłącznie
   * `herdrDialog`. Niesie je tylko karta BEZ przycisków (fallback i karta zdegradowana).
   */
  herdrDialogScreen?: string;
  /**
   * JAKI dialog stoi w terminalu według rejestru sesji Claude Code — klasa, nie treść.
   *
   * Niesie je WYŁĄCZNIE karta bez decyzji (dialog nierozpoznany i karta zdegradowana) i tylko
   * wtedy, gdy rejestr mówi `waiting`: karta z przyciskami ma własną, pełną treść. Pole
   * ADDYTYWNE i czysto informacyjne, jak `herdrDialogReason` — o przyciskach decyduje
   * `herdrDialog`, cyfry jadą wyłącznie z ekranu. Ustawia je ta sama ocena drivera, która
   * stawia kartę, i znika razem z nią. Polszczyzna klas mieszka w kliencie.
   */
  cliDialog?: CliDialogClass;
  /**
   * The live dialog card ({@link herdrDialogLiveSchema}). Additive: it rides next to the card without buttons, and a
   * client without it shows that card.
   */
  herdrDialogLive?: HerdrDialogLive;
}

/** Schemas of {@link SessionDialogFields}, spread into `sessionSummarySchema` in the place of these keys. */
export const sessionDialogFieldsShape = {
  herdrDialog: knownDialogIdSchema.optional(),
  herdrDialogReason: refuseReasonSchema.optional(),
  herdrDialogScreen: z.string().optional(),
  cliDialog: cliDialogClassSchema.optional(),
  herdrDialogLive: herdrDialogLiveSchema.optional(),
};
