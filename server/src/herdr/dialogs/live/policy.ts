/**
 * The live dialog card, key half: one function decides whether the server takes Enter for a dialog region
 * ({@link liveEnterWhy}), and the keys of the card follow from its answer ({@link liveKeys}). Esc is always there.
 *
 * Every doubt refuses Enter. The consent guards of the emergency approve button (`screenFallbackGuard`) apply to a
 * consent dialog in channel modes `main` and `all`; the guards of the card itself (`card`, `class`, a subagent's
 * dialog in `main`) do not, because the live card shows the dialog as the terminal does. No I/O.
 */
import { DIALOG_LIVE_KEYS } from '@rarog/shared';
import type { DialogLiveKey, RefuseReason } from '@rarog/shared';
import { hasCardHiddenChar } from '../../../hidden-chars.ts';
import { screenFallbackGuard } from '../screen-fallback.ts';
import type { ScreenFallbackFacts, ScreenFallbackGuard } from '../screen-fallback.ts';
import { SCREEN_SIGNATURES } from '../screen/signatures.ts';
import type { LiveRegion } from './view.ts';

/** The keys of the contract, named by their position in `DIALOG_LIVE_KEYS`. */
const [ESCAPE, UP, DOWN, ENTER] = DIALOG_LIVE_KEYS;

const LABEL_CUT = SCREEN_SIGNATURES.optionLabelCut.pattern;

export const LIVE_ESCAPE_KEY = ESCAPE;
export const LIVE_NAVIGATION_KEYS = [UP, DOWN] as const;
export const LIVE_ENTER_KEY = ENTER;

/**
 * Why the server does not take Enter, in the order the rule checks. A closed list: the audit log and the app read
 * the reason, so a new one needs an entry here and in {@link LIVE_REFUSE}.
 */
export const LIVE_ENTER_WHYS = [
  'level', 'no-cursor', 'cursors', 'cursor-off-options', 'options-scrolled', 'options-cut', 'hidden-char',
  'free-text', 'channel-mode', 'unjudged', 'hook-trace', 'hook-waits', 'hook-process', 'foreign-hook',
  'restart-grace', 'no-tool-use',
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
  'channel-mode': 'consent-dialog',
  unjudged: 'consent-dialog',
  'hook-trace': 'consent-dialog',
  'hook-waits': 'consent-dialog',
  'hook-process': 'consent-dialog',
  'foreign-hook': 'consent-dialog',
  'restart-grace': 'consent-dialog',
  'no-tool-use': 'no-jsonl',
};

/** What the server knows about the consent channel of the session; each `null` is a doubt. */
export interface LiveConsentFacts extends Pick<
  ScreenFallbackFacts, 'mode' | 'judged' | 'trace' | 'hookWaits' | 'hookRunning' | 'foreignHook' | 'restarting'
> {
  /** The transcript holds the `tool_use` entry of the call the dialog stands for. */
  readonly toolUse: boolean;
}

/** The facts of one Enter decision. */
export interface LiveEnterFacts {
  /** Level of the live card: `1` takes Enter only on a dialog with light guards, `2` on a consent dialog too. */
  readonly level: 1 | 2;
  /** A fresh `input` or `dialog` registry class with a readable channel mode; anything else is a consent dialog. */
  readonly light: boolean;
  readonly consent: LiveConsentFacts;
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

/** The reason for a consent guard the emergency button refuses on. */
function consentWhy(guard: ScreenFallbackGuard): LiveEnterWhy {
  switch (guard) {
    case 'judgement': return 'unjudged';
    case 'trace': return 'hook-trace';
    case 'hook': return 'hook-waits';
    case 'hook-running':
    case 'ps': return 'hook-process';
    case 'hook-list': return 'foreign-hook';
    case 'restart': return 'restart-grace';
    // `mode`, and the guards the fixed facts of `liveEnterWhy` rule out: a doubt about the channel refuses.
    default: return 'channel-mode';
  }
}

/** The first reason Enter is not taken, or `null` when it is. Esc is taken in every case. */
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
  if (facts.light) return null;
  const { consent } = facts;
  if (consent.mode === 'off' || consent.mode === 'shadow') return null;
  // The facts the live card does not have are fixed so that only the channel guards remain.
  const guard = screenFallbackGuard({ ...consent, cliDialog: 'permission', card: true, thread: 'main' });
  if (guard !== null) return consentWhy(guard);
  // The emergency button needs `ps` to answer only for a subagent's dialog; Enter on a consent dialog always does.
  if (consent.hookRunning === null) return 'hook-process';
  if (!consent.toolUse) return 'no-tool-use';
  return null;
}

/** The keys the server takes: all four with Enter, Esc alone on a consent dialog below level 2, else Esc and arrows. */
export function liveKeys(why: LiveEnterWhy | null): DialogLiveKey[] {
  if (why === null) return [LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS, LIVE_ENTER_KEY];
  if (why === 'level') return [LIVE_ESCAPE_KEY];
  return [LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS];
}
