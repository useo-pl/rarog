/**
 * Prompt field readers: the state and the text of the prompt field and whether queued prompts stand around it, read
 * from one screen with attributes. Pure functions over the screen text; the driver modules and the dialog rules call
 * them.
 */
import { SCREEN_SIGNATURES } from './signatures.ts';

/** Znak zachęty pola promptu `❯` w kolumnie 0 — wygląd CLI z rejestru sygnatur. */
const COMPOSER_PROMPT_PATTERN = SCREEN_SIGNATURES.composerPrompt.pattern;

/**
 * Stan composera odczytany z ekranu: `filled` / `empty` / `unknown`.
 *
 * Composer to OSTATNIA linia ekranu zaczynająca się od `❯` w kolumnie 0 (zmierzone
 * na żywym panelu): wysłane wiadomości w historii też renderują `❯` w kolumnie 0,
 * ale zawsze NAD composerem, a wskaźniki opcji dialogów (`❯ 1. Yes`, `❯ (current)`) są
 * wcięte. Brak takiej linii (stoi dialog pełnoekranowy, np. rewind) = `unknown` — wtedy
 * nie klikamy w ciemno. Błąd odczytu ekranu daje `unknown` po stronie fasady.
 *
 * Ekran ma tu przychodzić Z ATRYBUTAMI (`agent.read` w formacie `ansi`, źródło `visible` —
 * `detection` jest zawsze odarte z sekwencji), bo treść odróżniamy po
 * ATRYBUCIE, nie po samych znakach: Claude Code 2.1.258 wyświetla w pustym composerze
 * PODPOWIEDŹ następnego promptu jako tekst przyciemniony (SGR 2), tak jak placeholder
 * `Try "…"`. Odczyt bez atrybutów widziałby ją jako wpisany tekst, Rarog słałby parę `Esc Esc`
 * na PUSTE pole, para otwiera rewind, a rewind zjada każdą kolejną wysyłkę. Tekst wpisany przez człowieka albo wklejony
 * przez Raroga CLI nigdy nie przyciemnia — dlatego „pełny" = choć jeden znak niepusty POZA
 * przyciemnieniem. Na ekranie bez sekwencji ESC (testy, odczyt bez atrybutów)
 * cały tekst liczy się jako treść.
 */
export function composerStateFrom(screenText: string): 'filled' | 'empty' | 'unknown' {
  let composer: string | null = null;
  for (const line of screenText.split('\n')) {
    const cells = visibleCells(line);
    if (COMPOSER_PROMPT_PATTERN.test(cells.plain)) composer = cells.content.replace(COMPOSER_PROMPT_PATTERN, '').trim();
  }
  if (composer === null) return 'unknown';
  return composer === '' ? 'empty' : 'filled';
}

/**
 * Linia ramki pola promptu: kreska od KOLUMNY 0 (`────…`, bywa z nazwą sesji po `/rename`).
 * Bez `trim()` — linie szkicu CLI rysuje z wcięciem (fixture `composer-region-wrapped-2.1.283.ansi.txt`),
 * więc `  ──────` wpisane przez człowieka w treści nie jest ramką.
 */
const COMPOSER_RULE_RE = SCREEN_SIGNATURES.composerRule.pattern;

/**
 * Stan CAŁEGO pola promptu — bramka restartu sesji, nie para `Esc Esc`.
 *
 * `composerStateFrom` patrzy na jedną linię z `❯`, a pole bywa wieloliniowe: szkic zaczęty
 * od pustej linii (`\` + Enter) rysuje `❯` z pustym ogonem, a treść stoi w linii POD nim
 * (zmierzone na CLI 2.1.283, fixture `composer-region-leading-blank-2.1.283`).
 * Dla `Esc Esc` pomyłka „pusto" kosztuje jedno niewyczyszczone pole; dla restartu —
 * `/exit` dopisany za cudzym szkicem i wysłany do modelu jako prompt. Dlatego tutaj
 * czytamy cały obszar między dwiema liniami ramki, a niepewność to `unknown`:
 * - brak linii z `❯` w kolumnie 0 (stoi dialog) → `unknown`,
 * - brak ramki NAD albo POD tą linią (pole ucięte, inny układ ekranu) → `unknown`,
 * - choć jeden znak treści poza przyciemnieniem (SGR 2 — podpowiedź CLI) → `filled`.
 */
export function composerRegionState(screenText: string): 'filled' | 'empty' | 'unknown' {
  const region = composerRegionText(screenText);
  if (region === null) return 'unknown';
  return region.trim() !== '' ? 'filled' : 'empty';
}

/**
 * Treść CAŁEGO pola promptu — ten sam obszar i te same reguły co {@link composerRegionState} (linia z `❯`
 * w kolumnie 0 między dwiema liniami ramki, bez przyciemnionej podpowiedzi CLI, bez samego `❯`). Linie pola
 * łączy `\n`. `null` = obszaru nie da się wyznaczyć (dialog, brak ramki) — dokładnie wtedy, gdy stan to
 * `unknown`.
 *
 * Po co osobno: odczyt pola po turze (prompt zablokowany przez hook w trakcie tury) pyta, CZYJ tekst
 * stoi w polu. Porównanie z całym ekranem trafiałoby w historię rozmowy, gdzie wysłane prompty też stoją
 * za `❯`. Ekran potrafi zawierać sekrety — treść jest tylko porównywana, nigdy logowana.
 */
export function composerRegionText(screenText: string): string | null {
  const lines = screenText.split('\n').map((line) => visibleCells(line));
  let start = -1;
  lines.forEach((cells, index) => { if (COMPOSER_PROMPT_PATTERN.test(cells.plain)) start = index; });
  if (start < 1) return null;
  if (!COMPOSER_RULE_RE.test(lines[start - 1]?.plain ?? '')) return null;
  const end = lines.findIndex((cells, index) => (
    index > start && COMPOSER_RULE_RE.test(cells.plain)
  ));
  if (end < 0) return null;
  return lines.slice(start, end).map((cells, index) => (
    index === 0 ? cells.content.replace(COMPOSER_PROMPT_PATTERN, '') : cells.content
  )).join('\n');
}

const COMPOSER_QUEUE_HINT_RE = SCREEN_SIGNATURES.composerQueueHint.pattern;
const QUEUED_PROMPTS_MARKER = SCREEN_SIGNATURES.queuedPromptsMarker.pattern;
/** How far above the field's top rule the queued prompts' marker line may stand (spinner, blank lines, task list). */
const QUEUED_MARKER_LINES = 12;

/**
 * Whether the screen shows the CLI prompt queue around a normal prompt field (CLI 2.1.328,
 * `queue/measured/zabranie-*-przed-up`): the dimmed hint `Press up to edit queued…` as the only text of the field, or
 * the `ctrl+enter to send now` line under the queued prompts within {@link QUEUED_MARKER_LINES} lines above the
 * field's top rule. The `❯` rows of the queued prompts alone prove nothing: the prompt of the running turn is such a
 * row too. The hint counts only dimmed (screen with attributes): read without them it is field text.
 */
export function composerQueueShown(screenText: string): boolean {
  const lines = screenText.split('\n').map((line) => visibleCells(line));
  let start = -1;
  lines.forEach((cells, index) => { if (COMPOSER_PROMPT_PATTERN.test(cells.plain)) start = index; });
  if (start < 1 || !COMPOSER_RULE_RE.test(lines[start - 1]?.plain ?? '')) return false;
  const prompt = lines[start];
  const hint = prompt !== undefined && prompt.content.replace(COMPOSER_PROMPT_PATTERN, '').trim() === ''
    && COMPOSER_QUEUE_HINT_RE.test(prompt.plain.replace(COMPOSER_PROMPT_PATTERN, '').trim());
  const above = lines.slice(Math.max(0, start - 1 - QUEUED_MARKER_LINES), start - 1);
  return hint || above.some((cells) => cells.plain.toLowerCase().includes(QUEUED_PROMPTS_MARKER));
}

const COMPOSER_RULE_HISTORY_RE = SCREEN_SIGNATURES.composerRuleHistory.pattern;
const COMPOSER_RULE_CUT_RE = SCREEN_SIGNATURES.composerRuleCut.pattern;

/** The prompt field as {@link composerFieldView} reads it. */
export interface ComposerFieldView {
  /** Visible field text, lines joined by `\n`, without `❯` and without the dimmed CLI hint. */
  readonly text: string;
  /** The top rule says lines above are hidden (`↑ N`): `text` is only the bottom of the field. */
  readonly cutAtTop: boolean;
  /** The top rule carries a `History N/M` header: the field shows a history entry, not a draft. */
  readonly history: boolean;
}

/**
 * The prompt field, including the two shapes {@link composerRegionText} answers `null` for, measured on CLI 2.1.328
 * (`queue/measured/zabranie-*`):
 * - a field taller than the pane: the top rule is `─── ↑ 13 more ───` and the `❯` line is off screen, so the text
 *   is only the visible bottom (`cutAtTop`);
 * - a history entry: the top rule is `─── History 100/100 ───` (three dashes, not a `composerRule`), or, at 26
 *   columns, ` History 100/100 · ↑ 16 mo` with the entry cut at the top as well (`history`).
 *
 * A normal field gives exactly the {@link composerRegionText} text with both marks `false`; that reader stays the
 * gate of the restart and of the leftover verdicts, which must keep failing closed on these shapes. A header shape
 * counts only as the last field on screen: the text runs to the next `composerRule`, an uncut field starts with
 * `❯`, a cut one has no `❯` line, and no `❯` line or field header stands below it. Anything else is `null`.
 */
export function composerFieldView(screenText: string): ComposerFieldView | null {
  const lines = screenText.split('\n').map((line) => visibleCells(line));
  const isHeader = (plain: string): boolean => COMPOSER_RULE_HISTORY_RE.test(plain) || COMPOSER_RULE_CUT_RE.test(plain);
  let top = -1;
  let prompt = -1;
  lines.forEach((cells, index) => {
    if (isHeader(cells.plain)) top = index;
    if (COMPOSER_PROMPT_PATTERN.test(cells.plain)) prompt = index;
  });
  // The last field on screen wins: a header below the `❯` line the frame-to-frame reader starts from belongs to
  // a later field, and that field answers (or the read is `null` when it is incomplete).
  const region = composerRegionText(screenText);
  if (region !== null && top < prompt) return { text: region, cutAtTop: false, history: false };
  if (top < 0) return null;
  const end = lines.findIndex((cells, index) => index > top && COMPOSER_RULE_RE.test(cells.plain));
  if (end < 0) return null;
  if (lines.slice(end + 1).some((cells) => COMPOSER_PROMPT_PATTERN.test(cells.plain))) return null;
  const header = lines[top]?.plain ?? '';
  const cutAtTop = COMPOSER_RULE_CUT_RE.test(header);
  const field = lines.slice(top + 1, end);
  const prompts = field.filter((cells) => COMPOSER_PROMPT_PATTERN.test(cells.plain)).length;
  if (cutAtTop ? prompts !== 0 : prompts !== 1 || !COMPOSER_PROMPT_PATTERN.test(field[0]?.plain ?? '')) return null;
  const text = field.map((cells, index) => (
    index === 0 && !cutAtTop ? cells.content.replace(COMPOSER_PROMPT_PATTERN, '') : cells.content
  )).join('\n');
  return { text, cutAtTop, history: COMPOSER_RULE_HISTORY_RE.test(header) };
}

/**
 * Whether the screen shows the prompt field in any shape the readers here know: between its two rules
 * ({@link composerRegionText}), or cut at the top or showing a history entry ({@link composerFieldView}). Neither
 * reader covers the other: the first fails on the header shapes, the second on a header standing below the `❯` line
 * with no rule after it.
 */
export function promptFieldShown(screenText: string): boolean {
  return composerRegionText(screenText) !== null || composerFieldView(screenText) !== null;
}

/**
 * The first line of the prompt field under its top rule: the last line with `❯` in column 0, when a field rule stands
 * right above it, as the text after `❯` and the gap after it (a space, or the no-break space CLI 2.1.283 and 2.1.328
 * draw), dimmed characters too; `null` otherwise. Unlike {@link composerRegionText} it needs no bottom rule, so it
 * also reads a field whose bottom rule is off screen (the screen ends inside the field, or the read caught the field
 * before that rule), which {@link promptFieldShown} does not take for the field: the live card reads it there.
 */
export function promptFieldFirstLine(screenText: string): string | null {
  const lines = screenText.split('\n').map((line) => visibleCells(line).plain);
  const start = lines.findLastIndex((line) => COMPOSER_PROMPT_PATTERN.test(line));
  if (start < 1 || !COMPOSER_RULE_RE.test(lines[start - 1] ?? '')) return null;
  return (lines[start] ?? '').replace(COMPOSER_PROMPT_PATTERN, '').trim();
}

/**
 * Sekwencje sterujące terminala: SGR (`ESC[…m`), inne CSI, OSC (tytuł okna) — do zdjęcia
 * z linii ekranu. Zrzut `visible` herdr to wyrenderowana siatka, więc w praktyce trafia się
 * wyłącznie SGR; reszta jest tu na wypadek, gdyby herdr kiedyś oddał więcej.
 */
const TERMINAL_SEQUENCE = /\x1b\[([\d;]*)m|\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)?/g;

/**
 * Jedna linia ekranu rozbita na `plain` (wszystkie znaki widoczne, do rozpoznania KSZTAŁTU:
 * `❯` w kolumnie 0) i `content` (znaki widoczne POZA przyciemnieniem, do rozpoznania TREŚCI).
 *
 * Stan „przyciemniony" włącza SGR `2`, wyłącza `22` albo pełny reset (`0` lub pusty parametr).
 * Parametry koloru `38`/`48` mają podparametry (`5;n` albo `2;r;g;b`), w których `2` NIE jest
 * przyciemnieniem — trzeba je przeskoczyć, inaczej kolor 24-bitowy tekstu użytkownika
 * (`38;2;r;g;b`, tak CC koloruje `❯`) udawałby ghost i pełne pole wyglądałoby na puste.
 */
function visibleCells(line: string): { plain: string; content: string } {
  let plain = '';
  let content = '';
  let dim = false;
  let last = 0;
  for (const match of line.matchAll(TERMINAL_SEQUENCE)) {
    const chunk = line.slice(last, match.index);
    plain += chunk;
    if (!dim) content += chunk;
    last = match.index + match[0].length;
    if (match[1] !== undefined) dim = applySgrDim(match[1], dim);
  }
  const tail = line.slice(last);
  plain += tail;
  if (!dim) content += tail;
  return { plain, content };
}

/** Nowy stan przyciemnienia po parametrach jednej sekwencji SGR. */
function applySgrDim(params: string, dim: boolean): boolean {
  const codes = params === '' ? [0] : params.split(';').map((code) => Number(code));
  let next = dim;
  for (let i = 0; i < codes.length; i += 1) {
    const code = codes[i];
    if (code === 0) next = false;
    else if (code === 2) next = true;
    else if (code === 22) next = false;
    else if (code === 38 || code === 48) {
      // Kolor rozszerzony: `5;n` (1 podparametr) albo `2;r;g;b` (4 podparametry).
      i += codes[i + 1] === 5 ? 2 : codes[i + 1] === 2 ? 4 : 0;
    }
  }
  return next;
}
