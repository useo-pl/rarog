/**
 * The live dialog card model: from a raw pane screen and what the driver knows (level, place, registry class, a card
 * with buttons, consent channel facts), the card the server shows and the keys it takes, and its wire form.
 *
 * The region and its fingerprint come from `view.ts`, the Enter decision and the keys from `policy.ts`; here stand the
 * label under the cursor, its lasting effect, what Enter does on it and whether the key footer switches tabs with the
 * side keys. No I/O and no occurrence state: the `id` and the `rev` of a card come from the caller.
 */
import type { CliDialogClass, DialogLiveKey, DialogLiveSideKey, HerdrDialogLive, RefuseReason } from '@rarog/shared';
import { standingConsentDialog } from '../policy/consent.ts';
import { contentEscalates } from '../policy/escalation.ts';
import { optionPolicy } from '../policy/option-policy.ts';
import { matchTerminalDialog } from '../policy/terminal.ts';
import { promptFieldFirstLine, promptFieldShown } from '../screen/composer.ts';
import { NOTES_EDITING_MARKER, formFooter, formSubmitMode } from '../screen/form.ts';
import { askBarOf, dialogKind, questionNavigation } from '../screen/kinds.ts';
import { OPTION_BOX_GLYPH_PATTERN } from '../screen/options.ts';
import { HORIZONTAL_RULE_PATTERN } from '../screen/region.ts';
import { SCREEN_SIGNATURES } from '../screen/signatures.ts';
import type { StartDialogId } from '../screen/start-dialog.ts';
import { LIVE_REFUSE, liveEnterWhy, liveKeys, liveSideKeys } from './policy.ts';
import type { LiveConsentFacts, LiveEnterWhy } from './policy.ts';
import { LIVE_CURSOR, LIVE_REGION_WHYS, liveRegionWhy } from './view.ts';
import type { LiveRegion } from './view.ts';

export { LIVE_ENTER_KEY, LIVE_ESCAPE_KEY, LIVE_NAVIGATION_KEYS } from './policy.ts';

const OPTION_ROW = SCREEN_SIGNATURES.dialogOptionRow.pattern;
const KEY_HINT = SCREEN_SIGNATURES.keyHintLine.pattern;
const SETS_DEFAULT = SCREEN_SIGNATURES.footerSetsDefault.pattern;
const CHECKBOX = SCREEN_SIGNATURES.optionCheckbox.pattern;
const SUBMIT_ROW = SCREEN_SIGNATURES.formSubmitRow.pattern;
const NEGATIVE = SCREEN_SIGNATURES.negativeOption.pattern;
const CUSTOM_ANSWER = SCREEN_SIGNATURES.customAnswerOption.pattern;
/** The free-text row of the form in the `Ask` look (Claude Code 2.1.339+). */
const CUSTOM_ANSWER_ELSE = SCREEN_SIGNATURES.customAnswerOptionElse.pattern;
/** The `Ask` look footer while the cursor stands on the free-text row. */
const FREE_TEXT_FOOTER = SCREEN_SIGNATURES.questionFreeTextFooter.pattern;
const TAB_SWITCH = SCREEN_SIGNATURES.askTabSwitchSegment.pattern;
const SEGMENT_SEPARATOR = SCREEN_SIGNATURES.footerSegmentSeparator.pattern;

/** The checkbox glyphs of the form tab bar (☐ ☒ ☑), all of them: checking a box of the form turns ☐ into ☒. */
export const LIVE_TAB_GLYPHS = new RegExp(SCREEN_SIGNATURES.tabGlyph.pattern.source, 'gu');
/** The answered-tab marks of a tab bar in the `Ask` look (` ✔` after a tab name), all of them. */
export const LIVE_ANSWERED_TABS = new RegExp(SCREEN_SIGNATURES.askTabAnswered.pattern.source, 'gu');

/**
 * Where the dialog stands: in a session (with the registry class, `null` = the registry does not say `waiting`), or
 * in a pane before the session starts (with the start dialog signature, `null` = an unknown start dialog).
 */
export type LivePlace =
  | { readonly kind: 'session'; readonly cliDialog: CliDialogClass | null }
  | { readonly kind: 'start'; readonly startDialog: StartDialogId | null };

export interface LiveDialogInput {
  /**
   * `RAROG_DIALOG_LIVE`: `0` no live card, `1` no Enter on a consent dialog, `2` (the default) Enter on a consent
   * dialog too.
   */
  readonly level: 0 | 1 | 2;
  readonly place: LivePlace;
  /** The dialog has a card with buttons (the trust card, a layer 2 card): that card wins. */
  readonly ownCard: boolean;
  readonly consent: LiveConsentFacts;
}

/**
 * What stands on the phone next to a live card: the three shapes of today's card without buttons (a degraded consent
 * card or one without the approve button, a screen card of a dialog Rarog does not know, a card of a dialog answered in
 * the terminal), or no card for the dialog at all. A closed list: the audit log counts it.
 */
export const LIVE_CARD_SHAPES = ['degraded', 'screen-dialog', 'terminal', 'no-card'] as const;
export type LiveCardShape = (typeof LIVE_CARD_SHAPES)[number];

/**
 * What the verify read after a key of the live card saw: the cursor moved to another option (`cursor`), the dialog is
 * gone (`gone`), the same view unchanged (`same`), the same dialog with another print (`changed`), a dialog of another
 * class (`other-dialog`), or a failed read (`unknown`). A closed list: the audit log counts it.
 */
export const LIVE_VERIFY_OUTCOMES = ['cursor', 'gone', 'same', 'changed', 'other-dialog', 'unknown'] as const;
export type LiveVerifyOutcome = (typeof LIVE_VERIFY_OUTCOMES)[number];

/** What Enter does on the option under the cursor: choose it, toggle its checkbox, or submit the form. */
export type LiveEnterAction = 'choose' | 'toggle' | 'submit';

export interface LiveDialogView {
  /** The dialog region under the presentation ceiling. */
  readonly text: string;
  /** Fingerprint of the whole region with the cursor; it stays on the server with the view revision. */
  readonly print: string;
  /** The same fingerprint with the cursor glyph blanked (`LiveRegion.dialogPrint`): one value for one dialog. */
  readonly dialogPrint: string;
  /** The full label under the cursor; `null` exactly when Enter is not among the keys. */
  readonly cursorLabel: string | null;
  readonly keys: readonly DialogLiveKey[];
  /** The side keys the server takes as well; absent = none. */
  readonly extraKeys?: readonly DialogLiveSideKey[];
  /** Why Enter is not among the keys. */
  readonly why?: LiveEnterWhy;
  readonly refuse?: RefuseReason;
  /** The option under the cursor saves something (a setting, a mode, a permission); only with Enter. */
  readonly lasting?: boolean;
  /** The top of the dialog is off screen or cut by the ceiling: `N` lines, `null` = number unknown. */
  readonly hiddenAbove?: number | null;
  /** What Enter does; only with Enter. */
  readonly enter?: LiveEnterAction;
  /** The occurrence binds to the engine session, or to the pane before the session starts. */
  readonly bind: 'session' | 'pane';
}

const indent = (line: string): number => line.length - line.trimStart().length;

/**
 * The registry class of the place, which the Enter rule reads and the audit lines carry: in a session the registry's,
 * before the session starts `dialog` for a known start dialog and `permission` for an unknown one (the consent guards).
 */
export function liveClass(place: LivePlace): CliDialogClass | null {
  if (place.kind === 'session') return place.cliDialog;
  return place.startDialog === null ? 'permission' : 'dialog';
}

/**
 * Whether row `i` of the option zone continues the label of the option above it: indented to the label column at
 * least, not empty, not an option, a key hint or a rule.
 */
function continues(region: LiveRegion, i: number): boolean {
  const line = region.rows[i] ?? '';
  const trimmed = line.trim();
  return trimmed !== '' && indent(line) >= region.labelColumn && !region.options.some((option) => option.row === i)
    && !OPTION_ROW.test(line) && !KEY_HINT.test(trimmed) && !HORIZONTAL_RULE_PATTERN.test(trimmed);
}

/**
 * The rows of the label under the cursor, from the raw rows (gaps kept), each trimmed. A question form: the cursor row
 * alone, up to the frame of a preview box, because option descriptions stand in the label column under it. Other
 * dialogs: the cursor row and its continuation rows. The card joins them by one space.
 */
function cursorLabelRows(region: LiveRegion, question: boolean): string[] {
  const at = region.cursorRow;
  const row = region.rows[at] ?? '';
  const own = region.options.find((option) => option.row === at)?.label
    ?? row.slice(row.indexOf(LIVE_CURSOR) + LIVE_CURSOR.length).trim();
  if (question) {
    const box = own.search(OPTION_BOX_GLYPH_PATTERN);
    return [(box === -1 ? own : own.slice(0, box)).trim()];
  }
  const parts = [own.trim()];
  for (let i = at + 1; i < region.zoneEnd && continues(region, i); i += 1) parts.push((region.rows[i] ?? '').trim());
  return parts;
}

/**
 * Whether the option under the cursor has a lasting effect: an escalating label, a footer that says Enter saves the
 * default, a standing consent dialog (`standingConsentDialog`), or escalation markers in the dialog content above the
 * options (the operation frame stays out) with the cursor not on a declining option.
 */
function lasting(region: LiveRegion, label: string): boolean {
  const facts = { label, terminalDialog: null, multiSelect: false, notesEditing: false };
  if (optionPolicy(facts, 'hook').why === 'escalation') return true;
  if (region.footer !== null && SETS_DEFAULT.test(region.rows.slice(region.footer).join(' '))) return true;
  if (standingConsentDialog(region.rows.join('\n')) !== null) return true;
  const firstOption = region.options[0]?.row ?? 0;
  const body = region.rows.slice(region.bodyStart, firstOption).map((line) => line.trim());
  return !NEGATIVE.test(label) && contentEscalates(body);
}

/**
 * Numbered options 1..N whose last option declines and, with its continuation rows, ends the screen. These captures
 * have no key footer and end on a declining option: the WebFetch permission (`measured/zgoda-webfetch-2.1.322.txt`),
 * the sandbox network permission (`measured/zgoda-siec-2.1.328.txt`), exit plan mode without a plan
 * (`measured/exitplanmode-bez-planu-2.1.328.txt`), the model switch (`dialog-model-switch.txt`).
 */
function endsOnDecline(region: LiveRegion): boolean {
  const last = region.options.at(-1);
  if (!region.numbered || last === undefined || last.digit === null || !NEGATIVE.test(last.label)) return false;
  for (let i = last.row + 1; i < region.rows.length; i += 1) if (!continues(region, i)) return false;
  return true;
}

/**
 * The option set without a key footer is closed: a dialog of the terminal list matched with its whole option set, or
 * options that end on a declining one at the bottom of the screen.
 */
function closedSet(region: LiveRegion): boolean {
  const title = region.rows.find((row) => row.trim() !== '') ?? '';
  const options = region.options.flatMap((option) => (option.digit === null
    ? []
    : [{ digit: option.digit, label: option.label }]));
  return matchTerminalDialog(title, options) !== null || endsOnDecline(region);
}

/**
 * Whether the region is a question form: its key footer names the select and navigation keys of the form. Only the
 * footer counts, because the question and the option descriptions may carry the words of another dialog's footer
 * ("Do you want to proceed?"). The plan dialog's footer ("ctrl+g to edit in …") names neither.
 *
 * In the `Ask` look the cursor on the free-text row swaps the select key for `enter to confirm · ctrl+g to edit in
 * Nvim`; that footer counts only with the navigation footer and the `Ask` bar heading the region, because the plan
 * dialog also says "enter to confirm".
 */
function questionForm(region: LiveRegion): boolean {
  if (region.footer === null) return false;
  const footer = region.rows.slice(region.footer).join('\n').toLowerCase();
  if (dialogKind(footer) === 'question') return true;
  return footer.includes(FREE_TEXT_FOOTER) && questionNavigation(footer)
    && askBarOf(region.rows.slice(0, region.footer).map((row) => row.trim())) !== null;
}

/**
 * Whether the key footer of the region switches the tabs of a question form with the left and right arrows: one footer
 * row has the segment `←/→ to switch` between the middle dots, exactly. Only the footer counts, because an option
 * description may carry the words; a segment a wrap splits over two rows gives none. A segment that ends its row is
 * whole only when the footer ends there or the next row starts with a dot: otherwise the row may wrap a longer
 * segment right after the words.
 */
function tabSwitchFooter(region: LiveRegion): boolean {
  if (region.footer === null) return false;
  const rows = region.rows.slice(region.footer);
  const endsSegment = (next: string | undefined): boolean =>
    next === undefined || next.trim() === '' || next.trim().split(SEGMENT_SEPARATOR)[0]?.trim() === '';
  return rows.some((row, i) => {
    const segments = row.split(SEGMENT_SEPARATOR);
    return segments.some((segment, j) =>
      segment.trim() === TAB_SWITCH && (j < segments.length - 1 || endsSegment(rows[i + 1])));
  });
}

/**
 * Whether the cursor stands on the free-text row of a question form: the last numbered option of its block (no
 * numbered option under it above the next rule) whose label, without its checkbox, reads "Type something"
 * (`live/multi-form-free-text-2.1.332.txt`) or, in the `Ask` look, "Type something else". The row takes typed text, so Enter on it does not answer the form. The
 * preview variant adds no such row, so its last option is the author's even when it reads so.
 */
function freeTextRow(region: LiveRegion, question: boolean, cursorRow: string | undefined): boolean {
  if (!question || cursorRow === undefined || previewForm(region)) return false;
  const option = region.options.find((candidate) => candidate.row === region.cursorRow);
  if (option === undefined || option.digit === null) return false;
  const box = CHECKBOX.exec(cursorRow);
  const label = (box === null ? cursorRow : box[3] ?? '').trim();
  if (!CUSTOM_ANSWER.test(label) && !CUSTOM_ANSWER_ELSE.test(label)) return false;
  for (let i = option.row + 1; i < region.zoneEnd; i += 1) {
    if (HORIZONTAL_RULE_PATTERN.test((region.rows[i] ?? '').trim())) return true;
    if (region.options.some((candidate) => candidate.row === i && candidate.digit !== null)) return false;
  }
  return true;
}

/**
 * Whether a question form is in notes editing: `ctrl+g` in its footer next to a notes field. The notes field exists
 * only in the preview variant of the form (the notes marker in the footer or a preview frame on an option line,
 * `formSubmitMode`). Without it the phrase is no notes editing: Claude Code 2.1.332 adds "ctrl+g to edit in Vim" to
 * the footer of a multi-select form while the cursor stands on "Type something".
 */
function notesEditing(region: LiveRegion): boolean {
  return formFooter(region.rows).includes(NOTES_EDITING_MARKER) && previewForm(region);
}

/** Whether the form is the preview variant: the notes marker in its footer or a preview frame on an option line. */
function previewForm(region: LiveRegion): boolean {
  // `formSubmitMode` reads the rows as the parser keeps them: trimmed, the option line without the cursor.
  const rows = region.rows.map((row) => {
    const trimmed = row.trim();
    return trimmed.startsWith(LIVE_CURSOR) ? trimmed.slice(LIVE_CURSOR.length).trimStart() : trimmed;
  });
  return formSubmitMode(rows) === 'digit-enter';
}

/**
 * A numbered draft in a prompt field whose bottom rule is off screen (the screen ends inside the field, or the read
 * caught it before that rule; with that rule on screen `promptFieldShown` answers first): the field's first line,
 * right under its top rule, reads `1. …` after `❯` (`promptFieldFirstLine`) and no key footer stands under the
 * options. A dialog that draws its cursor in column 0 (a question form, the plan dialog) has its question between its
 * top rule and its first option, so its `❯` row right under a rule is a later option. Not recognised: a draft that
 * starts with another line (a question above the options), and a field whose top rule is off screen too. The region
 * is read only when that line reads `1. …`.
 */
function openDraft(screen: string): boolean {
  if (OPTION_ROW.exec(promptFieldFirstLine(screen) ?? '')?.[1] !== '1') return false;
  const region = liveRegionWhy(screen);
  return typeof region !== 'string' && region.footer === null;
}

/**
 * Whether a key now would go to the prompt field rather than to a dialog: the screen shows the field
 * (`promptFieldShown`: `❯` in column 0 between the two field rules, or a field cut at the top or showing a history
 * entry) or a numbered draft in a field whose bottom rule is off screen ({@link openDraft}). The one test of the live
 * card ({@link liveDialogWhy}) and of a Deny of today's card while the live card works for the pane.
 */
export function promptFieldTakesKeys(screen: string): boolean {
  return promptFieldShown(screen) || openDraft(screen);
}

/**
 * Why a screen gives no live card: the prompt field stands on it (`prompt-field`), the reasons of the region
 * (`LIVE_REGION_WHYS`), or a question form in notes editing (`notes-editing`: a key would type into the note). A closed
 * list.
 */
export const LIVE_SCREEN_WHYS = ['prompt-field', ...LIVE_REGION_WHYS, 'notes-editing'] as const;
export type LiveScreenWhy = (typeof LIVE_SCREEN_WHYS)[number];

/** The input of {@link liveDialogWhy}: a level above `0`; whether another card wins is the caller's to decide. */
export type LiveScreenInput = Omit<LiveDialogInput, 'level' | 'ownCard'> & { readonly level: 1 | 2 };

/**
 * The live card of a screen, or `null`: level `0`, a dialog with its own card, the prompt field on the screen, no
 * dialog with options on it, or a question form in notes editing (a key would type into the note).
 */
export function liveDialogView(screen: string, input: LiveDialogInput): LiveDialogView | null {
  if (input.level === 0 || input.ownCard) return null;
  const view = liveDialogWhy(screen, input as LiveScreenInput);
  return typeof view === 'string' ? null : view;
}

/**
 * The live card of a screen, or why the screen gives none. A screen whose prompt field would take a key gives none
 * ({@link promptFieldTakesKeys}: the field shown, or a numbered draft in a field whose bottom rule is off screen): a
 * numbered draft or entry in the field reads like the options of a dialog, while a key would go to the field (Enter
 * sends the draft as a prompt). No screen of the fixture corpus that gives a live card shows the field. Still read as
 * a dialog: a numbered draft in a field whose top rule is off screen, with its bottom rule on screen (the field starts
 * at the pane's top edge) or without it, and a draft that starts with another line in a field without its bottom rule.
 */
export function liveDialogWhy(screen: string, input: LiveScreenInput): LiveDialogView | LiveScreenWhy {
  if (promptFieldTakesKeys(screen)) return 'prompt-field';
  const region = liveRegionWhy(screen);
  if (typeof region === 'string') return region;
  const question = questionForm(region);
  if (question && notesEditing(region)) return 'notes-editing';

  const cls = liveClass(input.place);
  const labelRows = region.cursorRow === -1 ? [] : cursorLabelRows(region, question);
  const label = labelRows.join(' ');
  const why = liveEnterWhy({
    level: input.level,
    light: (cls === 'input' || cls === 'dialog') && input.consent.mode !== null,
    region,
    labelRows,
    closedSet: region.footer === null && closedSet(region),
    freeText: freeTextRow(region, question, labelRows[0]),
  });
  const multiSelect = region.options.some((option) => CHECKBOX.test(option.label));
  const enter: LiveEnterAction = CHECKBOX.test(label)
    ? 'toggle'
    : multiSelect && SUBMIT_ROW.test(label) ? 'submit' : 'choose';
  const keys = liveKeys(why);
  const extraKeys = liveSideKeys(keys, tabSwitchFooter(region));
  return {
    text: region.text,
    print: region.print,
    dialogPrint: region.dialogPrint,
    cursorLabel: why === null ? label : null,
    keys,
    ...(extraKeys.length === 0 ? {} : { extraKeys }),
    ...(why === null ? {} : { why, refuse: LIVE_REFUSE[why] }),
    ...(why === null && lasting(region, label) ? { lasting: true } : {}),
    ...(region.hiddenAbove === undefined ? {} : { hiddenAbove: region.hiddenAbove }),
    ...(why === null ? { enter } : {}),
    bind: input.place.kind === 'start' ? 'pane' : 'session',
  };
}

/** The wire field `herdrDialogLive` of a view, in the occurrence `id` at revision `rev`. */
export function liveDialogWire(view: LiveDialogView, id: string, rev: number): HerdrDialogLive {
  return {
    id,
    rev,
    text: view.text,
    cursorLabel: view.cursorLabel,
    keys: [...view.keys],
    ...(view.extraKeys === undefined ? {} : { extraKeys: [...view.extraKeys] }),
    ...(view.refuse === undefined ? {} : { refuse: view.refuse }),
    ...(view.lasting === undefined ? {} : { lasting: view.lasting }),
    ...(view.hiddenAbove === undefined ? {} : { hiddenAbove: view.hiddenAbove }),
  };
}
