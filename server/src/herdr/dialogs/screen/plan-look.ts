/**
 * The `ExitPlanMode` dialog with a plan in the look of Claude Code 2.1.341 (`measured/exitplanmode-2.1.341.txt`): the
 * title "Ready to code?" under the top rule, the plan in a `╌` frame, then a rule with the question "Would you like to
 * proceed?" right under it, the options and the footer with the plan file and the Esc segment. The sentence "Claude has
 * written up a plan and is ready to execute" that named the older look is gone, so this module proves the look from the
 * title and the question; the parser also requires the footer with the Esc segment (`planFooterOf` in `plan-file.ts`).
 * It reads the screen only; the dialog's name and identity stay with the parser.
 */
import type { DialogBlock } from './block.ts';
import { lineBelow } from './block.ts';
import { blockTopOf } from './region.ts';
import { SCREEN_SIGNATURES } from './signatures.ts';

const PROCEED_QUESTION = SCREEN_SIGNATURES.planProceedQuestion.pattern;
const READY_TITLE = SCREEN_SIGNATURES.planReadyTitle.pattern;

/**
 * Whether the block over the options is the question part of the plan dialog with a plan: an unambiguous block with no
 * title of its own whose first content line is the question, and the next bare block rule above it carries the title
 * "Ready to code?" as its first line. Any other line in either place, or a missing rule, gives `false`.
 */
export function planReadyLook(lines: readonly string[], block: DialogBlock, firstOption: number): boolean {
  if (block.ambiguous || block.title !== null || block.top === -1) return false;
  const question = lineBelow(lines, block.top, firstOption);
  if (question === -1 || !PROCEED_QUESTION.test((lines[question] ?? '').trim())) return false;
  const upper = blockTopOf(lines, block.top, { kinds: ['bare'] });
  if (upper === null) return false;
  const title = lineBelow(lines, upper.line, block.top);
  return title !== -1 && READY_TITLE.test((lines[title] ?? '').trim());
}
