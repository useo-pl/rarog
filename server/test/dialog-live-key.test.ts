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
import { LiveStep } from '../src/drivers/herdr/live-step.ts';
import type { LiveSendResult, LiveStepEntry } from '../src/drivers/herdr/live-step.ts';
import { ScreenFallback } from '../src/drivers/herdr/screen-fallback.ts';
import { APPLIED, STALE, refused } from '../src/drivers/types.ts';
import type { DialogKeyOutcome, DriverEvent } from '../src/drivers/types.ts';
import type { ActiveReq } from '../src/herdr/dialogs/cards/build.ts';
import { canonicalSha256 } from '../src/herdr/dialogs/hook/canon.ts';
import { parseOptions } from '../src/herdr/dialogs/index.ts';
import type { ConsentEffectiveMode } from '../src/herdr/dialogs/layer1/mode.ts';
import type { ConsentScreenKey } from '../src/herdr/dialogs/layer1/screen-key.ts';
import type { LiveConsentFacts } from '../src/herdr/dialogs/live/policy.ts';
import type { HerdrEngine } from '../src/herdr/types.ts';
import { BASH, BASH_CALL, BASH_INPUT, PROMPT, UNKNOWN, UNKNOWN_DOWN } from './helpers/live-dialog-atrapy.ts';

/** The main thread's `Bash` permission for its transcript entry, its text cut by the presentation limit. */
const CUT_ACTIVE: ActiveReq = {
  reqId: 'toolu_live', toolName: 'Bash', options: [], callId: 'toolu_live',
  bodyPrint: parseOptions(BASH)?.bodyPrint ?? '',
};
const CUT_EVENT: DriverEvent = {
  type: 'permission-request', reqId: 'toolu_live', toolName: 'Bash', input: BASH_INPUT,
  displayText: BASH_CALL.command, truncation: { cut: 40, footer: 1 },
};
/** Channel mode `main`, the no-hook episode judged and nothing in the way: Enter needs only the transcript entry. */
const JUDGED: Partial<LiveConsentFacts> = {
  mode: 'main', judged: true, trace: false, hookWaits: false, hookRunning: false, foreignHook: false,
  restarting: false,
};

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
}

interface ModuleRig {
  readonly live: LiveDialogCards;
  readonly sent: (HerdrDialogLive | null)[];
  readonly world: World;
  readonly reserve: { cliWaiting: CliDialogClass | null; cliEpisode: number };
}

/**
 * The module on a fake port: a blocked pane (the driver's own poll evaluates it), no grace, ids `lv:` and a counter;
 * by default on {@link UNKNOWN} of registry class `dialog` with no card.
 */
function cards(opts: ModuleOpts = {}): ModuleRig {
  const sent: (HerdrDialogLive | null)[] = [];
  const world: World = {
    screen: opts.screen ?? UNKNOWN, active: opts.active ?? null, now: 1_000, channel: false, session: 'session-test',
    blocked: true, shielded: false, consent: opts.consent ?? {},
  };
  const reserve = { cliWaiting: opts.cliWaiting ?? 'dialog', cliEpisode: 1 };
  let issued = 0;
  const live = new LiveDialogCards({
    level: opts.level ?? 1, inScope: true, engine: 'claude', graceMs: 0, pollMs: 100,
    scheduler: { now: () => world.now, setTimeout: () => 0, clearTimeout: () => undefined },
    cliReserve: reserve, channelCard: () => world.channel, startDialog: () => null,
    newId: () => `lv:${String((issued += 1)).padStart(12, '0')}`,
    consentFacts: (toolUse) => ({
      mode: 'off', judged: false, trace: false, hookWaits: false, hookRunning: false, foreignHook: false,
      restarting: false, ...world.consent, toolUse,
    }),
  }, {
    disposed: () => false, blocked: () => world.blocked, consentDialog: () => null, evaluate: () => Promise.resolve(),
    blockedAt: () => 0, activeReq: () => world.active, engineSession: () => world.session,
    shielded: () => world.shielded, readDialog: () => Promise.resolve(world.screen),
    emit: (field) => { sent.push(field); }, audit: () => undefined,
  });
  return { live, sent, world, reserve };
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
    const { live, world } = cards({ level: 2, cliWaiting: 'permission', consent: JUDGED, screen: BASH,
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

  it('Enter that changes the dialog (a checkbox, another option): a new occurrence at once, the field returned',
    async () => {
      const { live, sent, world } = cards();
      await live.observe();
      const first = live.current()?.id ?? '';
      live.use(first);
      world.shielded = true;
      const field = live.refresh(UNKNOWN_DOWN);
      expect(field?.id).not.toBe(first);
      expect(field).toMatchObject({ rev: 0, cursorLabel: 'Stop' });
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
    enqueue: (run) => run(),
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

  it('a key the card does not take, or Enter the fresh view no longer takes (a hook waits now): no key',
    async () => {
      const escOnly = await stepOn({ cliWaiting: 'permission' });
      expect(escOnly.live.current()?.view.keys).toEqual(['escape']);
      expect(await escOnly.step.key({ id: escOnly.id, rev: 0, key: 'enter' })).toEqual(REFUSED('terminal-only'));
      expect(await escOnly.step.key({ id: escOnly.id, rev: 0, key: 'down' })).toEqual(REFUSED('terminal-only'));
      const hook = await stepOn({
        level: 2, cliWaiting: 'permission', consent: JUDGED, screen: BASH, shown: [CUT_ACTIVE, CUT_EVENT],
        onRead: (rig) => { rig.world.consent = { ...JUDGED, hookWaits: true }; },
      });
      expect(hook.live.current()?.view.keys).toContain('enter');
      expect(await hook.step.key({ id: hook.id, rev: 0, key: 'enter' })).toEqual(REFUSED('terminal-only'));
      expect([...escOnly.keys, ...hook.keys]).toEqual([]);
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
  ])('%s: judged with no registry class, so at level 1 only Esc goes, and no signal reaches the driver',
    async (_name, registryRead) => {
      const r = await stepOn({ registryRead, after: PROMPT });
      expect(await r.step.key({ id: r.id, rev: 0, key: 'enter' })).toEqual(REFUSED('terminal-only'));
      expect(await r.step.key({ id: r.id, rev: 0, key: 'down' })).toEqual(REFUSED('terminal-only'));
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
      level: 2, cliWaiting: 'permission', consent: JUDGED, screen: BASH, shown: [CUT_ACTIVE, CUT_EVENT], after: PROMPT,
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
      level: 2, cliWaiting: 'permission', consent: JUDGED, screen: BASH, shown: [CUT_ACTIVE, CUT_EVENT], after: PROMPT,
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
      expect(binding).toEqual({ id: r.id, holds: true, decided: null });
      expect(await r.step.key({ id: r.id, rev: 0, key: 'down' })).toEqual(REFUSED('in-flight'));
      expect(r.step.denyKey(binding ?? { id: null, holds: false, decided: null }, r.world.screen)).toBeNull();
      expect(r.sent.at(-1)?.id, 'the field stays while the Esc is on its way').toBe(r.id);
      r.step.release(binding ?? { id: null, holds: false, decided: null }, APPLIED);
      expect(r.sent.at(-1)).toBeNull();
      expect(await r.step.key({ id: r.id, rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
      expect(r.keys).toEqual([]);
    });

  it('bound to none, a card issued before its Esc: it uses that occurrence, and its field ends as it settles',
    async () => {
      const r = await stepOn({ screen: PROMPT });
      const binding = r.step.bindDeny();
      expect(binding).toEqual({ id: null, holds: false, decided: null });
      r.world.screen = UNKNOWN;
      await r.live.observe();
      const id = r.live.current()?.id;
      expect(id).toBeDefined();
      expect(r.step.denyKey(binding ?? { id: null, holds: false, decided: null }, r.world.screen)).toBeNull();
      expect(r.live.current()).toBeNull();
      r.step.release(binding ?? { id: null, holds: false, decided: null }, APPLIED);
      expect(r.sent.at(-1)).toBeNull();
    });

  it('bound to the standing card, the registry episode changes before its Esc: stale, the card stays unused',
    async () => {
      const r = await stepOn();
      const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: null };
      r.reserve.cliEpisode = 2;
      expect(await r.step.denyKey(binding, r.world.screen)).toEqual(STALE);
      expect(r.live.current()?.id).toBe(r.id);
      r.step.release(binding, STALE);
      expect(r.sent.at(-1)?.id).toBe(r.id);
    });

  it.each([
    ['the dialog the live key decided', UNKNOWN, STALE],
    ['no dialog', PROMPT, STALE],
    ['no read', null, STALE],
    ['another dialog', BASH, null],
  ] as const)('bound to none in the re-issue block that runs out before its Esc, %s on screen', async (_n, screen, out) => {
    const r = await stepOn();
    r.live.use(r.id);
    r.live.refresh(UNKNOWN);
    r.world.now += LIVE_REISSUE_BLOCK_MS - 1;
    const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: null };
    expect(binding.decided).not.toBeNull();
    r.world.now += 2;
    expect(r.live.recentlyUsed()).toBeNull();
    const outcome = r.step.denyKey(binding, screen);
    expect(outcome === null ? null : await outcome).toEqual(out);
  });

  it('a Deny that sent no Esc (refused before its key) leaves the card standing', async () => {
    const r = await stepOn();
    const binding = r.step.bindDeny() ?? { id: null, holds: false, decided: null };
    r.step.release(binding, refused('terminal-only'));
    expect(r.sent.at(-1)?.id).toBe(r.id);
    expect(r.live.current()?.id).toBe(r.id);
  });
});
