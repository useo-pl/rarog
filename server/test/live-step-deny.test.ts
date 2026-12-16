/**
 * Deny of today's card on its own dialog while the live card works for the pane
 * (`server/src/drivers/herdr/live-step.ts`, `docs/dialogs.md`, "Live dialog card"): only a permission card refuses a
 * Deny whose fresh read shows another fingerprint than its own. A question card (read with the labels of its call, or
 * on another tab of the form a hook question stands for) and a known dialog take their Esc, and so does a plan card
 * over its own screen. Through the real herdr driver over a fake herdr client, on a driven clock, with the manager's
 * side of the cards.
 */
import { describe, expect, it } from 'vitest';
import type { CliWaitingSignal } from '../src/cli-version.ts';
import type { PendingHookTool } from '../src/herdr/dialogs/hook/dump.ts';
import type { ResolveResult } from '../src/permissions.ts';
import { permissions, questions, useDriverSandbox } from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import {
  ENTRY_ID, SETTLE_MS, WAITING_DIALOG, WAITING_PERMISSION, ledgerOf, screenOf, waitingOn,
} from './helpers/live-dialog-atrapy.ts';
import type { Pane, PaneOpts } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

/** The registry says the pane waits on a question form. */
const WAITING_INPUT: CliWaitingSignal = { kind: 'waiting', dialog: 'input' };

/** Keys that reached the pane: Esc goes as `send_keys`, the arrows and Enter as `dialog_key`. */
const keysTo = (fx: Fixture): (readonly string[] | undefined)[] => fx.client.calls
  .filter((call) => call.method === 'send_keys' || call.method === 'dialog_key').map((call) => call.keys);

/** A hook dump of `AskUserQuestion` with this input, answered through the hook file. */
function hookQuestion(input: unknown): PaneOpts['deps'] {
  const dump: PendingHookTool = {
    toolName: 'AskUserQuestion', toolInput: input, at: Date.UTC(2026, 7, 22, 11, 59, 50),
    hookEventName: 'PermissionRequest', answerKey: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee-ffffffffffffffff',
  };
  return {
    readPendingHook: () => dump, clearPendingHook: () => undefined, hookAnswerWaitMs: 0,
    hookAnswers: { write: (_session, key) => `/answers/${key}.json`, pending: () => true, clear: () => undefined },
  };
}

const RULE = '─'.repeat(63);
/**
 * A one-question form whose first option label wraps under a narrow pane: read with the labels of its call the second
 * line joins the label, read without them it is the option's description.
 */
const WRAPPED = [
  RULE, ' ☐ Target', '', 'Where to deploy?', '',
  '❯ 1. Staging', '     (read only)', '  2. Production', '  3. Type something.',
  RULE, '  4. Chat about this', '', 'Enter to select · ↑/↓ to navigate · Esc to cancel',
].join('\n');
const WRAPPED_INPUT = {
  questions: [{
    question: 'Where to deploy?', header: 'Target', multiSelect: false,
    options: [{ label: 'Staging (read only)', description: '' }, { label: 'Production', description: '' }],
  }],
};

/** The first tab of a three-question form in the `Ask` look (CLI 2.1.341) whose options a digit answers. */
const TABS = ((): string => {
  const rows = screenOf('measured/wielopytaniowy-jednokrotne-2.1.341.txt').split('\n')
    .filter((row) => !row.includes('Type something else'));
  return rows.slice(rows.findLastIndex((row) => row.startsWith('───'))).join('\n')
    .replace('Smak lodow', 'Flavour').replace('Jaki smak lodow?', 'Which flavour?').replace('Kubek', 'Cup')
    .replace('Dodatek', 'Topping')
    .replaceAll('Wanilia', 'Vanilla').replaceAll('Czekolada', 'Cocoa').replaceAll('Truskawka', 'Mint');
})();
/** The second tab of {@link TABS} under the same tab bar. */
const TABS_CUP = TABS.replace('Which flavour?', 'Which cup?')
  .replaceAll('Vanilla', 'Small').replaceAll('Cocoa', 'Large').replaceAll('Mint', 'Tall');
const tabQuestion = (header: string, question: string, labels: readonly string[]) => ({
  question, header, multiSelect: false, options: labels.map((label) => ({ label, description: label })),
});
const TABS_INPUT = {
  questions: [
    tabQuestion('Flavour', 'Which flavour?', ['Vanilla', 'Cocoa', 'Mint']),
    tabQuestion('Cup', 'Which cup?', ['Small', 'Large', 'Tall']),
    tabQuestion('Topping', 'Which topping?', ['Nuts', 'Fudge', 'Sprinkles']),
  ],
};

/** The plan-mode exit dialog with its auto option (CLI 2.1.341). */
const PLAN = screenOf('measured/exitplanmode-2.1.341.txt');
/** The model switch confirmation, a dialog of the closed list of known dialogs. */
const MODEL = screenOf('dialog-model-switch.txt');

interface Row {
  readonly name: string;
  readonly arrange: () => Promise<Pane>;
  /** The screen the Deny's read shows; absent = the screen the card was built on. */
  readonly then?: string;
  readonly deny: (pane: Pane) => Promise<ResolveResult>;
}

/** Deny of the question card the driver showed last. */
const denyQuestion = (pane: Pane): Promise<ResolveResult> => {
  expect(questions(pane.fx.events)).not.toEqual([]);
  return ledgerOf(pane.fx).decideDialog('deny');
};

const ROWS: readonly Row[] = [
  {
    name: 'a hook question whose option label wraps',
    arrange: () => waitingOn(WRAPPED, { registry: WAITING_INPUT, deps: hookQuestion(WRAPPED_INPUT) }),
    deny: denyQuestion,
  },
  {
    name: 'a hook question of three tabs, the desk on its second tab',
    arrange: () => waitingOn(TABS, { registry: WAITING_INPUT, deps: hookQuestion(TABS_INPUT) }),
    then: TABS_CUP,
    deny: denyQuestion,
  },
  {
    name: 'a plan card of the transcript entry',
    arrange: () => waitingOn(PLAN, { entry: { name: 'ExitPlanMode', input: {} }, registry: WAITING_PERMISSION }),
    deny: (pane) => {
      expect(permissions(pane.fx.events).map((card) => card.reqId)).toEqual([ENTRY_ID]);
      return ledgerOf(pane.fx).decide(ENTRY_ID, 'deny');
    },
  },
  {
    name: 'a known dialog',
    arrange: () => waitingOn(MODEL, { registry: WAITING_DIALOG }),
    deny: (pane) => {
      const ledger = ledgerOf(pane.fx);
      expect(ledger.dialog()).toBe('model');
      return ledger.decideDialog('deny');
    },
  },
];

describe('Deny of today\'s card on its own dialog while the live card works for the pane', () => {
  it.each(ROWS.map((row) => [row.name, row] as const))('%s: Esc goes', async (_name, row) => {
    const pane = await row.arrange();
    if (row.then !== undefined) {
      pane.fx.client.screenText = row.then;
      await pane.advance(SETTLE_MS);
    }
    expect(await row.deny(pane)).toEqual({ outcome: 'ok' });
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });
});
