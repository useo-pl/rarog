/**
 * Audit log fields of a card, a module of the herdr driver: the card origin and the dialog shape of an evaluation
 * without a decision, without content, and the type of one entry of the driver's audit log. The moment of writing an
 * entry stays in the facade `drivers/herdr-driver.ts`.
 */
import type { HerdrMode } from '@rarog/shared';
import type { MessageSource } from '@rarog/shared/rest';
import type { CliDialogClass } from '../../cli-version.ts';
import type { AnswerShape, AuditCaseShape, AuditOnlyRefuseReason, HerdrRefuseReason } from '../../herdr/audit.ts';
import type { CardOrigin, DegradeDiagnosis } from '../../herdr/dialogs/index.ts';

/**
 * Jeden wpis dziennika wysyłek. Pełny tekst skraca `herdr/audit.ts` (sha256 + 200 znaków).
 *
 * Pola KSZTAŁTU przypadku (`AuditCaseShape`: `reqId`, `source`, identyfikatory wywołania, podpowód,
 * liczba opcji, nagłówek, wiersze panelu) niosą wpisy `approve`, `degrade` i `refuse`.
 */
export interface HerdrAuditEntry extends AuditCaseShape {
  at: string;
  sessionId?: string;
  key: string;
  paneId: string;
  cwd: string;
  /**
   * `model_change` jest osobną metodą, a nie `prompt` z flagą: po kradzieży telefonu
   * pytanie „czy ktoś przestawił model konta" ma mieć własny grep, a nie tonąć wśród zdań
   * użytkownika. Wpisy są dwa — wysłana komenda i zatwierdzająca ją cyfra.
   *
   * `answer-hook` to odpowiedź oddana KANAŁEM HOOKA, a nie cyfrą: żaden klawisz
   * nie poszedł, ale sesja dostała treść — bez własnej metody ta droga byłaby w dzienniku
   * niewidoczna.
   *
   * `refuse` jest odwrotnością reszty: to jedyna metoda, przy której do panelu NIE
   * poszedł ani jeden bajt. Wpisy odmów są całą odpowiedzią na pytanie „czy ścieżka cyfrowa
   * realnie zawodzi" — bez nich dziennik ma same wysyłki i zero danych o porażkach.
   *
   * `block-card` to karta zbudowana z samego ekranu („karta bloku wystawiona”): odcisk, kształt ekranu i werdykt
   * polityki, bez treści (`blockCardRecord` w `herdr/dialogs/cards/build.ts`).
   */
  method: 'prompt' | 'send_keys' | 'approve' | 'model_change' | 'answer-hook' | 'refuse' | 'degrade' | 'block-card'
  | 'layer2-episode' | 'layer2-verify' | 'live-card' | 'live-none' | 'live-key' | 'live-verify';
  mode: HerdrMode;
  keys?: readonly string[];
  text?: string;
  /** Dla `refuse`/`degrade`: powód z zamkniętej listy — wpisy mają się sumować, nie opisywać. */
  reason?: HerdrRefuseReason | AuditOnlyRefuseReason;
  /** Dla `refuse` z `command-not-allowed`: sam pierwszy token odrzuconego tekstu. */
  command?: string;
  /** Dla `refuse` z odpowiedzi na pytanie: kształt odpowiedzi bez treści. */
  shape?: AnswerShape;
  /**
   * Co dokładnie zatwierdziła wysłana cyfra („Starting sessions from the phone: three powers” w `docs/security-model.md`).
   *
   * Dziennik ma odpowiadać na pytanie „co zatwierdzono", a nie „jaką cyfrę wysłano": `['1']`
   * bez kontekstu nie mówi nic, a `Bash` + `Yes` mówi wszystko. Pola są opcjonalne, bo niosą
   * je wyłącznie wpisy decyzji.
   */
  toolName?: string;
  optionLabel?: string;
  /**
   * Dla `approve`, `degrade` i `refuse` z kartą: klasa dialogu z rejestru sesji CLI, gdy w chwili wpisu
   * mówił `waiting` — suma odmów (`summarizeDegradeShapes` w `herdr/audit.ts`) ma z czego powiedzieć,
   * JAKICH dialogów Rarog nie czyta, a wpis decyzji — przy jakiej klasie poszła cyfra.
   */
  cliDialog?: CliDialogClass;
  /** Dla `answer-hook`: ile notatek pojechało w `annotations` — liczba, bez treści. */
  notes?: number;
  /** For `prompt`: who sent the message (`MessageBody.source`); absent = a message as any other. */
  sender?: MessageSource;
}

/** Append-only dziennik wszystkiego, co Rarog WYSŁAŁ do cudzego panelu. */
export interface HerdrAuditLog {
  log(entry: HerdrAuditEntry): void;
}

/** Część wpisu dziennika, którą zna miejsce wysyłki (reszta jest stała dla drivera). */
export type AuditDetails = Pick<
  HerdrAuditEntry,
  'method' | 'keys' | 'text' | 'toolName' | 'optionLabel' | 'reason' | 'shape' | 'cliDialog'
  | 'notes' | 'command' | 'sender'
> & AuditCaseShape;

/**
 * Pola pochodzenia karty do wpisu dziennika: tożsamość karty i źródło z `ActiveReq.origin`,
 * bez treści. Karta bez pochodzenia (`/model`, karta sprzed oceny) daje sam `reqId`.
 */
export function originFields(reqId: string | null, origin: CardOrigin | undefined): AuditCaseShape {
  return {
    ...(reqId === null ? {} : { reqId }),
    ...(origin === undefined ? {} : {
      source: origin.source,
      ...(origin.toolUseId === undefined ? {} : { toolUseId: origin.toolUseId }),
      ...(origin.promptId === undefined ? {} : { promptId: origin.promptId }),
      ...(origin.agentId === undefined ? {} : { agentId: origin.agentId }),
      ...(origin.budgetSource === undefined ? {} : { budgetSource: origin.budgetSource }),
      ...(origin.hookPaneRows === undefined ? {} : { hookPaneRows: origin.hookPaneRows }),
      ...(origin.hookPaneCols === undefined ? {} : { hookPaneCols: origin.hookPaneCols }),
    }),
  };
}

/** Pola kształtu dialogu do wpisu dziennika — wartość `null` znaczy „brak pola”. */
export function diagnosisFields(diagnosis: DegradeDiagnosis): AuditCaseShape {
  return {
    ...(diagnosis.mismatchReason === null ? {} : { mismatchReason: diagnosis.mismatchReason }),
    ...(diagnosis.headerVisible === null ? {} : { headerVisible: diagnosis.headerVisible }),
    ...(diagnosis.optionCount === null ? {} : { optionCount: diagnosis.optionCount }),
    dialogTitle: diagnosis.dialogTitle,
  };
}
