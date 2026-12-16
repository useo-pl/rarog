/**
 * The key rule of the live dialog card at every place the driver sends a key that answers a dialog (`docs/dialogs.md`,
 * "Live dialog card", Key): while the live card works for the pane, such a key goes only when the fresh read right
 * before it, with nothing awaited in between, shows no prompt field that would take the key and no dialog a live Enter
 * or Esc decided within the re-issue block. At level `0` every key goes, or is refused by its own path, as without the
 * live card. The table of places holds one case per place and read, and the tests above it follow a refusal further;
 * the last table moves a status change of the pane across the moments between that read and the key. Through the real
 * herdr driver over a fake herdr client, on a driven clock.
 */
import { describe, expect, it } from 'vitest';
import type { DialogKeyBody, HerdrDialogLive } from '@rarog/shared';
import { ESC_SETTLE_MS } from '../src/drivers/herdr/commands.ts';
import { LIVE_REISSUE_BLOCK_MS } from '../src/drivers/herdr/live-dialog.ts';
import type { DecisionOutcome, DialogKeyOutcome } from '../src/drivers/types.ts';
import { STABILITY_GAP_MS } from '../src/herdr/dialogs/layer2/stability.ts';
import { questions, useDriverSandbox } from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import {
  BASH, BASH_INPUT, ENTRY_ID, NO_DIGITS, OTHER, PROMPT, SETTLE_MS, TRUST, TRUST_DOWN, UNKNOWN, WAITING_DIALOG,
  WAITING_PERMISSION, failNextEscape, fieldOf, ledgerOf, paints, screenOf, trustPane, waitingOn,
} from './helpers/live-dialog-atrapy.ts';
import type { Pane } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

/** `screen` with a prompt field under it that shows a draft between its two rules: the field takes keys. */
const overField = (screen: string): string => [screen.trimEnd(), '', '─'.repeat(60), '❯ hello', '─'.repeat(60)]
  .join('\n');

/** Keys that reached the pane, in order: digits and Esc, the live card's keys, the form's Enter, the trust steps. */
const keysTo = (fx: Fixture): string[] => fx.client.calls
  .filter((call) => ['send_keys', 'dialog_key', 'form_submit', 'trust_step'].includes(call.method))
  .map((call) => `${call.method}:${(call.keys ?? []).join(',')}`);

/** No key, the card stays: the fresh read before the key did not show the dialog alone. */
const SCREEN_CHANGED = { kind: 'refused', reason: 'screen-changed' } as const;

/**
 * Once the first key in `keys` went, the fake client shows `next` on the next screen read only, then the screen it
 * showed before: what the CLI drew on the read right after that key.
 */
function flashAfter(fx: Fixture, keys: readonly string[], next: string): void {
  const { client } = fx;
  const send = client.sendKeys;
  client.sendKeys = (paneId, sent) => {
    if (sent.some((key) => keys.includes(key))) {
      client.sendKeys = send;
      const [read, before] = [client.readScreen.bind(client), client.screenText];
      client.screenText = next;
      client.readScreen = async (...args) => {
        const screen = await read(...args);
        [client.readScreen, client.screenText] = [read, before];
        return screen;
      };
    }
    return send(paneId, sent);
  };
}

/** A question form with a preview (CLI 2.1.246): the digit moves the highlight, Enter submits. */
const PREVIEW = screenOf('dialog-askuserquestion-preview.txt');

/** A pane blocked on {@link PREVIEW} at `level`, its question card standing, the form confirmed fast. */
async function onPreview(level: 0 | 1) {
  const pane = await waitingOn(PREVIEW, { level, deps: { formSubmitConfirmDelayMs: 1 } });
  const card = questions(pane.fx.events).at(-1);
  const label = card?.questions[0]?.options[0]?.label ?? '';
  expect(label).not.toBe('');
  return { pane, card: card?.reqId ?? '', label, ledger: ledgerOf(pane.fx) };
}

describe('the Enter of a question form with a preview after its digit', () => {
  it('a prompt field under the form on the read before Enter: no Enter, 422 `screen-changed`, the card withdrawn; '
    + 'the card the evaluation builds again from the form alone takes the answer', async () => {
    const { pane, card, label, ledger } = await onPreview(1);
    flashAfter(pane.fx, ['1'], overField(PREVIEW));
    const before = pane.fx.events.length;
    const answer = ledger.answer(card, [[label]]);
    await pane.advance(SETTLE_MS);
    expect(await answer).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(keysTo(pane.fx)).toEqual(['send_keys:1']);
    expect(pane.fx.events.slice(before).map((event) => event.type)).toContain('permission-cleared');
    const next = ledger.answer(questions(pane.fx.events).at(-1)?.reqId ?? '', [[label]]);
    await pane.advance(SETTLE_MS);
    expect(await next).toEqual({ outcome: 'ok' });
    expect(keysTo(pane.fx)).toEqual(['send_keys:1', 'send_keys:1', 'form_submit:enter']);
  });
});

/** A pane blocked on {@link UNKNOWN} of registry class `dialog`, also on the fresh registry read of a key: all keys. */
async function onUnknown(level: 0 | 1 = 1): Promise<Pane> {
  const pane = await waitingOn(UNKNOWN, {
    level, registry: WAITING_DIALOG, deps: { consentRegistryRead: () => Promise.resolve(WAITING_DIALOG) },
  });
  expect(fieldOf(pane.fx)?.keys).toEqual(level === 0 ? undefined : ['escape', 'up', 'down', 'enter']);
  return pane;
}

/** One key of the live card through the driver. */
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

/** Once the first key in `keys` went, the next screen read fails: the read after a live key, say. */
function failReadAfter(fx: Fixture, keys: readonly string[]): void {
  const { client } = fx;
  const send = client.sendKeys;
  client.sendKeys = (paneId, sent) => {
    if (sent.some((key) => keys.includes(key))) {
      client.sendKeys = send;
      const read = client.readScreen.bind(client);
      client.readScreen = () => {
        client.readScreen = read;
        return Promise.reject(new Error('read failed'));
      };
    }
    return send(paneId, sent);
  };
}

/**
 * A live Esc on {@link UNKNOWN} whose read after it failed, then {@link OTHER} on the pane with its own card, issued
 * within the re-issue block of that Esc; the pane shows {@link UNKNOWN} again with no look since. Returns that card.
 */
async function otherCardOverDecided(pane: Pane): Promise<HerdrDialogLive | undefined> {
  failReadAfter(pane.fx, ['escape']);
  expect(await press(pane, keyFor(fieldOf(pane.fx), 'escape'))).toEqual({ kind: 'sent', live: null });
  pane.fx.client.screenText = OTHER;
  await pane.advance(SETTLE_MS);
  const other = fieldOf(pane.fx);
  expect(other).toMatchObject({ rev: 0, cursorLabel: 'Continue' });
  pane.fx.client.screenText = UNKNOWN;
  return other;
}

describe('a Deny bound to a live card, the dialog a live Enter or Esc decided on its fresh read', () => {
  it('the card of another dialog, issued within the re-issue block, stands as the Deny comes: no second Esc, 422 '
    + '`screen-changed`; past the block a Deny of the dialog still standing sends Esc', async () => {
    const pane = await onUnknown();
    await otherCardOverDecided(pane);
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(SCREEN_CHANGED);
    expect(keysTo(pane.fx)).toEqual(['send_keys:escape']);
    await pane.advance(LIVE_REISSUE_BLOCK_MS);
    expect(fieldOf(pane.fx)).toMatchObject({ rev: 0, cursorLabel: 'Continue' });
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual({ kind: 'applied' });
    expect(keysTo(pane.fx)).toEqual(['send_keys:escape', 'send_keys:escape']);
  });
});

describe('the dialog a live Esc decided, its cursor moved on a screen the CLI has not repainted yet', () => {
  /** {@link NO_DIGITS} with the cursor on "Yes": the move of a Down that reaches the pane late. */
  const NO_DIGITS_YES = NO_DIGITS.replace(' ❯ No\n   Yes', '   No\n ❯ Yes');

  it('a consent without digits, Down left the cursor on "No" and the screen after Esc shows it on "Yes": no live card '
    + 'and no Enter within the re-issue block; past the block the dialog still standing gets its card', async () => {
    expect(NO_DIGITS_YES).not.toBe(NO_DIGITS);
    const pane = await waitingOn(NO_DIGITS, {
      level: 2, registry: WAITING_PERMISSION, deps: { consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION) },
    });
    const field = fieldOf(pane.fx);
    expect(field).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'No' });
    paints(pane.fx, { escape: NO_DIGITS_YES });
    expect(await press(pane, keyFor(field, 'down'))).toMatchObject({ kind: 'sent' });
    expect(await press(pane, keyFor(fieldOf(pane.fx), 'escape'))).toMatchObject({ kind: 'sent' });
    await pane.advance(SETTLE_MS);
    expect((await press(pane, keyFor(fieldOf(pane.fx), 'enter'))).kind).not.toBe('sent');
    expect(keysTo(pane.fx)).toEqual(['dialog_key:down', 'send_keys:escape']);
    await pane.advance(LIVE_REISSUE_BLOCK_MS);
    expect(fieldOf(pane.fx)).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Yes' });
  });
});

/**
 * A pane blocked on a `Bash` permission of a transcript entry whose digit goes. At level `1` its card came without
 * "Allow" in channel mode `main`, so the live card stands next to it; the mode is `off` from then on.
 */
async function onBash(level: 0 | 1): Promise<Pane> {
  let mode: 'main' | 'off' = 'main';
  const pane = await waitingOn(BASH, {
    level, registry: WAITING_PERMISSION, entry: { name: 'Bash', input: BASH_INPUT },
    deps: level === 0 ? {} : { consentMode: () => mode },
  });
  mode = 'off';
  return pane;
}

/** Clock time a layer 2 card needs: the evaluation, the pair gap and the forced read. */
const LAYER2_ISSUE_MS = STABILITY_GAP_MS * 2;
/** "Switch model?" under the status rule (CLI 2.1.319): two numbered options, a layer 2 card. */
const MODEL = screenOf('kontrolny/potwierdzenie-model-haiku-2.1.319.txt');
const SWITCH = 'Yes, switch to Haiku 5.5';
/** The `/model` picker (CLI 2.1.319): "Enter to set as default" gives it no layer 2 card, so the live card stands. */
const MODEL_PICKER = screenOf('kontrolny/picker-model-klucz-api-2.1.319.txt');

/** A pane blocked on `screen` of registry class `dialog` with layer 2 cards on, once a layer 2 card could come. */
async function layer2Pane(screen: string, level: 0 | 1): Promise<Pane> {
  const pane = await waitingOn(screen, {
    level, registry: WAITING_DIALOG,
    deps: { dialogLayer2: true, consentRegistryRead: () => Promise.resolve(WAITING_DIALOG) },
  });
  await pane.advance(LAYER2_ISSUE_MS);
  return pane;
}

/**
 * A live Enter on the `/model` picker brought {@link MODEL}, and the read after it gave that dialog a live card before
 * its layer 2 card; a live Enter on that card, on a screen the CLI has not repainted yet; then the layer 2 card.
 */
async function layer2OverDecided(): Promise<Pane> {
  const pane = await layer2Pane(MODEL_PICKER, 1);
  const { client } = pane.fx;
  const send = client.sendDialogKey;
  client.sendDialogKey = async (paneId, key) => {
    await send(paneId, key);
    client.screenText = MODEL;
  };
  const picked = await press(pane, keyFor(fieldOf(pane.fx), 'enter'));
  const live = picked.kind === 'sent' ? picked.live ?? undefined : undefined;
  expect(live?.cursorLabel).toBe(SWITCH);
  expect(await press(pane, keyFor(live, 'enter'))).toMatchObject({ kind: 'sent' });
  await pane.advance(LAYER2_ISSUE_MS);
  return pane;
}

/** "Yes" on the layer 2 card of {@link MODEL}. */
function switchModel(pane: Pane): Promise<DecisionOutcome> {
  const card = questions(pane.fx.events).at(-1)?.reqId ?? '';
  expect(card.startsWith('l2:')).toBe(true);
  return pane.fx.driver.answerQuestion(card, [[SWITCH]]);
}

const allow = (pane: Pane): Promise<DecisionOutcome> => pane.fx.driver.respondPermission(ENTRY_ID, 'allow');
const deny = (pane: Pane): Promise<DecisionOutcome> => pane.fx.driver.respondPermission('any', 'deny');

/** The read right before the key. */
const FIELD = 'a prompt field under the dialog on the read before the key';
const DECIDED = 'the dialog a live Enter or Esc decided within the re-issue block on that read';
const LEVEL_0 = 'level `0`, a prompt field under the dialog on that read';

interface SiteCase {
  readonly site: string;
  readonly read: string;
  readonly result: string;
  /** The pane with the read before the key arranged, and the call that sends the key. */
  readonly arrange: () => Promise<{ readonly pane: Pane; readonly send: () => Promise<unknown> }>;
  readonly outcome: unknown;
  /** The keys the call sends to the pane. */
  readonly keys: readonly string[];
}

/**
 * One case per place below a key goes to a dialog the live card can stand for, and per read before it. Left out: a deny
 * bound to an occurrence at level `0` (no occurrence stands there, so the deny is bound to none), and the Enter of a
 * form after its digit on a decided dialog (a live key on the form within the block refuses the digit before it, and
 * none can go between the digit and the Enter, which share one step of the driver queue). Not in the table: the steps
 * of the trust dialog and the confirmation digit of `/model`.
 */
const SITES: readonly SiteCase[] = [
  {
    site: 'the digit of today\'s card', read: FIELD, result: 'no key', outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      const pane = await onBash(1);
      pane.fx.client.screenText = overField(BASH);
      return { pane, send: () => allow(pane) };
    },
  },
  {
    site: 'the digit of today\'s card', read: DECIDED, result: 'no key', outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      // An Esc that went ends this card; one whose call failed may have reached the dialog and leaves the card.
      const pane = await onBash(1);
      failNextEscape(pane.fx);
      expect(await press(pane, keyFor(fieldOf(pane.fx), 'escape')))
        .toEqual({ kind: 'refused', reason: 'send-failed' });
      return { pane, send: () => allow(pane) };
    },
  },
  {
    site: 'the digit of today\'s card', read: LEVEL_0, result: 'the digit goes', outcome: { kind: 'applied' },
    keys: ['send_keys:1'],
    arrange: async () => {
      const pane = await onBash(0);
      pane.fx.client.screenText = overField(BASH);
      return { pane, send: () => allow(pane) };
    },
  },
  {
    site: 'the Esc of a deny bound to an occurrence', read: FIELD, result: 'no key', outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      const pane = await onUnknown();
      pane.fx.client.screenText = overField(UNKNOWN);
      return { pane, send: () => deny(pane) };
    },
  },
  {
    site: 'the Esc of a deny bound to an occurrence', read: DECIDED, result: 'no key', outcome: SCREEN_CHANGED,
    keys: [],
    arrange: async () => {
      const pane = await onUnknown();
      await otherCardOverDecided(pane);
      return { pane, send: () => deny(pane) };
    },
  },
  {
    site: 'the Esc of a deny bound to none', read: FIELD, result: 'no key', outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      const pane = await waitingOn(BASH, { registry: WAITING_PERMISSION, entry: { name: 'Bash', input: BASH_INPUT } });
      expect(fieldOf(pane.fx), 'a card with key buttons stands, so no live card').toBeUndefined();
      pane.fx.client.screenText = overField(BASH);
      return { pane, send: () => deny(pane) };
    },
  },
  {
    site: 'the Esc of a deny bound to none', read: DECIDED, result: 'no key', outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      const pane = await onUnknown();
      expect(await press(pane, keyFor(fieldOf(pane.fx), 'escape'))).toEqual({ kind: 'sent', live: null });
      expect(fieldOf(pane.fx)).toBeUndefined();
      return { pane, send: () => deny(pane) };
    },
  },
  {
    site: 'the Esc of a deny bound to none', read: LEVEL_0, result: 'the Esc goes', outcome: { kind: 'applied' },
    keys: ['send_keys:escape'],
    arrange: async () => {
      const pane = await onUnknown(0);
      pane.fx.client.screenText = overField(UNKNOWN);
      return { pane, send: () => deny(pane) };
    },
  },
  {
    site: 'a key of the live card', read: FIELD, result: 'no key', outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      const pane = await onUnknown();
      const field = fieldOf(pane.fx);
      pane.fx.client.screenText = overField(UNKNOWN);
      return { pane, send: () => liveKey(pane, keyFor(field, 'escape')) };
    },
  },
  {
    site: 'a key of the live card', read: DECIDED, result: 'no key', outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      const pane = await onUnknown();
      const other = await otherCardOverDecided(pane);
      return { pane, send: () => liveKey(pane, keyFor(other, 'escape')) };
    },
  },
  {
    site: 'a key of the live card', read: LEVEL_0, result: 'no card, no key', outcome: { kind: 'not-shown' },
    keys: [],
    arrange: async () => {
      const pane = await onUnknown(0);
      pane.fx.client.screenText = overField(UNKNOWN);
      return { pane, send: () => liveKey(pane, keyFor(undefined, 'escape')) };
    },
  },
  {
    site: 'the digit of a layer 2 card', read: FIELD, result: 'no key', outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      const pane = await layer2Pane(MODEL, 1);
      pane.fx.client.screenText = overField(MODEL);
      return { pane, send: () => switchModel(pane) };
    },
  },
  {
    site: 'the digit of a layer 2 card', read: DECIDED, result: 'no key', outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      const pane = await layer2OverDecided();
      return { pane, send: () => switchModel(pane) };
    },
  },
  {
    site: 'the digit of a layer 2 card', read: LEVEL_0, result: 'no key, by the proof of its own step',
    outcome: SCREEN_CHANGED, keys: [],
    arrange: async () => {
      const pane = await layer2Pane(MODEL, 0);
      pane.fx.client.screenText = overField(MODEL);
      return { pane, send: () => switchModel(pane) };
    },
  },
  {
    site: 'the Enter of a preview form after its digit', read: FIELD, result: 'the digit only',
    outcome: SCREEN_CHANGED, keys: ['send_keys:1'],
    arrange: async () => {
      const { pane, card, label } = await onPreview(1);
      flashAfter(pane.fx, ['1'], overField(PREVIEW));
      return { pane, send: () => pane.fx.driver.answerQuestion(card, [[label]]) };
    },
  },
  {
    site: 'the Enter of a preview form after its digit', read: LEVEL_0, result: 'the digit and the Enter go',
    outcome: { kind: 'applied' }, keys: ['send_keys:1', 'form_submit:enter'],
    arrange: async () => {
      const { pane, card, label } = await onPreview(0);
      flashAfter(pane.fx, ['1'], overField(PREVIEW));
      return { pane, send: () => pane.fx.driver.answerQuestion(card, [[label]]) };
    },
  },
];

describe('keys that answer a dialog the live card can stand for: the read right before each', () => {
  const named = SITES.map((row) => [`${row.site}, ${row.read}: ${row.result}`, row] as const);
  it.each(named)('%s', async (_name, { arrange, outcome, keys }) => {
    const { pane, send } = await arrange();
    const before = keysTo(pane.fx);
    const sent = send();
    await pane.advance(SETTLE_MS);
    expect(await sent).toEqual(outcome);
    expect(keysTo(pane.fx)).toEqual([...before, ...keys]);
  });
});

/**
 * herdr reports the pane `working` `hops` microtasks after the next screen read answered, while the registry still says
 * the dialog waits, so the driver keeps the block: a status change the driver takes between that read and its key.
 */
function workingAfterRead(fx: Fixture, hops: number): void {
  const read = fx.client.readScreen.bind(fx.client);
  const working = (left: number): void => {
    if (left > 0) queueMicrotask(() => { working(left - 1); });
    else fx.emit({ type: 'status', status: 'working', stateChangeSeq: 9, title: '' });
  };
  fx.client.readScreen = (...args) => {
    fx.client.readScreen = read;
    const screen = read(...args);
    void screen.then(() => { working(hops); });
    return screen;
  };
}

/**
 * The trust card standing, the registry saying a dialog waits, and `screen` with a prompt field drawn above the dialog
 * on the read before the key: the trust proof passes, the prompt field test refuses the key.
 */
async function trustUnderField(screen: string) {
  const pane = await trustPane(TRUST);
  pane.fx.driver.noteCliWaiting?.(WAITING_DIALOG);
  pane.fx.client.screenText = [PROMPT, screen].join('\n');
  return { pane, send: () => pane.fx.driver.respondPermission('session-test', 'allow') };
}

interface StatusSite {
  readonly site: string;
  /** The pane with the read before the key arranged so that the read refuses the key, and the call that sends it. */
  readonly arrange: () => Promise<{ readonly pane: Pane; readonly send: () => Promise<unknown> }>;
  readonly outcome: unknown;
}

const STATUS_SITES: readonly StatusSite[] = [
  {
    site: 'the digit of today\'s card, a prompt field under the dialog', outcome: SCREEN_CHANGED,
    arrange: async () => {
      const pane = await onBash(1);
      pane.fx.client.screenText = overField(BASH);
      return { pane, send: () => allow(pane) };
    },
  },
  {
    site: '`down` of the trust dialog, a prompt field above the dialog', outcome: SCREEN_CHANGED,
    arrange: () => trustUnderField(TRUST),
  },
  {
    site: 'Enter of the trust dialog, a prompt field above the dialog', outcome: SCREEN_CHANGED,
    arrange: () => trustUnderField(TRUST_DOWN),
  },
];

/** Microtasks after the read at which the status change comes: from before the driver takes the read to past the key. */
const HOPS = Array.from({ length: 10 }, (_, hop) => hop);

describe('a status change between the fresh read before a key and the key', () => {
  it.each(STATUS_SITES.map((row) => [row.site, row] as const))(
    '%s: no key, judged on the screen that read gave, wherever the change comes', async (_name, { arrange, outcome }) => {
      for (const hop of HOPS) {
        const { pane, send } = await arrange();
        const before = keysTo(pane.fx);
        workingAfterRead(pane.fx, hop);
        const sent = send();
        await pane.advance(SETTLE_MS);
        expect(await sent, `status change ${hop} microtasks after the read`).toEqual(outcome);
        expect(keysTo(pane.fx), `status change ${hop} microtasks after the read`).toEqual(before);
      }
    },
  );
});
