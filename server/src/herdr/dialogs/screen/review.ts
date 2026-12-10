/**
 * Ekran PRZEGLĄDU odpowiedzi formularza („Review your answers” + „Submit answers”): rozpoznanie ekranu
 * i pary „pytanie → odpowiedzi” czytane z surowych linii.
 */
import { askBarOf } from './kinds.ts';
import { OPTION_LINE_PATTERN } from './options.ts';
import type { ScreenOption } from './options.ts';
import type { ScreenDialog } from './parse.ts';
import { SCREEN_SIGNATURES } from './signatures.ts';
import { clean } from './text.ts';

/** Nagłówek ekranu przeglądu odpowiedzi — zmierzony (`…-multi-live-review.txt`). */
const REVIEW_HEADER_PATTERN = SCREEN_SIGNATURES.reviewHeader.pattern;

/** Opcja, którą ekran przeglądu wysyła zebrane odpowiedzi. */
const REVIEW_SUBMIT_PATTERN = SCREEN_SIGNATURES.reviewSubmit.pattern;

/**
 * Ekran PRZEGLĄDU odpowiedzi formularza — warunek NEGATYWNY sygnatury multi-select.
 *
 * Po zaznaczeniu pozycji i „Submit" formularz wielokrotny pokazuje podsumowanie
 * („Review your answers" + lista wybranych + „Ready to submit your answers?") z DWIEMA
 * zwykłymi opcjami: „1. Submit answers" / „2. Cancel". Checkboxów tu nie ma, ale pasek
 * zakładek dalej niesie „✔ Submit" — pierwszy człon sygnatury nr 2 z {@link formMultiSelect}.
 * Bez tego warunku ostatni krok formularza (jedna cyfra, żadnego `space`) zostawał kartą
 * „odpowiedz w terminalu", choć jest dokładnie tym, co Rarog umie zrobić uczciwie.
 *
 * Warunki są DWA i oba muszą trafić: samo zdanie w scrollbacku (agent cytujący „Review your
 * answers") nie ma prawa rozbroić sygnatury multi-select prawdziwego formularza.
 *
 * The review screen in the `Ask` look (CLI 2.1.339 and later, {@link askReviewScreen}) has no "Review your answers"
 * line and counts as well.
 */
export function isReviewScreen(
  region: readonly string[], options: readonly ScreenOption[],
): boolean {
  if (!submitsAnswers(options)) return false;
  return region.some((line) => REVIEW_HEADER_PATTERN.test(line.trim())) || askReviewScreen(region, options);
}

/** Whether one of the options is the review's `Submit answers`. */
function submitsAnswers(options: readonly ScreenOption[]): boolean {
  return options.some((option) => REVIEW_SUBMIT_PATTERN.test(option.label));
}

/** The free-text row of a form in the `Ask` look; the review screen draws none. */
const CUSTOM_ANSWER_ELSE_PATTERN = SCREEN_SIGNATURES.customAnswerOptionElse.pattern;

/**
 * Whether the options carry the `Ask` look free-text row: every question tab draws it, the review screen does not
 * (`measured/wielopytaniowy-przeglad-2.1.341.txt`), so a tab whose author wrote "Submit answers" is no review.
 */
function freeTextRow(options: readonly ScreenOption[]): boolean {
  return options.some((option) => CUSTOM_ANSWER_ELSE_PATTERN.test(option.label.trim()));
}

/** Tab bar of a several-question form in the `Ask` look — the top of the review's pair lines. */
const ASK_BAR_SEVERAL_PATTERN = SCREEN_SIGNATURES.askBarSeveral.pattern;

/** Answer line of the review in the `Ask` look (`Flavor:   Chocolate`): group 1 the tab name, group 2 the answer. */
const REVIEW_PAIR_LINE_PATTERN = SCREEN_SIGNATURES.reviewPairLine.pattern;

/**
 * Whether every content line is a review answer line (`<tab>:  <answer>`), with at least one of them; blank lines
 * do not count.
 */
function reviewPairLines(lines: readonly string[]): boolean {
  const content = lines.map((line) => line.trim()).filter((line) => line !== '');
  return content.length > 0 && content.every((line) => REVIEW_PAIR_LINE_PATTERN.test(line));
}

/**
 * The review screen in the `Ask` look: the several-question bar heads the region ({@link askBarOf}), only
 * `<tab>:  <answer>` lines stand between the bar and the options, and one option is `Submit answers` (measured:
 * `measured/wielopytaniowy-przeglad-2.1.341.txt`). The bar is the CLI's own line under the rule, the submit option
 * the second proof; the pair lines keep a several-question tab whose author labelled an option "Submit answers" a
 * question form, because its question text is not a list of pairs.
 */
export function askReviewScreen(region: readonly string[], options: readonly ScreenOption[]): boolean {
  if (askBarOf(region)?.kind !== 'several' || !submitsAnswers(options) || freeTextRow(options)) return false;
  const bar = region.findIndex((line) => ASK_BAR_SEVERAL_PATTERN.test(line.trim()));
  const firstOption = region.findIndex((line) => OPTION_LINE_PATTERN.test(line.trim()));
  return firstOption > bar && reviewPairLines(region.slice(bar + 1, firstOption));
}

/**
 * To samo rozpoznanie na GOTOWYM dialogu (dla `resolveOptions`, które regionu już nie ma):
 * ekran przeglądu parsuje się jako `confirm`, a jego treść ZACZYNA SIĘ nagłówkiem przeglądu
 * (oba zrzuty: `…-multiq-review.txt`, `…-multi-live-review.txt`). Warunki znów są DWA.
 *
 * Eksport: rezerwa formularza bez blokady herdr uznaje ekran przeglądu
 * za dalszy ciąg TEGO SAMEGO formularza — bez tego gasła na jego ostatnim kroku.
 */
export function isReviewDialog(dialog: ScreenDialog): boolean {
  if (dialog.kind !== 'confirm' || dialog.question === null) return false;
  return isReviewForm({ question: dialog.question.question, options: dialog.options });
}

/**
 * To samo rozpoznanie na formularzu z `resolveOptions` (`questionForm`) — dla pary
 * „pytanie → odpowiedź" na karcie przeglądu. Rodzaj (`confirm`) sprawdza wołający.
 *
 * In the `Ask` look the text holds only the `<tab>:  <answer>` lines (the bar left it as the header): a `confirm`
 * with that text gets it only from {@link askReviewScreen} in `parseOptions`, because a generic confirmation needs a
 * question mark the pair lines do not carry.
 */
export function isReviewForm(
  form: { question: string; options: readonly ScreenOption[] },
): boolean {
  if (!submitsAnswers(form.options)) return false;
  const lines = form.question.split('\n');
  return REVIEW_HEADER_PATTERN.test((lines[0] ?? '').trim()) || (!freeTextRow(form.options) && reviewPairLines(lines));
}

/** Pytanie na liście przeglądu — `● treść`. */
const REVIEW_QUESTION_PATTERN = SCREEN_SIGNATURES.reviewQuestion.pattern;

/** Odpowiedź na liście przeglądu — `→ wartość`; przy wielokrotnym wyborze kilka linii. */
const REVIEW_ANSWER_PATTERN = SCREEN_SIGNATURES.reviewAnswer.pattern;

/** Para ekranu przeglądu: treść pytania i odpowiedzi w kolejności rysowania. */
export interface ScreenReviewPair {
  question: string;
  answers: string[];
}

/**
 * Pary „pytanie → odpowiedzi" z ekranu przeglądu formularza albo `null`.
 *
 * Czytamy SUROWE linie ekranu z wcięciem, nie linie już przycięte przez parser: w nich zawinięte
 * pytanie albo odpowiedź traciłoby dalszy ciąg (linia bez `●`/`→` nie należałaby do niczego). CLI
 * rysuje listę w kolumnach (`● ` od 1, `→ ` od 3; fixture `dialog-askuserquestion-multiq-review.txt`),
 * a zawinięty tekst ciągnie się wcięty pod swoim początkiem. Zasady:
 *
 * - lista zaczyna się pod OSTATNIM nagłówkiem przeglądu (dialog stoi na dole ekranu, wyżej
 *   bywa scrollback z cytatem tego zdania);
 * - linia wcięta, bez `●`/`→`, dokleja się spacją do ostatniego elementu (pytania albo
 *   odpowiedzi) — to jest zawinięcie przez wąski panel;
 * - pusta linia albo linia od kolumny 0 kończy listę („Ready to submit your answers?", opcje).
 *
 * Odpowiedź bez pytania nad sobą i pytanie bez odpowiedzi to ekran, którego nie rozumiemy —
 * `null`, a karta pokazuje wtedy dosłowną treść (fail-closed na treści, nie
 * na decyzji: opcje i cyfry karty i tak pochodzą z ekranu).
 */
export function reviewPairsFrom(text: string): ScreenReviewPair[] | null {
  const lines = clean(text).split('\n').map((line) => line.replace(/[ \t]+$/, ''));
  let start = -1;
  for (let i = lines.length - 1; i >= 0; i -= 1) {
    if (REVIEW_HEADER_PATTERN.test((lines[i] ?? '').trim())) {
      start = i + 1;
      break;
    }
  }
  // The dialog stands at the bottom: an `Ask` bar below the last old-look header is the current review, and the
  // header above it is scrollback.
  const bar = lines.findLastIndex((line) => ASK_BAR_SEVERAL_PATTERN.test(line.trim()));
  if (start === -1 || bar >= start) return askReviewPairs(lines);
  const pairs: ScreenReviewPair[] = [];
  let last: 'question' | 'answer' | null = null;
  for (let i = start; i < lines.length; i += 1) {
    const raw = lines[i] ?? '';
    const trimmed = raw.trim();
    if (trimmed === '') {
      // Puste linie PRZED listą (odstęp pod nagłówkiem) są normalne; po niej — koniec listy.
      if (pairs.length === 0) continue;
      break;
    }
    const pair = pairs[pairs.length - 1];
    if (REVIEW_QUESTION_PATTERN.test(trimmed)) {
      pairs.push({ question: trimmed.replace(REVIEW_QUESTION_PATTERN, '').trim(), answers: [] });
      last = 'question';
    } else if (REVIEW_ANSWER_PATTERN.test(trimmed)) {
      if (pair === undefined) return null;
      pair.answers.push(trimmed.replace(REVIEW_ANSWER_PATTERN, '').trim());
      last = 'answer';
    } else if (/^\s/.test(raw) && pair !== undefined) {
      // Zawinięcie: dalszy ciąg ostatniego elementu, wcięty pod jego początkiem.
      if (last === 'answer') {
        const index = pair.answers.length - 1;
        pair.answers[index] = `${pair.answers[index] ?? ''} ${trimmed}`;
      } else {
        pair.question = `${pair.question} ${trimmed}`;
      }
    } else {
      break;
    }
  }
  if (pairs.length === 0) return null;
  return pairs.every((pair) => pair.question !== '' && pair.answers.length > 0) ? pairs : null;
}

/**
 * Pairs of the review in the `Ask` look: the `<tab>:  <answer>` lines under the LAST several-question bar of the
 * screen, up to the first blank line after them. The left side is the tab name (the screen shows no question
 * text), the right side one answer string: several ticked answers and a wrapped line were not measured, so a line
 * that is neither a pair nor blank gives `null` (the card keeps the literal text).
 */
function askReviewPairs(lines: readonly string[]): ScreenReviewPair[] | null {
  const bar = lines.findLastIndex((line) => ASK_BAR_SEVERAL_PATTERN.test(line.trim()));
  if (bar === -1) return null;
  const pairs: ScreenReviewPair[] = [];
  for (const line of lines.slice(bar + 1)) {
    const trimmed = line.trim();
    if (trimmed === '') {
      if (pairs.length === 0) continue;
      break;
    }
    const pair = REVIEW_PAIR_LINE_PATTERN.exec(trimmed);
    if (pair === null) return null;
    pairs.push({ question: (pair[1] ?? '').trim(), answers: [(pair[2] ?? '').trim()] });
  }
  return pairs.length === 0 ? null : pairs;
}
