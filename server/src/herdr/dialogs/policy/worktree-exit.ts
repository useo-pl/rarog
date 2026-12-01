/**
 * Exit dialog of a session in a Claude Code worktree: what the session restart needs to keep the worktree when `/exit`
 * meets that dialog. A pure function over the screen text: the dialog comes from the block (`readBlock`) and a closed
 * match of the title and both options, like `matchTerminalDialog`. The dialog is not on `TERMINAL_DIALOGS`, so its card
 * stays as it is. This module sends no key and decides nothing about the restart.
 */
import { readBlock } from '../layer2/read-block.ts';
import { SCREEN_SIGNATURES } from '../screen/signatures.ts';
import { closedOptionSet } from './terminal.ts';

const TITLE_PATTERN = SCREEN_SIGNATURES.worktreeExitTitle.pattern;

/** Keep first: the digit comes from the option this pattern hit. */
const OPTIONS = [
  SCREEN_SIGNATURES.worktreeExitKeepOption.pattern,
  SCREEN_SIGNATURES.worktreeExitRemoveOption.pattern,
] as const;

/**
 * The digit of the option that keeps the worktree, as drawn on the screen. `null` = no such dialog: another title,
 * another option set (a third option, a missing one), another dialog, or no block.
 */
export function worktreeKeepDigit(screen: string): string | null {
  const block = readBlock(screen);
  if (block === null || !TITLE_PATTERN.test(block.title.trim())) return null;
  return closedOptionSet(OPTIONS, block.options)?.[0]?.digit ?? null;
}
