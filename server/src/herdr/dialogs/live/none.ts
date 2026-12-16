/**
 * Why a waiting pane got no live card, as the audit log counts it (`live-none`, `docs/dialogs.md`, "Live dialog card"):
 * the closed lists of the line, the shape of a screen in closed values, and the fingerprint a fresh screen gives for
 * each kind of card with buttons that stood in place of the live card.
 *
 * It measures only: nothing here decides whether the live card stands. No I/O; every screen pattern comes from the
 * signature registry or the parsers.
 */
import { readBlock } from '../layer2/read-block.ts';
import { cliDialogOnScreen } from '../presence.ts';
import { parseOptions } from '../screen/parse.ts';
import { SCREEN_SIGNATURES } from '../screen/signatures.ts';
import { trimmedLines } from '../screen/text.ts';
import { parseTrustArrowDialog } from '../screen/trust-arrow.ts';
import { LIVE_SCREEN_WHYS } from './model.ts';
import { LIVE_CURSOR, liveFooterOf } from './view.ts';
import type { LiveFooter } from './view.ts';

export { LIVE_FOOTERS } from './view.ts';
export type { LiveFooter } from './view.ts';

const OPTION_ROW = SCREEN_SIGNATURES.dialogOptionRow.pattern;

/** Prefix of a waiting episode key (`liveEpisode`). */
export const LIVE_EPISODE_PREFIX = 'le:';
/** A waiting episode key: the prefix and 12 lowercase hex digits (6 random bytes). */
export const LIVE_EPISODE_PATTERN = new RegExp(`^${LIVE_EPISODE_PREFIX}[0-9a-f]{12}$`, 'u');

/**
 * The last reason an episode had no live card: the screen's (`LIVE_SCREEN_WHYS`), a card with buttons that stands for
 * the dialog (`own-card`), a consent channel card (`channel-card`), a card held back (`held`), the grace of the block
 * (`block-grace`), the shield after an own answer or decision (`answer-shield`: the dialog it decided, or any dialog
 * in its block when no screen at hand showed that dialog), the re-issue block after a live Enter or Esc
 * (`reissue-block`), a consent channel card's answer to the dialog (`channel-answered`: it lies for the hook or the
 * hook took it), the scope of a read changed before it gave a reason (`scope-changed`: the engine session or
 * registry episode changed during the read, or the waiting ended during the episode's first read), or a failed read
 * (`read-failed`). A closed list.
 */
export const LIVE_NONE_WHYS = [
  ...LIVE_SCREEN_WHYS, 'own-card', 'channel-card', 'held', 'block-grace', 'answer-shield', 'reissue-block',
  'channel-answered', 'scope-changed', 'read-failed',
] as const;
export type LiveNoneWhy = (typeof LIVE_NONE_WHYS)[number];

/**
 * The card with buttons that stood for the dialog: a permission, a layer 2 card, a question, a known screen dialog, the
 * trust dialog without digits, or a card the live card module did not see published (`unseen`). A closed list.
 */
export const OWN_KINDS = ['permission', 'layer2', 'question', 'known', 'trust', 'unseen'] as const;
export type OwnKind = (typeof OWN_KINDS)[number];

/**
 * The card's fingerprint against the fresh screen's: the same (`same`), one of them missing (`unproven`), or both
 * there and not equal (`different`). A closed list.
 */
export const OWN_PROOFS = ['same', 'unproven', 'different'] as const;
export type OwnProof = (typeof OWN_PROOFS)[number];

/**
 * Which parser gives the fingerprint of a fresh screen for a kind of card: the dialog body of the option parser
 * (`body`: a permission, a known dialog, a question answered by a key), the layer 2 block (`block`), the trust dialog
 * without digits (`trust`), or none (`none`: a question answered through the hook stands for every tab of its call).
 */
export type OwnPrintSource = 'body' | 'block' | 'trust' | 'none';

/** The fingerprint `screen` gives under `source`; `null` = none. */
export function ownScreenPrint(screen: string, source: OwnPrintSource): string | null {
  switch (source) {
    case 'body': return parseOptions(screen)?.bodyPrint ?? null;
    case 'block': return readBlock(screen)?.print ?? null;
    case 'trust': return parseTrustArrowDialog(screen)?.bodyPrint ?? null;
    case 'none': return null;
  }
}

/** The card's fingerprint against the screen's ({@link OWN_PROOFS}). */
export function ownProofOf(card: string | null, screen: string | null): OwnProof {
  if (card === null || screen === null) return 'unproven';
  return card === screen ? 'same' : 'different';
}

/** The shape of one screen as the `live-none` line carries it: closed values, no screen text. */
export interface LiveScreenShape {
  /** A line starts with the cursor `❯` after its indent. */
  readonly cursor: boolean;
  /** The key footer ({@link LIVE_FOOTERS}); `key-segment` only while the screen shows no prompt field. */
  readonly footer: LiveFooter;
  /** A numbered option row stands on the screen. */
  readonly numbered: boolean;
  /** The prompt field stands on the screen (`cliDialogOnScreen` gives `none`). */
  readonly prompt: boolean;
}

export function liveScreenShape(screen: string): LiveScreenShape {
  const lines = trimmedLines(screen);
  const prompt = cliDialogOnScreen(screen) === 'none';
  const footer = liveFooterOf(screen);
  return {
    cursor: lines.some((line) => line.trimStart().startsWith(LIVE_CURSOR)),
    footer: footer === 'key-segment' && prompt ? 'none' : footer,
    numbered: lines.some((line) => OPTION_ROW.test(line)),
    prompt,
  };
}
