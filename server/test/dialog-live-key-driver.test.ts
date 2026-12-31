/**
 * The key step of the live dialog card through the real herdr driver over a fake herdr client
 * (`server/src/drivers/herdr/live-step.ts`, `docs/dialogs.md`, "Live dialog card"): one key per occurrence also
 * against Deny of today's card, the pause and the start dialog gates the live key passes, the client call that fails,
 * the audit lines, and a change during the read before the key. The step on fake ports is `dialog-live-key.test.ts`.
 * The driver runs on a driven clock; a key that went waits the settle time of the driver before its read.
 */
import { readFileSync } from 'node:fs';
import { appendFile } from 'node:fs/promises';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { foreign, say } from '@rarog/shared/sentences';
import type { DialogKeyBody, HerdrDialogLive } from '@rarog/shared';
import type { CliWaitingSignal } from '../src/cli-version.ts';
import { HERDR_BLOCKED_POLL_MS } from '../src/config.ts';
import { ESC_SETTLE_MS } from '../src/drivers/herdr/commands.ts';
import { NO_HOOK_GRACE_MS } from '../src/drivers/herdr/consent-no-hook.ts';
import { LIVE_REISSUE_BLOCK_MS } from '../src/drivers/herdr/live-dialog.ts';
import type { DialogKeyOutcome } from '../src/drivers/types.ts';
import { DECIDED_SHIELD_MS } from '../src/herdr/dialogs/timing.ts';
import { canonicalSha256 } from '../src/herdr/dialogs/hook/canon.ts';
import type { PendingHookTool } from '../src/herdr/dialogs/hook/dump.ts';
import type { SessionFacts } from '../src/herdr/dialogs/layer1/hook-list/session-facts.ts';
import type { ConsentScreenKey } from '../src/herdr/dialogs/layer1/screen-key.ts';
import { HerdrUnavailableError } from '../src/herdr/socket.ts';
import { HerdrReadOnlyError } from '../src/herdr/types.ts';
import type { HerdrStartPhase } from '../src/herdr/types.ts';
import {
  EMPTY_FIELD, FIXTURES, SESSION, drivenClock, makeDriver, permissions, questions, quiet, reads, states, systemCodes,
  toolResultLine, toolUseLine, untilPending, useDriverSandbox, userLine, waitFor,
} from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import {
  BASH, BASH_INPUT, CUT_EDIT, DRAFT, EDIT_INPUT, ENTRY_ID, FORM, FORM_INPUT, FORM_TABS, FORM_TABS_NEXT, IMPORTS,
  IMPORTS_TITLE, NO_DIGITS, OTHER, PAUSE, PROMPT, SETTLE_MS, SUBAGENT, SUBAGENT_INPUT, UNKNOWN, UNKNOWN_DOWN, WAITING_DIALOG,
  WAITING_PERMISSION, failNextEscape, fieldOf, holdNextRead, leavesBlock, ledgerOf, liveEvents, paints, screenOf,
  startPane, waitingOn,
} from './helpers/live-dialog-atrapy.ts';

/** The registry says the pane waits on a question form. */
const WAITING_INPUT: CliWaitingSignal = { kind: 'waiting', dialog: 'input' };
import type { Pane, PaneOpts } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

function keyOf(fx: Fixture): (body: DialogKeyBody) => Promise<DialogKeyOutcome> {
  const key = fx.driver.dialogKey?.bind(fx.driver);
  if (key === undefined) throw new Error('the herdr driver takes keys of the live card');
  return key;
}

/** One key of the live card, with the driver clock moved past the settle before the read after it. */
async function press(pane: Pane, body: DialogKeyBody): Promise<DialogKeyOutcome> {
  const outcome = keyOf(pane.fx)(body);
  await pane.advance(pane.fx.deps.escSettleMs ?? ESC_SETTLE_MS);
  return outcome;
}

/** Keys that reached the pane: Esc goes as `send_keys`, the arrows and Enter as `dialog_key`. */
const keysTo = (fx: Fixture): (readonly string[] | undefined)[] => fx.client.calls
  .filter((call) => call.method === 'send_keys' || call.method === 'dialog_key').map((call) => call.keys);

/**
 * The dialog no signature knows, of registry class `dialog` (the manager signal and the fresh registry read a key
 * makes): the card takes all four keys at level 1.
 */
async function onUnknown(opts: PaneOpts = {}): Promise<Pane & { readonly id: string }> {
  const pane = await waitingOn(UNKNOWN, {
    registry: WAITING_DIALOG, ...opts,
    deps: { consentRegistryRead: () => Promise.resolve(WAITING_DIALOG), ...opts.deps },
  });
  const field = fieldOf(pane.fx);
  expect(field?.keys).toEqual(['escape', 'up', 'down', 'enter']);
  return { ...pane, id: field?.id ?? '' };
}

const REFUSED = (reason: string): DialogKeyOutcome => ({ kind: 'refused', reason } as DialogKeyOutcome);
/** The rejection of a herdr call past its response time, as the socket gives it. */
const timeout = (): Error => new HerdrUnavailableError(say('herdr.response-timeout', { method: 'pane.send_keys' }));
const lines = (fx: Fixture, method: string) => fx.audit.filter((entry) => entry.method === method);
/** Another engine session of the pane, after `session-changed`. */
const OTHER_SESSION = '0b9e6c1a-2d4f-4a8b-9c3e-5f7a1b2c3d4e';

/** Runs `change` inside the next screen read, before the read returns: the step's read before its key. */
function duringNextRead(fx: Fixture, change: () => void): void {
  let text = fx.client.screenText;
  let armed = true;
  Object.defineProperty(fx.client, 'screenText', {
    configurable: true,
    get: () => {
      if (armed) {
        armed = false;
        change();
      }
      return text;
    },
    set: (next: string) => { text = next; },
  });
}

describe('live card key through the driver: one key for the card on screen', () => {
  it('the id and rev of the card: one key and the card from a fresh read after it', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { down: UNKNOWN_DOWN });
    const out = await press(pane, { id: pane.id, rev: 0, key: 'down' });
    expect(out).toMatchObject({ kind: 'sent', live: { id: pane.id, rev: 1, cursorLabel: 'Stop' } });
    expect(keysTo(pane.fx)).toEqual([['down']]);
  });

  it('another rev, or a fresh fingerprint other than the one of the rev (an arrow too): no key', async () => {
    const pane = await onUnknown();
    expect(await press(pane, { id: pane.id, rev: 1, key: 'enter' })).toEqual(REFUSED('screen-changed'));
    // The cursor moved at the desk; the card the phone holds still shows rev 0.
    pane.fx.client.screenText = UNKNOWN_DOWN;
    expect(await press(pane, { id: pane.id, rev: 0, key: 'down' })).toEqual(REFUSED('screen-changed'));
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual(REFUSED('screen-changed'));
    expect(keysTo(pane.fx)).toEqual([]);
    // The phone gets the view the step read.
    expect(fieldOf(pane.fx)).toMatchObject({ id: pane.id, rev: 1, cursorLabel: 'Stop' });
  });

  it('Enter again with the same id: stale, one key', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { enter: PROMPT });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
    expect(keysTo(pane.fx)).toEqual([['enter']]);
  });
});

describe('live card key through the driver: Deny of today\'s card takes the same occurrence', () => {
  it('a live key, then Deny at once: one key, Deny in-flight', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { enter: PROMPT });
    const live = keyOf(pane.fx)({ id: pane.id, rev: 0, key: 'enter' });
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('in-flight'));
    await pane.advance(pane.fx.deps.escSettleMs ?? ESC_SETTLE_MS);
    expect(await live).toEqual({ kind: 'sent', live: null });
    expect(keysTo(pane.fx)).toEqual([['enter']]);
  });

  it('Deny, then a live key at once: one key, the live key in-flight', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { escape: PROMPT });
    const deny = pane.fx.driver.respondPermission('any', 'deny');
    expect(await keyOf(pane.fx)({ id: pane.id, rev: 0, key: 'enter' })).toEqual(REFUSED('in-flight'));
    expect((await deny).kind).toBe('applied');
    expect(keysTo(pane.fx)).toEqual([['escape']]);
    // Deny used the occurrence: its key is late now.
    expect(await press(pane, { id: pane.id, rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it('Deny bound to the card, another engine session during its screen read: stale, no Esc', async () => {
    const pane = await onUnknown();
    duringNextRead(pane.fx, () => { pane.fx.emit({ type: 'session-changed', agentSessionId: OTHER_SESSION }); });
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual({ kind: 'stale' });
    expect(pane.fx.driver.agentSessionId).toBe(OTHER_SESSION);
    expect(keysTo(pane.fx)).toEqual([]);
  });

  it('Deny bound to the card reads the screen once before its Esc: the pause and the prompt field judge one read',
    async () => {
      const pane = await onUnknown();
      const looked = reads(pane.fx.client);
      expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
      expect(reads(pane.fx.client)).toBe(looked + 1);
      expect(keysTo(pane.fx)).toEqual([['escape']]);
    });

  it('Deny with no live key before it sends Esc (the control of the next case)', async () => {
    const pane = await onUnknown();
    expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it.each(['enter', 'escape'] as const)(
    'Deny within the re-issue block after a live `%s` on a screen the CLI has not repainted: refused, no key',
    async (key) => {
      const pane = await onUnknown();
      expect(await press(pane, { id: pane.id, rev: 0, key })).toEqual({ kind: 'sent', live: null });
      expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('screen-changed'));
      expect(keysTo(pane.fx)).toEqual([[key]]);
    },
  );

  it('Deny after the cursor moved with no look since, then Deny again on the screen the CLI has not repainted: one Esc',
    async () => {
      const pane = await onUnknown();
      pane.fx.client.screenText = UNKNOWN_DOWN;
      expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
      expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('screen-changed'));
      expect(keysTo(pane.fx)).toEqual([['escape']]);
    });

  it.each(['enter', 'escape'] as const)(
    'Deny within the re-issue block after a live `%s`, another dialog on screen now: its Esc goes', async (key) => {
      const pane = await onUnknown();
      paints(pane.fx, { [key]: BASH });
      expect(await press(pane, { id: pane.id, rev: 0, key })).toEqual({ kind: 'sent', live: null });
      expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
      expect(keysTo(pane.fx)).toEqual([[key], ['escape']]);
    },
  );

  it('Deny within the re-issue block after a live key, the prompt field on screen now: refused, no Esc', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { enter: PROMPT });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('screen-changed'));
    expect(keysTo(pane.fx)).toEqual([['enter']]);
  });

  it.each([
    ['goes', (): Promise<void> => Promise.resolve(), { kind: 'applied' }],
    ['times out', (): Promise<void> => Promise.reject(timeout()), REFUSED('send-failed')],
  ] as const)('Deny over a standing live card whose Esc %s: the card ends as Deny settles, not at the next look',
    async (_name, result, outcome) => {
      const pane = await onUnknown();
      pane.fx.client.sendKeys = (paneId, keys) => {
        pane.fx.client.calls.push({ method: 'send_keys', paneId, keys });
        return result();
      };
      const sent = liveEvents(pane.fx).length;
      expect(await pane.fx.driver.respondPermission('any', 'deny')).toMatchObject(outcome);
      expect(keysTo(pane.fx)).toEqual([['escape']]);
      expect(liveEvents(pane.fx).slice(sent)).toEqual([{ type: 'dialog-live' }]);
      expect(fieldOf(pane.fx)).toBeUndefined();
    });
});

describe('live card key through the driver: Deny over the prompt field', () => {
  /** A blocked pane on an `Edit` permission of a transcript entry, the consent channel off. */
  const onEdit = (level: 0 | 2): Promise<Pane> => waitingOn(CUT_EDIT, { level, entry: { name: 'Edit', input: EDIT_INPUT } });
  /** A numbered draft in the field, and the same draft with the field's bottom rule off screen. */
  const DRAFTS = [
    ['a numbered draft', DRAFT],
    ['a numbered draft whose field bottom rule is off screen', DRAFT.slice(0, DRAFT.lastIndexOf('\n'))],
  ] as const;

  it.each(DRAFTS)('the dialog of a standing live card gave way to %s before Deny: refused, no Esc',
    async (_name, draft) => {
      const pane = await onEdit(2);
      expect(fieldOf(pane.fx)?.keys).toContain('enter');
      pane.fx.client.screenText = draft;
      expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('screen-changed'));
      expect(keysTo(pane.fx)).toEqual([]);
    });

  it('the card of the transcript entry keeps its pending entry over a numbered draft: with its dialog back the next '
    + 'Deny of the same card sends Esc', async () => {
    const pane = await onEdit(2);
    const card = permissions(pane.fx.events).at(-1)?.reqId ?? '';
    expect(card.startsWith(ENTRY_ID)).toBe(true);
    const ledger = ledgerOf(pane.fx);
    pane.fx.client.screenText = DRAFT;
    expect(await ledger.decide(card, 'deny')).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(keysTo(pane.fx)).toEqual([]);
    pane.fx.client.screenText = CUT_EDIT;
    expect(await ledger.decide(card, 'deny')).toEqual({ outcome: 'ok' });
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it('the card of the transcript entry over a numbered draft, its dialog gone: Deny is refused; once the pane leaves '
    + 'the block the card clears and its next Deny is gone', async () => {
    const pane = await onEdit(2);
    const card = permissions(pane.fx.events).at(-1)?.reqId ?? '';
    const ledger = ledgerOf(pane.fx);
    pane.fx.client.screenText = DRAFT;
    expect(await ledger.decide(card, 'deny')).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    await leavesBlock(pane);
    expect(await ledger.decide(card, 'deny')).toEqual({ outcome: 'gone' });
    expect(keysTo(pane.fx)).toEqual([]);
  });

  it('Enter of the live card, its card closed, then Deny over a numbered draft: refused, only the Enter went',
    async () => {
      const pane = await onUnknown();
      paints(pane.fx, { enter: DRAFT });
      expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
      expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('screen-changed'));
      expect(keysTo(pane.fx)).toEqual([['enter']]);
    });

  it.each(DRAFTS)('`RAROG_DIALOG_LIVE=0`: Deny over %s sends Esc as without the live card', async (_name, draft) => {
    const pane = await onEdit(0);
    expect(fieldOf(pane.fx)).toBeUndefined();
    pane.fx.client.screenText = draft;
    expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });
});

describe('live card key through the driver: Deny whose read before the Esc failed', () => {
  /** The next screen read fails, as a herdr call past its response time. */
  function failNextRead(fx: Fixture): void {
    const read = fx.client.readScreen.bind(fx.client);
    let armed = true;
    fx.client.readScreen = (...args) => {
      if (!armed) return read(...args);
      armed = false;
      return Promise.reject(new HerdrUnavailableError(say('herdr.response-timeout', { method: 'pane.read' })));
    };
  }

  it('a blocked pane: refused, no Esc; the next Deny whose read succeeds sends Esc', async () => {
    const pane = await onUnknown();
    failNextRead(pane.fx);
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('screen-changed'));
    expect(keysTo(pane.fx)).toEqual([]);
    expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it('`RAROG_DIALOG_LIVE=0`: a blocked pane gets Esc as without the live card', async () => {
    const pane = await waitingOn(UNKNOWN, { level: 0, registry: WAITING_DIALOG });
    expect(fieldOf(pane.fx)).toBeUndefined();
    failNextRead(pane.fx);
    expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it('the consent card of a transcript entry keeps its pending entry: the next Deny of the same card after a good '
    + 'read sends Esc', async () => {
    const pane = await waitingOn(BASH, { registry: WAITING_PERMISSION, entry: { name: 'Bash', input: BASH_INPUT } });
    expect(permissions(pane.fx.events).at(-1)).toMatchObject({ reqId: ENTRY_ID, toolName: 'Bash' });
    expect(permissions(pane.fx.events).at(-1)).not.toHaveProperty('canAllow');
    const ledger = ledgerOf(pane.fx);
    failNextRead(pane.fx);
    expect(await ledger.decide(ENTRY_ID, 'deny')).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(keysTo(pane.fx)).toEqual([]);
    expect(await ledger.decide(ENTRY_ID, 'deny')).toEqual({ outcome: 'ok' });
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it('the consent card of a transcript entry, its dialog gone: Deny is refused; once the pane leaves the block the '
    + 'card clears and its next Deny is gone', async () => {
    const pane = await waitingOn(BASH, { registry: WAITING_PERMISSION, entry: { name: 'Bash', input: BASH_INPUT } });
    const ledger = ledgerOf(pane.fx);
    pane.fx.client.screenText = PROMPT;
    failNextRead(pane.fx);
    expect(await ledger.decide(ENTRY_ID, 'deny')).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    await leavesBlock(pane);
    expect(await ledger.decide(ENTRY_ID, 'deny')).toEqual({ outcome: 'gone' });
    expect(keysTo(pane.fx)).toEqual([]);
  });
});

describe('live card key through the driver: the pause "Session paused"', () => {
  it('Deny of today\'s card: terminal-only, no key; Esc of the live card then goes', async () => {
    const pane = await waitingOn(PAUSE, { registry: WAITING_DIALOG });
    expect(fieldOf(pane.fx)?.keys).toContain('escape');
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('terminal-only'));
    expect(keysTo(pane.fx)).toEqual([]);
    paints(pane.fx, { escape: PROMPT });
    const field = fieldOf(pane.fx);
    expect(await press(pane, { id: field?.id ?? '', rev: field?.rev ?? -1, key: 'escape' }))
      .toEqual({ kind: 'sent', live: null });
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });
});

describe('live card key through the driver: a start dialog', () => {
  const IMPORTS_DOWN = readFileSync(join(FIXTURES, 'kontrolny', 'importy-zewnetrzne-po-down-2.1.332.txt'), 'utf8');
  const IMPORTS_PHASE: HerdrStartPhase = { startDialog: { id: 'external-imports', title: IMPORTS_TITLE } };
  const prompts = (fx: Fixture): (string | undefined)[] => fx.client.calls
    .filter((call) => call.method === 'prompt' || call.method === 'paste').map((call) => call.text);
  /** Moves the driver clock until `done` holds, a few debounce steps at most. */
  async function until(pane: Pane, done: () => boolean, label: string): Promise<void> {
    for (let step = 0; step < 50 && !done(); step += 1) await pane.advance(10);
    if (!done()) throw new Error(`timeout: ${label}`);
  }

  it('its keys pass the start gate; a message stays refused while it stands and goes once it closed', async () => {
    const phase: { now: HerdrStartPhase | null } = { now: IMPORTS_PHASE };
    const pane = await startPane(IMPORTS, IMPORTS_PHASE, { startPhase: () => phase.now });
    const { fx } = pane;
    const id = fieldOf(fx)?.id ?? '';
    paints(fx, { down: IMPORTS_DOWN, enter: EMPTY_FIELD });

    expect(await press(pane, { id, rev: 0, key: 'down' })).toMatchObject({ kind: 'sent', live: { id, rev: 1 } });
    // The manager sends the start prompt at the driver's `idle`; the dialog still stands, so none comes.
    expect(states(fx.events).map((event) => event.state)).not.toContain('idle');
    fx.driver.send('hello');
    await until(pane, () => systemCodes(fx.events).includes('dialogs.start-dialog.refused'), 'the refusal');
    expect(prompts(fx)).toEqual([]);

    expect(await press(pane, { id, rev: 1, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(keysTo(fx)).toEqual([['down'], ['enter']]);
    // The answer took: herdr knows the engine session and reports the pane idle.
    phase.now = null;
    fx.emit({ type: 'status', status: 'idle', stateChangeSeq: 9, title: '' });
    await until(pane, () => states(fx.events).at(-1)?.state === 'idle', 'idle');
    fx.driver.send('do X');
    await until(pane, () => prompts(fx).length > 0, 'the prompt');
    expect(prompts(fx)).toEqual(['do X']);
    expect(keysTo(fx)).toEqual([['down'], ['enter']]);
  });
});

describe('live card key through the driver: the class of a start dialog in the key lines', () => {
  it('the imports dialog: `live-card`, `approve` and `live-key` carry `dialog`', async () => {
    const pane = await startPane(IMPORTS, { startDialog: { id: 'external-imports', title: IMPORTS_TITLE } });
    const id = fieldOf(pane.fx)?.id ?? '';
    paints(pane.fx, { enter: EMPTY_FIELD });
    expect(await press(pane, { id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(pane.fx.audit.filter((entry) => entry.reqId === id).map((entry) => [entry.method, entry.cliDialog]))
      .toEqual([['live-card', 'dialog'], ['approve', 'dialog'], ['live-key', 'dialog'], ['live-verify', undefined]]);
  });
});

describe('live card key through the driver: the side keys of a form tab', () => {
  it('`right` goes as a dialog key and the card of the next tab comes back; `live-card` names the side keys',
    async () => {
      const pane = await waitingOn(FORM_TABS, {
        registry: WAITING_INPUT, deps: { consentRegistryRead: () => Promise.resolve(WAITING_INPUT) },
      });
      const field = fieldOf(pane.fx);
      expect(field?.extraKeys).toEqual(['left', 'right']);
      const id = field?.id ?? '';
      paints(pane.fx, { right: FORM_TABS_NEXT });
      expect(await press(pane, { id, rev: 0, key: 'right' })).toMatchObject({
        kind: 'sent', live: { id, rev: 1, cursorLabel: 'Always small', extraKeys: ['left', 'right'] },
      });
      expect(pane.fx.client.calls.filter((call) => call.method === 'dialog_key' || call.method === 'send_keys')
        .map((call) => [call.method, call.keys])).toEqual([['dialog_key', ['right']]]);
      expect(lines(pane.fx, 'live-card')).toEqual([expect.objectContaining({
        reqId: id, liveKeys: ['escape', 'up', 'down', 'enter'], liveExtraKeys: ['left', 'right'],
      })]);
    });
});

describe('live card key through the driver: the client call', () => {
  it('herdr writes are off: send-off for an arrow, the card stays', async () => {
    const pane = await onUnknown();
    pane.fx.client.sendDialogKey = (paneId, key) => {
      pane.fx.client.calls.push({ method: 'dialog_key', paneId, keys: [key] });
      return Promise.reject(new HerdrReadOnlyError(foreign('herdr writes are off')));
    };
    expect(await press(pane, { id: pane.id, rev: 0, key: 'down' })).toEqual({ kind: 'send-off' });
    expect(keysTo(pane.fx)).toEqual([['down']]);
    expect(fieldOf(pane.fx)).toMatchObject({ id: pane.id, rev: 0 });
  });

  it.each([
    ['Enter, the call throws', 'enter', 'throws'],
    ['Enter, the call times out', 'enter', 'times out'],
    ['Esc, the call throws', 'escape', 'throws'],
    ['Esc, the call times out', 'escape', 'times out'],
  ] as const)('%s: send-failed, the occurrence used and its field gone, the key never goes again',
    async (_name, key, how) => {
      const pane = await onUnknown();
      const fail = (paneId: string, keys: readonly string[]): Promise<void> => {
        pane.fx.client.calls.push({ method: key === 'escape' ? 'send_keys' : 'dialog_key', paneId, keys });
        if (how === 'throws') throw new Error('socket closed');
        return Promise.reject(timeout());
      };
      if (key === 'escape') pane.fx.client.sendKeys = fail;
      else pane.fx.client.sendDialogKey = (paneId, k) => fail(paneId, [k]);
      expect(await press(pane, { id: pane.id, rev: 0, key })).toEqual(REFUSED('send-failed'));
      expect(fieldOf(pane.fx)).toBeUndefined();
      expect(await press(pane, { id: pane.id, rev: 0, key })).toEqual({ kind: 'stale' });
      expect(keysTo(pane.fx)).toEqual([[key]]);
      expect(lines(pane.fx, 'live-key').map((line) => [line.liveResult, line.reason])).toEqual([
        ['failed', 'send-failed'], ['refused', 'stale-card'],
      ]);
    });
});

/** The follower reads the transcript with real file I/O between the steps of the driven clock. */
async function follow(advance: Pane['advance'], steps: number): Promise<void> {
  for (let step = 0; step < steps; step += 1) {
    await advance(10);
    await new Promise((resolve) => { setTimeout(resolve, 5); });
  }
}

/** The measured `Bash` dialog (CLI 2.1.293) of `command`, titled as a subagent's. */
function subagentDialog(command: string): string {
  const rows = readFileSync(join(FIXTURES, 'measured', 'zgoda-bash-2.1.293.txt'), 'utf8').split('\n');
  const top = rows.findIndex((row) => row.startsWith('╌'));
  const bottom = rows.findIndex((row, index) => index > top && row.startsWith('╌'));
  return [...rows.slice(0, top + 1), ` ${command}`, ...rows.slice(bottom)]
    .map((row) => (row === ' Bash command (unsandboxed)' ? `${row} · from the Explore agent` : row)).join('\n');
}

/**
 * A subagent's `Bash` permission of transcript entry `toolu_1` in channel mode `main` with hooks disabled in the
 * session: the no-hook episode is judged past its grace, and a subagent's dialog gets no emergency button in `main`,
 * so its card stays without one and the live card stands next to it (with Enter at level 2).
 */
async function onSubagentBash(level: 1 | 2, noted: ConsentScreenKey[] = []) {
  const waiting: CliWaitingSignal = { kind: 'waiting', dialog: 'permission', version: '2.1.330' };
  const facts: SessionFacts = {
    episode: 'e', process: { pid: 4100 }, cwd: null, callCwd: undefined, verdict: { ok: true },
    current: { ok: true }, foreignHook: false,
    layers: { rarogEntry: true, disableAllHooks: true, allowManagedHooksOnly: false },
  };
  const clock = drivenClock();
  const fx = await makeDriver({
    transcript: userLine('build'), screen: '', agent: { status: 'idle', mode: 'manual' },
    deps: {
      dialogLive: level, scheduler: clock.scheduler, now: () => Date.UTC(2026, 7, 22, 12) + clock.scheduler.now(),
      screenCacheMs: 0, sessionId: 'session-test', consentMode: () => 'main',
      consentRegistryRead: () => Promise.resolve(waiting),
      consentNoHook: {
        hookTrace: () => false, facts: () => Promise.resolve(facts), hookRunning: () => Promise.resolve(false),
        outsideWorkArea: () => false, statusline: () => Promise.resolve('fresh'),
        proofRules: () => ({ main: 'channel', subagents: 'screen' }), restarting: () => false,
        screenKey: (_session, key) => { noted.push(key); },
      },
    },
  });
  await waitFor(() => fx.events.some((e) => e.type === 'history'), 'history');
  const input = { command: 'echo step1', description: 'Prints step 1' };
  await appendFile(fx.transcript, toolUseLine('toolu_1', 'Bash', input));
  await untilPending(fx, clock.advance, 'toolu_1');
  fx.client.screenText = subagentDialog(input.command);
  fx.driver.noteCliWaiting?.(waiting);
  fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 9, title: '' });
  await clock.advance(HERDR_BLOCKED_POLL_MS * 2 + 100);
  return { pane: { fx, advance: clock.advance }, input };
}

describe('live card key through the driver: the call of the card that stands', () => {
  it('the next call of the same command under an identical screen: a new `id`, Esc with the old one stale, no key',
    async () => {
      const { pane, input } = await onSubagentBash(1);
      const { fx } = pane;
      const first = fieldOf(fx);
      expect(first?.keys).toEqual(['escape', 'up', 'down']);
      // The desk answered the first call and the next call of the same command stands before any look saw a gap.
      await appendFile(fx.transcript, toolResultLine('toolu_1') + toolUseLine('toolu_2', 'Bash', input));
      await untilPending(fx, pane.advance, 'toolu_2');
      await pane.advance(NO_HOOK_GRACE_MS * 2);
      expect(permissions(fx.events).map((card) => card.reqId)).toEqual(['toolu_1', 'toolu_2']);
      const next = fieldOf(fx);
      expect(next).toMatchObject({ rev: 0, keys: ['escape', 'up', 'down'] });
      expect(next?.id).not.toBe(first?.id);
      const old = { id: first?.id ?? '', rev: first?.rev ?? -1, key: 'escape' } as const;
      expect(await press(pane, old)).toEqual({ kind: 'stale' });
      expect(keysTo(fx)).toEqual([]);
    });

  it('the call of the card ends under a dialog without digits and the driver keeps its card: Esc of the live card goes',
    async () => {
      const { pane } = await onSubagentBash(1);
      const { fx } = pane;
      const first = fieldOf(fx);
      expect(first?.keys).toEqual(['escape', 'up', 'down']);
      // The call ended and the CLI shows a dialog whose options carry no digits; the pane stays blocked.
      fx.client.screenText = NO_DIGITS;
      await appendFile(fx.transcript, toolResultLine('toolu_1'));
      await follow(pane.advance, 20);
      await pane.advance(NO_HOOK_GRACE_MS * 2);
      expect(permissions(fx.events).map((card) => card.reqId)).toEqual(['toolu_1']);
      const field = fieldOf(fx);
      expect(field).toMatchObject({ id: first?.id, keys: ['escape', 'up', 'down'] });
      expect(field?.rev).toBeGreaterThan(first?.rev ?? 0);
      const esc = { id: field?.id ?? '', rev: field?.rev ?? -1, key: 'escape' } as const;
      expect(await press(pane, esc)).toMatchObject({ kind: 'sent' });
      expect(keysTo(fx)).toEqual([['escape']]);
    });

  it('the next identical call read during the read before Enter, before its card: stale, no key, no line for the first',
    async () => {
      const noted: ConsentScreenKey[] = [];
      const { pane, input } = await onSubagentBash(2, noted);
      const { fx } = pane;
      const field = fieldOf(fx);
      expect(field?.keys).toContain('enter');
      // The desk answered the first call while the key goes, and the CLI shows the next call with the same input at
      // once: the screen and the block stay, only the transcript moves on. The driver's clock stands still, so no
      // evaluation publishes the card of the next call before the key.
      let released = false;
      holdNextRead(fx, async () => {
        const before = fx.events.length;
        await appendFile(fx.transcript, toolResultLine('toolu_1') + toolUseLine('toolu_2', 'Bash', input));
        await waitFor(() => fx.events.slice(before).some((e) => e.type === 'message'), 'the next call read');
        await quiet();
        released = true;
      });
      const outcome = keyOf(fx)({ id: field?.id ?? '', rev: field?.rev ?? -1, key: 'enter' });
      await waitFor(() => released, 'the read before the key');
      await pane.advance(fx.deps.escSettleMs ?? ESC_SETTLE_MS);
      expect(await outcome).toEqual({ kind: 'stale' });
      expect(keysTo(fx)).toEqual([]);
      expect(noted).toEqual([]);
      expect(lines(fx, 'approve')).toEqual([]);
      expect(permissions(fx.events).map((card) => card.reqId)).toEqual(['toolu_1']);
    });

  it('two calls whose cards lack the call input (the header off screen): a new `id`, Enter with the old one stale',
    async () => {
      // Level 2 with the consent channel off: Enter needs no call input.
      const pane = await waitingOn(CUT_EDIT, { level: 2, entry: { name: 'Edit', input: EDIT_INPUT } });
      const { fx } = pane;
      const first = fieldOf(fx);
      expect(first?.keys).toContain('enter');
      // The desk answered the first call, and the next call of the same edit stands under an identical screen.
      await appendFile(fx.transcript, toolResultLine(ENTRY_ID) + toolUseLine('toolu_next', 'Edit', EDIT_INPUT));
      await follow(pane.advance, 20);
      const cards = permissions(fx.events);
      expect(cards.map((card) => card.input)).toEqual([null, null]);
      expect(new Set(cards.map((card) => card.reqId)).size).toBe(2);
      const next = fieldOf(fx);
      expect(next).toMatchObject({ rev: 0 });
      expect(next?.id).not.toBe(first?.id);
      const old = { id: first?.id ?? '', rev: first?.rev ?? -1, key: 'enter' } as const;
      expect(await press(pane, old)).toEqual({ kind: 'stale' });
      expect(keysTo(fx)).toEqual([]);
    });
});

/**
 * A key whose read before it waits until `step` settles (the driver takes what `step` brings while its clock stands
 * still); the clock moves past the settle once the read went on.
 */
async function pressHolding(pane: Pane, body: DialogKeyBody, step: () => Promise<void>): Promise<DialogKeyOutcome> {
  let released = false;
  holdNextRead(pane.fx, async () => {
    await step();
    released = true;
  });
  const outcome = keyOf(pane.fx)(body);
  await waitFor(() => released, 'the read before the key');
  await pane.advance(pane.fx.deps.escSettleMs ?? ESC_SETTLE_MS);
  return outcome;
}

/** The key of a field the manager holds now. */
const keyFor = (field: HerdrDialogLive | undefined, key: DialogKeyBody['key']): DialogKeyBody => (
  { id: field?.id ?? '', rev: field?.rev ?? -1, key }
);

describe('live card key through the driver: every kind of card tells its call apart', () => {
  it('the same question of two transcript entries, each option answered in the terminal: a new `id`, Enter with the '
    + 'old one stale, Enter with the new one goes', async () => {
    const pane = await waitingOn(FORM, {
      entry: { name: 'AskUserQuestion', input: FORM_INPUT }, registry: WAITING_DIALOG,
      deps: { consentRegistryRead: () => Promise.resolve(WAITING_DIALOG) },
    });
    const { fx } = pane;
    const terminalOnly = (): unknown => questions(fx.events)
      .map((card) => card.questions.flatMap((q) => q.options.map((o) => [o.label, o.terminalOnly ?? false])));
    expect(terminalOnly()).toEqual([[['Always vanilla', true], ['Always cocoa', true], ['Always mint', true]]]);
    const first = fieldOf(fx);
    expect(first?.keys).toContain('enter');
    // The desk answered the first question and the agent asks the same one again: the screen stays identical.
    await appendFile(fx.transcript, toolResultLine(ENTRY_ID) + toolUseLine('toolu_next', 'AskUserQuestion', FORM_INPUT));
    await follow(pane.advance, 20);
    const cards = questions(fx.events);
    expect(cards.map((card) => card.reqId)).toHaveLength(2);
    expect(new Set(cards.map((card) => card.reqId)).size).toBe(2);
    expect(cards.flatMap((card) => card.questions.flatMap((q) => q.options.map((o) => o.terminalOnly))))
      .toEqual([true, true, true, true, true, true]);
    const next = fieldOf(fx);
    expect(next?.id).not.toBe(first?.id);
    paints(fx, { enter: PROMPT });
    expect(await press(pane, keyFor(first, 'enter'))).toEqual({ kind: 'stale' });
    expect(keysTo(fx)).toEqual([]);
    expect(await press(pane, keyFor(next, 'enter'))).toEqual({ kind: 'sent', live: null });
    expect(keysTo(fx)).toEqual([['enter']]);
  });

  it('a form tab no question of two transcript entries matches: two cards without buttons, a new `id`, Enter with '
    + 'the old one stale', async () => {
    // Two questions, neither of them the one of the tab on screen: the card cannot tell which tab stands.
    const asked = (header: string) => ({
      question: `Which ${header.toLowerCase()} fits?`, header, multiSelect: false,
      options: [{ label: 'First', description: 'first' }, { label: 'Second', description: 'second' }],
    });
    const input = { questions: [asked('Size'), asked('Shape')] };
    const pane = await waitingOn(screenOf('dialog-askuserquestion-multiq-tab1-jednokrotne.txt'), {
      entry: { name: 'AskUserQuestion', input }, registry: WAITING_DIALOG,
      deps: { consentRegistryRead: () => Promise.resolve(WAITING_DIALOG) },
    });
    const { fx } = pane;
    expect(permissions(fx.events).map((card) => [card.input, card.reason])).toEqual([[null, 'no-digit']]);
    const first = fieldOf(fx);
    expect(first?.keys).toContain('enter');
    // The desk answered the first call and the agent asks the same again: the screen stays identical.
    await appendFile(fx.transcript, toolResultLine(ENTRY_ID) + toolUseLine('toolu_next', 'AskUserQuestion', input));
    await follow(pane.advance, 20);
    const cards = permissions(fx.events);
    expect(cards.map((card) => card.reason)).toEqual(['no-digit', 'no-digit']);
    expect(new Set(cards.map((card) => card.reqId)).size).toBe(2);
    const next = fieldOf(fx);
    expect(next?.id).not.toBe(first?.id);
    expect(await press(pane, keyFor(first, 'enter'))).toEqual({ kind: 'stale' });
    expect(keysTo(fx)).toEqual([]);
  });

  it('a card with key buttons under a subagent dialog, the transcript reads the next call before its card: Esc stale; '
    + 'once the card of that call stands, Esc goes', async () => {
    const pane = await waitingOn(BASH, { entry: { name: 'Bash', input: BASH_INPUT } });
    const { fx } = pane;
    expect(permissions(fx.events).map((card) => [card.reqId, card.input !== null, card.canAllow]))
      .toEqual([[ENTRY_ID, true, undefined]]);
    // The desk approved the main thread's dialog; its call runs and a subagent's dialog is on top.
    fx.client.screenText = SUBAGENT;
    await pane.advance(SETTLE_MS);
    const field = fieldOf(fx);
    expect(field?.keys).toEqual(['escape', 'up', 'down']);
    const outcome = await pressHolding(pane, keyFor(field, 'escape'), async () => {
      const before = fx.events.length;
      await appendFile(fx.transcript, toolResultLine(ENTRY_ID) + toolUseLine('toolu_next', 'Bash', BASH_INPUT));
      await waitFor(() => fx.events.slice(before).some((e) => e.type === 'message'), 'the next call read');
      await quiet();
    });
    expect(outcome).toEqual({ kind: 'stale' });
    expect(keysTo(fx)).toEqual([]);
    await pane.advance(SETTLE_MS);
    expect(permissions(fx.events).at(-1)?.reqId).toContain('toolu_next');
    const next = fieldOf(fx);
    expect(next?.id).not.toBe(field?.id);
    expect(await press(pane, keyFor(next, 'escape'))).toMatchObject({ kind: 'sent' });
    expect(keysTo(fx)).toEqual([['escape']]);
  });

  it('two hook dumps of the same subagent `Bash` in channel mode `main` under an identical screen: a new `id`, Esc '
    + 'with the old one stale, Esc with the new one goes', async () => {
    const at = Date.UTC(2026, 7, 22, 11, 59, 50);
    const dump = (n: number): PendingHookTool => ({
      toolName: 'Bash', toolInput: SUBAGENT_INPUT, at: at + n, hookEventName: 'PermissionRequest',
      agentId: 'a0123456789abcdef', callKey: `prompt-1-${String(n).padStart(32, '0')}`,
    });
    const hook = { now: dump(1) };
    const pane = await waitingOn(SUBAGENT, {
      registry: WAITING_PERMISSION,
      deps: {
        consentMode: () => 'main', readPendingHook: () => hook.now, clearPendingHook: () => undefined,
        consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION),
      },
    });
    const { fx } = pane;
    const first = fieldOf(fx);
    expect(first?.keys).toEqual(['escape', 'up', 'down']);
    // The desk answered the first call; the next call of the same command writes its own dump.
    hook.now = dump(2);
    await pane.advance(SETTLE_MS);
    const cards = permissions(fx.events);
    expect(cards.map((card) => card.canAllow)).toEqual([false, false]);
    expect(new Set(cards.map((card) => card.reqId)).size).toBe(2);
    const next = fieldOf(fx);
    expect(next?.id).not.toBe(first?.id);
    expect(await press(pane, keyFor(first, 'escape'))).toEqual({ kind: 'stale' });
    expect(keysTo(fx)).toEqual([]);
    expect(await press(pane, keyFor(next, 'escape'))).toMatchObject({ kind: 'sent' });
    expect(keysTo(fx)).toEqual([['escape']]);
  });
});

type ToolCall = readonly [id: string, name: string, input: unknown];

/** One assistant message with the `tool_use` blocks of two calls, in this order. */
function twoCallsLine(first: ToolCall, second: ToolCall): string {
  const line = JSON.parse(toolUseLine(...first)) as { message: { content: unknown[] } };
  const other = JSON.parse(toolUseLine(...second)) as { message: { content: unknown[] } };
  line.message.content.push(...other.message.content);
  return `${JSON.stringify(line)}\n`;
}

/**
 * The transcript's waiting call is the first open `tool_use` in block order; with two calls of one message the dialog
 * on screen may belong to the second one while the first runs.
 */
describe('live card key through the driver: two calls of one message', () => {
  /** A command that runs without a dialog. */
  const RUNS: ToolCall = ['toolu_runs', 'Bash', { command: 'npm test', description: 'Runs the tests' }];
  /** The `Edit` whose dialog has its header above the pane edge: a card without buttons, with Enter at level 2. */
  const EDITS: ToolCall = ['toolu_edits', 'Edit', EDIT_INPUT];
  /** Level 2 with the consent channel off: Enter needs no call input. */
  const onEdit = (first: ToolCall, second: ToolCall): Promise<Pane> => (
    waitingOn(CUT_EDIT, { level: 2, lines: twoCallsLine(first, second) })
  );
  const cardsFor = (fx: Fixture): string[] => permissions(fx.events).map((card) => card.reqId.split(':')[0] ?? '');

  it('the dialog of the first call stands and the result of the second comes during the read before Enter: Enter goes',
    async () => {
      const pane = await onEdit(EDITS, RUNS);
      const { fx } = pane;
      expect(cardsFor(fx)).toEqual(['toolu_edits']);
      const field = fieldOf(fx);
      expect(field?.keys).toContain('enter');
      paints(fx, { enter: PROMPT });
      const outcome = await pressHolding(pane, keyFor(field, 'enter'), async () => {
        const before = fx.events.length;
        await appendFile(fx.transcript, toolResultLine('toolu_runs'));
        // The row moves from the call that ended back to the first one: the driver read the result.
        await waitFor(() => fx.events.slice(before).some((e) => e.type === 'activity'), 'the result read');
        await quiet();
      });
      expect(outcome).toEqual({ kind: 'sent', live: null });
      expect(keysTo(fx)).toEqual([['enter']]);
      expect(cardsFor(fx)).toEqual(['toolu_edits']);
    });

  it('the dialog of the second call while the first runs: the card stands for the first call, and Enter goes',
    async () => {
      const pane = await onEdit(RUNS, EDITS);
      const { fx } = pane;
      expect(cardsFor(fx)).toEqual(['toolu_runs']);
      const field = fieldOf(fx);
      expect(field?.keys).toContain('enter');
      paints(fx, { enter: PROMPT });
      expect(await press(pane, keyFor(field, 'enter'))).toEqual({ kind: 'sent', live: null });
      expect(keysTo(fx)).toEqual([['enter']]);
    });

  it('the dialog of the second call, the first ends before Enter: the old `id` stale once, then the card of the second '
    + 'call takes Enter', async () => {
    const pane = await onEdit(RUNS, EDITS);
    const { fx } = pane;
    const first = fieldOf(fx);
    expect(first?.keys).toContain('enter');
    await appendFile(fx.transcript, toolResultLine('toolu_runs'));
    await follow(pane.advance, 20);
    expect(cardsFor(fx)).toEqual(['toolu_runs', 'toolu_edits']);
    const next = fieldOf(fx);
    expect(next?.id).not.toBe(first?.id);
    expect(await press(pane, keyFor(first, 'enter'))).toEqual({ kind: 'stale' });
    expect(keysTo(fx)).toEqual([]);
    paints(fx, { enter: PROMPT });
    expect(await press(pane, keyFor(next, 'enter'))).toEqual({ kind: 'sent', live: null });
    expect(keysTo(fx)).toEqual([['enter']]);
  });
});

describe('live card key through the driver: the audit lines', () => {
  it('Esc on a permission card of a transcript entry: the key line and `live-key` carry the call and the session',
    async () => {
      const pane = await waitingOn(BASH, {
        entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_PERMISSION,
        deps: { consentMode: () => 'main', consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION) },
      });
      const field = fieldOf(pane.fx);
      expect(field?.keys).toEqual(['escape', 'up', 'down']);
      const id = field?.id ?? '';
      paints(pane.fx, { escape: PROMPT });
      expect(await press(pane, { id, rev: 0, key: 'escape' })).toEqual({ kind: 'sent', live: null });
      const step = pane.fx.audit.filter((entry) => entry.reqId === id && entry.method !== 'live-card');
      expect(step.map((entry) => entry.method)).toEqual(['send_keys', 'live-key', 'live-verify']);
      expect(step[0]).toMatchObject({
        keys: ['escape'], toolUseId: ENTRY_ID, cliDialog: 'permission', sessionId: 'session-test',
      });
      expect(step[1]).toMatchObject({
        liveKey: 'escape', liveRev: 0, liveResult: 'sent', engineSessionId: SESSION, toolUseId: ENTRY_ID,
        cliDialog: 'permission',
      });
      expect(step[2]).toMatchObject({ liveKey: 'escape', liveOutcome: 'gone' });
    });

  it('another engine session during the call of a key that went: `live-key` keeps the session the key went to',
    async () => {
      const pane = await waitingOn(BASH, {
        entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_PERMISSION,
        deps: { consentMode: () => 'main', consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION) },
      });
      const id = fieldOf(pane.fx)?.id ?? '';
      pane.fx.client.sendKeys = (paneId, keys) => {
        pane.fx.client.calls.push({ method: 'send_keys', paneId, keys });
        pane.fx.emit({ type: 'session-changed', agentSessionId: OTHER_SESSION });
        return Promise.resolve();
      };
      expect(await press(pane, { id, rev: 0, key: 'escape' })).toMatchObject({ kind: 'sent' });
      expect(pane.fx.driver.agentSessionId).toBe(OTHER_SESSION);
      expect(lines(pane.fx, 'live-key').filter((line) => line.reqId === id)).toEqual([expect.objectContaining({
        liveResult: 'sent', engineSessionId: SESSION, toolUseId: ENTRY_ID,
      })]);
    });

  it('Enter on a dialog: `approve` with the label under the cursor, `live-key` with the session and the class',
    async () => {
      const pane = await onUnknown();
      paints(pane.fx, { enter: PROMPT });
      expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
      const step = pane.fx.audit.filter((entry) => entry.reqId === pane.id && entry.method !== 'live-card');
      expect(step.map((entry) => entry.method)).toEqual(['approve', 'live-key', 'live-verify']);
      expect(step[0]).toMatchObject({ keys: ['enter'], optionLabel: 'Continue', cliDialog: 'dialog' });
      expect(step[0]?.toolName).toBeUndefined();
      expect(step[1]).toMatchObject({
        liveKey: 'enter', liveResult: 'sent', engineSessionId: SESSION, cliDialog: 'dialog',
      });
      expect(step[1]?.toolUseId).toBeUndefined();
      expect(step[2]).toMatchObject({ liveOutcome: 'gone' });
    });

  it('Enter on a permission with its transcript entry: `approve` and `live-key` carry the call, the late hook noted',
    async () => {
      const noted: ConsentScreenKey[] = [];
      const { pane, input } = await onSubagentBash(2, noted);
      const { fx } = pane;
      expect(permissions(fx.events).map((card) => [card.reqId, card.canAllow])).toEqual([['toolu_1', false]]);
      const field = fieldOf(fx);
      expect(field).toMatchObject({ cursorLabel: 'Yes', keys: ['escape', 'up', 'down', 'enter'] });
      const id = field?.id ?? '';

      paints(fx, { enter: PROMPT });
      expect(await press(pane, { id, rev: field?.rev ?? -1, key: 'enter' })).toEqual({ kind: 'sent', live: null });
      expect(keysTo(fx)).toEqual([['enter']]);
      expect(noted).toEqual([expect.objectContaining({ toolName: 'Bash', inputSha256: canonicalSha256(input) })]);
      const step = fx.audit.filter((entry) => entry.reqId === id && entry.method !== 'live-card');
      expect(step.map((entry) => entry.method)).toEqual(['approve', 'live-key', 'live-verify']);
      expect(step[0]).toMatchObject({
        keys: ['enter'], toolName: 'Bash', optionLabel: 'Yes', toolUseId: 'toolu_1', cliDialog: 'permission',
      });
      expect(step[1]).toMatchObject({
        liveKey: 'enter', liveResult: 'sent', engineSessionId: SESSION, toolUseId: 'toolu_1', cliDialog: 'permission',
        sessionId: 'session-test',
      });
      expect(step[2]).toMatchObject({ liveOutcome: 'gone' });
    });
});

describe('live card key through the driver: a change during the read before the key', () => {
  it('another engine session: stale, no key', async () => {
    const pane = await onUnknown();
    duringNextRead(pane.fx, () => { pane.fx.emit({ type: 'session-changed', agentSessionId: OTHER_SESSION }); });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
    expect(pane.fx.driver.agentSessionId).toBe(OTHER_SESSION);
    expect(keysTo(pane.fx)).toEqual([]);
  });

  it('a consent channel card comes up: consent-dialog, no key', async () => {
    const channel = { card: false };
    const pane = await onUnknown({ deps: { consentCardLive: () => channel.card } });
    duringNextRead(pane.fx, () => { channel.card = true; });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual(REFUSED('consent-dialog'));
    expect(channel.card).toBe(true);
    expect(keysTo(pane.fx)).toEqual([]);
  });
});

describe('live card key through the driver: the registry class of the key', () => {
  it('a permission comes up under a card of class `dialog` before the driver hears the registry: no Enter goes',
    async () => {
      const registry = { now: WAITING_DIALOG, reads: 0 };
      const pane = await onUnknown({
        deps: {
          consentMode: () => 'main',
          consentRegistryRead: () => {
            registry.reads += 1;
            return Promise.resolve(registry.now);
          },
        },
      });
      // A fresh registry read already says `permission`; the driver still remembers `dialog`.
      pane.fx.client.screenText = BASH;
      registry.now = WAITING_PERMISSION;
      expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual(REFUSED('screen-changed'));
      const field = fieldOf(pane.fx);
      const second = await press(pane, { id: field?.id ?? '', rev: field?.rev ?? -1, key: 'enter' });
      expect(keysTo(pane.fx), 'no Enter reaches the permission').toEqual([]);
      expect(second).toEqual(REFUSED('terminal-only'));
      expect(registry.reads).toBeGreaterThan(0);
      // The card follows the fresh class at level 1: no Enter, also after the next look.
      expect(field?.keys).toEqual(['escape', 'up', 'down']);
      await pane.advance(SETTLE_MS);
      expect(fieldOf(pane.fx)?.keys ?? []).not.toContain('enter');
    });
});

describe('live card key through the driver: an answer of today\'s card', () => {
  /**
   * A blocked pane on a `Bash` permission of a transcript entry: the card came without "Allow" in channel mode `main`,
   * so the live card stands next to it, and the mode is `off` since, so a digit of that card goes (a second device that
   * still shows "Allow", say).
   */
  async function onBashCard(): Promise<Pane & { readonly id: string; readonly reqId: string }> {
    let mode: 'main' | 'off' = 'main';
    const pane = await waitingOn(BASH, {
      registry: WAITING_PERMISSION, entry: { name: 'Bash', input: BASH_INPUT }, deps: { consentMode: () => mode },
    });
    const field = fieldOf(pane.fx);
    expect(field).toBeDefined();
    const card = permissions(pane.fx.events).at(-1);
    expect(card).toMatchObject({ reqId: ENTRY_ID, canAllow: false });
    mode = 'off';
    return { ...pane, id: field?.id ?? '', reqId: card?.reqId ?? '' };
  }
  const digits = (fx: Fixture): (readonly string[] | undefined)[] => keysTo(fx)
    .filter((keys) => keys?.some((key) => /^\d$/u.test(key)) === true);

  it('the digit goes to the dialog the live card shows: the occurrence is used, its field ends as the answer '
    + 'settles, and a live Esc for it is stale with no key', async () => {
    const pane = await onBashCard();
    const outcome = await pane.fx.driver.respondPermission(pane.reqId, 'allow');
    expect(outcome.kind).toBe('applied');
    expect(digits(pane.fx)).toHaveLength(1);
    expect(fieldOf(pane.fx)).toBeUndefined();
    expect(await press(pane, { id: pane.id, rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
    expect(keysTo(pane.fx)).toHaveLength(1);
  });

  it('the digit\'s client call fails: the occurrence is used all the same, and no live key follows', async () => {
    const pane = await onBashCard();
    pane.fx.client.sendKeys = (paneId, keys) => {
      pane.fx.client.calls.push({ method: 'send_keys', paneId, keys });
      return Promise.reject(timeout());
    };
    expect(await pane.fx.driver.respondPermission(pane.reqId, 'allow')).toEqual(REFUSED('send-failed'));
    expect(await press(pane, { id: pane.id, rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
    expect(keysTo(pane.fx)).toHaveLength(1);
  });

  it('a live Esc whose call failed may have reached the dialog the screen still shows: the card stays, its digit is '
    + 'refused with no key; past the re-issue block the next "Allow" of the same card goes', async () => {
    const pane = await onBashCard();
    const ledger = ledgerOf(pane.fx);
    failNextEscape(pane.fx);
    expect(await press(pane, { id: pane.id, rev: 0, key: 'escape' })).toEqual(REFUSED('send-failed'));
    expect(await ledger.decide(pane.reqId, 'allow')).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(digits(pane.fx)).toEqual([]);
    await pane.advance(LIVE_REISSUE_BLOCK_MS);
    expect(await ledger.decide(pane.reqId, 'allow')).toEqual({ outcome: 'ok' });
    expect(digits(pane.fx)).toHaveLength(1);
  });

  it('a live Esc whose call failed: the digit is refused; once the CLI repaints and the pane leaves the block the card '
    + 'clears and its next "Allow" is gone', async () => {
    const pane = await onBashCard();
    const ledger = ledgerOf(pane.fx);
    failNextEscape(pane.fx);
    expect(await press(pane, { id: pane.id, rev: 0, key: 'escape' })).toEqual(REFUSED('send-failed'));
    expect(await ledger.decide(pane.reqId, 'allow')).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    pane.fx.client.screenText = PROMPT;
    await leavesBlock(pane);
    expect(await ledger.decide(pane.reqId, 'allow')).toEqual({ outcome: 'gone' });
    expect(digits(pane.fx)).toEqual([]);
  });

  it('a live Esc whose call failed: Deny of its card is refused, no Esc, the card stays; past the re-issue block the '
    + 'next Deny of the same card sends Esc', async () => {
    const pane = await onBashCard();
    const ledger = ledgerOf(pane.fx);
    failNextEscape(pane.fx);
    expect(await press(pane, { id: pane.id, rev: 0, key: 'escape' })).toEqual(REFUSED('send-failed'));
    expect(await ledger.decide(pane.reqId, 'deny')).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(keysTo(pane.fx)).toEqual([['escape']]);
    await pane.advance(LIVE_REISSUE_BLOCK_MS);
    expect(await ledger.decide(pane.reqId, 'deny')).toEqual({ outcome: 'ok' });
    expect(keysTo(pane.fx)).toEqual([['escape'], ['escape']]);
  });

  /** The text of the answered dialog still above the prompt field, which shows a draft between its two rules. */
  const OVER_FIELD = [BASH.trimEnd(), '', '─'.repeat(60), '❯ hello', '─'.repeat(60)].join('\n');

  it('the text of its dialog above a prompt field that takes keys: refused, no digit, the card stays; with the dialog '
    + 'back the next "Allow" of the same card sends its digit', async () => {
    const pane = await onBashCard();
    const ledger = ledgerOf(pane.fx);
    pane.fx.client.screenText = OVER_FIELD;
    expect(await ledger.decide(pane.reqId, 'allow')).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(digits(pane.fx)).toEqual([]);
    pane.fx.client.screenText = BASH;
    expect(await ledger.decide(pane.reqId, 'allow')).toEqual({ outcome: 'ok' });
    expect(digits(pane.fx)).toEqual([['1']]);
  });

  /** A one-question form in the `Ask` look (CLI 2.1.341) whose options a digit answers, without the free-text row. */
  const QUESTION = ((): string => {
    const rows = screenOf('measured/pytanie-jednokrotne-2.1.341.txt').split('\n')
      .filter((row) => !row.includes('Type something else'));
    return rows.slice(rows.findLastIndex((row) => row.startsWith('───'))).join('\n')
      .replace('Smak lodow', 'Flavour').replace('Jaki smak lodow?', 'Which flavour?')
      .replaceAll('Wanilia', 'Vanilla').replaceAll('Czekolada', 'Cocoa').replaceAll('Truskawka', 'Mint');
  })();
  const QUESTION_INPUT = {
    questions: [{
      question: 'Which flavour?', header: 'Flavour', multiSelect: false,
      options: ['Vanilla', 'Cocoa', 'Mint'].map((label) => ({ label, description: label })),
    }],
  };

  it('a question whose fresh screen shows a prompt field below it: the answer is refused with no digit and the '
    + 'driver withdraws the card; the card it builds again from the question alone takes the answer', async () => {
    const pane = await waitingOn(QUESTION, {
      registry: WAITING_INPUT, entry: { name: 'AskUserQuestion', input: QUESTION_INPUT },
    });
    const card = questions(pane.fx.events).at(-1)?.reqId ?? '';
    expect(card).not.toBe('');
    const ledger = ledgerOf(pane.fx);
    pane.fx.client.screenText = [QUESTION.trimEnd(), '', '─'.repeat(60), '❯ hello', '─'.repeat(60)].join('\n');
    expect(await ledger.answer(card, [['Cocoa']])).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(await ledger.answer(card, [['Cocoa']])).toEqual({ outcome: 'gone' });
    expect(digits(pane.fx)).toEqual([]);
    const shown = questions(pane.fx.events).length;
    pane.fx.client.screenText = QUESTION;
    await pane.advance(SETTLE_MS);
    const rebuilt = questions(pane.fx.events).slice(shown).at(-1)?.reqId ?? '';
    expect(rebuilt).not.toBe('');
    expect(await ledger.answer(rebuilt, [['Cocoa']])).toEqual({ outcome: 'ok' });
    expect(digits(pane.fx)).toEqual([['2']]);
  });

  it('a hook question whose file nobody takes falls to a digit, refused over a prompt field: the driver withdraws the '
    + 'card; the card it builds again takes the next answer by digit', async () => {
    const written: string[] = [];
    const dump: PendingHookTool = {
      toolName: 'AskUserQuestion', toolInput: QUESTION_INPUT, at: Date.UTC(2026, 7, 22, 11, 59, 50),
      hookEventName: 'PermissionRequest', answerKey: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee-ffffffffffffffff',
    };
    const pane = await waitingOn(QUESTION, {
      registry: WAITING_INPUT,
      deps: {
        readPendingHook: () => dump, clearPendingHook: () => undefined, hookAnswerWaitMs: 0,
        hookAnswers: {
          write: (_session, key) => { written.push(key); return `/answers/${key}.json`; },
          pending: () => true, clear: () => undefined,
        },
      },
    });
    const card = questions(pane.fx.events).at(-1)?.reqId ?? '';
    expect(card).not.toBe('');
    const ledger = ledgerOf(pane.fx);
    pane.fx.client.screenText = [QUESTION.trimEnd(), '', '─'.repeat(60), '❯ hello', '─'.repeat(60)].join('\n');
    expect(await ledger.answer(card, [['Cocoa']])).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(written).toHaveLength(1);
    expect(await ledger.answer(card, [['Cocoa']])).toEqual({ outcome: 'gone' });
    const shown = questions(pane.fx.events).length;
    pane.fx.client.screenText = QUESTION;
    await pane.advance(SETTLE_MS);
    const rebuilt = questions(pane.fx.events).slice(shown).at(-1)?.reqId ?? '';
    expect(rebuilt).not.toBe('');
    expect(await ledger.answer(rebuilt, [['Cocoa']])).toEqual({ outcome: 'ok' });
    expect(written).toHaveLength(1);
    expect(digits(pane.fx)).toEqual([['2']]);
  });

  /** The question of a hook dump answered through the file, which the hook takes at once; the dump goes as it clears. */
  async function answeredByFile(): Promise<Pane> {
    let dump: PendingHookTool | null = {
      toolName: 'AskUserQuestion', toolInput: QUESTION_INPUT, at: Date.UTC(2026, 7, 22, 11, 59, 50),
      hookEventName: 'PermissionRequest', answerKey: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee-ffffffffffffffff',
    };
    const pane = await waitingOn(QUESTION, {
      registry: WAITING_INPUT,
      deps: {
        readPendingHook: () => dump, clearPendingHook: () => { dump = null; }, hookAnswerWaitMs: 0,
        hookAnswers: { write: (_session, key) => `/answers/${key}.json`, pending: () => false, clear: () => undefined },
      },
    });
    const card = questions(pane.fx.events).at(-1)?.reqId ?? '';
    expect(await ledgerOf(pane.fx).answer(card, [['Cocoa']])).toEqual({ outcome: 'ok' });
    expect(digits(pane.fx)).toEqual([]);
    return pane;
  }

  it('a question answered through the hook file, then another dialog in the same block within the answer\'s shield: '
    + 'its live card comes at once', async () => {
    const pane = await answeredByFile();
    pane.fx.client.screenText = UNKNOWN;
    await pane.advance(SETTLE_MS);
    expect(fieldOf(pane.fx)).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Continue' });
  });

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

  /**
   * The form of {@link TABS_INPUT} from a hook dump, its card kept on the first tab; the desk moves to the second tab
   * (`look`: and the driver looks at it once), then the file answers all three questions and the hook takes it at once.
   */
  async function formAnsweredByFile(look: boolean): Promise<Pane> {
    let dump: PendingHookTool | null = {
      toolName: 'AskUserQuestion', toolInput: TABS_INPUT, at: Date.UTC(2026, 7, 22, 11, 59, 50),
      hookEventName: 'PermissionRequest', answerKey: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee-ffffffffffffffff',
    };
    const pane = await waitingOn(TABS, {
      registry: WAITING_INPUT, entry: { name: 'AskUserQuestion', input: TABS_INPUT },
      deps: {
        consentRegistryRead: () => Promise.resolve(WAITING_INPUT),
        readPendingHook: () => dump, clearPendingHook: () => { dump = null; }, hookAnswerWaitMs: 0,
        hookAnswers: { write: (_session, key) => `/answers/${key}.json`, pending: () => false, clear: () => undefined },
      },
    });
    const card = questions(pane.fx.events).at(-1);
    expect(card?.questions).toHaveLength(3);
    pane.fx.client.screenText = TABS_CUP;
    if (look) await pane.advance(SETTLE_MS);
    const answers = [['Cocoa'], ['Large'], ['Fudge']];
    expect(await ledgerOf(pane.fx).answer(card?.reqId ?? '', answers)).toEqual({ outcome: 'ok' });
    expect(keysTo(pane.fx)).toEqual([]);
    return pane;
  }

  it.each([
    ['with no read of it', false],
    ['the driver looked at it once', true],
  ])('a form of three questions answered through the hook file, its second tab at the desk %s: no live card and no '
    + 'Enter until the answer\'s hold ends', async (_name, look) => {
    const pane = await formAnsweredByFile(look);
    await pane.advance(SETTLE_MS);
    await press(pane, keyFor(fieldOf(pane.fx), 'enter'));
    expect(keysTo(pane.fx), 'no key to a tab of the answered form').toEqual([]);
    await pane.advance(DECIDED_SHIELD_MS - SETTLE_MS * 3);
    expect(lines(pane.fx, 'live-card'), 'no live card in the hold').toEqual([]);
    expect(fieldOf(pane.fx)).toBeUndefined();
    // The tab that still stands gets today's card with buttons back past the hold, so its end shows on another dialog.
    pane.fx.client.screenText = UNKNOWN;
    await pane.advance(SETTLE_MS * 2);
    expect(fieldOf(pane.fx)).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Continue' });
  });

  it('`RAROG_DIALOG_LIVE=0`: the digit goes as without the live card', async () => {
    const pane = await waitingOn(BASH, {
      level: 0, registry: WAITING_PERMISSION, entry: { name: 'Bash', input: BASH_INPUT },
    });
    pane.fx.client.screenText = OVER_FIELD;
    expect((await pane.fx.driver.respondPermission(ENTRY_ID, 'allow')).kind).toBe('applied');
    expect(digits(pane.fx)).toEqual([['1']]);
  });
});

describe('live card key through the driver: today\'s card of the dialog a key ends', () => {
  /** The ids of today's cards the driver cleared (`permission-cleared`): the manager drops each from the phone. */
  const clearedCards = (fx: Fixture): (string | undefined)[] => fx.events
    .flatMap((e) => (e.type === 'permission-cleared' ? [e.reqId] : []));
  const screenCards = (fx: Fixture): number => fx.events.filter((e) => e.type === 'screen-dialog').length;
  /** A multi-select form with no transcript entry, the cursor on a check box: a screen card and Enter that toggles. */
  const MULTI = screenOf('live/multi-form-2.1.332.txt');

  /**
   * Starts a key of the live card and waits until it reached the pane, with the driver clock standing still: the step
   * waits on that clock before its read after the key. `outcome` settles once the clock moves past the settle.
   */
  async function keyGoes(pane: Pane, body: DialogKeyBody): Promise<{ readonly outcome: Promise<DialogKeyOutcome> }> {
    const outcome = keyOf(pane.fx)(body);
    await waitFor(() => keysTo(pane.fx).length > 0, 'the key');
    await quiet();
    return { outcome };
  }

  it('Enter on a dialog a screen card stands for: the card goes as the key goes, before the read after it; while the '
    + 'screen still shows the dialog it comes back only once the decided shield is over', async () => {
    const pane = await onUnknown();
    const cards = screenCards(pane.fx);
    expect(cards).toBe(1);
    // The CLI has not repainted the pane yet, and herdr still reports it blocked.
    const { outcome } = await keyGoes(pane, { id: pane.id, rev: 0, key: 'enter' });
    expect(clearedCards(pane.fx)).toHaveLength(1);
    await pane.advance(ESC_SETTLE_MS);
    expect(await outcome).toEqual({ kind: 'sent', live: null });
    await pane.advance(SETTLE_MS * 3);
    expect(screenCards(pane.fx)).toBe(cards);
    await pane.advance(DECIDED_SHIELD_MS);
    expect(screenCards(pane.fx)).toBe(cards + 1);
    expect(fieldOf(pane.fx)?.keys).toEqual(['escape', 'up', 'down', 'enter']);
    expect(keysTo(pane.fx)).toEqual([['enter']]);
  });

  it('Enter at level `2` on a permission without its approve action whose transcript entry the screen proves: the card '
    + 'goes as the key goes', async () => {
    const { pane } = await onSubagentBash(2);
    const field = fieldOf(pane.fx);
    expect(field?.keys).toEqual(['escape', 'up', 'down', 'enter']);
    const { outcome } = await keyGoes(pane, keyFor(field, 'enter'));
    expect(clearedCards(pane.fx)).toEqual(['toolu_1']);
    await pane.advance(ESC_SETTLE_MS);
    expect(await outcome).toMatchObject({ kind: 'sent' });
  });

  it('Esc on a permission card of a transcript entry without its approve action: the card goes as the key goes, and '
    + 'Deny of it sends nothing', async () => {
    const pane = await waitingOn(BASH, {
      entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_PERMISSION,
      deps: { consentMode: () => 'main', consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION) },
    });
    const ledger = ledgerOf(pane.fx);
    expect(permissions(pane.fx.events).map((card) => [card.reqId, card.canAllow])).toEqual([[ENTRY_ID, false]]);
    const field = fieldOf(pane.fx);
    const { outcome } = await keyGoes(pane, { id: field?.id ?? '', rev: field?.rev ?? -1, key: 'escape' });
    expect(clearedCards(pane.fx)).toEqual([ENTRY_ID]);
    await pane.advance(ESC_SETTLE_MS);
    expect(await outcome).toMatchObject({ kind: 'sent' });
    expect((await ledger.decide(ENTRY_ID, 'deny')).outcome).not.toBe('applied');
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it.each([
    ['Enter of the live card', 'enter'],
    ['Deny of today\'s card', 'deny'],
  ] as const)('%s ends the dialog of a screen card and the next dialog comes up in a new block within the decided '
    + 'shield: its screen card and its live card come at once', async (_name, how) => {
    const pane = await onUnknown();
    paints(pane.fx, { enter: PROMPT, escape: PROMPT });
    if (how === 'enter') {
      expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    } else {
      const deny = pane.fx.driver.respondPermission('session-test', 'deny');
      await pane.advance(SETTLE_MS);
      expect((await deny).kind).toBe('applied');
    }
    expect(clearedCards(pane.fx)).toHaveLength(1);
    await leavesBlock(pane);
    const cards = screenCards(pane.fx);
    pane.fx.client.screenText = OTHER;
    pane.fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 10, title: '' });
    await pane.advance(SETTLE_MS);
    expect(screenCards(pane.fx)).toBe(cards + 1);
    expect(fieldOf(pane.fx)).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Continue' });
  });

  it('Deny of today\'s card and the next dialog in the same block within the decided shield: its screen card and its '
    + 'live card come at once', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { escape: OTHER });
    const deny = pane.fx.driver.respondPermission('session-test', 'deny');
    await pane.advance(SETTLE_MS);
    expect((await deny).kind).toBe('applied');
    await pane.advance(SETTLE_MS);
    expect(screenCards(pane.fx)).toBe(2);
    expect(fieldOf(pane.fx)).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Continue' });
  });

  it('Deny of today\'s card on a screen the CLI has not repainted: no live card for that dialog and no second Esc '
    + 'within the re-issue block', async () => {
    const pane = await onUnknown();
    expect((await pane.fx.driver.respondPermission('session-test', 'deny')).kind).toBe('applied');
    await pane.advance(SETTLE_MS);
    expect(fieldOf(pane.fx)).toBeUndefined();
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('screen-changed'));
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it('an "Allow" digit of a card with its approve action, on a screen the CLI has not repainted: no live card for that '
    + 'dialog and no Esc of a Deny within the re-issue block; past the block the Deny goes', async () => {
    const pane = await waitingOn(BASH, { entry: { name: 'Bash', input: BASH_INPUT } });
    expect(fieldOf(pane.fx)).toBeUndefined();
    expect((await pane.fx.driver.respondPermission(ENTRY_ID, 'allow')).kind).toBe('applied');
    await pane.advance(SETTLE_MS);
    expect(fieldOf(pane.fx)).toBeUndefined();
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('screen-changed'));
    expect(keysTo(pane.fx)).toEqual([['1']]);
    await pane.advance(LIVE_REISSUE_BLOCK_MS);
    expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(keysTo(pane.fx)).toEqual([['1'], ['escape']]);
  });

  it('Deny of today\'s card on a screen with no dialog region the live card reads: every live card of the block waits '
    + 'for the decided shield, then the next dialog gets its own', async () => {
    const pane = await onUnknown();
    pane.fx.client.screenText = '';
    paints(pane.fx, { escape: OTHER });
    expect((await pane.fx.driver.respondPermission('session-test', 'deny')).kind).toBe('applied');
    await pane.advance(SETTLE_MS);
    expect(fieldOf(pane.fx)).toBeUndefined();
    await pane.advance(DECIDED_SHIELD_MS);
    expect(fieldOf(pane.fx)).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Continue' });
  });

  it('an "Allow" digit of a card with its approve action, then another dialog in the same block within the decided '
    + 'shield: its live card comes at once', async () => {
    const pane = await waitingOn(BASH, { entry: { name: 'Bash', input: BASH_INPUT } });
    paints(pane.fx, { 1: UNKNOWN });
    expect((await pane.fx.driver.respondPermission(ENTRY_ID, 'allow')).kind).toBe('applied');
    await pane.advance(SETTLE_MS);
    expect(fieldOf(pane.fx)?.keys).toEqual(['escape', 'up', 'down']);
  });

  it('`RAROG_DIALOG_LIVE=0`: Deny right after an "Allow" digit on a screen the CLI has not repainted sends its Esc',
    async () => {
      const pane = await waitingOn(BASH, { level: 0, entry: { name: 'Bash', input: BASH_INPUT } });
      expect((await pane.fx.driver.respondPermission(ENTRY_ID, 'allow')).kind).toBe('applied');
      expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
      expect(keysTo(pane.fx)).toEqual([['1'], ['escape']]);
    });

  it('Enter that toggles a check box of a form a screen card stands for: the key goes, the card stays', async () => {
    const pane = await waitingOn(MULTI, {
      registry: WAITING_INPUT, deps: { consentRegistryRead: () => Promise.resolve(WAITING_INPUT) },
    });
    const field = fieldOf(pane.fx);
    expect(field).toMatchObject({ cursorLabel: '[ ] Header', keys: ['escape', 'up', 'down', 'enter'] });
    paints(pane.fx, { enter: MULTI.replace('❯ 1. [ ] Header', '❯ 1. [✔] Header') });
    const { outcome } = await keyGoes(pane, { id: field?.id ?? '', rev: field?.rev ?? -1, key: 'enter' });
    expect(clearedCards(pane.fx)).toEqual([]);
    await pane.advance(ESC_SETTLE_MS);
    expect(await outcome).toMatchObject({ kind: 'sent' });
    await pane.advance(SETTLE_MS);
    expect(clearedCards(pane.fx)).toEqual([]);
    expect(screenCards(pane.fx)).toBe(1);
  });

  it('Enter on a tab of a form whose card has only options answered in the terminal: the next tab comes, the card '
    + 'stays', async () => {
    const pane = await waitingOn(FORM_TABS, {
      registry: WAITING_INPUT, deps: { consentRegistryRead: () => Promise.resolve(WAITING_INPUT) },
    });
    expect(questions(pane.fx.events)).toHaveLength(1);
    const field = fieldOf(pane.fx);
    expect(field).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], extraKeys: ['left', 'right'] });
    paints(pane.fx, { enter: FORM_TABS_NEXT });
    const { outcome } = await keyGoes(pane, { id: field?.id ?? '', rev: field?.rev ?? -1, key: 'enter' });
    // The card of the next tab replaces it once the driver looks again.
    expect(clearedCards(pane.fx)).toEqual([]);
    await pane.advance(ESC_SETTLE_MS);
    expect(await outcome).toMatchObject({ kind: 'sent' });
  });

  it('the key\'s client call fails: the card stays, and follows the screen as the driver looks again', async () => {
    const pane = await onUnknown();
    pane.fx.client.sendDialogKey = (paneId, key) => {
      pane.fx.client.calls.push({ method: 'dialog_key', paneId, keys: [key] });
      return Promise.reject(timeout());
    };
    const { outcome } = await keyGoes(pane, { id: pane.id, rev: 0, key: 'enter' });
    expect(await outcome).toEqual(REFUSED('send-failed'));
    expect(clearedCards(pane.fx)).toEqual([]);
    await pane.advance(SETTLE_MS);
    expect(clearedCards(pane.fx)).toEqual([]);
    expect(screenCards(pane.fx)).toBe(1);
  });

  it('Esc on another dialog than the one of a card with an approve action: that card stays', async () => {
    const pane = await waitingOn(BASH, { entry: { name: 'Bash', input: BASH_INPUT } });
    expect(permissions(pane.fx.events).map((card) => card.canAllow)).toEqual([undefined]);
    pane.fx.client.screenText = SUBAGENT;
    await pane.advance(SETTLE_MS);
    const field = fieldOf(pane.fx);
    const { outcome } = await keyGoes(pane, { id: field?.id ?? '', rev: field?.rev ?? -1, key: 'escape' });
    await pane.advance(ESC_SETTLE_MS);
    expect(await outcome).toMatchObject({ kind: 'sent' });
    expect(clearedCards(pane.fx)).toEqual([]);
  });
});
