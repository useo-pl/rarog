/**
 * The live dialog card next to Rarog's consent channel through the real herdr driver (`docs/dialogs.md`, "Live dialog
 * card"): Enter on a consent dialog in channel mode is a plain key, the live card stands next to a channel card without
 * the approve button, and a channel card's answer (it lies for the hook, or the hook took it) decides its dialog: no
 * live card and no key for it until a read shows it gone or the re-issue block runs out. The module on fake ports is
 * `dialog-live-driver.test.ts`; the key step is `dialog-live-key-driver.test.ts`. The driver runs on a driven clock.
 */
import { createHash, randomBytes } from 'node:crypto';
import { mkdirSync, renameSync, writeFileSync } from 'node:fs';
import { mkdtemp } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { describe, expect, it } from 'vitest';
import type { DialogKeyBody, HerdrDialogLive } from '@rarog/shared';
import { consentCardLive, consentLiveChannel } from '../src/bootstrap/consent.ts';
import type { CliWaitingSignal } from '../src/cli-version.ts';
import { ESC_SETTLE_MS } from '../src/drivers/herdr/commands.ts';
import { LIVE_REISSUE_BLOCK_MS } from '../src/drivers/herdr/live-dialog.ts';
import { NO_HOOK_GRACE_MS } from '../src/drivers/herdr/consent-no-hook.ts';
import type { ConsentNoHookSources } from '../src/drivers/herdr/consent-no-hook.ts';
import { UNSEEN, standingOf } from '../src/drivers/herdr/live-standing.ts';
import type {
  CallIdentity, LiveChannel, LiveChannelCard, LiveChannelRead, Shown, Standing,
} from '../src/drivers/herdr/live-standing.ts';
import type { DialogKeyOutcome } from '../src/drivers/types.ts';
import type { ActiveReq } from '../src/herdr/dialogs/cards/build.ts';
import { canonicalSha256 } from '../src/herdr/dialogs/hook/canon.ts';
import { HOOK_PENDING_DIRNAME } from '../src/herdr/dialogs/hook/contract.ts';
import type { HookCallDump } from '../src/herdr/dialogs/hook/contract.ts';
import {
  CONSENT_CLAIMED_SUFFIX, CONSENT_DIRNAME, CONSENT_SECRET_BYTES,
} from '../src/herdr/dialogs/layer1/contract.ts';
import { consentHookTrace } from '../src/herdr/dialogs/layer1/hook-trace.ts';
import { createConsentRegistry, registrationWithoutCard } from '../src/herdr/dialogs/layer1/registry.ts';
import type { ConsentRegistry } from '../src/herdr/dialogs/layer1/registry.ts';
import { createCycleWithRead } from './helpers/dowod-z-odczytem.ts';
import { SESSION, cleared, permissions, useDriverSandbox } from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import {
  BASH, BASH_INPUT, ENTRY_ID, POLL_MS, PROMPT, UNKNOWN, WAITING_PERMISSION, fieldOf, ledgerOf, paints, waitingOn,
} from './helpers/live-dialog-atrapy.ts';
import type { Ledger, Pane } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

const WITH_ENTER = ['escape', 'up', 'down', 'enter'];
/** The registry says the pane waits on a dialog of class `other`. */
const WAITING_OTHER: CliWaitingSignal = { kind: 'waiting', dialog: 'other' };
/** {@link BASH} with the cursor on its second option. */
const BASH_DOWN = BASH.replace(' ❯ 1. Yes', '   1. Yes').replace('   2. No', ' ❯ 2. No');
/** The next call's `Bash` permission: another command, so another dialog. */
const NEXT_BASH = BASH.replace('q3w/aaaaaa', 'q3w/bbbbbb');

/** The sources of the no-hook detector with nothing of the hook in the way and the server past its restart grace. */
const SOURCES: ConsentNoHookSources = {
  hookTrace: () => false, facts: () => Promise.resolve(null), hookRunning: () => Promise.resolve(false),
  outsideWorkArea: () => false, statusline: () => Promise.resolve('fresh'), proofRules: () => null,
  restarting: () => false,
};

/**
 * A secret registry of the session with one live hook registration and no channel card for it, as the hook leaves it
 * between its registration and the card the cycle makes.
 */
function registrationWithoutChannelCard(): { readonly cycle: null; readonly registry: ConsentRegistry } {
  const registry = createConsentRegistry({
    bootId: 'boot-live', send: () => true, sessions: () => [SESSION], log: () => {},
  });
  registry.setScope('main');
  const startedAt = Date.now() - 1_000;
  expect(registry.register({
    key: `prompt-wait-${'a'.repeat(32)}`, sessionId: SESSION, promptId: 'prompt-wait',
    secret: randomBytes(CONSENT_SECRET_BYTES).toString('hex'), inputSha256: canonicalSha256(BASH_INPUT),
    cardSha256: 'f'.repeat(64), pid: process.pid, startedAt,
  }).status).toBe(200);
  return { cycle: null, registry };
}

describe('live dialog card in channel mode: Enter is a plain key', () => {
  it.each<readonly [string, CliWaitingSignal | undefined]>([
    ['a consent dialog', WAITING_PERMISSION],
    ['a dialog of class `other`', WAITING_OTHER],
    ['a dialog without a registry class', undefined],
  ])('%s at level 2 with a hook registration without a channel card: Esc, the arrows and Enter at once, and still '
    + 'past the time a hook takes to register', async (_name, registry) => {
    const link = registrationWithoutChannelCard();
    expect(registrationWithoutCard(link, SESSION)).toBe(true);
    const pane = await waitingOn(BASH, {
      level: 2, entry: { name: 'Bash', input: BASH_INPUT }, ...(registry === undefined ? {} : { registry }),
      deps: {
        consentMode: () => 'main', consentNoHook: SOURCES,
        consentRegistrationWaits: (session) => registrationWithoutCard(link, session),
        consentLiveChannel: (session) => consentLiveChannel(link, session),
      },
    });
    const { fx } = pane;
    expect(fieldOf(fx)).toMatchObject({ cursorLabel: 'Yes', keys: WITH_ENTER });
    await pane.advance(NO_HOOK_GRACE_MS + POLL_MS);
    expect(fieldOf(fx)?.keys).toEqual(WITH_ENTER);
    expect(await press(pane, 'enter')).toMatchObject({ kind: 'sent' });
    expect(keysTo(fx)).toEqual([['enter']]);
  });

  it('a dialog of class `other` over the card of another dialog: Enter as soon as it stands', async () => {
    const { fx, advance } = await waitingOn(BASH, {
      level: 2, entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_OTHER,
      deps: { consentMode: () => 'all', consentNoHook: SOURCES },
    });
    // Another dialog comes up over the main thread's card, which stays: the driver keeps the card of its entry.
    fx.client.screenText = UNKNOWN;
    await advance(POLL_MS * 2);
    expect(fieldOf(fx)?.text).toContain('New workspace setup');
    expect(fieldOf(fx)?.keys).toEqual(WITH_ENTER);
  });
});

describe('what stands for the dialog under consent channel cards', () => {
  const active = { reqId: 'toolu_live' } as ActiveReq;
  const question: Shown = {
    active, kind: 'own', toolUse: false, at: 0, own: { kind: 'question', print: 'q', source: 'body' },
  };
  const read = (...cards: LiveChannelCard[]): LiveChannel => ({ read: true, cards });
  const hook = (key: string): CallIdentity => ({ source: 'hook', id: key });
  const withoutButtons = { kind: 'card', shape: 'degraded', toolUse: false } as const;
  const other: LiveChannelCard = { key: 'prompt-1-other', state: 'pending', approve: false };

  it.each<readonly [string, LiveChannel, Shown | null, Standing]>([
    ['a card with the approve button', read(bashCard('pending', true)), null,
      { kind: 'own', identity: hook('prompt-1-bash') }],
    ['a card with only Deny', read(bashCard('pending', false)), null,
      { ...withoutButtons, identity: hook('prompt-1-bash') }],
    ['an answer that lies for the hook', read(bashCard('sent', false)), null,
      { ...withoutButtons, identity: hook('prompt-1-bash') }],
    ['two cards with only Deny: no call named', read(bashCard('pending', false), other), null, withoutButtons],
    ['a card with the approve button over one that lies for the hook', read(bashCard('pending', true), {
      ...other, state: 'sent',
    }), null, { kind: 'own' }],
    ['a settled card', read(bashCard('released', false)), null, { kind: 'own', own: UNSEEN }],
    ['a card with only Deny under a question card the driver published', read(bashCard('pending', false)), question,
      { kind: 'own', own: question.own }],
    ['no read while a card holds', { read: false, holds: true }, question, { kind: 'own' }],
    ['no read and no card', { read: false, holds: false }, question, { kind: 'own', own: question.own }],
  ])('%s', (_name, channel, shown, standing) => {
    expect(standingOf({ channel: () => channel, activeReq: () => active, shown: () => shown, now: () => 0 }))
      .toEqual(standing);
  });
});

/** One key of the live card, with the driver clock moved past the settle before the read after it. */
async function press(pane: Pane, key: DialogKeyBody['key'], field = fieldOf(pane.fx)): Promise<DialogKeyOutcome> {
  const send = pane.fx.driver.dialogKey?.bind(pane.fx.driver);
  if (send === undefined) throw new Error('the herdr driver takes keys of the live card');
  const outcome = send({ id: field?.id ?? '', rev: field?.rev ?? -1, key });
  await pane.advance(pane.fx.deps.escSettleMs ?? ESC_SETTLE_MS);
  return outcome;
}

/** Keys that reached the pane: Esc goes as `send_keys`, the arrows and Enter as `dialog_key`. */
const keysTo = (fx: Fixture): (readonly string[] | undefined)[] => fx.client.calls
  .filter((call) => call.method === 'send_keys' || call.method === 'dialog_key').map((call) => call.keys);

/** A channel read with these cards. */
const channelOf = (...cards: LiveChannelCard[]): LiveChannelRead => ({ cards });

/** The channel card of the Bash call on screen. */
const bashCard = (state: LiveChannelCard['state'], approve: boolean): LiveChannelCard => (
  { key: 'prompt-1-bash', state, approve }
);

/** {@link bashCard} after the hook took the answer the phone sent, `age` ms ago. */
const bashClaimed = (age = 0): LiveChannelCard => ({ ...bashCard('claimed', false), claimedAge: age });

/**
 * A Bash consent dialog of the main thread at level 2 in channel mode `main`, with the channel read `channel.now` (a
 * test changes it between looks); a card in `pending` or `sent` holds the dialog, as the cycle's cards do. The hook of
 * the dialog left its trace, so the driver's consent card without the approve button goes out without a channel card.
 */
function underChannel(channel: { now: LiveChannelRead }, level: 0 | 2 = 2): Promise<Pane> {
  return waitingOn(BASH, {
    level, entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_PERMISSION,
    deps: {
      consentMode: () => 'main', consentNoHook: { ...SOURCES, hookTrace: () => true },
      consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION),
      consentCardLive: () => channel.now.cards.some((card) => card.state === 'pending' || card.state === 'sent'),
      consentLiveChannel: () => channel.now,
    },
  });
}

/**
 * The driver's card of the Bash dialog went out before its channel card, which then came without the approve button
 * and stood at a look, so the live card bound the dialog to the call; then the channel read becomes `answer`, with no
 * look in between. Returns the pane and the live card that stood last.
 */
async function answered(answer: LiveChannelCard): Promise<{ readonly pane: Pane; readonly before?: HerdrDialogLive }> {
  const channel = { now: channelOf() };
  const pane = await underChannel(channel);
  expect(fieldOf(pane.fx)?.keys).toEqual(WITH_ENTER);
  channel.now = channelOf(bashCard('pending', false));
  await pane.advance(POLL_MS * 2);
  const before = fieldOf(pane.fx);
  expect(before?.keys).toEqual(WITH_ENTER);
  channel.now = channelOf(answer);
  return { pane, ...(before === undefined ? {} : { before }) };
}

/**
 * The driver's card of the Bash dialog went out and its live card stood; then the channel read becomes `answer` with no
 * look in between (the channel card came with the approve button, so no read bound the dialog to its call). Returns the
 * pane and that live card.
 */
async function unbound(answer: LiveChannelCard): Promise<{ readonly pane: Pane; readonly before?: HerdrDialogLive }> {
  const channel = { now: channelOf() };
  const pane = await underChannel(channel);
  const before = fieldOf(pane.fx);
  expect(before?.keys).toEqual(WITH_ENTER);
  channel.now = channelOf(answer);
  return { pane, ...(before === undefined ? {} : { before }) };
}

describe('live dialog card on a consent the driver knows only from the screen', () => {
  /** A Bash consent with no transcript entry at level 2 in channel mode `main`: its card has no approve button. */
  async function screenConsent(): Promise<{ readonly pane: Pane; readonly ledger: Ledger; readonly card: string }> {
    const pane = await waitingOn(BASH, {
      level: 2, registry: WAITING_PERMISSION,
      deps: {
        consentMode: () => 'main', consentNoHook: { ...SOURCES, hookTrace: () => true },
        consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION),
      },
    });
    const card = permissions(pane.fx.events);
    expect(card.map((event) => [event.toolName, event.canAllow])).toEqual([['Bash', false]]);
    expect(fieldOf(pane.fx)?.keys).toEqual(WITH_ENTER);
    return { pane, ledger: ledgerOf(pane.fx), card: card[0]?.reqId ?? '' };
  }

  it('Enter ends the dialog and the next call\'s consent comes before the driver looks again: the old card goes with '
    + 'the key, and its Deny sends no Esc into the new dialog', async () => {
    const { pane, ledger, card } = await screenConsent();
    const { fx } = pane;
    paints(fx, { enter: NEXT_BASH });
    expect(await press(pane, 'enter')).toMatchObject({ kind: 'sent' });
    expect(cleared(fx.events).map((event) => event.reqId)).toEqual([card]);
    expect(await ledger.decide(card, 'deny')).toEqual({ outcome: 'gone' });
    expect(keysTo(fx)).toEqual([['enter']]);
  });

  it('the next call\'s consent comes before the driver looks again: Deny of the old card sends no Esc, and the new '
    + 'card\'s Deny does', async () => {
    const { pane, ledger, card } = await screenConsent();
    const { fx } = pane;
    fx.client.screenText = NEXT_BASH;
    expect(await ledger.decide(card, 'deny')).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(keysTo(fx)).toEqual([]);
    await pane.advance(POLL_MS * 2);
    const next = permissions(fx.events).at(-1)?.reqId ?? '';
    expect(next).not.toBe(card);
    expect(await ledger.decide(next, 'deny')).toEqual({ outcome: 'ok' });
    expect(keysTo(fx)).toEqual([['escape']]);
  });
});

describe('live dialog card next to a consent channel card', () => {
  it('a card with only Deny: the live card stands next to it with Enter, an arrow goes, then Enter', async () => {
    const pane = await underChannel({ now: channelOf(bashCard('pending', false)) });
    const { fx } = pane;
    expect(fieldOf(fx)).toMatchObject({ cursorLabel: 'Yes', keys: WITH_ENTER });
    paints(fx, { down: BASH_DOWN });
    expect(await press(pane, 'down')).toMatchObject({ kind: 'sent' });
    const field: HerdrDialogLive | undefined = fieldOf(fx);
    expect(field).toMatchObject({ cursorLabel: 'No', keys: WITH_ENTER });
    expect(await press(pane, 'enter', field)).toMatchObject({ kind: 'sent' });
    expect(keysTo(fx)).toEqual([['down'], ['enter']]);
  });

  it('a card with only Deny released to the terminal on an unchanged screen: the driver\'s consent card comes out and '
    + 'the live card stands with Enter', async () => {
    const channel = { now: channelOf(bashCard('pending', false)) };
    const pane = await underChannel(channel);
    const { fx } = pane;
    expect(permissions(fx.events)).toEqual([]);
    expect(fieldOf(fx)?.keys).toEqual(WITH_ENTER);
    channel.now = channelOf(bashCard('released', false));
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)).toMatchObject({ cursorLabel: 'Yes', keys: WITH_ENTER });
    expect(permissions(fx.events).map((card) => [card.reqId, card.canAllow])).toEqual([[ENTRY_ID, false]]);
    expect(await press(pane, 'enter')).toMatchObject({ kind: 'sent' });
    expect(keysTo(fx)).toEqual([['enter']]);
  });

  it('level 0: the consent card a channel card kept back stays back after the hook took the answer, as with no live '
    + 'card', async () => {
    const channel = { now: channelOf(bashCard('pending', false)) };
    const pane = await underChannel(channel, 0);
    const { fx } = pane;
    channel.now = channelOf(bashClaimed());
    await pane.advance(POLL_MS * 2);
    channel.now = channelOf(bashCard('running', false));
    await pane.advance(POLL_MS * 2);
    expect(permissions(fx.events)).toEqual([]);
  });

  it('a card with only Deny released to the terminal, Enter before the driver looks again: the key of the card bound to '
    + 'the channel card is stale, and the live card of the dialog stands at once and takes Enter', async () => {
    const channel = { now: channelOf(bashCard('pending', false)) };
    const pane = await underChannel(channel);
    const { fx } = pane;
    const before = fieldOf(fx);
    channel.now = channelOf(bashCard('released', false));
    expect(await press(pane, 'enter', before)).toEqual({ kind: 'stale' });
    const field = fieldOf(fx);
    expect(field).toMatchObject({ cursorLabel: 'Yes', keys: WITH_ENTER });
    expect(field?.id).not.toBe(before?.id);
    expect(await press(pane, 'enter', field)).toMatchObject({ kind: 'sent' });
    expect(keysTo(fx)).toEqual([['enter']]);
  });

  it('a card with only Deny whose answer the hook took (`claimed`) on an unchanged screen: the driver\'s consent card '
    + 'stays back and no live card stands for the decided dialog', async () => {
    const channel = { now: channelOf(bashCard('pending', false)) };
    const pane = await underChannel(channel);
    const { fx } = pane;
    expect(fieldOf(fx)?.keys).toEqual(WITH_ENTER);
    channel.now = channelOf(bashClaimed());
    await pane.advance(POLL_MS * 2);
    expect(permissions(fx.events)).toEqual([]);
    expect(fieldOf(fx)).toBeUndefined();
    expect(keysTo(fx)).toEqual([]);
  });

  it.each<readonly [string, LiveChannelRead]>([
    ['runs its tool (`running`)', channelOf(bashCard('running', false))],
    ['ends with the tool applied (`applied`)', channelOf(bashCard('applied', false))],
    ['ends with no known effect (`unknown`)', channelOf(bashCard('unknown', false))],
    ['is gone from the channel', channelOf()],
  ])('the hook took the answer of a card with only Deny, then the card %s on an unchanged screen: the driver\'s consent '
    + 'card stays back and no live card stands for the answered dialog', async (_name, after) => {
    const channel = { now: channelOf(bashCard('pending', false)) };
    const pane = await underChannel(channel);
    const { fx } = pane;
    channel.now = channelOf(bashClaimed());
    await pane.advance(POLL_MS * 2);
    channel.now = after;
    await pane.advance(POLL_MS * 2);
    expect(permissions(fx.events)).toEqual([]);
    expect(fieldOf(fx)).toBeUndefined();
    expect(keysTo(fx)).toEqual([]);
  });

  it('the hook took the answer of one of two cards with only Deny, so no read bound it to the dialog on screen, then '
    + 'the card runs its tool on an unchanged screen: the answer decides every dialog and the driver\'s consent card '
    + 'stays back', async () => {
    const other: LiveChannelCard = { key: 'prompt-1-other', state: 'pending', approve: false };
    const channel = { now: channelOf(bashCard('pending', false), other) };
    const pane = await underChannel(channel);
    const { fx } = pane;
    channel.now = channelOf(bashClaimed());
    await pane.advance(POLL_MS * 2);
    channel.now = channelOf(bashCard('running', false));
    await pane.advance(POLL_MS * 2);
    expect(permissions(fx.events)).toEqual([]);
    expect(fieldOf(fx)).toBeUndefined();
    expect(keysTo(fx)).toEqual([]);
  });

  it('a card with only Deny gone from the channel with no answer, on an unchanged screen: the driver\'s consent card '
    + 'comes out and the live card stands with Enter', async () => {
    const channel = { now: channelOf(bashCard('pending', false)) };
    const pane = await underChannel(channel);
    const { fx } = pane;
    channel.now = channelOf();
    await pane.advance(POLL_MS * 2);
    expect(permissions(fx.events).map((card) => [card.reqId, card.canAllow])).toEqual([[ENTRY_ID, false]]);
    expect(fieldOf(fx)).toMatchObject({ cursorLabel: 'Yes', keys: WITH_ENTER });
  });

  it('a card with the approve button: no live card, its buttons answer the dialog', async () => {
    const pane = await underChannel({ now: channelOf(bashCard('pending', true)) });
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(pane.fx)).toBeUndefined();
  });

  it('the phone\'s "Zezwól" goes through the hook file and the hook takes it (`claimed`) on a screen not repainted: '
    + 'Enter of the live card issued before sends no key, and no live card stands for the dialog',
  async () => {
    const { pane, before } = await answered(bashClaimed());
    const { fx } = pane;
    // The card that stands for the dialog now names its transcript entry, not the hook's call: another binding.
    expect(await press(pane, 'enter', before)).toEqual({ kind: 'stale' });
    expect(keysTo(fx)).toEqual([]);
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)).toBeUndefined();
  });

  it('the same answer for a dialog no read bound to its call (its channel card came with the approve button): every '
    + 'dialog is decided, so Enter of the live card issued before the channel card is refused without a key',
  async () => {
    const { pane, before } = await unbound(bashClaimed());
    const { fx } = pane;
    expect(await press(pane, 'enter', before)).toEqual({ kind: 'refused', reason: 'screen-changed' });
    expect(keysTo(fx)).toEqual([]);
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)).toBeUndefined();
  });

  it('an answer that lies for the hook (`sent`): Enter of the live card issued before is refused without a key, and '
    + 'no live card stands for the dialog', async () => {
    const channel = { now: channelOf(bashCard('pending', false)) };
    const pane = await underChannel(channel);
    const { fx } = pane;
    const before = fieldOf(fx);
    expect(before?.keys).toEqual(WITH_ENTER);
    channel.now = channelOf(bashCard('sent', false));
    expect(await press(pane, 'enter', before)).toEqual({ kind: 'refused', reason: 'screen-changed' });
    expect(keysTo(fx)).toEqual([]);
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)).toBeUndefined();
  });

  it.each([
    ['bound to its call', answered],
    ['unknown', unbound],
  ] as const)('a taken answer whose dialog is %s, then a fresh read shows the prompt and the same dialog comes again: '
    + 'the next call\'s live card with Esc ↑ ↓ Enter at once', async (_name, setup) => {
    const { pane } = await setup(bashClaimed());
    const { fx } = pane;
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)).toBeUndefined();
    fx.client.screenText = PROMPT;
    await pane.advance(POLL_MS * 2);
    fx.client.screenText = BASH;
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)?.keys).toEqual(WITH_ENTER);
  });

  it('a taken answer whose dialog is bound to its call, then the next call\'s different dialog: its live card with '
    + 'Enter at once', async () => {
    const { pane } = await answered(bashClaimed());
    const { fx } = pane;
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)).toBeUndefined();
    fx.client.screenText = NEXT_BASH;
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)?.keys).toEqual(WITH_ENTER);
  });

  it('a taken answer whose dialog is unknown holds every dialog until a read shows none, at most the re-issue block',
    async () => {
      const { pane } = await unbound(bashClaimed());
      const { fx } = pane;
      fx.client.screenText = NEXT_BASH;
      await pane.advance(POLL_MS * 2);
      expect(fieldOf(fx)).toBeUndefined();
      await pane.advance(LIVE_REISSUE_BLOCK_MS);
      expect(fieldOf(fx)?.keys).toEqual(WITH_ENTER);
    });

  it.each([
    [0, 'applied', [['escape']]],
    [2, 'refused', []],
  ] as const)('level %s: Deny of today\'s card on the dialog a taken answer decided', async (level, kind, keys) => {
    const channel = { now: channelOf() };
    const pane = await underChannel(channel, level);
    channel.now = channelOf(bashClaimed());
    expect((await pane.fx.driver.respondPermission(ENTRY_ID, 'deny')).kind).toBe(kind);
    expect(keysTo(pane.fx)).toEqual(keys);
    if (level === 0) expect(pane.fx.events.some((event) => event.type === 'dialog-live')).toBe(false);
  });

  it('the channel of a real cycle: a card without the approve button binds the live card to the hook\'s call, the '
    + 'answer the phone sends decides the dialog while it lies for the hook and after the hook took it', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'rarog-live-channel-'));
    const registry = createConsentRegistry({
      bootId: 'boot-live', send: () => true, sessions: () => [SESSION], log: () => {},
    });
    registry.setScope('main');
    const cycle = createCycleWithRead({ dataDir: dir, bootId: 'boot-live', registry, mode: () => 'main' });
    const link = { cycle, registry };
    const startedAt = Date.now() - 1_000;
    const nonce = createHash('sha256').update('live-channel').digest('hex').slice(0, 32);
    const dump: HookCallDump = {
      key: `prompt-live-${nonce}`, sessionId: SESSION, promptId: 'prompt-live', pid: process.pid, startedAt,
      toolName: 'Bash', toolInput: BASH_INPUT, cwd: '/Users/u/Projects/atlas', at: startedAt + 100,
      inputSha256: canonicalSha256(BASH_INPUT), permissionMode: 'default',
    };
    // The hook writes its dump and registers, with a card digest of another call: the card goes without approve.
    const path = join(dir, HOOK_PENDING_DIRNAME, SESSION, `${dump.key}.json`);
    mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
    writeFileSync(path, JSON.stringify(dump), { mode: 0o600 });
    expect(registry.register({
      key: dump.key, sessionId: SESSION, promptId: dump.promptId,
      secret: randomBytes(CONSENT_SECRET_BYTES).toString('hex'),
      inputSha256: dump.inputSha256, cardSha256: 'f'.repeat(64), pid: dump.pid, startedAt,
    }).status).toBe(200);
    const pane = await waitingOn(BASH, {
      level: 2, entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_PERMISSION,
      deps: {
        consentMode: () => 'main', consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION),
        consentNoHook: { ...SOURCES, hookTrace: (session, since) => consentHookTrace(link, dir, session, since) },
        consentCardLive: (session) => consentCardLive(link, session),
        consentRegistrationWaits: (session) => registrationWithoutCard(link, session),
        consentLiveChannel: (session) => consentLiveChannel(link, session),
      },
    });
    const { fx } = pane;
    // The driver's card went out before the channel card, which comes now and stands at the next look.
    expect(fieldOf(fx)?.keys).toEqual(WITH_ENTER);
    await cycle.observe(SESSION, dump.key, 'standing', dump);
    expect(consentLiveChannel(link, SESSION)).toEqual({
      cards: [{ key: dump.key, state: 'pending', approve: false }],
    });
    await pane.advance(POLL_MS * 2);
    const before = fieldOf(fx);
    expect(before?.keys).toEqual(WITH_ENTER);
    expect(await cycle.decide(SESSION, dump.key, 'deny')).toMatchObject({ ok: true, state: 'sent' });
    expect(await press(pane, 'enter', before)).toEqual({ kind: 'refused', reason: 'screen-changed' });
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)).toBeUndefined();
    // The hook takes the answer file.
    const answer = join(dir, CONSENT_DIRNAME, SESSION, dump.key);
    renameSync(`${answer}.json`, `${answer}${CONSENT_CLAIMED_SUFFIX}`);
    await cycle.tick();
    const claimedAt = cycle.record(SESSION, dump.key)?.times.claimed ?? Number.NaN;
    expect(consentLiveChannel(link, SESSION, () => claimedAt + 1_500)).toEqual({
      cards: [{ key: dump.key, state: 'claimed', approve: false, claimedAge: 1_500 }],
    });
    await pane.advance(POLL_MS * 2);
    expect(fieldOf(fx)).toBeUndefined();
    expect(keysTo(fx)).toEqual([]);
  });
});
