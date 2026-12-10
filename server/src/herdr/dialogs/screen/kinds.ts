/**
 * Rodzaj dialogu z markerów stopki i nagłówka (te same, których używa herdr) oraz sygnatury dialogu planu
 * i nazwa nadawana przez Raroga dialogowi sieci sandboksa.
 */
import { SCREEN_SIGNATURES } from './signatures.ts';

/** Markery stopki dialogu zgody na narzędzie (`bash_permission_prompt`, `generic_…`). */
const TOOL_DIALOG_MARKERS: readonly string[] = SCREEN_SIGNATURES.toolDialogMarkers.pattern;

/** Markery nawigacji formularza `AskUserQuestion` (`live_blocked_form`). */
const QUESTION_NAV_MARKERS: readonly string[] = SCREEN_SIGNATURES.questionNavMarkers.pattern;

/** Stopka wyboru formularza `AskUserQuestion` — drugi warunek rodzaju `question` obok markera nawigacji. */
const QUESTION_SELECT_FOOTER = SCREEN_SIGNATURES.questionSelectFooter.pattern;

/**
 * Multi-select footer of the form in the `Ask` look (`space to toggle`): that form draws no `enter to select`, so
 * without this second footer it would fall to `other` and lose its card.
 */
const QUESTION_TOGGLE_FOOTER = SCREEN_SIGNATURES.questionToggleFooter.pattern;

/**
 * Sygnatura dialogu `ExitPlanMode` — jedno zdanie, zmierzone na żywo.
 *
 * Pełny ekran: „Claude has written up a plan and is ready to execute. Would you like to
 * proceed?" + TRZY opcje („Yes, and use auto mode" / „Yes, manually approve edits" / „Tell
 * Claude what to change"). Dopasowujemy sam nagłówek, bo etykiety opcji zmieniają się między
 * wersjami CLI, a cyfra i tak idzie z TREŚCI etykiety.
 */
export const PLAN_DIALOG_PATTERN = SCREEN_SIGNATURES.planDialog.pattern;

/**
 * „Exit plan mode?" — `ExitPlanMode` wywołany BEZ pliku planu. Inny dialog niż
 * z planem: tytuł, zdanie „Claude wants to exit plan mode" i dwie opcje (zrzut
 * `measured/exitplanmode-bez-planu-2.1.293.txt`). Bez tego wzorca parser widziałby tu `confirm`,
 * więc przy wpisie `ExitPlanMode` w jsonl karta kończyłaby się `mismatch/kind`.
 */
export const PLAN_EXIT_CONFIRM_PATTERN = SCREEN_SIGNATURES.planExitConfirm.pattern;

/** Nazwa „narzędzia" karty dialogu sieci sandboksa — nie istnieje w CLI, nadaje ją Rarog. */
export const SANDBOX_NETWORK_TOOL = 'SandboxNetwork';

export type ScreenDialogKind = 'tool' | 'question' | 'confirm' | 'other';

/** Rodzaj dialogu wyłącznie ze stopki i nagłówka — te same markery, których używa herdr. */
export function dialogKind(regionLower: string): ScreenDialogKind {
  if (TOOL_DIALOG_MARKERS.some((marker) => regionLower.includes(marker))) return 'tool';
  if (
    (regionLower.includes(QUESTION_SELECT_FOOTER) || regionLower.includes(QUESTION_TOGGLE_FOOTER))
    && questionNavigation(regionLower)
  ) {
    return 'question';
  }
  return 'other';
}

/** Tab bar of a one-question form in the `Ask` look (`Ask · Flavor`); group 1 is the question name. */
const ASK_BAR_SINGLE_PATTERN = SCREEN_SIGNATURES.askBarSingle.pattern;

/** Tab bar of a several-question form in the `Ask` look (`Ask  Flavor ✔   Cup   Submit`). */
const ASK_BAR_SEVERAL_PATTERN = SCREEN_SIGNATURES.askBarSeveral.pattern;

/** A region line that is never dialog content: blank, a horizontal rule or a box edge. */
function decoration(line: string): boolean {
  return line === '' || SCREEN_SIGNATURES.horizontalRule.pattern.test(line)
    || SCREEN_SIGNATURES.boxEdge.pattern.test(line);
}

/**
 * The tab bar of the `Ask` look heading the region: the FIRST content line of the region (trimmed region lines,
 * under the block rule) matched against the two bar shapes; `null` for any other first line.
 *
 * Only the first line counts: the CLI draws the bar right under the rule (Claude Code 2.1.341,
 * `measured/pytanie-jednokrotne-2.1.341.txt`), and the same text lower down (in the question body, in an option
 * description) was written by the agent.
 */
export function askBarOf(region: readonly string[]): { kind: 'single'; name: string } | { kind: 'several' } | null {
  const first = region.find((line) => !decoration(line));
  if (first === undefined) return null;
  const single = ASK_BAR_SINGLE_PATTERN.exec(first);
  if (single !== null) return { kind: 'single', name: (single[1] ?? '').trim() };
  return ASK_BAR_SEVERAL_PATTERN.test(first) ? { kind: 'several' } : null;
}

/** Whether the region carries the navigation footer of an `AskUserQuestion` form (lower-case region text). */
export function questionNavigation(regionLower: string): boolean {
  return QUESTION_NAV_MARKERS.some((marker) => regionLower.includes(marker));
}
