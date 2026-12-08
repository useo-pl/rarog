/**
 * The live dialog card through the real herdr driver (`server/src/drivers/herdr/live-dialog.ts`, `docs/dialogs.md`,
 * "Live dialog card"): which waiting pane gets the field `herdrDialogLive` next to today's card, when a new occurrence
 * starts, when the field goes out again, and the `live-card` audit line. The view and the key rule are
 * `dialog-live.test.ts`; the manager side is `dialog-live-manager.test.ts`. The driver runs on a driven clock.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { herdrDialogLiveSchema } from '@rarog/shared';
import type { CliDialogClass, HerdrDialogLive } from '@rarog/shared';
import { LiveDialogCards } from '../src/drivers/herdr/live-dialog.ts';
import type { LiveCardFields } from '../src/drivers/herdr/live-dialog.ts';
import type { DriverEvent } from '../src/drivers/types.ts';
import type { ActiveReq } from '../src/herdr/dialogs/cards/build.ts';
import { parseOptions } from '../src/herdr/dialogs/index.ts';
import { STABILITY_GAP_MS } from '../src/herdr/dialogs/layer2/stability.ts';
import type { LiveConsentFacts } from '../src/herdr/dialogs/live/policy.ts';
import {
  FIXTURES, drivenClock, makeDriver, reads, useDriverSandbox, userLine, waitFor,
} from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import {
  BASH, BASH_CALL, BASH_INPUT, IMPORTS, IMPORTS_TITLE, PAUSE, POLL_MS, SETTLE_MS, UNKNOWN, UNKNOWN_DOWN, WAITING_DIALOG,
  WAITING_PERMISSION, fieldOf, liveEvents, screenOf, startPane, waitingOn,
} from './helpers/live-dialog-atrapy.ts';
import type { Pane, PaneOpts } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

/** An `Edit` permission whose header is above the pane edge: the card has no buttons (`mismatch`). */
const CUT_EDIT = screenOf('refusals/zgoda-edit-uciety-naglowek-63x28.txt');
const EDIT_INPUT = { file_path: '/Users/u/Projects/atlas/config/claude-settings/settings.json', old_string: 'a',
  new_string: 'b' };
/** The same dialog while the `⏺` line above it blinks. */
const UNKNOWN_BLINK = UNKNOWN.replace('⏺ Working on it.', '  Working on it.');
/** "Switch model?" under the status rule: two numbered options, a layer 2 card. */
const MODEL = screenOf('kontrolny/potwierdzenie-model-haiku-2.1.319.txt');
/** "Exit plan mode?" without a plan (CLI 2.1.293): herdr reports `working` over it, the registry `waiting`. */
const EXIT_PLAN = readFileSync(join(FIXTURES, 'measured', 'exitplanmode-bez-planu-2.1.293.txt'), 'utf8');
/** A subagent's `Bash` permission (CLI 2.1.302). */
const SUBAGENT = screenOf('dialog-bash-subagent-naglowek-2.1.302.txt');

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

  it('"Exit plan mode?" held by the registry alone (herdr `working`): the field', async () => {
    const { fx } = await waitingOn(EXIT_PLAN, {
      status: 'working', registry: WAITING_PERMISSION, deps: { consentMode: () => 'main' },
    });
    expect(fieldOf(fx)?.text).toContain('Exit plan mode?');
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
  const PROMPT = `${'─'.repeat(40)}\n❯ \n${'─'.repeat(40)}\n`;

  /** An idle pane on a driven clock, whose supervisor reports "Teach auto mode"; no status event follows. */
  async function teaching(level: 0 | 1): Promise<Pane> {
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
    expect(first).toMatchObject({ rev: 0, keys: ['escape'] });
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

  it('an unknown start dialog: the field with the consent guards, Esc only at level 1', async () => {
    const { fx } = await startPane(UNKNOWN_START, { startDialog: { id: null, title: 'Continue with the new setup?' } });
    const field = fieldOf(fx);
    expect(field).toMatchObject({ rev: 0, cursorLabel: null, keys: ['escape'] });
    expect(field?.text).toContain('Continue with the new setup?');
    expect(liveLines(fx).map((line) => [line.liveWhy, line.cliDialog])).toEqual([['level', 'permission']]);
  });
});

/** Consent channel facts without a standing no-hook episode, as `ScreenFallback.liveFacts` gives them. */
const NO_EPISODE = { judged: false, trace: null, hookRunning: null, foreignHook: null } as const;

interface ModuleOpts {
  readonly level?: 1 | 2;
  readonly cliWaiting?: CliDialogClass;
  /** Consent channel facts over the defaults: mode `off`, nothing in the way. */
  readonly consent?: Partial<LiveConsentFacts>;
  readonly screen?: string;
  readonly active?: ActiveReq | null;
}

interface ModuleRig {
  readonly live: LiveDialogCards;
  readonly sent: (HerdrDialogLive | null)[];
  readonly lines: LiveCardFields[];
  /** What the fake port shows now: the screen each read returns and the card the driver holds. */
  readonly world: { screen: string; active: ActiveReq | null };
}

/**
 * The module on a fake port: a blocked pane (the driver's own poll evaluates it), no grace; by default on
 * {@link UNKNOWN} of registry class `dialog` with no card.
 */
function cards(opts: ModuleOpts = {}): ModuleRig {
  const sent: (HerdrDialogLive | null)[] = [];
  const lines: LiveCardFields[] = [];
  const world = { screen: opts.screen ?? UNKNOWN, active: opts.active ?? null };
  const live = new LiveDialogCards({
    level: opts.level ?? 1, inScope: true, engine: 'claude', graceMs: 0, pollMs: POLL_MS,
    scheduler: { now: () => 1_000, setTimeout: () => 0, clearTimeout: () => undefined },
    cliReserve: { cliWaiting: opts.cliWaiting ?? 'dialog', cliEpisode: 1 },
    channelCard: () => false, startDialog: () => null, newId: () => 'lv:0123456789ab',
    consentFacts: (toolUse, episode) => ({
      mode: 'off', judged: false, trace: false, hookWaits: false, hookRunning: false, foreignHook: false,
      restarting: false, ...opts.consent, ...(episode ? {} : NO_EPISODE), toolUse,
    }),
  }, {
    disposed: () => false, blocked: () => true, consentDialog: () => null, evaluate: () => Promise.resolve(),
    blockedAt: () => 0, activeReq: () => world.active, engineSession: () => 'session-test', shielded: () => false,
    readDialog: () => Promise.resolve(world.screen),
    emit: (field) => { sent.push(field); }, audit: (fields) => { lines.push(fields); },
  });
  return { live, sent, lines, world };
}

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
  /** Channel mode `main`, the no-hook episode judged and nothing in the way: Enter needs only the transcript entry. */
  const JUDGED: Partial<LiveConsentFacts> = {
    mode: 'main', judged: true, trace: false, hookWaits: false, hookRunning: false, foreignHook: false,
    restarting: false,
  };
  /** The main thread's `Bash` permission for its transcript entry, its text cut by the presentation limit. */
  const CUT_ACTIVE: ActiveReq = {
    reqId: 'toolu_live', toolName: 'Bash', options: [], callId: 'toolu_live',
    bodyPrint: parseOptions(BASH)?.bodyPrint ?? '',
  };
  const CUT_EVENT: DriverEvent = {
    type: 'permission-request', reqId: 'toolu_live', toolName: 'Bash', input: BASH_INPUT,
    displayText: BASH_CALL.command, truncation: { cut: 40, footer: 1 },
  };

  it('a subagent dialog on top within the block: the card\'s transcript entry and episode do not give it Enter',
    async () => {
      expect(CUT_ACTIVE.bodyPrint).not.toBe('');
      const { live, sent, lines, world } = cards({
        level: 2, cliWaiting: 'permission', consent: JUDGED, screen: BASH, active: CUT_ACTIVE,
      });
      live.cardShown(CUT_ACTIVE, CUT_EVENT);
      await live.observe();
      // The card's own dialog: its transcript entry and its judged episode take Enter.
      expect(sent.at(-1)?.keys).toContain('enter');
      expect(lines.at(-1)?.liveShape).toBe('degraded');
      // The subagent's dialog comes up without its own entry and without leaving the block; the card stays.
      world.screen = SUBAGENT;
      await live.observe();
      const field = sent.at(-1);
      expect(field?.text).toContain('Do you want to proceed?');
      expect(field?.keys).not.toContain('enter');
      expect(field).toMatchObject({ rev: 1, cursorLabel: null, refuse: 'consent-dialog' });
      expect(lines.at(-1)).toMatchObject({ liveShape: 'no-card', liveWhy: 'unjudged' });
    });

  /** An MCP permission: no operation frame, so its dialog has no fingerprint. */
  const MCP = screenOf('dialog-permission-mcp.txt');
  const MCP_ACTIVE: ActiveReq = {
    reqId: 'toolu_mcp', toolName: 'mcp__catalog__tree', options: [], callId: 'toolu_mcp',
  };
  const MCP_EVENT: DriverEvent = {
    type: 'permission-request', reqId: 'toolu_mcp', toolName: 'mcp__catalog__tree', input: { depth: 2 },
    displayText: 'catalog — Get Project Tree Layout', truncation: { cut: 40, footer: 1 },
  };

  it('a card for a dialog without a fingerprint: its transcript entry and episode give Enter to no dialog',
    async () => {
      expect(parseOptions(MCP)?.bodyPrint ?? null).toBeNull();
      const { live, sent, lines, world } = cards({
        level: 2, cliWaiting: 'permission', consent: JUDGED, screen: MCP, active: MCP_ACTIVE,
      });
      live.cardShown(MCP_ACTIVE, MCP_EVENT);
      await live.observe();
      expect(sent.at(-1)?.text).toContain('catalog');
      // The subagent's dialog comes up without its own entry and without leaving the block; the card stays.
      world.screen = SUBAGENT;
      await live.observe();
      expect(sent.at(-1)?.text).toContain('Do you want to proceed?');
      expect(sent.at(-1)?.keys).not.toContain('enter');
      expect(sent.at(-1)).toMatchObject({ cursorLabel: null, refuse: 'consent-dialog' });
      // Back on the card's own dialog the screen still cannot prove it is the card's: no Enter there either.
      world.screen = MCP;
      await live.observe();
      expect(sent.at(-1)?.text).toContain('catalog');
      expect(sent.at(-1)?.keys).not.toContain('enter');
      expect(lines.map((line) => line.liveShape)).toEqual(['degraded']);
    });
});
