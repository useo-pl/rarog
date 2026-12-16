/**
 * The live dialog card, key half: one function decides whether the server takes Enter for a dialog region
 * ({@link liveEnterWhy}), and the keys of the card follow from its answer ({@link liveKeys}): Esc and the arrows on
 * every card, Enter when the rule takes it. The side keys ({@link liveSideKeys}) join a card that takes the arrows when
 * its footer switches tabs with them.
 *
 * The screen guards refuse Enter on every dialog: they keep the option the card names as the one Enter sends. At level
 * `2` nothing else refuses it on a consent dialog: Enter is a plain key, and whether the owner uses it on a consent
 * dialog is his decision, as in the terminal. A dialog someone answered already gets no live card at all (the decided
 * dialogs of `drivers/herdr/live-dialog.ts`). No I/O.
 */
import { DIALOG_LIVE_KEYS, DIALOG_LIVE_SIDE_KEYS } from '@rarog/shared';
import type { DialogLiveKey, DialogLiveSideKey, RefuseReason } from '@rarog/shared';
import { hasCardHiddenChar } from '../../../hidden-chars.ts';
import type { ScreenFallbackFacts } from '../screen-fallback.ts';
import { SCREEN_SIGNATURES } from '../screen/signatures.ts';
import type { LiveRegion } from './view.ts';

/** The keys of the contract, named by their position in `DIALOG_LIVE_KEYS`. */
const [ESCAPE, UP, DOWN, ENTER] = DIALOG_LIVE_KEYS;
/** The side keys of the contract, named by their position in `DIALOG_LIVE_SIDE_KEYS`. */
const [LEFT, RIGHT] = DIALOG_LIVE_SIDE_KEYS;

const LABEL_CUT = SCREEN_SIGNATURES.optionLabelCut.pattern;

export const LIVE_ESCAPE_KEY = ESCAPE;
export const LIVE_NAVIGATION_KEYS = [UP, DOWN] as const;
export const LIVE_ENTER_KEY = ENTER;
export const LIVE_SIDE_KEYS = [LEFT, RIGHT] as const;

/**
 * Why the server does not take Enter, in the order the rule checks. A closed list: the audit log and the app read
 * the reason, so a new one needs an entry here and in {@link LIVE_REFUSE}.
 */
export const LIVE_ENTER_WHYS = [
  'level', 'no-cursor', 'cursors', 'cursor-off-options', 'options-scrolled', 'options-cut', 'hidden-char',
  'free-text',
] as const;
export type LiveEnterWhy = (typeof LIVE_ENTER_WHYS)[number];

/** The refusal word of the contract for each reason: the app builds its sentence from it. */
export const LIVE_REFUSE: Readonly<Record<LiveEnterWhy, RefuseReason>> = {
  level: 'terminal-only',
  'no-cursor': 'unreadable',
  cursors: 'unreadable',
  'cursor-off-options': 'unreadable',
  'options-scrolled': 'unreadable',
  'options-cut': 'unreadable',
  'hidden-char': 'unreadable',
  'free-text': 'terminal-only',
};

/** What the server knows of Rarog's consent channel for one Enter decision; a `null` mode is one it cannot read. */
export type LiveConsentFacts = Pick<ScreenFallbackFacts, 'mode'>;

/** The facts of one Enter decision. */
export interface LiveEnterFacts {
  /** Level of the live card: `1` takes Enter only on a dialog with light guards, `2` on a consent dialog too. */
  readonly level: 1 | 2;
  /** A fresh `input` or `dialog` registry class with a readable channel mode; anything else is a consent dialog. */
  readonly light: boolean;
  readonly region: LiveRegion;
  /**
   * The rows of the label under the cursor, each trimmed, the cursor row first (none when no cursor stands on the
   * options); the card joins them into its label.
   */
  readonly labelRows: readonly string[];
  /**
   * The option set without a footer is closed: a dialog of the terminal list matched with all its options, or options
   * that end on a declining one at the bottom of the screen.
   */
  readonly closedSet: boolean;
  /**
   * The cursor stands on the free-text row of a question form ("Type something"): the row takes typed text, so Enter
   * goes from the terminal only.
   */
  readonly freeText: boolean;
}

/** The first reason Enter is not taken, or `null` when it is. Esc and the arrows are taken in every case. */
export function liveEnterWhy(facts: LiveEnterFacts): LiveEnterWhy | null {
  if (!facts.light && facts.level < 2) return 'level';
  const { region } = facts;
  if (region.cursors === 0) return 'no-cursor';
  if (region.cursors > 1) return 'cursors';
  if (region.cursorRow === -1) return 'cursor-off-options';
  if (region.scrolled) return 'options-scrolled';
  if (!region.numbered || (region.footer === null && !facts.closedSet)) return 'options-cut';
  // A label row that ends in the cut mark does not show the option whole; a cut operation above the options does
  // not refuse (the region marks it with `hiddenAbove`).
  if (facts.labelRows.some((row) => LABEL_CUT.test(row))) return 'options-cut';
  if (hasCardHiddenChar(region.rows.join('\n')) || facts.labelRows.some((row) => hasCardHiddenChar(row))) {
    return 'hidden-char';
  }
  if (facts.freeText) return 'free-text';
  return null;
}

/** The keys the server takes: Esc and the arrows, with Enter when the rule takes it. */
export function liveKeys(why: LiveEnterWhy | null): DialogLiveKey[] {
  if (why === null) return [LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS, LIVE_ENTER_KEY];
  return [LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS];
}

/**
 * The side keys the server takes as well: left and right when the key footer switches the tabs of a question form
 * with them (`tabSwitch`) and the card takes the arrows; none otherwise.
 */
export function liveSideKeys(keys: readonly DialogLiveKey[], tabSwitch: boolean): DialogLiveSideKey[] {
  if (!tabSwitch || !LIVE_NAVIGATION_KEYS.every((key) => keys.includes(key))) return [];
  return [...LIVE_SIDE_KEYS];
}
