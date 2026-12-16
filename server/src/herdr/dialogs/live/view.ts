/**
 * The live dialog card, screen half: the dialog region of a raw pane screen (top rule to the last footer line), its
 * options, the cursor, the cut and scroll marks, the capped text and the fingerprint.
 *
 * It decides nothing: which keys the server takes stands in `policy.ts`, the label under the cursor and the card
 * fields in `model.ts`. No I/O; every screen pattern comes from the signature registry.
 */
import { createHash } from 'node:crypto';
import { LAYER2_EXCERPT_MAX_CHARS, LAYER2_EXCERPT_MAX_LINES } from '../layer2/card.ts';
import { withoutAutoDeny } from '../screen/auto-deny.ts';
import { lineBelow } from '../screen/block.ts';
import { headerAboveEdge, operationAbove } from '../screen/operation.ts';
import { HORIZONTAL_RULE_PATTERN, blockTopOf } from '../screen/region.ts';
import type { BlockTop } from '../screen/region.ts';
import { SCREEN_SIGNATURES } from '../screen/signatures.ts';
import { trimmedLines } from '../screen/text.ts';

const KEY_FOOTER = SCREEN_SIGNATURES.dialogKeyFooter.pattern;
const KEY_SEGMENT = SCREEN_SIGNATURES.dialogKeyFooterSegment.pattern;
const OPTION_ROW = SCREEN_SIGNATURES.dialogOptionRow.pattern;
const SESSION_NAME_EDGE = SCREEN_SIGNATURES.sessionNameEdge.pattern;
const SCROLL_MARK = SCREEN_SIGNATURES.listScrollMarker.pattern;
const HIDDEN_LINES = SCREEN_SIGNATURES.hiddenLinesMarker.pattern;
const OPERATION_RULE = SCREEN_SIGNATURES.operationRule.pattern;
const CHECKBOX = SCREEN_SIGNATURES.optionCheckbox.pattern;
const SUBMIT_ROW = SCREEN_SIGNATURES.formSubmitRow.pattern;
const PLAN_TITLE = SCREEN_SIGNATURES.planTitle.pattern;

/** The cursor glyph of a dialog option. */
export const LIVE_CURSOR = SCREEN_SIGNATURES.dialogCursorMark.pattern;

/** One option of the region. */
export interface LiveOption {
  /** Index into {@link LiveRegion.rows}. */
  readonly row: number;
  /** The digit as drawn; `null` in a dialog without digits. */
  readonly digit: string | null;
  /** The label as drawn: gaps kept, without the digit and the cursor. */
  readonly label: string;
}

/** The dialog region of one screen. Row numbers index {@link LiveRegion.rows}. */
export interface LiveRegion {
  /** From the line under the top rule (the top of the screen when no rule is visible) to the last footer line. */
  readonly rows: readonly string[];
  /** The options in screen order, at least one. */
  readonly options: readonly LiveOption[];
  /** Column where the option labels start; a continuation line of a label starts at it or further right. */
  readonly labelColumn: number;
  /** First row of the key footer; `null` = the options end the region (no footer, or one that is not the dialog's). */
  readonly footer: number | null;
  /** End of the option zone (exclusive): the footer, or the end of the region. */
  readonly zoneEnd: number;
  /** The digits run 1..N without a gap; always `true` for a dialog without digits. */
  readonly numbered: boolean;
  /** A list scroll marker stands at the options: the list shows part of them. */
  readonly scrolled: boolean;
  /** How many `❯` the region holds, in any column. */
  readonly cursors: number;
  /**
   * The row of the only cursor when it stands on an option row or on the Submit / Next row of a multi-select form;
   * `-1` otherwise (a description, the dialog content).
   */
  readonly cursorRow: number;
  /** First row of the dialog content under the last horizontal rule above the options (the frame stays out). */
  readonly bodyStart: number;
  /** The top of the dialog is off screen: `N` lines, or `null` = cut, number unknown; absent = not cut. */
  readonly hiddenAbove?: number | null;
  /** The region rows under the presentation ceiling, cut at the top. */
  readonly text: string;
  /** sha256 of the whole region with the cursor, without the auto-deny countdown. */
  readonly print: string;
  /**
   * sha256 of the whole region with every cursor glyph blanked, without the auto-deny countdown: one value for one
   * dialog whichever option the cursor stands on.
   */
  readonly dialogPrint: string;
}

const indent = (line: string): number => line.length - line.trimStart().length;

/** Lines that are never the content of a dialog: empty lines, horizontal rules, the session name edge. */
function chrome(line: string): boolean {
  const trimmed = line.trim();
  return trimmed === '' || HORIZONTAL_RULE_PATTERN.test(trimmed) || SESSION_NAME_EDGE.test(trimmed);
}

/** Column of the digit of an option row, from the parts the registry pattern captured. */
function digitColumn(line: string, match: RegExpExecArray): number {
  return line.length - (match[2] ?? '').length - 2 - (match[1] ?? '').length;
}

/**
 * First line of the block of non-empty lines that ends on the last line: an option row, a line with the cursor, a
 * rule or an empty line ends the block.
 */
function footerBlockStart(lines: readonly string[], last: number): number {
  let top = last;
  while (top >= 0) {
    const line = lines[top] ?? '';
    const trimmed = line.trim();
    const ends = trimmed === '' || OPTION_ROW.test(line) || line.includes(LIVE_CURSOR)
      || HORIZONTAL_RULE_PATTERN.test(trimmed);
    if (ends) break;
    top -= 1;
  }
  return top + 1;
}

/**
 * First line of the key footer under the options, or `-1`. The footer is the highest key footer line in the block of
 * non-empty lines that ends on the last line ({@link footerBlockStart}).
 */
function footerStart(lines: readonly string[], last: number): number {
  for (let i = footerBlockStart(lines, last); i <= last; i += 1) if (KEY_FOOTER.test((lines[i] ?? '').trim())) return i;
  return -1;
}

/**
 * The key footer of a screen as the live card log counts it: a line that starts with a key (`key-first`, the footer
 * the region reads), a line whose segment after a middle dot reads `<key> to …` under an option list of the region's
 * parsers, no further right than the options and with no rule between them (`key-segment`), or neither (`none`). A
 * closed list. A `key-segment` footer gives no region: it is measured only.
 */
export const LIVE_FOOTERS = ['key-first', 'key-segment', 'none'] as const;
export type LiveFooter = (typeof LIVE_FOOTERS)[number];

/** The key footer of a raw pane screen ({@link LIVE_FOOTERS}); the caller adds what tells a dialog from a field. */
export function liveFooterOf(screen: string): LiveFooter {
  const lines = trimmedLines(screen);
  const last = lines.findLastIndex((line) => !chrome(line));
  if (last === -1) return 'none';
  if (footerStart(lines, last) !== -1) return 'key-first';
  const from = footerBlockStart(lines, last);
  let at = -1;
  for (let i = from; i <= last && at === -1; i += 1) if (KEY_SEGMENT.test(lines[i] ?? '')) at = i;
  if (at === -1) return 'none';
  const found = optionsAbove(lines, at, true);
  if (found === null || indent(lines[at] ?? '') > found.column) return 'none';
  const option = found.options.at(-1)?.line ?? -1;
  const ruled = lines.slice(option + 1, at).some((line) => HORIZONTAL_RULE_PATTERN.test(line.trim()));
  return ruled ? 'none' : 'key-segment';
}

interface Found {
  /** Each option with its absolute screen line. */
  readonly options: readonly { readonly line: number; readonly digit: string | null; readonly label: string }[];
  /** Column the footer may not pass: the digit column, or the label column without digits. */
  readonly column: number;
  readonly labelColumn: number;
  readonly numbered: boolean;
  readonly digits: boolean;
}

/**
 * Numbered options: the last "1." row above `end` sets the digit column; the options are the rows in that column. A
 * list cut at the top has no "1." row: its lowest option row sets the column and the rows in it from the top of the
 * screen are the options, whose digits then do not run from 1.
 */
function numberedOptions(lines: readonly string[], end: number): Found | null {
  let one = -1;
  let first: RegExpExecArray | null = null;
  let lowest = -1;
  let lowestMatch: RegExpExecArray | null = null;
  for (let i = end - 1; i >= 0 && one === -1; i -= 1) {
    const match = OPTION_ROW.exec(lines[i] ?? '');
    if (match === null) continue;
    if (lowestMatch === null) {
      lowest = i;
      lowestMatch = match;
    }
    if (match[1] === '1') {
      one = i;
      first = match;
    }
  }
  const anchor = first ?? lowestMatch;
  if (anchor === null) return null;
  const head = lines[first === null ? lowest : one] ?? '';
  const column = digitColumn(head, anchor);
  const options: { line: number; digit: string; label: string }[] = [];
  for (let i = first === null ? 0 : one; i < end; i += 1) {
    const line = lines[i] ?? '';
    const match = OPTION_ROW.exec(line);
    if (match === null || digitColumn(line, match) !== column) continue;
    options.push({ line: i, digit: match[1] ?? '', label: match[2] ?? '' });
  }
  const numbered = options.every((option, k) => option.digit === String(k + 1));
  return { options, column, labelColumn: head.length - (anchor[2] ?? '').length, numbered, digits: true };
}

/**
 * Options without digits ("Teach auto mode", the trust dialog): the rows in the label column of the cursor, contiguous
 * around it (empty lines between them included). A choice needs two of them. A numbered option row is never one of
 * them, so a numbered list cut above its "1." row stays a numbered list, and rows right under a numbered option row
 * (no empty line between) that start at its label column or further right continue that option, so they make no
 * choice.
 */
function digitlessOptions(lines: readonly string[], end: number): Found | null {
  const cursor = lines.slice(0, end).findLastIndex((line) => line.trimStart().startsWith(LIVE_CURSOR));
  if (cursor === -1) return null;
  const row = lines[cursor] ?? '';
  if (OPTION_ROW.test(row)) return null;
  const after = row.slice(row.indexOf(LIVE_CURSOR) + LIVE_CURSOR.length);
  const labelColumn = row.length - after.trimStart().length;
  if (after.trim() === '') return null;
  const inColumn = (i: number): boolean => {
    const line = lines[i] ?? '';
    return line.trim() !== '' && indent(line) === labelColumn && !OPTION_ROW.test(line);
  };
  const walk = (from: number, step: 1 | -1): number[] => {
    const found: number[] = [];
    for (let i = from; i >= 0 && i < end; i += step) {
      if (inColumn(i)) found.push(i);
      else if ((lines[i] ?? '').trim() !== '') break;
    }
    return found;
  };
  const at = [...walk(cursor - 1, -1).reverse(), cursor, ...walk(cursor + 1, 1)];
  if (at.length < 2) return null;
  const above = lines[(at[0] ?? cursor) - 1] ?? '';
  const option = OPTION_ROW.exec(above);
  if (option !== null && above.length - (option[2] ?? '').length <= labelColumn) return null;
  const options = at.map((line) => ({
    line, digit: null, label: line === cursor ? after.trim() : (lines[line] ?? '').trim(),
  }));
  return { options, column: labelColumn, labelColumn, numbered: true, digits: false };
}

/**
 * The options above line `end`: the numbered ones, or, with `digitless` (a footer starts at `end`), a choice without
 * digits below the last numbered row, whose numbered rows above it are content or scrollback then.
 */
function optionsAbove(lines: readonly string[], end: number, digitless: boolean): Found | null {
  const numbered = numberedOptions(lines, end);
  const plain = digitless ? digitlessOptions(lines, end) : null;
  const below = plain !== null && (plain.options[0]?.line ?? -1) > (numbered?.options.at(-1)?.line ?? -1);
  return below ? plain : numbered;
}

/**
 * The top rule of the dialog block above the first option, or `null` when it is off screen. The nearest block rule
 * (the operation frame is passed over) is the top, but the plan dialog draws a second rule of the same width between
 * the plan text and its question: the identical rule right above, with the plan title under it, is the top then. An
 * identical rule with anything else under it stands in the scrollback above the dialog. A rule above an operation
 * frame whose own top is cut off belongs to the frame's content or the scrollback, and a rule under an operation frame
 * with no block rule above that frame is the inner rule of a dialog taller than the pane (`measured/exitplanmode.txt`
 * without its first rows): neither counts.
 */
function topRule(lines: readonly string[], firstOption: number): BlockTop | null {
  let top = blockTopOf(lines, firstOption);
  const higher = top === null ? null : blockTopOf(lines, top.line);
  if (top !== null && higher !== null && lines[higher.line] === lines[top.line]) {
    const title = lineBelow(lines, higher.line, top.line);
    if (PLAN_TITLE.test((lines[title] ?? '').trim())) top = higher;
  }
  if (top !== null) {
    const above = blockTopOf(lines, top.line)?.line ?? -1;
    if (lines.slice(above + 1, top.line).some((line) => OPERATION_RULE.test(line.trim()))) return null;
  }
  const from = top?.line ?? -1;
  for (let frame = firstOption - 1; frame > from; frame -= 1) {
    if (!OPERATION_RULE.test((lines[frame] ?? '').trim())) continue;
    return headerAboveEdge(lines, frame + 1, operationAbove(lines, frame + 1)) ? null : top;
  }
  return top;
}

/**
 * Whether the cursor row is the Submit or Next row of a multi-select form: the word alone in the label column, with
 * options whose labels start with a checkbox. An option description stands further right or left of that column.
 */
function submitRow(row: string, found: Found): boolean {
  const after = row.slice(row.indexOf(LIVE_CURSOR) + LIVE_CURSOR.length);
  return SUBMIT_ROW.test(after.trim()) && row.length - after.trimStart().length === found.labelColumn
    && found.options.some((option) => CHECKBOX.test(option.label));
}

/** Rows under the presentation ceiling (60 lines, 4000 characters), cut at the top, and how many were cut. */
function capped(rows: readonly string[]): { readonly text: string; readonly cut: number } {
  let cut = Math.max(0, rows.length - LAYER2_EXCERPT_MAX_LINES);
  let text = rows.slice(cut).join('\n');
  while (text.length > LAYER2_EXCERPT_MAX_CHARS && cut < rows.length - 1) {
    cut += 1;
    text = rows.slice(cut).join('\n');
  }
  return { text, cut };
}

/**
 * Why a screen gives no dialog region: nothing but chrome on it (`empty`), no option rows (`no-options`), options
 * without digits whose only key line is a hint under an option (`footer-as-hint`), numbered options without a footer
 * whose last screen line is neither an option nor under the labels (`tail-not-option`). A closed list.
 */
export const LIVE_REGION_WHYS = ['empty', 'no-options', 'footer-as-hint', 'tail-not-option'] as const;
export type LiveRegionWhy = (typeof LIVE_REGION_WHYS)[number];

/** The dialog region of a raw pane screen; `null` = no dialog with options on it. */
export function liveRegion(screen: string): LiveRegion | null {
  const region = liveRegionWhy(screen);
  return typeof region === 'string' ? null : region;
}

/** The dialog region of a raw pane screen, or why there is none. */
export function liveRegionWhy(screen: string): LiveRegion | LiveRegionWhy {
  const lines = trimmedLines(screen);
  const last = lines.findLastIndex((line) => !chrome(line));
  if (last === -1) return 'empty';
  let footer = footerStart(lines, last);
  const found = optionsAbove(lines, footer === -1 ? last + 1 : footer, footer !== -1);
  if (found === null) return 'no-options';
  // A key line indented past the options is a hint under an option (the plan's "shift+tab to approve…"), no footer.
  if (footer !== -1 && indent(lines[footer] ?? '') > found.column) footer = -1;
  if (footer === -1) {
    // Options without digits are found only above a footer, so here that footer was a hint.
    if (!found.digits) return 'footer-as-hint';
    const end = lines[last] ?? '';
    const onOption = found.options.some((option) => option.line === last);
    if (!onOption && (indent(end) < found.labelColumn || HORIZONTAL_RULE_PATTERN.test(end.trim()))) {
      return 'tail-not-option';
    }
  }
  const firstOption = found.options[0]?.line ?? last;
  const top = topRule(lines, firstOption);
  const start = top === null ? 0 : top.line + 1;
  const rows = lines.slice(start, last + 1);
  const zoneEnd = (footer === -1 ? last + 1 : footer) - start;
  const first = firstOption - start;

  let marker: number | null = null;
  let scrolled = false;
  for (let i = Math.max(0, first - 1); i < zoneEnd; i += 1) {
    const trimmed = (rows[i] ?? '').trim();
    const count = HIDDEN_LINES.exec(trimmed);
    if (count !== null) marker ??= Number(count[1]);
    else if (SCROLL_MARK.test(trimmed)) scrolled = true;
  }

  const cursors = rows.reduce((sum, row) => sum + row.split(LIVE_CURSOR).length - 1, 0);
  const cursorAt = rows.findIndex((row) => row.trimStart().startsWith(LIVE_CURSOR));
  const placed = found.options.some((option) => option.line - start === cursorAt)
    || (cursorAt >= first && cursorAt < zoneEnd && submitRow(rows[cursorAt] ?? '', found));
  const cursorRow = cursors === 1 && placed ? cursorAt : -1;
  const ruleAbove = rows.slice(0, first).findLastIndex((row) => HORIZONTAL_RULE_PATTERN.test(row.trim()));

  const { text, cut } = capped(rows);
  let hidden: number | null | undefined;
  if (marker !== null) hidden = marker + cut;
  else if (top === null) hidden = null;
  else hidden = cut > 0 ? cut : undefined;
  return {
    rows,
    options: found.options.map((option) => ({ row: option.line - start, digit: option.digit, label: option.label })),
    labelColumn: found.labelColumn,
    footer: footer === -1 ? null : footer - start,
    zoneEnd,
    numbered: found.numbered,
    scrolled,
    cursors,
    cursorRow,
    bodyStart: ruleAbove + 1,
    ...(hidden === undefined ? {} : { hiddenAbove: hidden }),
    text,
    print: sha256(withoutAutoDeny(rows).join('\n')),
    dialogPrint: sha256(withoutAutoDeny(rows).join('\n').replaceAll(LIVE_CURSOR, ' ')),
  };
}

const sha256 = (text: string): string => createHash('sha256').update(text).digest('hex');
