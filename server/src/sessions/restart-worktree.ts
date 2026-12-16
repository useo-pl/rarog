/**
 * The worktree side of a session restart: when `/exit` meets the exit dialog of a session in a Claude Code worktree,
 * the worktree named by the transcript tail, its check against the card's directory on disk, and the one key that
 * keeps it, through the driver. The caller supplies the launch gates of the resume and keeps the latch of the key.
 * This module sends no Esc, starts no process and does not import `manager.ts`.
 */
import { join, sep } from 'node:path';
import type { SessionDriver } from '../drivers/types.ts';
import { DIRECT_DISK } from '../folder-gate/disk.ts';
import { isWorktreeName } from '../herdr/argv.ts';
import type { TranscriptWorktree } from '../herdr/jsonl-pending.ts';

/** The disk reads of the check: both go through the work-area disk port (`folder-gate/disk.ts`). */
export interface WorktreeDisk {
  realpath(path: string): Promise<string>;
  isDirectory(path: string): Promise<boolean>;
}

export const WORKTREE_DISK: WorktreeDisk = {
  realpath: (path) => DIRECT_DISK.call('realpathNative', { path }),
  isDirectory: async (path) => (await DIRECT_DISK.call('stat', { path })).isDirectory(),
};

/**
 * The resolved directory of the worktree `name` of the card directory `cwd`: `<cwd>/.claude/worktrees/<name>` when the
 * name passes `isWorktreeName`, the directory exists and its realpath lies strictly inside the realpath of `cwd` (a link
 * out of the card directory fails). `null` otherwise, also on any read error.
 */
export async function worktreeDirOf(
  cwd: string, name: string, disk: WorktreeDisk = WORKTREE_DISK,
): Promise<string | null> {
  if (!isWorktreeName(name)) return null;
  try {
    const root = await disk.realpath(cwd);
    const dir = await disk.realpath(join(cwd, '.claude', 'worktrees', name));
    if (!dir.startsWith(`${root}${sep}`) || !(await disk.isDirectory(dir))) return null;
    return dir;
  } catch {
    return null;
  }
}

/**
 * The name of the transcript's worktree when it is the card's own: {@link worktreeDirOf} holds and the transcript's
 * path resolves to that same directory. `null` otherwise.
 */
export async function keptWorktreeName(
  cwd: string, worktree: TranscriptWorktree, disk: WorktreeDisk = WORKTREE_DISK,
): Promise<string | null> {
  const dir = await worktreeDirOf(cwd, worktree.name, disk);
  if (dir === null) return null;
  const named = await disk.realpath(worktree.path).catch(() => null);
  return named === dir ? worktree.name : null;
}

/** What {@link keepWorktreeOnExit} needs from the restart. */
export interface WorktreeExitPort {
  /** The worktree of the conversation from its transcript tail; `null` = none, or nothing to read it with. */
  readonly transcriptWorktree: () => Promise<TranscriptWorktree | null>;
  /** The launch gates the resume with `--worktree <name>` will face; throws on a refusal. */
  readonly gates: (name: string) => void;
  /**
   * Time limit of each driver call. A late screen read counts as no dialog. A key call over the limit counts as no key
   * while it has not passed `valid` yet (from then on it can no longer send), and as a key that may have gone once it
   * has.
   */
  readonly limitMs: number;
  /** The restart still stands; the driver checks it right before the key. */
  readonly valid: () => boolean;
  readonly disk?: WorktreeDisk;
}

/**
 * The key that keeps the worktree, sent only when everything holds before it, in this order: the screen shows the
 * worktree exit dialog, the transcript names a worktree that passes {@link keptWorktreeName}, and the gates pass.
 * The driver reads the screen once more right before the key and sends it only if the dialog still stands and
 * `port.valid()` holds within the time limit.
 *
 * @returns the name when the key went, its send failed (it may have reached the pane) or the driver held it back over a
 *   dialog that may be answered already (`failed`), so the caller latches and sends no Esc; `null` when no key went
 *   otherwise: the caller then treats the dialog like any other question on exit
 */
export async function keepWorktreeOnExit(
  cwd: string, driver: Pick<SessionDriver, 'readWorktreeExit' | 'keepWorktreeOnExit'>, port: WorktreeExitPort,
): Promise<string | null> {
  if (driver.readWorktreeExit === undefined || driver.keepWorktreeOnExit === undefined) return null;
  if (!(await withinLimit(driver.readWorktreeExit(), port.limitMs, false))) return null;
  const worktree = await port.transcriptWorktree().catch(() => null);
  if (worktree === null) return null;
  const name = await keptWorktreeName(cwd, worktree, port.disk);
  if (name === null) return null;
  try {
    port.gates(name);
  } catch {
    return null;
  }
  // `committed`: the driver passed the check right before the send; `expired`: the limit ended before that.
  let committed = false;
  let expired = false;
  const result = await withinLimit(driver.keepWorktreeOnExit(() => {
    if (expired || !port.valid()) return false;
    committed = true;
    return true;
  }), port.limitMs, null);
  if (result === null) {
    // Over the limit or rejected: without the check passed no key can go any more, with it the key may have gone.
    expired = true;
    return committed ? name : null;
  }
  return result === 'absent' ? null : name;
}

/** `promise` settled within `ms`, else `fallback`; a rejection gives `fallback` too. */
async function withinLimit<T, F>(promise: Promise<T>, ms: number, fallback: F): Promise<T | F> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const late = new Promise<F>((resolveLate) => { timer = setTimeout(() => { resolveLate(fallback); }, ms); });
  try {
    return await Promise.race([promise.catch(() => fallback), late]);
  } finally {
    clearTimeout(timer);
  }
}
