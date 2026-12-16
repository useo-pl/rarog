/**
 * The key path of the live dialog card (`docs/dialogs.md`, "Live dialog card"): the occurrence side in
 * `server/src/drivers/herdr/live-dialog.ts` (the view of a fresh screen, an occurrence used by Enter or Esc, the read
 * after a key, the re-issue block) and the key step in `server/src/drivers/herdr/live-step.ts`, on fake ports; through
 * the real herdr driver it is `dialog-live-key-driver.test.ts`. Issuing and refreshing the card while nobody presses a
 * key is `dialog-live-driver.test.ts`.
 */
import { describe, expect, it } from 'vitest';
import type { CliDialogClass, HerdrDialogLive } from '@rarog/shared';
import type { CliWaitingSignal } from '../src/cli-version.ts';
import type { ConsentNoHookSources, NoHookStanding } from '../src/drivers/herdr/consent-no-hook.ts';
import { LIVE_REISSUE_BLOCK_MS, LiveDialogCards } from '../src/drivers/herdr/live-dialog.ts';
import type { LiveCardFields } from '../src/drivers/herdr/live-dialog.ts';
import { LiveStep } from '../src/drivers/herdr/live-step.ts';
import type { LiveDenyBinding, LiveSendResult, LiveStepEntry } from '../src/drivers/herdr/live-step.ts';
import { ScreenFallback } from '../src/drivers/herdr/screen-fallback.ts';
import { APPLIED, STALE, refused } from '../src/drivers/types.ts';
import type { DialogKeyOutcome, DriverEvent } from '../src/drivers/types.ts';
import type { ActiveReq } from '../src/herdr/dialogs/cards/build.ts';
import { canonicalSha256 } from '../src/herdr/dialogs/hook/canon.ts';
import { parseOptions } from '../src/herdr/dialogs/index.ts';
import type { ConsentEffectiveMode } from '../src/herdr/dialogs/layer1/mode.ts';
import type { ConsentScreenKey } from '../src/herdr/dialogs/layer1/screen-key.ts';
import type { LiveConsentFacts } from '../src/herdr/dialogs/live/policy.ts';
import { liveRegion } from '../src/herdr/dialogs/live/view.ts';
import type { HerdrEngine } from '../src/herdr/types.ts';
import {
  BASH, BASH_CALL, BASH_INPUT, DRAFT, FORM, FORM_TABS, FORM_TABS_NEXT, NO_DIGITS, OTHER, PROMPT, SUBAGENT, UNKNOWN,
  UNKNOWN_DOWN, screenOf,
} from './helpers/live-dialog-atrapy.ts';

/** A refusal before the key that keeps the card (422): the screen did not prove the dialog. */
const SCREEN_CHANGED = refused('screen-changed');

/** The main thread's `Bash` permission for its transcript entry, its text cut by the presentation limit. */
const CUT_ACTIVE: ActiveReq = {
  reqId: 'toolu_live', toolName: 'Bash', options: [], callId: 'toolu_live',
  bodyPrint: parseOptions(BASH)?.bodyPrint ?? '',
};
const CUT_EVENT: DriverEvent = {
  type: 'permission-request', reqId: 'toolu_live', toolName: 'Bash', input: BASH_INPUT,
  displayText: BASH_CALL.command, truncation: { cut: 40, footer: 1 },
};
/** Channel mode `main`. */
const MAIN: Partial<LiveConsentFacts> = { mode: 'main' };

interface ModuleOpts {
  readonly level?: 1 | 2;
  readonly cliWaiting?: CliDialogClass;
  readonly consent?: Partial<LiveConsentFacts>;
  readonly screen?: string;
  readonly active?: ActiveReq | null;
}

/** What the fake ports show now; each field may change between calls. */
interface World {
  screen: string | null;
  active: ActiveReq | null;
  now: number;
  channel: boolean;
  session: string;
  blocked: boolean;
  shielded: boolean;
  consent: Partial<LiveConsentFacts>;
  /**
   * The call the transcript holds as waiting; absent = the transcript entry the card the driver holds was built from
   * (its `callId`, or the `toolUseId` of an origin from the transcript).
   */
  pending?: string | null;
}

interface ModuleRig {
  readonly live: LiveDialogCards;
  readonly sent: (HerdrDialogLive | null)[];
  /** The `live-card` lines of the module. */
  readonly cardLines: LiveCardFields[];
  readonly world: World;
  readonly reserve: { cliWaiting: CliDialogClass | null; cliEpisode: number };
}

/** The transcript entry a card was built from, as the driver holds it while the card stands; `null` = none. */
const entryOf = (active: ActiveReq | null): string | null => active?.callId
  ?? (active?.origin?.source === 'jsonl' ? active.origin.toolUseId ?? null : null);

/**
 * The module on a fake port: a blocked pane (the driver's own poll evaluates it), no grace of the block, ids `lv:` and
 * a counter; by default on {@link UNKNOWN} of registry class `dialog` with no card, channel mode `off`.
 */
function cards(opts: ModuleOpts = {}): ModuleRig {
  const sent: (HerdrDialogLive | null)[] = [];
  const cardLines: LiveCardFields[] = [];
  const world: World = {
    screen: opts.screen ?? UNKNOWN, active: opts.active ?? null, now: 1_000, channel: false, session: 'session-test',
    blocked: true, shielded: false, consent: opts.consent ?? {},
  };
  const reserve = { cliWaiting: opts.cliWaiting ?? 'dialog', cliEpisode: 1 };
  let issued = 0;
  const live = new LiveDialogCards({
    level: opts.level ?? 1, inScope: true, engine: 'claude', graceMs: 0, pollMs: 100,
    scheduler: { now: () => world.now, setTimeout: () => 0, clearTimeout: () => undefined },
    cliReserve: reserve, channel: () => ({ read: false, holds: world.channel }), startDialog: () => null,
    newId: () => `lv:${String((issued += 1)).padStart(12, '0')}`,
    consentMode: () => (world.consent.mode === undefined ? 'off' : world.consent.mode),
  }, {
    disposed: () => false, blocked: () => world.blocked, consentDialog: () => null, evaluate: () => Promise.resolve(),
    blockedAt: () => 0, activeReq: () => world.active, engineSession: () => world.session,
    shielded: () => world.shielded, readDialog: () => Promise.resolve(world.screen), screenCache: () => null,
    emit: (field) => { sent.push(field); },
    audit: (line) => { if (line.method === 'live-card') cardLines.push(line); },
    pendingCallId: () => (world.pending === undefined ? entryOf(world.active) : world.pending),
  });
  return { live, sent, cardLines, world, reserve };
}

describe('live card occurrence: the view of a fresh screen', () => {
  it('the same screen gives the print of the occurrence; a moved cursor another; a channel card `channel`', async () => {
    const { live, world } = cards();
    await live.observe();
    const occurrence = live.current();
    expect(occurrence).not.toBeNull();
    const same = live.viewOf(UNKNOWN);
    expect(same !== null && same !== 'channel' && same.view.print).toBe(occurrence?.view.print);
    expect(same !== null && same !== 'channel' && same.bind).toBe(occurrence?.bind);
    const moved = live.viewOf(UNKNOWN_DOWN);
    expect(moved !== null && moved !== 'channel' && moved.view.print).not.toBe(occurrence?.view.print);
    expect(live.viewOf(PROMPT)).toBeNull();
    world.channel = true;
    expect(live.viewOf(UNKNOWN)).toBe('channel');
    world.channel = false;
    world.blocked = false;
    expect(live.viewOf(UNKNOWN)).toBeNull();
  });

  it('a permission card the screen proves: its call; another dialog on screen: none', async () => {
    const { live, world } = cards({ level: 2, cliWaiting: 'permission', consent: MAIN, screen: BASH,
      active: CUT_ACTIVE });
    live.cardShown(CUT_ACTIVE, CUT_EVENT);
    await live.observe();
    const sight = live.viewOf(BASH);
    expect(sight !== null && sight !== 'channel' && sight.call).toEqual({
      toolName: 'Bash', toolUseId: 'toolu_live', input: BASH_INPUT,
    });
    world.screen = UNKNOWN;
    const other = live.viewOf(UNKNOWN);
    expect(other !== null && other !== 'channel' && other.call).toBeUndefined();
  });
});

describe('live card occurrence: Enter or Esc uses it', () => {
  it('a used occurrence takes no key; the read after the key on the same dialog ends the field', async () => {
    const { live, sent, world } = cards();
    await live.observe();
    const id = live.current()?.id ?? '';
    live.use(id);
    expect(live.occurrence(id)).toBeNull();
    expect(live.current()).toBeNull();
    expect(live.issued(id)).toBe(true);
    expect(live.recentlyUsed()).toBe(id);
    expect(sent.at(-1)?.id, 'using emits nothing').toBe(id);
    // The shield of an own answer stands right after the key; the read after it is not held by it.
    world.shielded = true;
    expect(live.refresh(UNKNOWN)).toBeNull();
    expect(sent.at(-1)).toBeNull();
  });

  it('the same dialog after the block: a new occurrence with a new id; within it an evaluation issues none',
    async () => {
      const { live, sent, world } = cards();
      await live.observe();
      const first = live.current()?.id ?? '';
      live.use(first);
      live.refresh(UNKNOWN);
      await live.observe();
      expect(live.current()).toBeNull();
      expect(sent.at(-1)).toBeNull();
      world.now += LIVE_REISSUE_BLOCK_MS;
      await live.observe();
      const next = live.current()?.id;
      expect(next).toBeDefined();
      expect(next).not.toBe(first);
      expect(live.issued(first)).toBe(true);
      expect(live.recentlyUsed()).toBeNull();
    });

  it('Enter that toggles a check box: a new occurrence for the toggled form at once, the field returned', async () => {
    const multi = screenOf('live/multi-form-2.1.332.txt');
    const { live, sent, world } = cards({ screen: multi, cliWaiting: 'input' });
    await live.observe();
    const first = live.current()?.id ?? '';
    live.use(first, multi, false);
    world.shielded = true;
    const field = live.refresh(multi.replace('❯ 1. [ ] Header', '❯ 1. [✔] Header'));
    expect(field?.id).not.toBe(first);
    expect(field).toMatchObject({ rev: 0, cursorLabel: '[✔] Header' });
    expect(sent.at(-1)).toEqual(field);
  });

  it('the read after the key fails or shows no dialog: a used occurrence ends', async () => {
    const failed = cards();
    await failed.live.observe();
    failed.live.use(failed.live.current()?.id ?? '');
    expect(failed.live.refresh(null)).toBeNull();
    expect(failed.sent.at(-1)).toBeNull();

    const gone = cards();
    await gone.live.observe();
    gone.live.use(gone.live.current()?.id ?? '');
    expect(gone.live.refresh(PROMPT)).toBeNull();
    expect(gone.sent.at(-1)).toBeNull();
  });

  it('an arrow (nothing used): the next revision of the same occurrence, or the same field when nothing moved',
    async () => {
      const { live } = cards();
      await live.observe();
      const id = live.current()?.id;
      expect(live.refresh(UNKNOWN)).toMatchObject({ id, rev: 0 });
      expect(live.refresh(UNKNOWN_DOWN)).toMatchObject({ id, rev: 1, cursorLabel: 'Stop' });
      expect(live.refresh(null)).toMatchObject({ id, rev: 1 });
    });

  it('another dialog gets an occurrence within the block, then the dialog the key went to is back: that occurrence '
    + 'ends and shows it at no revision; the first look past the block issues a new one', async () => {
    const { live, sent, world } = cards();
    await live.observe();
    const first = live.current()?.id ?? '';
    live.use(first);
    live.refresh(null);
    world.screen = OTHER;
    await live.observe();
    const other = live.current()?.id;
    expect(sent.at(-1)).toMatchObject({ id: other, rev: 0, cursorLabel: 'Continue' });
    world.screen = UNKNOWN;
    await live.observe();
    expect(live.current()).toBeNull();
    expect(sent.at(-1)).toBeNull();
    world.now += LIVE_REISSUE_BLOCK_MS;
    await live.observe();
    const next = live.current()?.id;
    expect([first, other]).not.toContain(next);
    expect(sent.at(-1)).toMatchObject({ id: next, rev: 0, cursorLabel: 'Continue' });
  });
});

describe('live card occurrence: the `live-card` line', () => {
  const ALL = ['escape', 'up', 'down', 'enter'];
  const keysOf = (rig: ModuleRig): unknown[] => rig.cardLines.map((line) => [line.liveKeys, line.liveExtraKeys]);

  it('the side keys alone change: a new line with the side keys of the card; a new tab with the same keys: none',
    async () => {
      const rig = cards({ screen: FORM_TABS });
      await rig.live.observe();
      expect(keysOf(rig)).toEqual([[ALL, ['left', 'right']]]);
      // The same keys under a footer without the tab switch segment: the side keys go.
      expect(rig.live.refresh(FORM_TABS.replace(' · ←/→ to switch', ''))).toMatchObject({ rev: 1, keys: ALL });
      expect(keysOf(rig)).toEqual([[ALL, ['left', 'right']], [ALL, undefined]]);
      expect(rig.live.refresh(FORM_TABS)).toMatchObject({ rev: 2 });
      expect(rig.live.refresh(FORM_TABS_NEXT)).toMatchObject({ rev: 3 });
      expect(keysOf(rig)).toEqual([[ALL, ['left', 'right']], [ALL, undefined], [ALL, ['left', 'right']]]);
      expect(new Set(rig.cardLines.map((line) => line.reqId)).size).toBe(1);
    });
});

describe('live card Enter on a permission: the late hook note', () => {
  const EPISODE: NoHookStanding = {
    id: 'episode-1', sessionId: 'engine-1', judgement: null, pending: false, t0: 4_000, since: 3_000, graceEnd: 0,
  };

  function fallback(mode: ConsentEffectiveMode, standing: NoHookStanding | null): ConsentScreenKey[] {
    const keys: ConsentScreenKey[] = [];
    const sources = { screenKey: (_id: string, key: ConsentScreenKey) => { keys.push(key); } };
    const screen = new ScreenFallback({
      deps: { consentMode: () => mode, consentNoHook: sources as unknown as ConsentNoHookSources, now: () => 9_000 },
      inScope: true,
    }, {
      agentSessionId: () => 'engine-1', cliWaiting: () => 'permission', screenText: () => null,
      standing: () => standing, keyHookWaits: () => false, pendingCallId: () => null,
    });
    screen.liveKeyNoted('Bash', BASH_INPUT);
    return keys;
  }

  it('`main` and `all` with an episode: the call and the episode start go to the consent cycle', () => {
    const noted = { toolName: 'Bash', inputSha256: canonicalSha256(BASH_INPUT), at: 9_000, since: 4_000 };
    expect(fallback('main', EPISODE)).toEqual([noted]);
    expect(fallback('all', EPISODE)).toEqual([noted]);
  });

  it('`off`, `shadow` or no episode: nothing', () => {
    expect(fallback('off', EPISODE)).toEqual([]);
    expect(fallback('shadow', EPISODE)).toEqual([]);
    expect(fallback('main', null)).toEqual([]);
  });
});

interface StepOpts extends ModuleOpts {
  /** The permission card the driver published, before the first look. */
  readonly shown?: readonly [ActiveReq, DriverEvent];
  /** Runs inside the read before the first key, before it returns the screen (another `await` of the driver). */
  readonly onRead?: (rig: ModuleRig) => void;
  /** The read before the first key waits for this. */
  readonly gate?: Promise<void>;
  /** What the client call gives; default `sent`. */
  readonly send?: () => LiveSendResult;
  /** The screen a key that went leaves; default unchanged. */
  readonly after?: string;
  /**
   * The fresh registry read before a key; by default `waiting` with the class the module remembers (`active` without
   * one). `null` = no reader.
   */
  readonly registryRead?: ((rig: ModuleRig) => Promise<CliWaitingSignal>) | null;
  /** Engine of the pane the step is configured for; default `claude`. The module issuing the card stays on `claude`. */
  readonly engine?: HerdrEngine;
}

interface StepRig extends ModuleRig {
  readonly step: LiveStep;
  /** Keys that reached the client call. */
  readonly keys: string[];
  /** The key line of each call and the step's own lines, in order. */
  readonly lines: LiveStepEntry[];
  readonly noted: { readonly toolName: string; readonly input: unknown }[];
  /** The registry signals the step gave the driver. */
  readonly signals: CliWaitingSignal[];
  readonly id: string;
}

/** The registry read that agrees with the class the module remembers. */
const remembered = (rig: ModuleRig): Promise<CliWaitingSignal> => Promise.resolve(rig.reserve.cliWaiting === null
  ? { kind: 'active' }
  : { kind: 'waiting', dialog: rig.reserve.cliWaiting });

/** The step over the module on fake ports, after the first look issued the card. */
async function stepOn(opts: StepOpts = {}): Promise<StepRig> {
  const rig = cards({ ...opts, active: opts.shown?.[0] ?? opts.active ?? null });
  if (opts.shown !== undefined) rig.live.cardShown(...opts.shown);
  await rig.live.observe();
  const keys: string[] = [];
  const lines: LiveStepEntry[] = [];
  const noted: { toolName: string; input: unknown }[] = [];
  const signals: CliWaitingSignal[] = [];
  const read = opts.registryRead === undefined ? remembered : opts.registryRead;
  const step = new LiveStep({
    cards: rig.live, engine: opts.engine ?? 'claude', settleMs: 0,
    ...(read === null ? {} : { registryRead: () => read(rig) }),
    screenFallback: { liveKeyNoted: (toolName, input) => { noted.push({ toolName, input }); } },
  }, {
    disposed: () => false, engineSession: () => rig.world.session,
    noteRegistry: (signal) => { signals.push(signal); },
    readFresh: async () => {
      if (keys.length === 0) {
        await opts.gate;
        opts.onRead?.(rig);
      }
      return rig.world.screen;
    },
    sendLiveKey: (key, entry) => {
      keys.push(key);
      lines.push(entry);
      const result = opts.send?.() ?? 'sent';
      if (result === 'sent' && opts.after !== undefined) rig.world.screen = opts.after;
      return Promise.resolve(result);
    },
    audit: (entry) => { lines.push(entry); }, reevaluate: () => undefined, sleep: () => Promise.resolve(),
    enqueue: (run) => run(), card: () => null, cardPrint: () => undefined,
  });
  return { ...rig, step, keys, lines, noted, signals, id: rig.live.current()?.id ?? '' };
}

const REFUSED = (reason: string): DialogKeyOutcome => ({ kind: 'refused', reason } as DialogKeyOutcome);
const methods = (lines: readonly LiveStepEntry[]): string[] => lines.map((line) => line.method);

describe('live card key step: one key for the card on screen', () => {
  it('the id and rev of the card: one key, the card from the read after it, the key and step lines', async () => {
    const r = await stepOn({ after: UNKNOWN_DOWN });
    const out = await r.step.key({ id: r.id, rev: 0, key: 'down' });
    expect(out).toMatchObject({ kind: 'sent', live: { id: r.id, rev: 1, cursorLabel: 'Stop' } });
    expect(r.keys).toEqual(['down']);
    expect(methods(r.lines)).toEqual(['send_keys', 'live-key', 'live-verify']);
    expect(r.lines[0]).toMatchObject({ keys: ['down'], reqId: r.id });
    expect(r.lines[1]).toMatchObject({
      reqId: r.id, liveKey: 'down', liveRev: 0, liveResult: 'sent', cliDialog: 'dialog', engineSessionId: 'session-test',
    });
    expect(r.lines[2]).toMatchObject({ reqId: r.id, liveKey: 'down', liveOutcome: 'cursor' });
  });

  it('an arrow that moves nothing: sent, the same card', async () => {
    const r = await stepOn();
    expect(await r.step.key({ id: r.id, rev: 0, key: 'up' })).toMatchObject({ kind: 'sent', live: { id: r.id, rev: 0 } });
    expect(r.keys).toEqual(['up']);
    expect(r.lines.at(-1)).toMatchObject({ method: 'live-verify', liveOutcome: 'same' });
  });

  it('another rev, or a fresh fingerprint other than the one of the rev (an arrow too): no key', async () => {
    const r = await stepOn({ onRead: (rig) => { rig.world.screen = UNKNOWN_DOWN; } });
    expect(await r.step.key({ id: r.id, rev: 1, key: 'down' })).toEqual(REFUSED('screen-changed'));
    expect(await r.step.key({ id: r.id, rev: 0, key: 'down' })).toEqual(REFUSED('screen-changed'));
    expect(r.keys).toEqual([]);
    expect(r.lines.map((line) => [line.method, line.liveResult, line.reason])).toEqual([
      ['live-key', 'refused', 'screen-changed'], ['live-key', 'refused', 'screen-changed'],
    ]);
    // The phone gets the view the step read.
    expect(r.sent.at(-1)).toMatchObject({ id: r.id, rev: 1 });
  });

  it('the fresh screen before the key shows the prompt field with the region of the card: no key, the card ends',
    async () => {
      // The draft rows with neither rule of the field on screen: no field reads, the region is the one of the draft.
      const rows = DRAFT.split('\n').filter((line) => line.startsWith('❯') || line.startsWith('  ')).join('\n');
      expect(liveRegion(rows)?.print).toBe(liveRegion(DRAFT)?.print);
      const r = await stepOn({ screen: rows, onRead: (rig) => { rig.world.screen = DRAFT; } });
      expect(r.live.current()?.view.keys).toContain('enter');
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual(REFUSED('screen-changed'));
      expect(r.keys).toEqual([]);
      expect(r.sent.at(-1)).toBeNull();
    });

  it('a numbered draft in the prompt field whose bottom rule is off screen: no card, no key', async () => {
    const r = await stepOn({ screen: DRAFT.slice(0, DRAFT.lastIndexOf('\n')) });
    expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'not-shown' });
    expect(r.keys).toEqual([]);
    expect(r.live.current()).toBeNull();
  });

  it('no card in the session: not shown; an id the module never issued while a card stands: stale', async () => {
    const none = await stepOn({ screen: PROMPT });
    expect(await none.step.key({ id: 'lv:00000000ffff', rev: 0, key: 'escape' })).toEqual({ kind: 'not-shown' });
    const r = await stepOn();
    expect(await r.step.key({ id: 'lv:00000000ffff', rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
    expect(none.keys.concat(r.keys)).toEqual([]);
    expect(r.lines.at(-1)?.reqId, 'an id the module never issued stays out of the log').toBeUndefined();
  });

  it('a step of a Codex pane, though an occurrence stands: not shown, no key, no read', async () => {
    let reads = 0;
    const r = await stepOn({ engine: 'codex', onRead: () => { reads += 1; } });
    expect(r.id).not.toBe('');
    expect(await r.step.key({ id: r.id, rev: 0, key: 'escape' })).toEqual({ kind: 'not-shown' });
    expect(r.keys).toEqual([]);
    expect(reads).toBe(0);
    expect(r.signals).toEqual([]);
    expect(r.lines.map((line) => [line.method, line.liveResult, line.reason])).toEqual([
      ['live-key', 'refused', undefined],
    ]);
  });
});

describe('live card key step: one key per occurrence', () => {
  it('Enter again with the same id, or a late key for it once the same dialog is back: stale, no second key',
    async () => {
      const r = await stepOn();
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
      r.world.now += LIVE_REISSUE_BLOCK_MS;
      await r.live.observe();
      const next = r.live.current()?.id;
      expect(next).not.toBe(r.id);
      expect(await r.step.key({ id: r.id, rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
      expect(r.keys).toEqual(['enter']);
    });

  it('the fresh screen shows the dialog Enter or Esc decided within the re-issue block, whatever occurrence the key '
    + 'names: screen-changed, no key; past the block the next occurrence of that dialog takes it', async () => {
    const r = await stepOn();
    expect(await r.step.key({ id: r.id, rev: 0, key: 'escape' })).toEqual({ kind: 'sent', live: null });
    // No look gives an occurrence to a dialog within its block, so the clock goes past the block for one to stand on
    // the decided dialog and back into the block for the key: the step's own check of its fresh read refuses it.
    r.world.now += LIVE_REISSUE_BLOCK_MS;
    await r.live.observe();
    const standing = r.live.current()?.id ?? '';
    r.world.now -= 1;
    expect(await r.step.key({ id: standing, rev: 0, key: 'escape' })).toEqual(REFUSED('screen-changed'));
    expect(r.keys).toEqual(['escape']);
    r.world.now += 1;
    await r.live.observe();
    expect(await r.step.key({ id: r.live.current()?.id ?? '', rev: 0, key: 'escape' })).toMatchObject({ kind: 'sent' });
    expect(r.keys).toEqual(['escape', 'escape']);
  });

  it('a second key while one is in flight: in-flight', async () => {
    let open = (): void => undefined;
    const gate = new Promise<void>((resolve) => { open = resolve; });
    const r = await stepOn({ gate, after: PROMPT });
    const first = r.step.key({ id: r.id, rev: 0, key: 'enter' });
    expect(await r.step.key({ id: r.id, rev: 0, key: 'down' })).toEqual(REFUSED('in-flight'));
    open();
    expect(await first).toEqual({ kind: 'sent', live: null });
    expect(r.keys).toEqual(['enter']);
  });

  it('the engine session, the registry episode or a channel card changes during the read before the key: no key',
    async () => {
      const session = await stepOn({ onRead: (rig) => { rig.world.session = 'another-session'; } });
      expect(await session.step.key({ id: session.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
      const episode = await stepOn({ onRead: (rig) => { rig.reserve.cliEpisode = 2; } });
      expect(await episode.step.key({ id: episode.id, rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
      const channel = await stepOn({ onRead: (rig) => { rig.world.channel = true; } });
      expect(await channel.step.key({ id: channel.id, rev: 0, key: 'enter' })).toEqual(REFUSED('consent-dialog'));
      expect([...session.keys, ...episode.keys, ...channel.keys]).toEqual([]);
    });

  it('Enter on a card without it, or Enter the fresh view no longer takes (the channel mode turns unreadable, so '
    + 'class `input` counts as a consent dialog at level 1): no key', async () => {
    const noEnter = await stepOn({ cliWaiting: 'permission' });
    expect(noEnter.live.current()?.view.keys).toEqual(['escape', 'up', 'down']);
    expect(await noEnter.step.key({ id: noEnter.id, rev: 0, key: 'enter' })).toEqual(REFUSED('terminal-only'));
    const unread = await stepOn({
      level: 1, cliWaiting: 'input', consent: MAIN,
      onRead: (rig) => { rig.world.consent = { mode: null }; },
    });
    expect(unread.live.current()?.view.keys).toContain('enter');
    expect(await unread.step.key({ id: unread.id, rev: 0, key: 'enter' })).toEqual(REFUSED('terminal-only'));
    expect([...noEnter.keys, ...unread.keys]).toEqual([]);
  });

  it('the client call fails after it started: send-failed, the occurrence used, the key never goes again',
    async () => {
      const r = await stepOn({ send: () => 'failed' });
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual(REFUSED('send-failed'));
      expect(r.sent.at(-1), 'the manager drops the field of the used occurrence').toBeNull();
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
      expect(r.keys).toEqual(['enter']);
      expect(r.lines.slice(0, 2).map((line) => [line.method, line.liveResult, line.reason])).toEqual([
        ['approve', undefined, undefined], ['live-key', 'failed', 'send-failed'],
      ]);
    });

  it('herdr sending is off: send-off', async () => {
    const r = await stepOn({ send: () => 'off' });
    expect(await r.step.key({ id: r.id, rev: 0, key: 'down' })).toEqual({ kind: 'send-off' });
    expect(r.lines.at(-1)).toMatchObject({ method: 'live-key', liveResult: 'refused' });
  });
});

describe('live card key step: the side keys of a form tab', () => {
  const SIDE = ['left', 'right'];
  const refusal = (lines: readonly LiveStepEntry[]): unknown[] => lines.map((line) => [
    line.method, line.liveKey, line.liveResult, line.reason,
  ]);

  it('`left` on a card without side keys: terminal-only, no key', async () => {
    const r = await stepOn();
    expect(r.live.current()?.view.extraKeys).toBeUndefined();
    expect(await r.step.key({ id: r.id, rev: 0, key: 'left' })).toEqual(REFUSED('terminal-only'));
    expect(r.keys).toEqual([]);
    expect(refusal(r.lines)).toEqual([['live-key', 'left', 'refused', 'terminal-only']]);
  });

  it('`right` with a stale rev: screen-changed, no key', async () => {
    const r = await stepOn({ screen: FORM_TABS });
    expect(await r.step.key({ id: r.id, rev: 1, key: 'right' })).toEqual(REFUSED('screen-changed'));
    expect(r.keys).toEqual([]);
    expect(refusal(r.lines)).toEqual([['live-key', 'right', 'refused', 'screen-changed']]);
  });

  it('`right` taken: the next tab in the same occurrence at the next rev, which takes the next key', async () => {
    const r = await stepOn({ screen: FORM_TABS, after: FORM_TABS_NEXT });
    expect(await r.step.key({ id: r.id, rev: 0, key: 'right' })).toMatchObject({
      kind: 'sent', live: { id: r.id, rev: 1, cursorLabel: 'Always small', extraKeys: SIDE },
    });
    expect(r.keys).toEqual(['right']);
    expect(methods(r.lines)).toEqual(['send_keys', 'live-key', 'live-verify']);
    expect(r.lines[0]).toMatchObject({ keys: ['right'], reqId: r.id });
    expect(r.lines[1]).toMatchObject({ reqId: r.id, liveKey: 'right', liveRev: 0, liveResult: 'sent' });
    expect(await r.step.key({ id: r.id, rev: 1, key: 'left' })).toMatchObject({
      kind: 'sent', live: { id: r.id, rev: 1 },
    });
    expect(r.keys).toEqual(['right', 'left']);
  });

  it('`left` on the first tab, the screen unchanged: sent, the same card, `live-verify` `same`', async () => {
    const r = await stepOn({ screen: FORM_TABS });
    expect(await r.step.key({ id: r.id, rev: 0, key: 'left' })).toMatchObject({
      kind: 'sent', live: { id: r.id, rev: 0, extraKeys: SIDE },
    });
    expect(r.keys).toEqual(['left']);
    expect(r.lines.at(-1)).toMatchObject({ method: 'live-verify', liveKey: 'left', liveOutcome: 'same' });
  });
});

/** The next call of the same command after the desk answered the first: an identical dialog under another card. */
const NEXT_ACTIVE: ActiveReq = { ...CUT_ACTIVE, reqId: 'toolu_next', callId: 'toolu_next' };
const NEXT_EVENT: DriverEvent = {
  type: 'permission-request', reqId: 'toolu_next', toolName: 'Bash', input: BASH_INPUT,
  displayText: BASH_CALL.command, truncation: { cut: 40, footer: 1 },
};

/** A card of transcript entry `id` without the call input (the screen does not confirm it): a degraded card. */
const degraded = (id: string): readonly [ActiveReq, DriverEvent] => [
  { reqId: `${id}:d:0`, toolName: 'Bash', options: [], callId: id, bodyPrint: parseOptions(BASH)?.bodyPrint ?? '' },
  { type: 'permission-request', reqId: `${id}:d:0`, toolName: 'Bash', input: null, displayText: '' },
];

describe('live card key step: the call of the card that stands', () => {
  /** A permission at level 2 with nothing in the way of Enter but its transcript entry. */
  const ON_BASH: StepOpts = { level: 2, cliWaiting: 'permission', consent: MAIN, screen: BASH };
  /** A permission card of a transcript entry next to the live card, which takes Enter. */
  const ON_CALL: StepOpts = { ...ON_BASH, shown: [CUT_ACTIVE, CUT_EVENT] };
  /** The desk answered the first call, and the card of the next call stands over an identical screen. */
  const nextCall = (rig: ModuleRig): void => {
    rig.world.active = NEXT_ACTIVE;
    rig.live.cardShown(NEXT_ACTIVE, NEXT_EVENT);
  };

  it('the next call over an identical screen: a new occurrence, a key with the old id stale, no key', async () => {
    const r = await stepOn(ON_CALL);
    expect(r.live.current()?.view.keys).toContain('enter');
    nextCall(r);
    await r.live.observe();
    const next = r.live.current()?.id;
    expect(next).toBeDefined();
    expect(next).not.toBe(r.id);
    expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
    expect(r.keys).toEqual([]);
  });

  it('the next call comes during the read before the key: stale, no key, the phone gets the new occurrence',
    async () => {
      const r = await stepOn({ ...ON_CALL, onRead: nextCall });
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
      expect(r.keys).toEqual([]);
      expect(r.noted).toEqual([]);
      expect(r.sent.at(-1)?.id).not.toBe(r.id);
    });

  it.each([
    ['the next call', 'toolu_next'],
    ['no call', null],
  ] as const)('the transcript holds %s during the read before the key, before any card for it: stale, no key',
    async (_name, pending) => {
      const r = await stepOn({ ...ON_CALL, onRead: (rig) => { rig.world.pending = pending; } });
      expect(r.live.current()?.view.keys).toContain('enter');
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
      expect(r.keys).toEqual([]);
      expect(r.noted).toEqual([]);
    });

  it.each([
    ['the only evaluation since began while the call still waited', 'stale', (r: StepRig): void => {
      r.live.evaluated('toolu_live');
    }],
    ['an evaluation with no call waiting came before the card was shown again', 'stale', (r: StepRig): void => {
      r.live.evaluated(null);
      r.live.cardShown(CUT_ACTIVE, CUT_EVENT);
    }],
    ['an evaluation since with no call waiting kept the card', 'sent', (r: StepRig): void => {
      r.live.evaluated(null);
    }],
  ] as const)('the call ended and a dialog without digits stands, %s: Esc of the live card %s',
    async (_name, outcome, since) => {
      const r = await stepOn(ON_CALL);
      r.world.pending = null;
      r.world.screen = NO_DIGITS;
      since(r);
      await r.live.observe();
      const field = r.live.current();
      expect(field).toMatchObject({ id: r.id, rev: 1 });
      expect((await r.step.key({ id: r.id, rev: field?.rev ?? -1, key: 'escape' })).kind).toBe(outcome);
      expect(r.keys).toEqual(outcome === 'sent' ? ['escape'] : []);
    });

  it('the call ended and an evaluation since kept its card over the same dialog: Enter, with no call from that card',
    async () => {
      const r = await stepOn(ON_CALL);
      expect(r.live.current()?.view.keys).toContain('enter');
      r.world.pending = null;
      r.live.evaluated(null);
      await r.live.observe();
      expect(r.live.current()?.view.keys).toEqual(['escape', 'up', 'down', 'enter']);
      const sight = r.live.viewOf(BASH);
      expect(sight === null || sight === 'channel' ? sight : sight.call ?? null).toBeNull();
    });

  it('a Deny bound to the card of a call, the transcript holds the next call before its Esc: stale, no Esc',
    async () => {
      const r = await stepOn(ON_CALL);
      const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
      expect(binding.id).toBe(r.id);
      r.world.pending = 'toolu_next';
      expect(await r.step.denyKey(binding, r.world.screen)).toEqual(STALE);
      expect(r.live.current()?.id, 'the occurrence stays unused').toBe(r.id);
      r.step.release(binding, STALE);
    });

  it('a Deny bound to the card of a call: its Esc goes while that card stands, none once the next call stands',
    async () => {
      const same = await stepOn(ON_CALL);
      const kept = same.step.bindDeny() ?? { id: null, holds: false, decided: [] };
      expect(kept.id).toBe(same.id);
      expect(same.step.denyKey(kept, same.world.screen)).toBeNull();
      expect(same.live.current()).toBeNull();
      same.step.release(kept, APPLIED);

      const r = await stepOn(ON_CALL);
      const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
      expect(binding.id).toBe(r.id);
      nextCall(r);
      expect(await r.step.denyKey(binding, r.world.screen)).toEqual(STALE);
      expect(r.live.current()?.id, 'the occurrence stays unused').toBe(r.id);
      r.step.release(binding, STALE);
    });

  it('the next call over an identical screen, both cards without the call input: a new occurrence, the old key stale',
    async () => {
      // Level 2 with the consent channel off: Enter needs no call input.
      const r = await stepOn({ level: 2, cliWaiting: 'permission', screen: BASH, shown: degraded('toolu_live') });
      expect(r.live.current()?.view.keys).toContain('enter');
      const [active, event] = degraded('toolu_next');
      r.world.active = active;
      r.live.cardShown(active, event);
      await r.live.observe();
      expect(r.live.current()?.id).not.toBe(r.id);
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
      expect(r.keys).toEqual([]);
    });

  it('a card with a call comes for the dialog of a live card that stood without one: a new occurrence', async () => {
    const r = await stepOn(ON_BASH);
    expect(r.id).not.toBe('');
    r.world.active = CUT_ACTIVE;
    r.live.cardShown(CUT_ACTIVE, CUT_EVENT);
    await r.live.observe();
    expect(r.live.current()).toMatchObject({ rev: 0 });
    expect(r.live.current()?.id).not.toBe(r.id);
    expect(await r.step.key({ id: r.id, rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
    expect(r.keys).toEqual([]);
  });

  it('two identical dialogs with no card and nothing but `blocked` between them: one occurrence, the key goes',
    async () => {
      // The desk answered the first dialog and an identical one stands: no fact tells the two apart.
      const r = await stepOn();
      await r.live.observe();
      expect(r.live.current()?.id).toBe(r.id);
      expect(await r.step.key({ id: r.id, rev: 0, key: 'escape' })).toMatchObject({ kind: 'sent' });
      expect(r.keys).toEqual(['escape']);
    });
});

describe('live card key step: every kind of card tells its call apart', () => {
  const BASH_PRINT = parseOptions(BASH)?.bodyPrint ?? '';
  /** An MCP permission: no operation frame, so its dialog has no fingerprint. */
  const MCP = screenOf('dialog-permission-mcp.txt');
  /** The `/model` confirmation, a dialog of the closed list of signatures (CLI 2.1.319). */
  const MODEL = screenOf('kontrolny/potwierdzenie-model-haiku-2.1.319.txt');
  /** The first tab of a multi-question form. */
  const TAB = screenOf('dialog-askuserquestion-multiq-tab1-jednokrotne.txt');

  /** What the card of call `n` knows of its call. */
  type CallOf = (n: number) => Pick<ActiveReq, 'callId' | 'origin'>;
  /** The transcript entry the card was built from. */
  const entry: CallOf = (n) => {
    const id = `toolu_call${String(n)}`;
    return { callId: id, origin: { source: 'jsonl', toolUseId: id } };
  };
  /** A `PermissionRequest` hook dump with its per-call key. */
  const dump: CallOf = (n) => ({
    origin: { source: 'hook', promptId: 'prompt-1', callKey: `prompt-1-${String(n).padStart(32, '0')}` },
  });
  /** A hook dump of the question form: it carries the call's `tool_use_id`, never a per-call key. */
  const questionDump: CallOf = (n) => ({
    origin: { source: 'hook', promptId: 'prompt-1', toolUseId: `toolu_ask${String(n)}` },
  });
  /** The transcript entry the card names only in its origin, as the card of a form tab no question matches. */
  const entryOrigin: CallOf = (n) => ({ origin: { source: 'jsonl', toolUseId: `toolu_call${String(n)}` } });
  /** The screen alone. */
  const screenAlone: CallOf = () => ({ origin: { source: 'screen' } });

  /** The card the driver publishes for call `n`; two cards of the same `n` stand for the same call. */
  type Card = (n: number) => readonly [ActiveReq, DriverEvent];
  const withButtons = (call: CallOf): Card => (n) => [
    { reqId: `bash${String(n)}`, toolName: 'Bash', options: [], bodyPrint: BASH_PRINT, ...call(n) },
    {
      type: 'permission-request', reqId: `bash${String(n)}`, toolName: 'Bash', input: BASH_INPUT,
      displayText: BASH_CALL.command,
    },
  ];
  const withoutApprove = (call: CallOf): Card => (n) => [
    { reqId: `bash${String(n)}`, toolName: 'Bash', options: [], bodyPrint: BASH_PRINT, ...call(n) },
    {
      type: 'permission-request', reqId: `bash${String(n)}`, toolName: 'Bash', input: BASH_INPUT,
      displayText: BASH_CALL.command, canAllow: false,
    },
  ];
  /** A form tab on screen that no question of the call matches: a card without buttons, its input withheld. */
  const formTab = (call: CallOf): Card => (n) => [
    { reqId: `tab${String(n)}`, toolName: 'AskUserQuestion', options: [], ...call(n) },
    {
      type: 'permission-request', reqId: `tab${String(n)}`, toolName: 'AskUserQuestion', input: null,
      displayText: 'Answer in the terminal', reason: 'no-digit',
    },
  ];
  const mcpWithoutPrint = (call: CallOf): Card => (n) => [
    { reqId: `mcp${String(n)}`, toolName: 'mcp__catalog__tree', options: [], ...call(n) },
    {
      type: 'permission-request', reqId: `mcp${String(n)}`, toolName: 'mcp__catalog__tree', input: { depth: 2 },
      displayText: 'catalog — Get Project Tree Layout', truncation: { cut: 40, footer: 1 },
    },
  ];
  const screenDialog = (call: CallOf): Card => (n) => [
    { reqId: `screen${String(n)}`, toolName: 'dialog', options: [], screen: true, ...call(n) },
    { type: 'screen-dialog' },
  ];
  const knownDialog = (call: CallOf): Card => (n) => [
    { reqId: `model${String(n)}`, toolName: 'dialog:model', options: [], screen: true, ...call(n) },
    { type: 'screen-dialog', knownDialog: 'model' },
  ];
  const question = (terminalOnly: boolean) => (call: CallOf): Card => (n) => [
    { reqId: `ask${String(n)}`, toolName: 'AskUserQuestion', options: [], ...call(n) },
    {
      type: 'question-request', reqId: `ask${String(n)}`, channel: 'keys',
      questions: [{
        question: 'Which flavour?', header: 'Flavour', multiSelect: false,
        options: [{ label: 'Always vanilla', terminalOnly }, { label: 'Always cocoa', terminalOnly }],
      }],
    },
  ];

  /**
   * Under an identical screen: the live card after the card of the next call (`next`), Esc with the id of the first
   * call's live card (`old`: its outcome and the keys that reached the pane), the live card after the card of the same
   * call again (`same`), and Esc with the first id then (`again`).
   */
  interface Gives {
    readonly next: string | null;
    readonly old: readonly [string, readonly string[]];
    readonly same: string | null;
    readonly again: readonly [string, readonly string[]];
  }
  const NEW_ID: Gives = {
    next: 'lv:000000000002', old: ['stale', []], same: 'lv:000000000001', again: ['sent', ['escape']],
  };
  /** Nothing tells the two calls apart: one occurrence, and the old key goes to the dialog the card shows. */
  const ONE: Gives = {
    next: 'lv:000000000001', old: ['sent', ['escape']], same: 'lv:000000000001', again: ['sent', ['escape']],
  };
  /** No occurrence: no live card for either call. */
  const NONE: Gives = { next: null, old: ['not-shown', []], same: null, again: ['not-shown', []] };

  interface Row {
    readonly kind: string;
    readonly from: string;
    readonly card: Card;
    readonly cls: CliDialogClass;
    /** The card's own dialog; the other dialog on top is a subagent's `Bash` permission. */
    readonly own: string;
    readonly ownGives: Gives;
    readonly topGives: Gives;
  }
  // The kinds and sources that exist: a question card is never without approve, an MCP card or a screen dialog card,
  // and a screen dialog card is never built from a transcript entry. A card with key buttons and no fingerprint (a
  // question, a known dialog) proves no other dialog on top, so no live card stands next to it.
  const ROWS: readonly Row[] = [
    {
      kind: 'a permission with key buttons', from: 'a transcript entry', card: withButtons(entry), cls: 'permission',
      own: BASH, ownGives: NONE, topGives: NEW_ID,
    },
    {
      kind: 'a permission with key buttons', from: 'a hook dump', card: withButtons(dump), cls: 'permission', own: BASH,
      ownGives: NONE, topGives: NEW_ID,
    },
    {
      kind: 'a question with key buttons', from: 'a transcript entry', card: question(false)(entry), cls: 'dialog',
      own: FORM, ownGives: NONE, topGives: NONE,
    },
    {
      kind: 'a known dialog with key buttons', from: 'the screen alone', card: knownDialog(screenAlone), cls: 'dialog',
      own: MODEL, ownGives: NONE, topGives: NONE,
    },
    {
      kind: 'a permission without approve', from: 'a transcript entry', card: withoutApprove(entry), cls: 'permission',
      own: BASH, ownGives: NEW_ID, topGives: NEW_ID,
    },
    {
      kind: 'a permission without approve', from: 'a hook dump', card: withoutApprove(dump), cls: 'permission',
      own: BASH, ownGives: NEW_ID, topGives: NEW_ID,
    },
    {
      // The screen denied the dump, so the card has no buttons and comes from the screen, under the dump's call.
      kind: 'a screen dialog', from: 'a hook dump', card: screenDialog(dump), cls: 'permission', own: UNKNOWN,
      ownGives: NEW_ID, topGives: NEW_ID,
    },
    {
      kind: 'a screen dialog', from: 'the screen alone', card: screenDialog(screenAlone), cls: 'dialog', own: UNKNOWN,
      ownGives: ONE, topGives: ONE,
    },
    {
      kind: 'a terminal-only question', from: 'a transcript entry', card: question(true)(entry), cls: 'dialog',
      own: FORM, ownGives: NEW_ID, topGives: NEW_ID,
    },
    {
      kind: 'a terminal-only question', from: 'a hook dump', card: question(true)(questionDump), cls: 'dialog',
      own: FORM, ownGives: ONE, topGives: ONE,
    },
    {
      kind: 'a form tab without buttons', from: 'a transcript entry in its origin', card: formTab(entryOrigin),
      cls: 'dialog', own: TAB, ownGives: NEW_ID, topGives: NEW_ID,
    },
    {
      kind: 'MCP without a fingerprint', from: 'a transcript entry', card: mcpWithoutPrint(entry), cls: 'permission',
      own: MCP, ownGives: NEW_ID, topGives: NEW_ID,
    },
    {
      kind: 'MCP without a fingerprint', from: 'a hook dump', card: mcpWithoutPrint(dump), cls: 'permission', own: MCP,
      ownGives: NEW_ID, topGives: NEW_ID,
    },
  ];
  const CELLS = ROWS.flatMap((row) => [
    { ...row, top: 'its own dialog on screen', screen: row.own, gives: row.ownGives },
    { ...row, top: 'a subagent dialog on top', screen: SUBAGENT, gives: row.topGives },
  ]);

  /** The driver publishes the card for the dialog. */
  const publish = (rig: ModuleRig, [active, event]: readonly [ActiveReq, DriverEvent]): void => {
    rig.world.active = active;
    rig.live.cardShown(active, event);
  };
  const OLD_ESC = { id: 'lv:000000000001', rev: 0, key: 'escape' } as const;

  it.each(CELLS)('$kind, from $from, $top: the next call and the same call', async ({ card, cls, screen, gives }) => {
    const opts: StepOpts = { cliWaiting: cls, screen, shown: card(1) };
    const next = await stepOn(opts);
    publish(next, card(2));
    await next.live.observe();
    expect(next.live.current()?.id ?? null).toBe(gives.next);
    expect([(await next.step.key(OLD_ESC)).kind, next.keys]).toEqual(gives.old);
    const same = await stepOn(opts);
    publish(same, card(1));
    await same.live.observe();
    expect(same.live.current()?.id ?? null).toBe(gives.same);
    expect([(await same.step.key(OLD_ESC)).kind, same.keys]).toEqual(gives.again);
  });

  it('a card of a hook dump, the transcript holds another call during the read before the key: the key goes',
    async () => {
      // The main thread's call is the waiting one in the transcript; the card stands for a subagent's dump.
      const r = await stepOn({
        cliWaiting: 'permission', screen: BASH, shown: withoutApprove(dump)(1),
        onRead: (rig) => { rig.world.pending = 'toolu_main'; },
      });
      expect(r.id).toBe('lv:000000000001');
      expect(await r.step.key(OLD_ESC)).toMatchObject({ kind: 'sent' });
      expect(r.keys).toEqual(['escape']);
    });

  it('a card of a hook dump with its call input, no transcript entry: Enter at level 2, with no call', async () => {
    const r = await stepOn({
      level: 2, cliWaiting: 'permission', consent: MAIN, screen: BASH, shown: withoutApprove(dump)(1),
    });
    const sight = r.live.viewOf(BASH);
    expect(sight === null || sight === 'channel' ? sight : { keys: sight.view.keys, call: sight.call ?? null })
      .toEqual({ keys: ['escape', 'up', 'down', 'enter'], call: null });
  });
});

describe('live card key step: the fresh registry read before the key', () => {
  it('a read that agrees goes to the driver as a registry signal, and the key goes', async () => {
    const r = await stepOn({ after: PROMPT });
    expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(r.signals).toEqual([{ kind: 'waiting', dialog: 'dialog' }]);
    expect(r.keys).toEqual(['enter']);
  });

  it.each<[string, ((rig: ModuleRig) => Promise<CliWaitingSignal>) | null]>([
    ['no reader', null],
    ['a failed read', () => Promise.reject(new Error('registry unreadable'))],
    ['a read that knows no class of the session', () => Promise.resolve({ kind: 'unknown' })],
  ])('%s: judged with no registry class, so at level 1 Enter does not go, and no signal reaches the driver',
    async (_name, registryRead) => {
      const r = await stepOn({ registryRead, after: PROMPT });
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual(REFUSED('terminal-only'));
      expect(await r.step.key({ id: r.id, rev: 0, key: 'escape' })).toEqual({ kind: 'sent', live: null });
      expect(r.keys).toEqual(['escape']);
      expect(r.signals).toEqual([]);
      const sent = r.lines.find((line) => line.method === 'live-key' && line.liveResult === 'sent');
      expect(sent?.cliDialog).toBeUndefined();
    });

  it('another engine session by the time the read comes back: no signal to the driver, no key', async () => {
    const r = await stepOn({
      registryRead: (rig) => {
        rig.world.session = 'another-session';
        return Promise.resolve({ kind: 'waiting', dialog: 'dialog' });
      },
    });
    expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
    expect(r.signals).toEqual([]);
    expect(r.keys).toEqual([]);
  });
});

describe('live card key step: Enter on a permission', () => {
  it('the late hook noted before the key; approve with the label, live-key with the call, live-verify', async () => {
    const r = await stepOn({
      level: 2, cliWaiting: 'permission', consent: MAIN, screen: BASH, shown: [CUT_ACTIVE, CUT_EVENT], after: PROMPT,
    });
    const label = r.live.current()?.view.cursorLabel;
    expect(label).toEqual(expect.any(String));
    expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(r.noted).toEqual([{ toolName: 'Bash', input: BASH_INPUT }]);
    expect(methods(r.lines)).toEqual(['approve', 'live-key', 'live-verify']);
    expect(r.lines[0]).toMatchObject({
      keys: ['enter'], toolName: 'Bash', optionLabel: label, reqId: r.id, toolUseId: 'toolu_live',
      cliDialog: 'permission',
    });
    expect(r.lines[1]).toMatchObject({ liveResult: 'sent', toolUseId: 'toolu_live', engineSessionId: 'session-test' });
    expect(r.lines[2]).toMatchObject({ liveOutcome: 'gone' });
  });

  it('Esc or an arrow on it: no late hook note', async () => {
    const r = await stepOn({
      level: 2, cliWaiting: 'permission', consent: MAIN, screen: BASH, shown: [CUT_ACTIVE, CUT_EVENT], after: PROMPT,
    });
    expect(await r.step.key({ id: r.id, rev: 0, key: 'escape' })).toEqual({ kind: 'sent', live: null });
    expect(r.noted).toEqual([]);
    expect(r.lines[0]).toMatchObject({ method: 'send_keys', keys: ['escape'], toolUseId: 'toolu_live' });
  });
});

describe('live card key step: a bound Deny of today\'s card', () => {
  it('bound to the standing card: it uses the occurrence, and as it settles the lock goes and the field ends',
    async () => {
      const r = await stepOn();
      const binding = r.step.bindDeny();
      expect(binding).toEqual({ id: r.id, holds: true, decided: [] });
      expect(await r.step.key({ id: r.id, rev: 0, key: 'down' })).toEqual(REFUSED('in-flight'));
      expect(r.step.denyKey(binding ?? { id: null, holds: false, decided: [] }, r.world.screen)).toBeNull();
      expect(r.sent.at(-1)?.id, 'the field stays while the Esc is on its way').toBe(r.id);
      r.step.release(binding ?? { id: null, holds: false, decided: [] }, APPLIED);
      expect(r.sent.at(-1)).toBeNull();
      expect(await r.step.key({ id: r.id, rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
      expect(r.keys).toEqual([]);
    });

  it('bound to none, a card issued before its Esc: it uses that occurrence, and its field ends as it settles',
    async () => {
      const r = await stepOn({ screen: PROMPT });
      const binding = r.step.bindDeny();
      expect(binding).toEqual({ id: null, holds: false, decided: [] });
      r.world.screen = UNKNOWN;
      await r.live.observe();
      const id = r.live.current()?.id;
      expect(id).toBeDefined();
      expect(r.step.denyKey(binding ?? { id: null, holds: false, decided: [] }, r.world.screen)).toBeNull();
      expect(r.live.current()).toBeNull();
      r.step.release(binding ?? { id: null, holds: false, decided: [] }, APPLIED);
      expect(r.sent.at(-1)).toBeNull();
    });

  it('bound to the standing card, the registry episode changes before its Esc: stale, the card stays unused',
    async () => {
      const r = await stepOn();
      const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
      r.reserve.cliEpisode = 2;
      expect(await r.step.denyKey(binding, r.world.screen)).toEqual(STALE);
      expect(r.live.current()?.id).toBe(r.id);
      r.step.release(binding, STALE);
      expect(r.sent.at(-1)?.id).toBe(r.id);
    });

  it.each([
    ['the dialog the live key decided', UNKNOWN, SCREEN_CHANGED],
    ['no dialog', PROMPT, SCREEN_CHANGED],
    ['no read', null, SCREEN_CHANGED],
    ['another dialog', BASH, null],
  ] as const)('bound to none in the re-issue block that runs out before its Esc, %s on screen', async (_n, screen, out) => {
    const r = await stepOn();
    r.live.use(r.id);
    r.live.refresh(UNKNOWN);
    r.world.now += LIVE_REISSUE_BLOCK_MS - 1;
    const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
    expect(binding.decided).not.toEqual([]);
    r.world.now += 2;
    expect(r.live.recentlyUsed()).toBeNull();
    const outcome = r.step.denyKey(binding, screen);
    expect(outcome === null ? null : await outcome).toEqual(out);
  });

  it('a Deny that sent no Esc (refused before its key) leaves the card standing', async () => {
    const r = await stepOn();
    const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
    r.step.release(binding, refused('terminal-only'));
    expect(r.sent.at(-1)?.id).toBe(r.id);
    expect(r.live.current()?.id).toBe(r.id);
  });
});

describe('live card key step: a Deny whose dialog moved its cursor since the card\'s last revision', () => {
  it('its Esc goes; within the re-issue block the screen it went to gets no second Esc and no new card, a key of the '
    + 'old card none either; past the block a Deny of the dialog still standing goes', async () => {
    const r = await stepOn();
    // The cursor moved on the terminal and no look gave the card its next revision.
    r.world.screen = UNKNOWN_DOWN;
    const first = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
    expect(first.id).toBe(r.id);
    expect(r.step.denyKey(first, UNKNOWN_DOWN, true)).toBeNull();
    r.step.release(first, APPLIED);
    // The CLI has not repainted yet: the screen still shows the dialog the Esc went to, which may still stand.
    const second = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
    expect(await r.step.denyKey(second, UNKNOWN_DOWN, true)).toEqual(SCREEN_CHANGED);
    r.step.release(second, SCREEN_CHANGED);
    expect(r.live.refresh(UNKNOWN_DOWN), 'no new occurrence for the dialog the Esc went to').toBeNull();
    expect(await r.step.key({ id: r.id, rev: 1, key: 'escape' })).toEqual({ kind: 'stale' });
    expect(r.keys).toEqual([]);
    r.world.now += LIVE_REISSUE_BLOCK_MS;
    await r.live.observe();
    const later = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
    expect(later.id).not.toBeNull();
    expect(r.step.denyKey(later, UNKNOWN_DOWN, true)).toBeNull();
    r.step.release(later, APPLIED);
  });
});

describe('live card key step: a Deny bound to none within the re-issue block, the call moves on', () => {
  /** Enter of the live card went to the dialog of a call, on a screen the CLI has not repainted; then a Deny came. */
  async function denyAfterEnter(): Promise<StepRig & { readonly binding: LiveDenyBinding }> {
    const r = await stepOn({
      level: 2, cliWaiting: 'permission', consent: MAIN, screen: BASH, shown: [CUT_ACTIVE, CUT_EVENT],
    });
    expect(r.live.current()?.view.keys).toContain('enter');
    expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
    expect(binding).toMatchObject({ id: null, decided: [liveRegion(BASH)?.dialogPrint] });
    return { ...r, binding };
  }

  it('the transcript holds the next call before its Esc, the card of the answered call still stands: stale, no Esc',
    async () => {
      const r = await denyAfterEnter();
      r.world.pending = 'toolu_next';
      expect(await r.step.denyKey(r.binding, UNKNOWN)).toEqual(STALE);
    });

  it('the card of the next call stands before its Esc: stale, no Esc, and an occurrence issued since stays unused',
    async () => {
      const r = await denyAfterEnter();
      r.world.active = NEXT_ACTIVE;
      r.live.cardShown(NEXT_ACTIVE, NEXT_EVENT);
      r.live.evaluated('toolu_next');
      r.world.screen = UNKNOWN;
      await r.live.observe();
      const issued = r.live.current()?.id;
      expect(issued).toBeDefined();
      expect(await r.step.denyKey(r.binding, UNKNOWN)).toEqual(STALE);
      expect(r.live.current()?.id).toBe(issued);
    });

  it('the same call, another dialog on screen: its Esc goes', async () => {
    const r = await denyAfterEnter();
    expect(r.step.denyKey(r.binding, UNKNOWN)).toBeNull();
  });

  it('past the re-issue block a Deny over the next call gets today\'s Esc', async () => {
    const r = await denyAfterEnter();
    r.world.pending = 'toolu_next';
    r.world.now += LIVE_REISSUE_BLOCK_MS;
    const later = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
    expect(later).toMatchObject({ id: null, decided: [] });
    expect(r.step.denyKey(later, UNKNOWN)).toBeNull();
  });
});

describe('live card key step: a Deny over the prompt field', () => {
  it.each([
    ['in the field', DRAFT],
    ['in a field whose bottom rule is off screen', DRAFT.slice(0, DRAFT.lastIndexOf('\n'))],
  ])('bound to the standing card, the screen before its Esc shows a numbered draft %s: refused, no Esc',
    async (_name, screen) => {
      const r = await stepOn();
      const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
      expect(binding.id).toBe(r.id);
      expect(await r.step.denyKey(binding, screen)).toEqual(SCREEN_CHANGED);
      expect(r.live.current()?.id, 'the occurrence is not used').toBe(r.id);
      r.step.release(binding, SCREEN_CHANGED);
    });

  it.each(['enter', 'escape'] as const)(
    'bound to none within the re-issue block after a live `%s`, a numbered draft in the field now: refused, no Esc',
    async (key) => {
      const r = await stepOn({ after: DRAFT });
      expect(await r.step.key({ id: r.id, rev: 0, key })).toEqual({ kind: 'sent', live: null });
      const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
      expect(binding).toMatchObject({ id: null, decided: [expect.any(String)] });
      expect(await r.step.denyKey(binding, DRAFT)).toEqual(SCREEN_CHANGED);
    },
  );
});

describe('live card key step: a Deny whose read before the Esc failed', () => {
  it('bound to the standing card: refused, no Esc, the card unused; the next Deny whose read succeeds uses it',
    async () => {
      const r = await stepOn();
      const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
      expect(binding.id).toBe(r.id);
      expect(await r.step.denyKey(binding, null, true)).toEqual(SCREEN_CHANGED);
      expect(r.live.current()?.id, 'the occurrence is not used').toBe(r.id);
      r.step.release(binding, SCREEN_CHANGED);
      const next = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
      expect(next.id).toBe(r.id);
      expect(r.step.denyKey(next, UNKNOWN, true)).toBeNull();
      expect(r.live.current()).toBeNull();
    });

  it('bound to none: refused, no Esc; the next Deny whose read succeeds gets today\'s Esc', async () => {
    const r = await stepOn({ screen: PROMPT });
    const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
    expect(binding).toMatchObject({ id: null, decided: [] });
    expect(await r.step.denyKey(binding, null, true)).toEqual(SCREEN_CHANGED);
    expect(r.step.denyKey(binding, UNKNOWN, true)).toBeNull();
  });

  it('no read before the Esc (the pane is not blocked), bound to none: today\'s Esc', async () => {
    const r = await stepOn({ screen: PROMPT });
    const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: [] };
    expect(r.step.denyKey(binding, null, false)).toBeNull();
  });
});

describe('live card key step: an answer of today\'s card', () => {
  it('on the dialog the occurrence shows: it uses the occurrence, the field ends as the answer settles, and a live '
    + 'key for it is stale', async () => {
    const r = await stepOn();
    expect(r.step.answerKey(UNKNOWN)).toBeNull();
    expect(r.live.current()).toBeNull();
    expect(r.sent.at(-1)?.id, 'the field stays while the digit is on its way').toBe(r.id);
    expect(r.step.answerSettled(APPLIED)).toEqual(APPLIED);
    expect(r.sent.at(-1)).toBeNull();
    expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
    expect(r.keys).toEqual([]);
  });

  it('the occurrence moved to another dialog before the answer\'s key: it stays, and its key goes', async () => {
    const r = await stepOn();
    r.world.screen = BASH;
    await r.live.observe();
    const moved = r.live.current();
    expect(moved?.view.print).toBe(liveRegion(BASH)?.print);
    expect(r.step.answerKey(UNKNOWN)).toBeNull();
    r.step.answerSettled(APPLIED);
    expect(r.live.current()?.id).toBe(moved?.id);
    expect((await r.step.key({ id: moved?.id ?? '', rev: moved?.rev ?? -1, key: 'escape' })).kind).toBe('sent');
    expect(r.keys).toEqual(['escape']);
  });

  it('a read during the answer moves the used occurrence to another dialog: the new one stays as the answer settles, '
    + 'and its key goes', async () => {
    const r = await stepOn();
    expect(r.step.answerKey(UNKNOWN)).toBeNull();
    r.world.screen = OTHER;
    await r.live.observe();
    const next = r.live.current();
    expect(next?.id).toBeDefined();
    expect(next?.id).not.toBe(r.id);
    r.step.answerSettled(APPLIED);
    expect(r.live.current()?.id).toBe(next?.id);
    expect((await r.step.key({ id: next?.id ?? '', rev: 0, key: 'enter' })).kind).toBe('sent');
  });

  it('no occurrence stands: the key goes and nothing ends', async () => {
    const r = await stepOn({ screen: PROMPT });
    expect(r.live.current()).toBeNull();
    expect(r.step.answerKey(UNKNOWN)).toBeNull();
    const before = r.sent.length;
    r.step.answerSettled(APPLIED);
    expect(r.sent.length).toBe(before);
  });

  it.each(['enter', 'escape'] as const)(
    'a live `%s` went to the dialog the answer\'s screen still shows: refused, no use; past the re-issue block the '
    + 'key goes', async (key) => {
      const r = await stepOn();
      expect(await r.step.key({ id: r.id, rev: 0, key })).toEqual({ kind: 'sent', live: null });
      expect(r.step.answerKey(UNKNOWN)).toEqual(SCREEN_CHANGED);
      expect(r.step.answerKey(BASH), 'another dialog on screen is not decided by that key').toBeNull();
      r.world.now += LIVE_REISSUE_BLOCK_MS;
      expect(r.step.answerKey(UNKNOWN)).toBeNull();
    },
  );
});
