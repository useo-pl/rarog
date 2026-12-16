/**
 * The one key of a session restart that keeps a worktree: a fresh screen read, then the digit of the "keep" option of
 * the worktree exit dialog (`worktreeKeepDigit`) only if that read still shows the dialog, the caller still holds the
 * key and the driver lets a key go on that read. The driver runs it in its send queue and audits the key; this module
 * holds no state and sends nothing else.
 */
import type { WorktreeKeepResult } from '../types.ts';
import { worktreeKeepDigit } from '../../herdr/dialogs/index.ts';

/** Tool name of the key's audit entry: the screen dialog it answered. */
export const WORKTREE_EXIT_TOOL = 'dialog:worktree-exit';

/** What the key needs from the driver. */
export interface WorktreeKeyPort {
  /** The pane screen (detection source). */
  readScreen(): Promise<string>;
  /** The caller still wants the key (its restart stands, its time limit is not over); checked right before the send. */
  valid(): boolean;
  /**
   * `screen`, the fresh read, shows that the dialog may be answered already and a key now could go elsewhere (to a
   * prompt field that would take it, say). Judged after `valid()`, with nothing awaited from the read to the send.
   */
  keyBlocked(screen: string): boolean;
  /** Sends the digit and audits it; `false` = the send failed. */
  sendKey(digit: string): Promise<boolean>;
}

/**
 * `absent`: the read failed, shows no such dialog or `valid()` is false, so no key went; `kept` or `failed` after the
 * send. `failed` also when `keyBlocked` holds: no key went, but the dialog may be answered already, so the caller sends
 * it nothing more, as after a key that may have gone.
 */
export async function keepWorktreeKey(port: WorktreeKeyPort): Promise<WorktreeKeepResult> {
  let screen: string;
  try {
    screen = await port.readScreen();
  } catch {
    return 'absent';
  }
  const digit = worktreeKeepDigit(screen);
  if (digit === null || !port.valid()) return 'absent';
  if (port.keyBlocked(screen)) return 'failed';
  return await port.sendKey(digit) ? 'kept' : 'failed';
}
