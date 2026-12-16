/**
 * Exit dialog of a worktree session ("Exiting worktree session") on the screen: the closed match of title and both
 * options (`worktreeKeepDigit`), and the driver reads around the restart's one key (`readWorktreeExit`,
 * `keepWorktreeOnExit`): the key goes only when a fresh read still shows that dialog, and it is the digit of "Keep
 * worktree". While the live dialog card works for the pane, that read must also show no prompt field that would take
 * the key and not the dialog an Enter or Esc of the live card decided within the re-issue block.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { worktreeKeepDigit } from '../src/herdr/dialogs/policy/worktree-exit.ts';
import { keepWorktreeKey } from '../src/drivers/herdr/worktree-exit-key.ts';
import { FIXTURES, NIE_DIALOG, makeDriver, useDriverSandbox } from './helpers/herdr-driver-atrapy.ts';
import { ESC_SETTLE_MS } from '../src/drivers/herdr/commands.ts';
import { LIVE_REISSUE_BLOCK_MS } from '../src/drivers/herdr/live-dialog.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import { PROMPT, WAITING_DIALOG, fieldOf, waitingOn } from './helpers/live-dialog-atrapy.ts';

const screen = (file: string): string => readFileSync(join(FIXTURES, file), 'utf8');

const NAMED = screen('restart/wyjscie-worktree-nazwana-2.1.333.txt');
const CHANGES = screen('restart/wyjscie-worktree-zmiany-2.1.333.txt');
const PATH_BELOW = screen('restart/wyjscie-worktree-sciezka-pod-etykieta-2.1.333.txt');
const BACKGROUND = screen('kontrolny/wyjscie-tlo-2.1.322.txt');
const CONSENT = screen('dialog-permission.txt');

/** The named capture with option 1 on one line: a short path fits next to "Stays at" (a case the test builds). */
const ONE_LINE = NAMED
  .replace(/Stays at \S+\n\s+trees\/atlas\n/, 'Stays at ~/project/.claude/worktrees/atlas\n');

/** The named capture with a third option under the two (a case the test builds). */
const THIRD_OPTION = NAMED.replace(
  '    2. Remove worktree  Clean up the worktree directory.\n',
  '    2. Remove worktree  Clean up the worktree directory.\n    3. Stay              Go back to the session.\n',
);

describe('worktreeKeepDigit: the exit dialog of a worktree session', () => {
  it('named session, uncommitted file, path under the label → digit of "Keep worktree"', () => {
    expect(worktreeKeepDigit(NAMED)).toBe('1');
    expect(worktreeKeepDigit(CHANGES)).toBe('1');
    expect(worktreeKeepDigit(PATH_BELOW)).toBe('1');
  });

  it('option 1 on one line → digit of "Keep worktree"', () => {
    expect(ONE_LINE).toContain('Stays at ~/project/.claude/worktrees/atlas\n    2. Remove');
    expect(worktreeKeepDigit(ONE_LINE)).toBe('1');
  });

  it('the options in the other order → the digit of the option that says "Keep worktree"', () => {
    const swapped = NAMED
      .replace('❯ 1. Keep worktree', '❯ 1. Remove worktree')
      .replace('    2. Remove worktree  Clean up', '    2. Keep worktree    Clean up');
    expect(worktreeKeepDigit(swapped)).toBe('2');
  });

  it('a third option, one option missing, another title → null', () => {
    expect(worktreeKeepDigit(THIRD_OPTION)).toBeNull();
    expect(worktreeKeepDigit(NAMED.replace('    2. Remove worktree  Clean up the worktree directory.\n', '')))
      .toBeNull();
    expect(worktreeKeepDigit(NAMED.replace('Exiting worktree session', 'Exiting session'))).toBeNull();
  });

  it('another exit dialog, a consent dialog, a screen without a dialog → null', () => {
    expect(worktreeKeepDigit(BACKGROUND)).toBeNull();
    expect(worktreeKeepDigit(CONSENT)).toBeNull();
    expect(worktreeKeepDigit(NIE_DIALOG)).toBeNull();
    expect(worktreeKeepDigit('')).toBeNull();
  });
});

describe('keepWorktreeKey: one key after a fresh read', () => {
  function port(screens: readonly (string | Error)[], sendResult = true, valid = true, blocked = false): {
    readonly keys: string[];
    readonly reads: () => number;
    readonly io: Parameters<typeof keepWorktreeKey>[0];
  } {
    const keys: string[] = [];
    let read = 0;
    return {
      keys,
      reads: () => read,
      io: {
        readScreen: () => {
          const next = screens[Math.min(read, screens.length - 1)];
          read += 1;
          return next instanceof Error ? Promise.reject(next) : Promise.resolve(next ?? '');
        },
        valid: () => valid,
        keyBlocked: () => blocked,
        sendKey: (digit) => { keys.push(digit); return Promise.resolve(sendResult); },
      },
    };
  }

  it('the dialog stands → "1" once, kept', async () => {
    const fake = port([NAMED]);
    await expect(keepWorktreeKey(fake.io)).resolves.toBe('kept');
    expect(fake.keys).toEqual(['1']);
    expect(fake.reads()).toBe(1);
  });

  it('the fresh read no longer shows the dialog → no key, absent', async () => {
    const fake = port([NIE_DIALOG]);
    await expect(keepWorktreeKey(fake.io)).resolves.toBe('absent');
    expect(fake.keys).toEqual([]);
  });

  it('the read fails → no key, absent', async () => {
    const fake = port([new Error('EIO')]);
    await expect(keepWorktreeKey(fake.io)).resolves.toBe('absent');
    expect(fake.keys).toEqual([]);
  });

  it('the send fails → failed (the key may have gone)', async () => {
    const fake = port([CHANGES], false);
    await expect(keepWorktreeKey(fake.io)).resolves.toBe('failed');
    expect(fake.keys).toEqual(['1']);
  });

  it('the dialog stands but the caller no longer holds the key after the fresh read → no key, absent', async () => {
    const fake = port([NAMED], true, false);
    await expect(keepWorktreeKey(fake.io)).resolves.toBe('absent');
    expect(fake.keys).toEqual([]);
    expect(fake.reads()).toBe(1);
  });

  it('the dialog stands but the driver blocks a key on that read → no key, failed (it may be answered already)',
    async () => {
      const fake = port([NAMED], true, true, true);
      await expect(keepWorktreeKey(fake.io)).resolves.toBe('failed');
      expect(fake.keys).toEqual([]);
      expect(fake.reads()).toBe(1);
    });

  it('a blocked key for a caller that no longer holds it → absent: an ended restart keeps no worktree', async () => {
    const fake = port([NAMED], true, false, true);
    await expect(keepWorktreeKey(fake.io)).resolves.toBe('absent');
    expect(fake.keys).toEqual([]);
  });
});

describe('herdr driver: reads around the key that keeps the worktree', () => {
  useDriverSandbox();

  it('readWorktreeExit: one detection read, no key', async () => {
    const fx = await makeDriver({ screen: PATH_BELOW });
    await expect(fx.driver.readWorktreeExit?.()).resolves.toBe(true);
    fx.client.screenText = BACKGROUND;
    await expect(fx.driver.readWorktreeExit?.()).resolves.toBe(false);
    expect(fx.client.mutations).toBe(0);
    expect(fx.client.calls.filter((c) => c.method === 'read').map((c) => c.source)).toEqual(['detection', 'detection']);
  });

  it('keepWorktreeOnExit with the dialog on screen → "1" once, logged as send_keys', async () => {
    const fx = await makeDriver({ screen: NAMED });
    await expect(fx.driver.keepWorktreeOnExit?.(() => true)).resolves.toBe('kept');
    expect(fx.client.calls.filter((c) => c.method === 'send_keys').map((c) => c.keys)).toEqual([['1']]);
    expect(fx.audit.filter((entry) => entry.method === 'send_keys').map((entry) => [entry.keys, entry.toolName]))
      .toEqual([[['1'], 'dialog:worktree-exit']]);
  });

  it('keepWorktreeOnExit with the dialog on screen and a caller that no longer holds → no key', async () => {
    const fx = await makeDriver({ screen: NAMED });
    await expect(fx.driver.keepWorktreeOnExit?.(() => false)).resolves.toBe('absent');
    expect(fx.client.mutations).toBe(0);
  });

  it('keepWorktreeOnExit when the fresh read no longer shows the dialog → no key', async () => {
    const fx = await makeDriver({ screen: NIE_DIALOG });
    await expect(fx.driver.keepWorktreeOnExit?.(() => true)).resolves.toBe('absent');
    expect(fx.client.mutations).toBe(0);
  });

  it('keepWorktreeOnExit when the socket refuses the key → failed', async () => {
    const fx = await makeDriver({ screen: NAMED });
    fx.client.sendKeys = () => Promise.reject(new Error('socket closed'));
    await expect(fx.driver.keepWorktreeOnExit?.(() => true)).resolves.toBe('failed');
  });
});

describe('herdr driver: the key that keeps the worktree and the live dialog card', () => {
  useDriverSandbox();

  /** The dialog text over the prompt field: what is left once the dialog closed, and a digit would go to the field. */
  const OVER_FIELD = `${NAMED}${PROMPT}`;

  const digits = (fx: Fixture): (readonly string[] | undefined)[] => fx.client.calls
    .filter((call) => call.method === 'send_keys').map((call) => call.keys);

  it('a prompt field that would take the key under the dialog → no key, failed, so the restart sends no Esc either; '
    + 'the dialog alone → "1"', async () => {
    expect(worktreeKeepDigit(OVER_FIELD)).toBe('1');
    const fx = await makeDriver({ screen: OVER_FIELD, deps: { dialogLive: 1 } });
    await expect(fx.driver.keepWorktreeOnExit?.(() => true)).resolves.toBe('failed');
    expect(fx.client.mutations).toBe(0);
    fx.client.screenText = NAMED;
    await expect(fx.driver.keepWorktreeOnExit?.(() => true)).resolves.toBe('kept');
    expect(digits(fx)).toEqual([['1']]);
  });

  it('`RAROG_DIALOG_LIVE=0`: the key goes over the same screen as without the live card', async () => {
    const fx = await makeDriver({ screen: OVER_FIELD, deps: { dialogLive: 0 } });
    await expect(fx.driver.keepWorktreeOnExit?.(() => true)).resolves.toBe('kept');
    expect(digits(fx)).toEqual([['1']]);
  });

  it('an Enter of the live card on the dialog whose send failed (it may have answered it): within the re-issue block '
    + 'no key, failed; past the block the dialog still standing gets "1"', async () => {
    const pane = await waitingOn(NAMED, {
      registry: WAITING_DIALOG, deps: { consentRegistryRead: () => Promise.resolve(WAITING_DIALOG) },
    });
    const field = fieldOf(pane.fx);
    expect(field?.keys).toContain('enter');
    pane.fx.client.sendDialogKey = () => Promise.reject(new Error('socket closed'));
    const enter = pane.fx.driver.dialogKey?.({ id: field?.id ?? '', rev: field?.rev ?? -1, key: 'enter' });
    await pane.advance(pane.fx.deps.escSettleMs ?? ESC_SETTLE_MS);
    expect(await enter).toEqual({ kind: 'refused', reason: 'send-failed' });
    await expect(pane.fx.driver.keepWorktreeOnExit?.(() => true)).resolves.toBe('failed');
    expect(digits(pane.fx)).toEqual([]);
    await pane.advance(LIVE_REISSUE_BLOCK_MS);
    await expect(pane.fx.driver.keepWorktreeOnExit?.(() => true)).resolves.toBe('kept');
    expect(digits(pane.fx)).toEqual([['1']]);
  });
});
