/**
 * The live dialog card through the real herdr driver (`server/src/drivers/herdr/live-dialog.ts`, `docs/dialogs.md`,
 * "Live dialog card"): which waiting pane gets the field `herdrDialogLive` next to today's card, when a new occurrence
 * starts, when the field goes out again, and the `live-card` audit line; also Deny of today's card bound to the field
 * of a CLI consent dialog herdr reports `idle` under. The view and the key rule are `dialog-live.test.ts`; the manager
 * side is `dialog-live-manager.test.ts`. The driver runs on a driven clock.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { herdrDialogLiveSchema } from '@rarog/shared';
import type { DriverEvent } from '../src/drivers/types.ts';
import type { ActiveReq } from '../src/herdr/dialogs/cards/build.ts';
import { parseOptions } from '../src/herdr/dialogs/index.ts';
import { STABILITY_GAP_MS } from '../src/herdr/dialogs/layer2/stability.ts';
import { LIVE_REISSUE_BLOCK_MS } from '../src/drivers/herdr/live-dialog.ts';
import {
  FIXTURES, drivenClock, makeDriver, questions, quiet, reads, useDriverSandbox, userLine, waitFor,
} from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import {
  BASH, BASH_CALL, BASH_INPUT, CUT_EDIT, DRAFT, EDIT_INPUT, FORM_INPUT, FORM_TEXT_ROW, IMPORTS, IMPORTS_TITLE, PAUSE,
  POLL_MS, SETTLE_MS, SUBAGENT, UNKNOWN, UNKNOWN_DOWN, WAITING_DIALOG, WAITING_PERMISSION, cards, fieldOf, ledgerOf, liveEvents, paints,
  screenOf, startPane, waitingOn,
} from './helpers/live-dialog-atrapy.ts';
import type { Pane, PaneOpts } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

/** The same dialog while the `⏺` line above it blinks. */
const UNKNOWN_BLINK = UNKNOWN.replace('⏺ Working on it.', '  Working on it.');
/** "Switch model?" under the status rule: two numbered options, a layer 2 card. */
const MODEL = screenOf('kontrolny/potwierdzenie-model-haiku-2.1.319.txt');
/** "Exit plan mode?" without a plan (CLI 2.1.293): herdr reports `working` over it, the registry `waiting`. */
const EXIT_PLAN = readFileSync(join(FIXTURES, 'measured', 'exitplanmode-bez-planu-2.1.293.txt'), 'utf8');
/** "Exit plan mode?" without a plan (CLI 2.1.341): it switches to the default mode or declines, no auto option. */
const EXIT_PLAN_NO_AUTO = screenOf('measured/exitplanmode-bez-planu-2.1.341.txt');
/** The plan dialog with a plan (CLI 2.1.341): its first option approves the plan in auto mode. */
const PLAN_AUTO = screenOf('measured/exitplanmode-2.1.341.txt');
/** A plan card built from the screen alone or from its transcript entry, at both levels of the live card. */
const PLAN_ENTRY: PaneOpts = { entry: { name: 'ExitPlanMode', input: {} } };
const PLAN_PANES: readonly [string, 1 | 2, PaneOpts][] = [
  ['from the screen', 1, {}], ['from the transcript', 1, PLAN_ENTRY],
  ['from the screen', 2, {}], ['from the transcript', 2, PLAN_ENTRY],
];

/** Digitless dialogs whose choice is a list under the `❯` cursor: no footer key names the row under it. */
const CURSOR_LISTS = [
  'dialog-session-account-2.1.337.txt',
  'dialog-session-account-copy-2.1.337.txt',
] as const;

const liveLines = (fx: Fixture) => fx.audit.filter((entry) => entry.method === 'live-card');
const CARD_TYPES = new Set<DriverEvent['type']>(['screen-dialog', 'question-request', 'permission-request']);
const cardsOf = (fx: Fixture): DriverEvent[] => fx.events.filter((e) => CARD_TYPES.has(e.type));
const lastCard = (fx: Fixture): DriverEvent | undefined => cardsOf(fx).at(-1);

/** The three shapes of today's card without buttons, and the card whose button the consent gate took. */
const WITHOUT_BUTTONS: readonly [string, string, PaneOpts, (card: DriverEvent | undefined) => boolean][] = [
  ['a screen card of an unknown dialog', UNKNOWN, {},
    (card) => card?.type === 'screen-dialog' && card.knownDialog === undefined],
  ['a degraded card (a permission cut at the top)', CUT_EDIT,
    { entry: { name: 'Edit', input: EDIT_INPUT } },
    (card) => card?.type === 'permission-request' && card.input === null],
  ['a card of a dialog answered in the terminal (pause)', PAUSE, { registry: WAITING_DIALOG },
    (card) => card?.type === 'question-request' && card.questions.every((q) => q.options.every((o) => o.terminalOnly))],
  ['a permission card without the approve button (channel mode `main`)', BASH,
    { entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_PERMISSION, deps: { consentMode: () => 'main' } },
    (card) => card?.type === 'permission-request' && card.input !== null && card.canAllow === false],
];

describe('live dialog card: which waiting pane carries the field', () => {
  it.each(WITHOUT_BUTTONS)('%s: the field at level 1, none at level 0', async (_name, screen, opts, shape) => {
    const off = await waitingOn(screen, { ...opts, level: 0 });
    expect(shape(lastCard(off.fx)), 'today\'s card stays as it is').toBe(true);
    expect(liveEvents(off.fx)).toEqual([]);
    expect(liveLines(off.fx)).toEqual([]);

    const on = await waitingOn(screen, { ...opts, level: 1 });
    expect(shape(lastCard(on.fx))).toBe(true);
    const field = fieldOf(on.fx);
    expect(field?.id).toMatch(/^lv:[0-9a-f]{12}$/u);
    expect(field?.rev).toBe(0);
    expect(herdrDialogLiveSchema.safeParse(field).success).toBe(true);
    expect(field?.keys).toContain('escape');
  });

  it('a card with buttons: no field', async () => {
    const { fx } = await waitingOn(BASH, { entry: { name: 'Bash', input: BASH_INPUT } });
    const card = lastCard(fx);
    expect(card?.type === 'permission-request' && card.input !== null && card.canAllow !== false).toBe(true);
    expect(liveEvents(fx)).toEqual([]);
  });

  it('a consent channel card: no field', async () => {
    const { fx } = await waitingOn(UNKNOWN, { deps: { consentCardLive: () => true } });
    expect(liveEvents(fx)).toEqual([]);
  });

  it('a layer 2 card: no field', async () => {
    const { fx, advance } = await waitingOn(MODEL, { registry: WAITING_DIALOG, deps: { dialogLayer2: true } });
    await advance(STABILITY_GAP_MS * 2);
    const card = lastCard(fx);
    expect(card?.type === 'question-request' && card.reqId.startsWith('l2:')).toBe(true);
    expect(liveEvents(fx).every((event) => event.live === undefined)).toBe(true);
    expect(fieldOf(fx)).toBeUndefined();
  });

  it.each(CURSOR_LISTS)('%s, a list under the `❯` cursor without digits: no layer 2 card, the field with Enter',
    async (name) => {
      const opts = { registry: WAITING_DIALOG, deps: { dialogLayer2: true } };
      const { fx, advance } = await waitingOn(screenOf(name), opts);
      await advance(STABILITY_GAP_MS * 2);
      expect(lastCard(fx)?.type).toBe('screen-dialog');
      expect(cardsOf(fx).some((event) => event.type === 'question-request')).toBe(false);
      expect(fieldOf(fx)?.keys).toEqual(['escape', 'up', 'down', 'enter']);
    });

  it('a subagent permission on top after a desk decision (today no card for it): the field', async () => {
    const { fx, advance } = await waitingOn(BASH, { entry: { name: 'Bash', input: BASH_INPUT } });
    expect(liveEvents(fx)).toEqual([]);
    // The desk approved the main thread's dialog; its entry has no result yet and the subagent's dialog is on top.
    fx.client.screenText = SUBAGENT;
    await advance(SETTLE_MS);
    expect(fieldOf(fx)?.text).toContain('Do you want to proceed?');
  });

  it('a pane outside the work area, blocked past the grace: no screen read and no field', async () => {
    const clock = drivenClock();
    const fx = await makeDriver({
      agent: { inScope: false }, screen: UNKNOWN,
      deps: { dialogLive: 1, scheduler: clock.scheduler, screenCacheMs: 0, blockedPollMs: POLL_MS },
    });
    fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 8, title: '' });
    await clock.advance(SETTLE_MS);
    // herdr repeats `blocked`: each repeat orders an evaluation of the pane.
    fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 9, title: '' });
    await clock.advance(SETTLE_MS);
    fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 10, title: '' });
    await clock.advance(SETTLE_MS);
    expect(liveEvents(fx)).toEqual([]);
    expect(liveLines(fx)).toEqual([]);
    expect(reads(fx.client)).toBe(0);
  });

  it.each([1, 2] as const)(
    'a Codex pane at level %i, blocked past the grace: no read for the card, no field, a key gets `not-shown`',
    async (level) => {
      // The supervisor keeps a Codex pane outside the work area; this one is inside, so the engine gate alone holds.
      const codexPane = async (dialogLive: 0 | 1 | 2): Promise<Fixture> => {
        const clock = drivenClock();
        const fx = await makeDriver({
          agent: { engine: 'codex' }, screen: UNKNOWN,
          deps: { dialogLive, scheduler: clock.scheduler, screenCacheMs: 0, blockedPollMs: POLL_MS },
        });
        for (const seq of [8, 9, 10]) {
          fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: seq, title: '' });
          await clock.advance(SETTLE_MS);
        }
        return fx;
      };
      const off = await codexPane(0);
      const fx = await codexPane(level);
      expect(liveEvents(fx)).toEqual([]);
      expect(liveLines(fx)).toEqual([]);
      expect(reads(fx.client), 'the card reads nothing the pane does not read at level 0').toBe(reads(off.client));
      const id = fieldOf(fx)?.id ?? 'lv:000000000000';
      expect(await fx.driver.dialogKey?.({ id, rev: 0, key: 'escape' })).toEqual({ kind: 'not-shown' });
      expect(fx.client.calls.filter((call) => call.keys !== undefined)).toEqual([]);
    },
  );

  it('a question answered by a key whose only option without `terminalOnly` is the free-text row: the field',
    async () => {
      const { fx } = await waitingOn(FORM_TEXT_ROW, {
        entry: { name: 'AskUserQuestion', input: FORM_INPUT }, registry: WAITING_DIALOG,
        deps: { consentRegistryRead: () => Promise.resolve(WAITING_DIALOG) },
      });
      // The phone hides the free-text row and takes free text only through the hook: the card has no control.
      expect(questions(fx.events).map((card) => [card.channel, card.questions.flatMap((q) => q.options
        .map((o) => [o.role ?? 'answer', o.terminalOnly ?? false]))])).toEqual([
        ['keys', [['answer', true], ['answer', true], ['answer', true], ['custom', false]]],
      ]);
      expect(fieldOf(fx)?.keys).toContain('escape');
    });

  it.each(PLAN_PANES)('a plan card without the auto option (%s) at level %i, channel off: only Deny, so the field',
    async (_name, level, opts) => {
      const { fx } = await waitingOn(EXIT_PLAN_NO_AUTO, { ...opts, level, registry: WAITING_PERMISSION });
      const card = lastCard(fx);
      // The phone approves a plan card from the screen only with its auto option.
      expect(card?.type === 'permission-request'
        ? [card.toolName, card.input !== null, card.canAllow, card.alwaysLabel] : card?.type)
        .toEqual(['ExitPlanMode', true, undefined, undefined]);
      // Enter on a consent dialog only at level 2.
      expect(fieldOf(fx)?.keys).toEqual(level === 2 ? ['escape', 'up', 'down', 'enter'] : ['escape', 'up', 'down']);
    });

  it.each(PLAN_PANES)('a plan card with the auto option (%s) at level %i: no field', async (_name, level, opts) => {
    const { fx } = await waitingOn(PLAN_AUTO, { ...opts, level, registry: WAITING_PERMISSION });
    const card = lastCard(fx);
    expect(card?.type === 'permission-request' ? [card.toolName, card.alwaysLabel] : card?.type)
      .toEqual(['ExitPlanMode', 'Yes, and use auto mode']);
    expect(liveEvents(fx)).toEqual([]);
  });

  it('"Exit plan mode?" held by the registry alone (herdr `working`): the field', async () => {
    const { fx } = await waitingOn(EXIT_PLAN, {
      status: 'working', registry: WAITING_PERMISSION, deps: { consentMode: () => 'main' },
    });
    expect(fieldOf(fx)?.text).toContain('Exit plan mode?');
  });

  it('a numbered draft in the prompt field of a blocked pane of registry class `dialog`: no field', async () => {
    const { fx } = await waitingOn(DRAFT, { registry: WAITING_DIALOG });
    expect(liveEvents(fx)).toEqual([]);
    expect(liveLines(fx)).toEqual([]);
  });

  it('the registry still holds a dialog that closed, a numbered draft in the prompt field: the field goes out at once',
    async () => {
      const { fx, advance } = await waitingOn(UNKNOWN, { registry: WAITING_DIALOG, status: 'done' });
      expect(fieldOf(fx)?.keys).toContain('enter');
      fx.client.screenText = DRAFT;
      await advance(SETTLE_MS);
      // No revision of the card shows the draft: the first look at it ends the field.
      expect(liveEvents(fx).map((event) => event.live?.rev)).toEqual([0, undefined]);
      expect(liveLines(fx)).toHaveLength(1);
    });
});

describe('live dialog card: occurrence and refresh', () => {
  it('another engine session or another registry episode: a new `id`', async () => {
    const { fx, advance } = await waitingOn(UNKNOWN, { registry: WAITING_DIALOG });
    const first = fieldOf(fx);
    expect(first).toBeDefined();
    fx.driver.noteCliWaiting?.(WAITING_PERMISSION);
    await advance(SETTLE_MS);
    const second = fieldOf(fx);
    expect(second?.id).not.toBe(first?.id);
    expect(second?.rev).toBe(0);
    fx.emit({ type: 'session-changed', agentSessionId: '0b9e6c1a-2d4f-4a8b-9c3e-5f7a1b2c3d4e' });
    fx.driver.noteCliWaiting?.(WAITING_DIALOG);
    await advance(SETTLE_MS);
    const third = fieldOf(fx);
    expect(third).toBeDefined();
    expect(third?.id).not.toBe(second?.id);
  });

  it('the `⏺` line above the dialog blinks: no frame; the cursor moves: the next revision', async () => {
    // The registry class `dialog` gives Enter at level 1, so the field names the option under the cursor.
    const { fx, advance } = await waitingOn(UNKNOWN, { registry: WAITING_DIALOG });
    const sent = liveEvents(fx).length;
    const first = fieldOf(fx);
    fx.client.screenText = UNKNOWN_BLINK;
    await advance(SETTLE_MS);
    fx.client.screenText = UNKNOWN;
    await advance(SETTLE_MS);
    expect(liveEvents(fx)).toHaveLength(sent);
    fx.client.screenText = UNKNOWN_DOWN;
    await advance(SETTLE_MS);
    expect(fieldOf(fx)).toMatchObject({ id: first?.id, rev: 1, cursorLabel: 'Stop' });
  });

  it('the pane leaves the block and comes back before the next look: a new occurrence, the field stands again',
    async () => {
      // No registry hold: herdr's `working` reaches the manager as it is.
      const { fx, advance } = await waitingOn(UNKNOWN);
      const first = fieldOf(fx);
      expect(first).toBeDefined();
      // herdr flickers `working` over the same dialog: the manager clears the field at once.
      fx.emit({ type: 'status', status: 'working', stateChangeSeq: 9, title: '' });
      fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 10, title: '' });
      await advance(SETTLE_MS);
      const again = fieldOf(fx);
      expect(again).toBeDefined();
      expect(again?.id).not.toBe(first?.id);
      expect(again?.rev).toBe(0);
    });

  it('the dialog closes: the field goes out', async () => {
    const { fx, advance } = await waitingOn(UNKNOWN);
    expect(fieldOf(fx)).toBeDefined();
    fx.client.screenText = `${'─'.repeat(40)}\n❯ \n${'─'.repeat(40)}\n`;
    fx.emit({ type: 'status', status: 'working', stateChangeSeq: 9, title: '' });
    await advance(SETTLE_MS);
    expect(liveEvents(fx).at(-1)).toEqual({ type: 'dialog-live' });
  });
});

describe('live dialog card: a CLI consent dialog herdr does not block on', () => {
  /** "Teach auto mode about your environment?" (CLI 2.1.258): herdr reports the pane `idle` under it. */
  const TEACH = readFileSync(join(FIXTURES, 'dialog-automode-teach-2.1.258.txt'), 'utf8');
  /** The same dialog with the cursor one row down. */
  const TEACH_DOWN = TEACH.replace('   ❯ Also scan shell history', '     Also scan shell history')
    .replace('     Also scan your other repos', '   ❯ Also scan your other repos');
  /** The same dialog with the cursor on "Continue", where Enter ends it. */
  const TEACH_CONTINUE = TEACH.replace('   ❯ Also scan shell history', '     Also scan shell history')
    .replace('     Continue', '   ❯ Continue');
  const PROMPT = `${'─'.repeat(40)}\n❯ \n${'─'.repeat(40)}\n`;

  /** An idle pane on a driven clock, whose supervisor reports "Teach auto mode"; no status event follows. */
  async function teaching(level: 0 | 1 | 2): Promise<Pane> {
    const clock = drivenClock();
    const fx = await makeDriver({
      transcript: userLine('work'),
      deps: { dialogLive: level, scheduler: clock.scheduler, screenCacheMs: 0, blockedPollMs: POLL_MS },
    });
    await waitFor(() => fx.events.some((e) => e.type === 'history'), 'history');
    // Past the grace counted from the last block, so the first look may issue the field.
    await clock.advance(SETTLE_MS);
    fx.client.screenText = TEACH;
    fx.emit({ type: 'consent-dialog', dialog: 'auto-mode-teach' });
    // Less than one poll interval: only a look ordered at once sees the dialog.
    await clock.advance(POLL_MS / 2);
    return { fx, advance: clock.advance };
  }

  it('the field without a status event, the next revision at a later look, out once the dialog closes', async () => {
    expect(TEACH_DOWN).not.toBe(TEACH);
    const { fx, advance } = await teaching(1);
    const first = fieldOf(fx);
    expect(first).toMatchObject({ rev: 0, keys: ['escape', 'up', 'down'] });
    expect(first?.text).toContain('Teach auto mode about your environment?');
    fx.client.screenText = TEACH_DOWN;
    await advance(SETTLE_MS);
    expect(fieldOf(fx)).toMatchObject({ id: first?.id, rev: 1 });
    fx.client.screenText = PROMPT;
    fx.emit({ type: 'consent-dialog', dialog: null });
    await advance(SETTLE_MS);
    expect(fieldOf(fx)).toBeUndefined();
    const looked = reads(fx.client);
    await advance(POLL_MS * 10);
    expect(reads(fx.client), 'no look after the dialog closed').toBe(looked);
  });

  it('level 0: no look at the pane past the one of the card', async () => {
    const { fx, advance } = await teaching(0);
    const looked = reads(fx.client);
    await advance(POLL_MS * 10);
    expect(reads(fx.client)).toBe(looked);
    expect(liveEvents(fx)).toEqual([]);
  });

  /** Esc keys that reached the pane. */
  const escapes = (fx: Fixture): number => fx.client.calls.filter((call) => call.method === 'send_keys').length;

  it('Deny bound to the field, a numbered draft in the prompt field before its Esc: refused, no Esc; with the dialog '
    + 'back on screen the next Deny\'s Esc goes', async () => {
    const { fx } = await teaching(1);
    expect(fieldOf(fx)?.keys).toEqual(['escape', 'up', 'down']);
    fx.client.screenText = DRAFT;
    expect(await fx.driver.respondPermission('any', 'deny')).toEqual({ kind: 'refused', reason: 'screen-changed' });
    expect(escapes(fx)).toBe(0);
    fx.client.screenText = TEACH;
    expect((await fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(escapes(fx)).toBe(1);
  });

  it('Esc of the live card goes: today\'s card goes and the pane leaves the wait at once, before the read after the key',
    async () => {
      const { fx, advance } = await teaching(1);
      const field = fieldOf(fx);
      expect(teachCards(fx)).toHaveLength(1);
      const key = fx.driver.dialogKey?.({ id: field?.id ?? '', rev: field?.rev ?? -1, key: 'escape' });
      await waitFor(() => escapes(fx) === 1, 'the Esc');
      await quiet();
      expect(fx.events.filter((e) => e.type === 'permission-cleared')).toHaveLength(1);
      expect(fx.events.filter((e) => e.type === 'agent-state').at(-1)).toMatchObject({ state: 'idle' });
      await advance(SETTLE_MS);
      expect(await key).toEqual({ kind: 'sent', live: null });
    });

  it('Enter of the live card at level `2` goes: today\'s card goes at once, and the dialog stays noted until the '
    + 'supervisor reports it gone', async () => {
    const { fx, advance } = await teaching(2);
    const field = fieldOf(fx);
    expect(field?.keys).toEqual(['escape', 'up', 'down', 'enter']);
    const states = (): string[] => fx.events.flatMap((e) => (e.type === 'agent-state' ? [e.state] : []));
    const before = states().length;
    const key = fx.driver.dialogKey?.({ id: field?.id ?? '', rev: field?.rev ?? -1, key: 'enter' });
    await waitFor(() => fx.client.calls.some((call) => call.method === 'dialog_key'), 'the Enter');
    await quiet();
    expect(fx.events.filter((e) => e.type === 'permission-cleared')).toHaveLength(1);
    expect(states().slice(before)).toEqual([]);
    fx.client.screenText = PROMPT;
    await advance(SETTLE_MS);
    expect(await key).toMatchObject({ kind: 'sent' });
    fx.emit({ type: 'consent-dialog', dialog: null });
    await advance(SETTLE_MS);
    expect(states().slice(before).at(-1)).toBe('idle');
  });

  it('Enter of the live card on "Continue" goes and the screen is not repainted: neither card comes back over that '
    + 'dialog within the re-issue block; past it the dialog still standing gets both, and Deny of today\'s card goes',
  async () => {
    const { fx, advance } = await teaching(2);
    fx.client.screenText = TEACH_CONTINUE;
    await advance(SETTLE_MS);
    const field = fieldOf(fx);
    expect(field).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Continue' });
    const ledger = ledgerOf(fx);
    const from = fx.events.length;
    const key = fx.driver.dialogKey?.({ id: field?.id ?? '', rev: field?.rev ?? -1, key: 'enter' });
    await waitFor(() => fx.client.calls.some((call) => call.method === 'dialog_key'), 'the Enter');
    await quiet();
    expect(fx.events.slice(from).filter((e) => e.type === 'permission-cleared')).toHaveLength(1);
    await advance(SETTLE_MS);
    expect(await key).toMatchObject({ kind: 'sent' });
    expect(teachCards(fx, from), 'no card of the decided dialog').toEqual([]);
    await advance(LIVE_REISSUE_BLOCK_MS - SETTLE_MS - POLL_MS);
    expect(teachCards(fx, from), 'none until the block is over').toEqual([]);
    expect(fieldOf(fx)).toBeUndefined();
    await advance(SETTLE_MS);
    expect(teachCards(fx, from)).toHaveLength(1);
    expect(fieldOf(fx)).toMatchObject({ keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Continue' });
    expect(fieldOf(fx)?.id).not.toBe(field?.id);
    expect(await ledger.decideDialog('deny')).toEqual({ outcome: 'ok' });
    expect(escapes(fx)).toBe(1);
  });

  /** The next screen read fails. */
  function failNextRead(fx: Fixture): void {
    const read = fx.client.readScreen.bind(fx.client);
    let armed = true;
    fx.client.readScreen = (...args) => {
      if (!armed) return read(...args);
      armed = false;
      return Promise.reject(new Error('herdr read failed'));
    };
  }

  it('Deny bound to the field whose read before its Esc fails: refused, no Esc; the next Deny reads the dialog and its '
    + 'Esc goes', async () => {
    const { fx } = await teaching(1);
    expect(fieldOf(fx)?.keys).toEqual(['escape', 'up', 'down']);
    failNextRead(fx);
    expect(await fx.driver.respondPermission('any', 'deny')).toEqual({ kind: 'refused', reason: 'screen-changed' });
    expect(escapes(fx)).toBe(0);
    expect((await fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(escapes(fx)).toBe(1);
  });

  it('Deny bound to the field, the pause "Session paused" in its place before the Esc: refused, no Esc, the field '
    + 'kept; with the dialog back the next Deny\'s Esc goes', async () => {
    const { fx, advance } = await teaching(1);
    const field = fieldOf(fx);
    expect(field?.keys).toEqual(['escape', 'up', 'down']);
    fx.client.screenText = PAUSE;
    expect(await fx.driver.respondPermission('any', 'deny')).toEqual({ kind: 'refused', reason: 'terminal-only' });
    expect(escapes(fx)).toBe(0);
    await advance(SETTLE_MS);
    expect(fieldOf(fx)?.id, 'the refusal used no occurrence').toBe(field?.id);
    fx.client.screenText = TEACH;
    expect((await fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(escapes(fx)).toBe(1);
  });

  /** Today's card of the teaching dialog among the driver events from `from` on. */
  const teachCards = (fx: Fixture, from = 0): DriverEvent[] => fx.events.slice(from).filter((e) => (
    e.type === 'screen-dialog' && e.reason === 'consent-dialog'
    && e.screen?.includes('Teach auto mode about your environment?') === true));

  it('Deny of today\'s card over the pause "Session paused" in the dialog\'s place: 422 and the card goes, none while '
    + 'the pause stands; with the dialog back the next look publishes the card again and its Deny goes', async () => {
    const { fx, advance } = await teaching(1);
    const ledger = ledgerOf(fx);
    expect(teachCards(fx)).toHaveLength(1);
    fx.client.screenText = PAUSE;
    expect(await ledger.decideDialog('deny')).toEqual({ outcome: 'refused', reason: 'terminal-only' });
    expect(fx.events.some((e) => e.type === 'permission-cleared')).toBe(true);
    const refused = fx.events.length;
    await advance(SETTLE_MS * 2);
    expect(fx.events.slice(refused).filter((e) => CARD_TYPES.has(e.type)), 'no card while the pause stands')
      .toEqual([]);
    fx.client.screenText = TEACH;
    await advance(POLL_MS);
    expect(teachCards(fx, refused)).toHaveLength(1);
    expect(fieldOf(fx)?.keys).toEqual(['escape', 'up', 'down']);
    expect(await ledger.decideDialog('deny')).toEqual({ outcome: 'ok' });
    expect(escapes(fx)).toBe(1);
  });

  /** Driver states other than `blocked` among the events from `from` on: the pane left the wait. */
  const leftWait = (fx: Fixture, from: number): DriverEvent[] => fx.events.slice(from)
    .filter((e) => e.type === 'agent-state' && e.state !== 'blocked');
  /** Today's card cleared among the events from `from` on. */
  const cardCleared = (fx: Fixture, from: number): DriverEvent[] => fx.events.slice(from)
    .filter((e) => e.type === 'permission-cleared');

  it('Deny of today\'s card whose fresh screen shows another dialog in the dialog\'s place: its Esc goes to that '
    + 'dialog and the dialog stays noted, so the pane keeps waiting and today\'s card stays; once the screen shows the '
    + 'dialog again the live card stands for it, and the next Deny goes', async () => {
    const { fx, advance } = await teaching(1);
    const ledger = ledgerOf(fx);
    fx.client.screenText = UNKNOWN;
    paints(fx, { escape: TEACH });
    const from = fx.events.length;
    expect(await ledger.decideDialog('deny')).toEqual({ outcome: 'ok' });
    expect(escapes(fx)).toBe(1);
    await advance(POLL_MS);
    expect(leftWait(fx, from)).toEqual([]);
    expect(cardCleared(fx, from)).toEqual([]);
    expect(fieldOf(fx)?.text).toContain('Teach auto mode about your environment?');
    expect(await ledger.decideDialog('deny')).toEqual({ outcome: 'ok' });
    expect(escapes(fx)).toBe(2);
  });

  it('Deny of today\'s card whose fresh screen shows the dialog: its Esc closes it, so it is noted gone and the pane '
    + 'leaves the wait', async () => {
    const { fx, advance } = await teaching(1);
    const ledger = ledgerOf(fx);
    paints(fx, { escape: PROMPT });
    const from = fx.events.length;
    expect(await ledger.decideDialog('deny')).toEqual({ outcome: 'ok' });
    expect(escapes(fx)).toBe(1);
    await advance(POLL_MS);
    expect(leftWait(fx, from)).not.toEqual([]);
    expect(fieldOf(fx)).toBeUndefined();
  });

  it('Esc of the live card on the pause "Session paused" in the dialog\'s place, the dialog under it: the dialog stays '
    + 'noted, so the pane keeps waiting, the looks go on and today\'s card and the live card come back over it',
  async () => {
    const { fx, advance } = await teaching(1);
    expect(teachCards(fx)).toHaveLength(1);
    fx.client.screenText = PAUSE;
    await advance(SETTLE_MS);
    const field = fieldOf(fx);
    expect(field?.text).not.toContain('Teach auto mode about your environment?');
    paints(fx, { escape: TEACH });
    const from = fx.events.length;
    const key = fx.driver.dialogKey?.({ id: field?.id ?? '', rev: field?.rev ?? -1, key: 'escape' });
    await advance(SETTLE_MS);
    expect(await key).toMatchObject({ kind: 'sent' });
    expect(escapes(fx)).toBe(1);
    await advance(POLL_MS);
    expect(fx.events.slice(from).filter((e) => e.type === 'agent-state' && e.state !== 'blocked')).toEqual([]);
    expect(teachCards(fx, from)).toHaveLength(1);
    expect(fieldOf(fx)?.text).toContain('Teach auto mode about your environment?');
    const looked = reads(fx.client);
    await advance(POLL_MS * 3);
    expect(reads(fx.client), 'the looks go on').toBeGreaterThan(looked);
  });

  it('the gates of a control command and of a message read the pause "Session paused" in the dialog\'s place, the '
    + 'dialog under it: the dialog stays noted, so neither goes, the pane keeps waiting and today\'s card stays; once '
    + 'the pause goes the live card stands for the dialog again and its Deny goes', async () => {
    const { fx, advance } = await teaching(1);
    expect(teachCards(fx)).toHaveLength(1);
    fx.client.screenText = PAUSE;
    await advance(SETTLE_MS);
    expect(fieldOf(fx)?.text, 'the live card shows the pause').not.toContain('Teach auto mode about your environment?');
    const from = fx.events.length;
    fx.driver.sendCommands?.(['/model opus']);
    fx.driver.send('hello');
    await quiet();
    expect(fx.client.calls.filter((call) => call.method === 'prompt')).toEqual([]);
    fx.client.screenText = TEACH;
    await advance(POLL_MS);
    expect(leftWait(fx, from)).toEqual([]);
    expect(cardCleared(fx, from)).toEqual([]);
    expect(fieldOf(fx)?.text).toContain('Teach auto mode about your environment?');
    expect(await ledgerOf(fx).decideDialog('deny')).toEqual({ outcome: 'ok' });
    expect(escapes(fx)).toBe(1);
  });

  it('Esc of the live card on the dialog, the screen not repainted, and a control command\'s gate reads the dialog '
    + 'again: no card over the decided dialog within the re-issue block; past it the dialog still standing gets both',
  async () => {
    const { fx, advance } = await teaching(1);
    const field = fieldOf(fx);
    const key = fx.driver.dialogKey?.({ id: field?.id ?? '', rev: field?.rev ?? -1, key: 'escape' });
    await advance(SETTLE_MS);
    expect(await key).toMatchObject({ kind: 'sent' });
    const from = fx.events.length;
    fx.driver.sendCommands?.(['/model opus']);
    await quiet();
    expect(fx.client.calls.filter((call) => call.method === 'prompt')).toEqual([]);
    expect(teachCards(fx, from), 'no card of the decided dialog').toEqual([]);
    await advance(LIVE_REISSUE_BLOCK_MS - SETTLE_MS - POLL_MS);
    expect(teachCards(fx, from), 'none until the block is over').toEqual([]);
    expect(fieldOf(fx)).toBeUndefined();
    await advance(SETTLE_MS);
    expect(teachCards(fx, from)).toHaveLength(1);
    expect(fieldOf(fx)?.text).toContain('Teach auto mode about your environment?');
  });

  it('level 0: Deny over the pause makes no read and its Esc goes, and no look or card follows', async () => {
    const { fx, advance } = await teaching(0);
    const ledger = ledgerOf(fx);
    const looked = reads(fx.client);
    fx.client.screenText = PAUSE;
    expect(await ledger.decideDialog('deny')).toEqual({ outcome: 'ok' });
    expect(escapes(fx)).toBe(1);
    const denied = fx.events.length;
    fx.client.screenText = TEACH;
    await advance(POLL_MS * 10);
    expect(reads(fx.client)).toBe(looked);
    expect(teachCards(fx, denied)).toEqual([]);
  });

  it.each([
    [1, 1],
    [0, 0],
  ] as const)('level %s: Deny on the idle pane makes %s screen read before its Esc, which goes', async (level, extra) => {
    const { fx } = await teaching(level);
    expect(fieldOf(fx) !== undefined, 'a field to bind to').toBe(level === 1);
    const looked = reads(fx.client);
    expect((await fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(reads(fx.client)).toBe(looked + extra);
    expect(escapes(fx)).toBe(1);
  });

  it.each([
    ['a numbered draft in the prompt field', (fx: Fixture): void => { fx.client.screenText = DRAFT; }],
    ['a read that fails', (fx: Fixture): void => {
      fx.client.screenText = PROMPT;
      failNextRead(fx);
    }],
  ])('Deny refused over %s after the dialog closed: the supervisor reporting no consent dialog clears the card',
    async (_name, arrange) => {
      const { fx, advance } = await teaching(1);
      arrange(fx);
      expect(await fx.driver.respondPermission('any', 'deny')).toEqual({ kind: 'refused', reason: 'screen-changed' });
      const seen = fx.events.length;
      fx.emit({ type: 'consent-dialog', dialog: null });
      await advance(POLL_MS);
      expect(fx.events.slice(seen).map((e) => e.type)).toContain('permission-cleared');
      expect(escapes(fx)).toBe(0);
    });
});

describe('live dialog card: the audit line', () => {
  it('`live-card` at the issue: occurrence, shape, keys, registry class and why Enter is missing', async () => {
    const { fx } = await waitingOn(PAUSE, { registry: WAITING_DIALOG });
    const field = fieldOf(fx);
    expect(liveLines(fx)).toEqual([expect.objectContaining({
      method: 'live-card', reqId: field?.id, liveShape: 'terminal', liveKeys: field?.keys, cliDialog: 'dialog',
    })]);
  });

  it('a dialog with no card for it counts as `no-card`', async () => {
    const { fx, advance } = await waitingOn(BASH, { entry: { name: 'Bash', input: BASH_INPUT } });
    fx.client.screenText = SUBAGENT;
    await advance(SETTLE_MS);
    expect(liveLines(fx).map((line) => line.liveShape)).toEqual(['no-card']);
  });
});

describe('live dialog card: the grace of a held card', () => {
  it('a card that waits for the consent channel card: no field in the wait, then the field next to the card',
    async () => {
      // The hook registration of the session came, so today's card without the approve button waits.
      const awaited: { at: number | null } = { at: Date.UTC(2026, 7, 22, 12, 0, 0) };
      const { fx, advance } = await waitingOn(BASH, {
        entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_PERMISSION,
        deps: { consentMode: () => 'main', consentCardAwaited: () => awaited.at, consentCardWaitMs: 1_000 },
      });
      expect(lastCard(fx)).toBeUndefined();
      expect(liveEvents(fx)).toEqual([]);
      awaited.at = null;
      await advance(1_000 + SETTLE_MS);
      expect(lastCard(fx)?.type).toBe('permission-request');
      expect(fieldOf(fx)).toBeDefined();
      expect(liveLines(fx).map((line) => line.liveShape)).toEqual(['degraded']);
    });
});

describe('live dialog card: a start dialog before the session starts', () => {
  /** A start dialog no signature knows: the imports block under another title, with another footer. */
  const UNKNOWN_START = IMPORTS.replace(IMPORTS_TITLE, 'Continue with the new setup?')
    .replace('Esc to disable', 'Esc to cancel');

  it('the external imports dialog: the field bound to the pane, Enter at level 1; a registry episode keeps the `id`',
    async () => {
      expect(IMPORTS_TITLE).not.toBe('');
      const { fx, advance } = await startPane(IMPORTS, { startDialog: { id: 'external-imports', title: IMPORTS_TITLE } });
      const field = fieldOf(fx);
      expect(field).toMatchObject({ rev: 0, cursorLabel: 'No, disable external imports' });
      expect(field?.keys).toEqual(expect.arrayContaining(['escape', 'enter']));
      expect(field?.text).toContain(IMPORTS_TITLE);
      expect(liveLines(fx)).toEqual([expect.objectContaining({
        reqId: field?.id, liveShape: 'screen-dialog', cliDialog: 'dialog',
      })]);
      // The occurrence binds to the pane and its start dialog, not to a registry episode.
      fx.driver.noteCliWaiting?.(WAITING_DIALOG);
      await advance(SETTLE_MS);
      expect(fieldOf(fx)?.id).toBe(field?.id);
    });

  it('an unknown start dialog: the field with the consent guards, Esc ↑ ↓ at level 1', async () => {
    const { fx } = await startPane(UNKNOWN_START, { startDialog: { id: null, title: 'Continue with the new setup?' } });
    const field = fieldOf(fx);
    expect(field).toMatchObject({ rev: 0, cursorLabel: null, keys: ['escape', 'up', 'down'] });
    expect(field?.text).toContain('Continue with the new setup?');
    expect(liveLines(fx).map((line) => [line.liveWhy, line.cliDialog])).toEqual([['level', 'permission']]);
  });
});

describe('live dialog card: the module after a state the manager heard', () => {
  it('after a state other than `blocked` no field is issued, though the pane still reads as waiting', async () => {
    const { live, sent, lines } = cards();
    live.stateSent('working');
    await live.observe();
    expect(sent).toEqual([]);
    expect(lines).toEqual([]);
    live.stateSent('blocked');
    await live.observe();
    expect(sent.map((field) => field?.id)).toEqual(['lv:0123456789ab']);
    expect(lines).toHaveLength(1);
  });
});

describe('live dialog card: a card without buttons and another dialog on screen', () => {
  /** The main thread's `Bash` permission for its transcript entry, its text cut by the presentation limit. */
  const CUT_ACTIVE: ActiveReq = {
    reqId: 'toolu_live', toolName: 'Bash', options: [], callId: 'toolu_live',
    bodyPrint: parseOptions(BASH)?.bodyPrint ?? '',
  };
  const CUT_EVENT: DriverEvent = {
    type: 'permission-request', reqId: 'toolu_live', toolName: 'Bash', input: BASH_INPUT,
    displayText: BASH_CALL.command, truncation: { cut: 40, footer: 1 },
  };

  it('a subagent dialog on top within the block: the card and its call do not stand for it, and it takes Enter',
    async () => {
      expect(CUT_ACTIVE.bodyPrint).not.toBe('');
      const { live, sent, lines, world } = cards({
        level: 2, cliWaiting: 'permission', mode: 'main', screen: BASH, active: CUT_ACTIVE,
      });
      live.cardShown(CUT_ACTIVE, CUT_EVENT);
      await live.observe();
      expect(sent.at(-1)).toMatchObject({ rev: 0, keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Yes' });
      expect(lines.at(-1)?.liveShape).toBe('degraded');
      // The subagent's dialog comes up without its own entry and without leaving the block; the card stays.
      world.screen = SUBAGENT;
      await live.observe();
      const field = sent.at(-1);
      expect(field?.text).toContain('Do you want to proceed?');
      expect(field).toMatchObject({ rev: 1, keys: ['escape', 'up', 'down', 'enter'], cursorLabel: 'Yes' });
      const sight = live.viewOf(SUBAGENT);
      expect(sight !== null && sight !== 'channel' ? { shape: sight.shape, call: sight.call } : sight)
        .toEqual({ shape: 'no-card', call: undefined });
    });
});
