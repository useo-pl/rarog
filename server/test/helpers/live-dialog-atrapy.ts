/**
 * Shared rig of the live dialog card tests (`docs/dialogs.md`, "Live dialog card"): the screens they stand on and a
 * waiting pane of the real herdr driver on a driven clock, with the field the manager would hold folded from the
 * driver events.
 */
import { readFileSync } from 'node:fs';
import { appendFile } from 'node:fs/promises';
import { join } from 'node:path';
import type { HerdrDialogLive } from '@rarog/shared';
import type { CliWaitingSignal } from '../../src/cli-version.ts';
import type { HerdrDriverDeps } from '../../src/drivers/herdr-driver.ts';
import type { DriverEvent } from '../../src/drivers/types.ts';
import type { HerdrStartPhase } from '../../src/herdr/types.ts';
import { FIXTURES, drivenClock, makeDriver, toolUseLine, userLine, waitFor } from './herdr-driver-atrapy.ts';
import type { Fixture } from './herdr-driver-atrapy.ts';

const MARK = '\n--- ekran ---\n';

/** The screen of a capture: the part under its header mark, or the whole file without one. */
export function screenOf(name: string): string {
  const raw = readFileSync(join(FIXTURES, name), 'utf8');
  const at = raw.indexOf(MARK);
  return at < 0 ? raw : raw.slice(at + MARK.length);
}

/** A dialog with digits no signature knows and no transcript entry: a screen card without buttons. */
export const UNKNOWN = [
  '⏺ Working on it.', '', '─'.repeat(80), '  New workspace setup', '',
  '  Claude Code will prepare this folder for a new workspace.', '',
  '  ❯ 1. Continue', '    2. Stop', '', '  Enter to confirm · Esc to cancel',
].join('\n');
/** The same dialog with the cursor on the second option. */
export const UNKNOWN_DOWN = UNKNOWN.replace('  ❯ 1. Continue', '    1. Continue').replace('    2. Stop', '  ❯ 2. Stop');
/** The prompt field after the dialog closed. */
export const PROMPT = `${'─'.repeat(40)}\n❯ \n${'─'.repeat(40)}\n`;

/** A `Bash` permission of the main thread (CLI 2.1.302) and the call input of its transcript entry. */
export const BASH = screenOf('dialog-bash-opis-telefon-2.1.302.txt');
export const BASH_CALL = JSON.parse(
  readFileSync(join(FIXTURES, 'dialog-bash-opis-telefon-2.1.302.command.json'), 'utf8'),
) as { command: string; description: string };
export const BASH_INPUT = { command: BASH_CALL.command, description: BASH_CALL.description };
/** "Session paused": a dialog of the terminal list, its card has only options answered in the terminal. */
export const PAUSE = screenOf('kontrolny/pauza-2.1.322.txt');
/** The external imports start dialog (CLI 2.1.332), the cursor on its declining option. */
export const IMPORTS = readFileSync(join(FIXTURES, 'kontrolny', 'importy-zewnetrzne-2.1.332.txt'), 'utf8');
/** The dialog title, read from the capture (the file name in it is the CLI's text). */
export const IMPORTS_TITLE = /Allow external \S+ file imports\?/u.exec(IMPORTS)?.[0] ?? '';

export const WAITING_DIALOG: CliWaitingSignal = { kind: 'waiting', dialog: 'dialog' };
export const WAITING_PERMISSION: CliWaitingSignal = { kind: 'waiting', dialog: 'permission' };
/** The driver's own poll of a blocked pane. */
export const POLL_MS = 100;
/** Clock time that covers the grace, the evaluation and one poll. */
export const SETTLE_MS = POLL_MS * 3;

export interface Pane {
  readonly fx: Fixture;
  readonly advance: (ms: number) => Promise<void>;
}

export interface PaneOpts {
  readonly level?: 0 | 1 | 2;
  readonly registry?: CliWaitingSignal;
  /** A transcript entry that stands for the dialog: `tool_use` of this tool with this input. */
  readonly entry?: { readonly name: string; readonly input: unknown };
  readonly status?: 'blocked' | 'working' | 'done';
  readonly deps?: Partial<HerdrDriverDeps>;
}

/** The `tool_use` id of the transcript entry {@link waitingOn} writes. */
export const ENTRY_ID = 'toolu_live';

/** A pane showing `screen`, blocked (or held by the registry), on a driven clock, after the evaluation settled. */
export async function waitingOn(screen: string, opts: PaneOpts = {}): Promise<Pane> {
  const clock = drivenClock();
  const fx = await makeDriver({
    transcript: userLine('work'),
    deps: {
      dialogLive: opts.level ?? 1, scheduler: clock.scheduler, screenCacheMs: 0, blockedPollMs: POLL_MS,
      sessionId: 'session-test', ...opts.deps,
    },
  });
  await waitFor(() => fx.events.some((e) => e.type === 'history'), 'history');
  if (opts.entry !== undefined) {
    await appendFile(fx.transcript, toolUseLine(ENTRY_ID, opts.entry.name, opts.entry.input));
    await waitFor(() => fx.driver.agentSessionId !== '', 'transcript');
    await new Promise((resolve) => { setTimeout(resolve, 30); });
  }
  fx.client.screenText = screen;
  if (opts.registry !== undefined) fx.driver.noteCliWaiting?.(opts.registry);
  const status = opts.status ?? 'blocked';
  if (status === 'blocked') fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 8, title: '' });
  else fx.emit({ type: 'status', status, stateChangeSeq: 8, title: '' });
  await clock.advance(SETTLE_MS);
  return { fx, advance: clock.advance };
}

export type LiveEvent = Extract<DriverEvent, { type: 'dialog-live' }>;

export const liveEvents = (fx: Fixture): LiveEvent[] =>
  fx.events.filter((e): e is LiveEvent => e.type === 'dialog-live');

/**
 * The field the manager holds now: the `dialog-live` events folded under the manager's rules, so a field the driver
 * believes stands but the manager has dropped shows here as missing. A state other than `blocked` clears the field,
 * and a field that comes while the pane is not blocked does not stand (`sessions/live-dialog.ts`).
 */
export function fieldOf(fx: Fixture): HerdrDialogLive | undefined {
  let blocked = false;
  let field: HerdrDialogLive | undefined;
  for (const event of fx.events) {
    if (event.type === 'agent-state') {
      blocked = event.state === 'blocked';
      if (!blocked) field = undefined;
    } else if (event.type === 'dialog-live' && (event.live === undefined || blocked)) {
      field = event.live;
    }
  }
  return field;
}

/**
 * A pane Rarog launched, blocked on `screen` in its start phase (the launcher ends its wait as `blocked` with a start
 * dialog), on a driven clock, after the evaluation settled.
 */
export async function startPane(
  screen: string, phase: HerdrStartPhase, deps: Partial<HerdrDriverDeps> = {},
): Promise<Pane> {
  const clock = drivenClock();
  const fx = await makeDriver({
    noTranscript: true,
    agent: { status: 'blocked', launchedByRarog: true, interactiveReady: false },
    screen,
    deps: {
      dialogLive: 1, scheduler: clock.scheduler, screenCacheMs: 0, blockedPollMs: POLL_MS,
      startPhase: () => phase, ...deps,
    },
  });
  fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 8, title: '' });
  await clock.advance(SETTLE_MS);
  return { fx, advance: clock.advance };
}
