/**
 * What a refusal of an answer of today's card tells the phone while the live card works for the pane
 * (`docs/dialogs.md`, "Live dialog card"): `stale` (410) only once the driver let go of the card the answer was for,
 * since the phone then drops the card for good (its pending entry, the button of a dialog addressed by the session).
 * While the driver still holds that card, the answer is refused with the card kept (422 `screen-changed`) and the pane
 * is evaluated again, so within one poll the card answers again while its dialog stands, or clears when it is gone.
 * Through the real herdr driver over a fake herdr client, on a driven clock, with the manager's side of the cards.
 */
import { appendFile } from 'node:fs/promises';
import { describe, expect, it } from 'vitest';
import type { DialogKeyBody, HerdrDialogLive } from '@rarog/shared';
import { ESC_SETTLE_MS } from '../src/drivers/herdr/commands.ts';
import { LIVE_REISSUE_BLOCK_MS } from '../src/drivers/herdr/live-dialog.ts';
import type { DialogKeyOutcome } from '../src/drivers/types.ts';
import type { ResolveResult } from '../src/permissions.ts';
import {
  permissions, quiet, toolResultLine, toolUseLine, useDriverSandbox, waitFor,
} from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import {
  BASH, BASH_INPUT, ENTRY_ID, POLL_MS, SETTLE_MS, SUBAGENT, WAITING_PERMISSION, fieldOf, holdNextRead, ledgerOf, paints,
  trustAfterFailedEsc, waitingOn,
} from './helpers/live-dialog-atrapy.ts';
import type { Pane } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

/** Keys that reached the pane, in order. */
const keysTo = (fx: Fixture): string[] => fx.client.calls
  .filter((call) => ['send_keys', 'dialog_key', 'trust_step'].includes(call.method))
  .map((call) => `${call.method}:${(call.keys ?? []).join(',')}`);

/** One key of the live card through the driver; the driver clock stands still. */
function liveKey(pane: Pane, body: DialogKeyBody): Promise<DialogKeyOutcome> {
  const key = pane.fx.driver.dialogKey?.bind(pane.fx.driver);
  if (key === undefined) throw new Error('the herdr driver takes keys of the live card');
  return key(body);
}

/** One key of the live card, with the driver clock moved past the settle before the read after it. */
async function press(pane: Pane, body: DialogKeyBody): Promise<DialogKeyOutcome> {
  const outcome = liveKey(pane, body);
  await pane.advance(pane.fx.deps.escSettleMs ?? ESC_SETTLE_MS);
  return outcome;
}

const keyFor = (field: HerdrDialogLive | undefined, key: DialogKeyBody['key']): DialogKeyBody => (
  { id: field?.id ?? '', rev: field?.rev ?? -1, key }
);

/** No key, the card stays: the outcome of an answer while the driver still holds the card it was for. */
const KEPT: ResolveResult = { outcome: 'refused', reason: 'screen-changed' };

/**
 * A pane blocked on a `Bash` permission of a transcript entry, its card with key buttons, no registry class yet; a
 * subagent's dialog came up over it, so the live card stands next to that card (Esc and the arrows, as a consent dialog
 * at level 1).
 */
async function subagentOverBash(): Promise<Pane> {
  const pane = await waitingOn(BASH, { entry: { name: 'Bash', input: BASH_INPUT } });
  expect(permissions(pane.fx.events).map((card) => [card.reqId, card.canAllow])).toEqual([[ENTRY_ID, undefined]]);
  pane.fx.client.screenText = SUBAGENT;
  await pane.advance(SETTLE_MS);
  expect(fieldOf(pane.fx)?.keys).toEqual(['escape', 'up', 'down']);
  return pane;
}

/**
 * A pane blocked on a `Bash` permission of a transcript entry in channel mode `main`, no registry class yet: its card
 * has no approve button, so the live card stands next to it for the same dialog (Esc and the arrows, as a consent
 * dialog at level 1).
 */
async function bashWithoutApprove(): Promise<Pane> {
  const pane = await waitingOn(BASH, { entry: { name: 'Bash', input: BASH_INPUT }, deps: { consentMode: () => 'main' } });
  expect(permissions(pane.fx.events).map((card) => [card.reqId, card.canAllow])).toEqual([[ENTRY_ID, false]]);
  expect(fieldOf(pane.fx)?.keys).toEqual(['escape', 'up', 'down']);
  return pane;
}

/** Esc of the live card closes the subagent's dialog and the `Bash` dialog shows again, its card with buttons. */
async function liveEscToBash(pane: Pane): Promise<void> {
  paints(pane.fx, { escape: BASH });
  expect(await press(pane, keyFor(fieldOf(pane.fx), 'escape'))).toEqual({ kind: 'sent', live: null });
  expect(fieldOf(pane.fx), 'no live card next to a card with buttons').toBeUndefined();
}

/** The first registry signal of the dialog comes during the next screen read: the registry episode changes. */
function registryDuringRead(fx: Fixture): void {
  holdNextRead(fx, () => {
    fx.driver.noteCliWaiting?.(WAITING_PERMISSION);
    return Promise.resolve();
  });
}

/** The transcript reads the end of the card's call and the next call during the next screen read. */
function nextCallDuringRead(fx: Fixture): void {
  holdNextRead(fx, async () => {
    const before = fx.events.length;
    await appendFile(fx.transcript, toolResultLine(ENTRY_ID) + toolUseLine('toolu_next', 'Bash', BASH_INPUT));
    await waitFor(() => fx.events.slice(before).some((e) => e.type === 'message'), 'the next call read');
    await quiet();
  });
}

interface Case {
  readonly pane: Pane;
  /** The answer that meets the path, as the phone sends it. */
  readonly answer: () => Promise<ResolveResult>;
  /** The same answer of the same card one poll later; an `ok` sends {@link keys}. */
  readonly retry: () => Promise<ResolveResult>;
  readonly keys?: readonly string[];
  /** The button of a dialog addressed by the session, one poll after the answer; checked when given. */
  readonly button?: () => unknown;
  /** Clock time the retry waits first: what is left of the re-issue block of a live key the answer met. */
  readonly waitMs?: number;
}

interface Row {
  /** The path a `stale` came from, and what happens on it. */
  readonly path: string;
  /** Within one poll the card answers again (`answers`), or its dialog is gone and the card cleared (`clears`). */
  readonly end: 'answers' | 'clears';
  readonly arrange: () => Promise<Case>;
}

const ROWS: readonly Row[] = [
  {
    path: 'a Deny bound to the live card, the registry episode changes during its read',
    end: 'answers',
    arrange: async () => {
      const pane = await bashWithoutApprove();
      const ledger = ledgerOf(pane.fx);
      registryDuringRead(pane.fx);
      const deny = (): Promise<ResolveResult> => ledger.decide(ENTRY_ID, 'deny');
      return { pane, answer: deny, retry: deny, keys: ['send_keys:escape'] };
    },
  },
  {
    path: 'a Deny bound to none right after a live Esc, the registry episode changes during its read',
    end: 'answers',
    arrange: async () => {
      const pane = await subagentOverBash();
      await liveEscToBash(pane);
      const ledger = ledgerOf(pane.fx);
      registryDuringRead(pane.fx);
      const deny = (): Promise<ResolveResult> => ledger.decide(ENTRY_ID, 'deny');
      return { pane, answer: deny, retry: deny, keys: ['send_keys:escape'] };
    },
  },
  {
    path: 'a Deny bound to none right after a live Esc, the transcript reads the next call during its read',
    end: 'clears',
    arrange: async () => {
      const pane = await subagentOverBash();
      await liveEscToBash(pane);
      const ledger = ledgerOf(pane.fx);
      nextCallDuringRead(pane.fx);
      const deny = (): Promise<ResolveResult> => ledger.decide(ENTRY_ID, 'deny');
      return { pane, answer: deny, retry: deny };
    },
  },
  {
    path: 'the approval of the trust dialog within the re-issue block of a live Esc that failed',
    end: 'answers',
    arrange: async () => {
      const { pane, ledger } = await trustAfterFailedEsc();
      const approve = (): Promise<ResolveResult> => ledger.decideDialog('allow');
      return {
        pane, answer: approve, retry: approve, keys: ['trust_step:down', 'trust_step:enter'],
        button: () => ledger.dialog(), waitMs: LIVE_REISSUE_BLOCK_MS,
      };
    },
  },
];

describe('an answer of today\'s card refused while the driver still holds the card', () => {
  it.each(ROWS.map((row) => [row.path, row] as const))('%s: 422, the card kept', async (_path, { end, arrange }) => {
    const { pane, answer, retry, keys = [], button, waitMs = 0 } = await arrange();
    const before = keysTo(pane.fx);
    expect(await answer()).toEqual(KEPT);
    expect(keysTo(pane.fx), 'no key').toEqual(before);
    const seen = pane.fx.events.length;
    await pane.advance(POLL_MS);
    if (end === 'clears') {
      expect(pane.fx.events.slice(seen).map((event) => event.type)).toContain('permission-cleared');
      expect(await retry()).toEqual({ outcome: 'gone' });
      expect(keysTo(pane.fx)).toEqual(before);
      return;
    }
    if (button !== undefined) expect(button(), 'the button of the dialog addressed by the session').toBe('trust');
    await pane.advance(waitMs);
    const again = retry();
    await pane.advance(SETTLE_MS);
    expect(await again).toEqual({ outcome: 'ok' });
    expect(keysTo(pane.fx)).toEqual([...before, ...keys]);
  });
});
