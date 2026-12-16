/**
 * Shared rig of the live dialog card tests (`docs/dialogs.md`, "Live dialog card"): the screens they stand on and a
 * waiting pane of the real herdr driver on a driven clock, with the field the manager would hold folded from the
 * driver events.
 */
import { readFileSync } from 'node:fs';
import { appendFile } from 'node:fs/promises';
import { join } from 'node:path';
import { expect } from 'vitest';
import type { CliDialogClass, DialogKeyBody, HerdrDialogLive, KnownDialogId } from '@rarog/shared';
import type { CliWaitingSignal } from '../../src/cli-version.ts';
import type { HerdrDriverDeps } from '../../src/drivers/herdr-driver.ts';
import { LiveDialogCards } from '../../src/drivers/herdr/live-dialog.ts';
import type { LiveCardFields } from '../../src/drivers/herdr/live-dialog.ts';
import type { LiveNoneFields } from '../../src/drivers/herdr/live-episode.ts';
import type { LiveChannelRead } from '../../src/drivers/herdr/live-standing.ts';
import type { DialogKeyOutcome, DriverEvent } from '../../src/drivers/types.ts';
import type { ActiveReq } from '../../src/herdr/dialogs/cards/build.ts';
import type { LiveScreenWhy } from '../../src/herdr/dialogs/live/model.ts';
import type { LiveConsentFacts } from '../../src/herdr/dialogs/live/policy.ts';
import type { HerdrStartPhase } from '../../src/herdr/types.ts';
import { PendingInteractions } from '../../src/permissions.ts';
import type { ResolveResult } from '../../src/permissions.ts';
import { Session } from '../../src/sessions/session.ts';
import { decideHerdrDialog } from '../../src/sessions/session-dialog.ts';
import { FIXTURES, drivenClock, makeDriver, toolUseLine, userLine, waitFor } from './herdr-driver-atrapy.ts';
import type { Fixture } from './herdr-driver-atrapy.ts';

const MARK = '\n--- ekran ---\n';

/** The screen of a capture: the part under its header mark, or the whole file without one. */
export function screenOf(name: string): string {
  const raw = readFileSync(join(FIXTURES, name), 'utf8');
  const at = raw.indexOf(MARK);
  return at < 0 ? raw : raw.slice(at + MARK.length);
}

/** A dialog with digits no signature knows and no transcript entry: a screen card without buttons. */
export const UNKNOWN = [
  '⏺ Working on it.', '', '─'.repeat(80), '  New workspace setup', '',
  '  Claude Code will prepare this folder for a new workspace.', '',
  '  ❯ 1. Continue', '    2. Stop', '', '  Enter to confirm · Esc to cancel',
].join('\n');
/** The same dialog with the cursor on the second option. */
export const UNKNOWN_DOWN = UNKNOWN.replace('  ❯ 1. Continue', '    1. Continue').replace('    2. Stop', '  ❯ 2. Stop');
/** Another dialog no signature knows, of the same shape as {@link UNKNOWN}: another region fingerprint. */
export const OTHER = UNKNOWN.replace('New workspace setup', 'Cache cleanup')
  .replace('prepare this folder for a new workspace', 'clear the cache of this folder');
/** The prompt field after the dialog closed. */
export const PROMPT = `${'─'.repeat(40)}\n❯ \n${'─'.repeat(40)}\n`;
/** A reply above the prompt field, and the field with `field` typed into it (the `❯` line first) between its rules. */
export const promptWith = (...field: string[]): string => (
  ['⏺ Done.', '', '─'.repeat(60), ...field, '─'.repeat(60)].join('\n')
);
/** A numbered draft in the prompt field: its lines read like the options of a dialog without a key footer. */
export const DRAFT = promptWith('❯ 1. Yes', '  2. No');

/** A `Bash` permission of the main thread (CLI 2.1.302) and the call input of its transcript entry. */
export const BASH = screenOf('dialog-bash-opis-telefon-2.1.302.txt');
export const BASH_CALL = JSON.parse(
  readFileSync(join(FIXTURES, 'dialog-bash-opis-telefon-2.1.302.command.json'), 'utf8'),
) as { command: string; description: string };
export const BASH_INPUT = { command: BASH_CALL.command, description: BASH_CALL.description };
/** An `Edit` permission whose header is above the pane edge: its card has no buttons and no call input (`mismatch`). */
export const CUT_EDIT = screenOf('refusals/zgoda-edit-uciety-naglowek-63x28.txt');
export const EDIT_INPUT = {
  file_path: '/Users/u/Projects/atlas/config/claude-settings/settings.json', old_string: 'a', new_string: 'b',
};
/** A subagent's `Bash` permission (CLI 2.1.302) and its command: another dialog on top of a main-thread one. */
export const SUBAGENT = screenOf('dialog-bash-subagent-naglowek-2.1.302.txt');
export const SUBAGENT_INPUT = {
  command: (JSON.parse(
    readFileSync(join(FIXTURES, 'dialog-bash-subagent-naglowek-2.1.302.command.json'), 'utf8'),
  ) as { command: string }).command,
};
/** An `Edit` permission whose options carry no digits (`❯ No` over `Yes`, CLI 2.1.330): no card parses its options. */
export const NO_DIGITS = screenOf('kontrolny/zgoda-bez-hooka-claude-md-auto-2.1.330.txt');
/** "Session paused": a dialog of the terminal list, its card has only options answered in the terminal. */
export const PAUSE = screenOf('kontrolny/pauza-2.1.322.txt');
/** The labels of {@link FORM}: each keeps a choice for later, so each is answered in the terminal only. */
const FORM_LABELS = [['Wanilia', 'Always vanilla'], ['Czekolada', 'Always cocoa'], ['Truskawka', 'Always mint']] as const;
/** The one-question form of {@link FORM}, with its free-text row ("Type something else") or without it. */
function formScreen(textRow: boolean): string {
  const rows = screenOf('measured/pytanie-jednokrotne-2.1.341.txt').split('\n')
    .filter((row) => textRow || !row.includes('Type something else'));
  const block = rows.slice(rows.findLastIndex((row) => row.startsWith('───'))).join('\n')
    .replace('Smak lodow', 'Flavour').replace('Jaki smak lodow?', 'Which flavour?');
  return FORM_LABELS.reduce((screen, [from, to]) => screen.replaceAll(from, to), block);
}
/**
 * A one-question form in the `Ask` look (CLI 2.1.341) from its top rule down, with English text whose every option
 * keeps a choice for later and without the free-text row, so the card has no button; and the call input of its
 * transcript entry.
 */
export const FORM = formScreen(false);
/**
 * {@link FORM} with the free-text row of its capture: a card answered by a key carries that row, but the phone takes
 * free text only through the hook, so the card still has no button.
 */
export const FORM_TEXT_ROW = formScreen(true);
export const FORM_INPUT = {
  questions: [{
    question: 'Which flavour?', header: 'Flavour', multiSelect: false,
    options: FORM_LABELS.map(([, label]) => ({ label, description: label })),
  }],
};
/**
 * The first tab of a several-question form in the `Ask` look (CLI 2.1.341) from its top rule down, in English and,
 * as {@link FORM}, with options that each keep a choice for later and without the free-text row, so the card has no
 * button: its key footer switches the tabs with `←/→ to switch`, so its live card takes the side keys.
 */
export const FORM_TABS = ((): string => {
  const rows = screenOf('measured/wielopytaniowy-jednokrotne-2.1.341.txt').split('\n')
    .filter((row) => !row.includes('Type something else'));
  const block = rows.slice(rows.findLastIndex((row) => row.startsWith('───'))).join('\n')
    .replace('Jaki smak lodow?', 'Which flavor?').replace('Smak lodow', 'Flavor').replace('Kubek', 'Cup')
    .replace('Dodatek', 'Topping');
  return FORM_LABELS.reduce((screen, [from, to]) => screen.replaceAll(from, to), block);
})();
/** The second tab of {@link FORM_TABS} under the same tab bar: another question and its options. */
export const FORM_TABS_NEXT = FORM_TABS.replace('Which flavor?', 'Which cup?')
  .replaceAll('Always vanilla', 'Always small').replaceAll('Always cocoa', 'Always large')
  .replaceAll('Always mint', 'Always tall');
/** The external imports start dialog (CLI 2.1.332), the cursor on its declining option. */
export const IMPORTS = readFileSync(join(FIXTURES, 'kontrolny', 'importy-zewnetrzne-2.1.332.txt'), 'utf8');
/** The dialog title, read from the capture (the file name in it is the CLI's text). */
export const IMPORTS_TITLE = /Allow external \S+ file imports\?/u.exec(IMPORTS)?.[0] ?? '';

export const WAITING_DIALOG: CliWaitingSignal = { kind: 'waiting', dialog: 'dialog' };
export const WAITING_PERMISSION: CliWaitingSignal = { kind: 'waiting', dialog: 'permission' };
/** The driver's own poll of a blocked pane. */
export const POLL_MS = 100;
/** Clock time that covers the grace, the evaluation and one poll. */
export const SETTLE_MS = POLL_MS * 3;

export interface Pane {
  readonly fx: Fixture;
  readonly advance: (ms: number) => Promise<void>;
}

export interface PaneOpts {
  readonly level?: 0 | 1 | 2;
  readonly registry?: CliWaitingSignal;
  /** A transcript entry that stands for the dialog: `tool_use` of this tool with this input. */
  readonly entry?: { readonly name: string; readonly input: unknown };
  /** Transcript lines written in place of {@link entry}: one message with several `tool_use` blocks, say. */
  readonly lines?: string;
  readonly status?: 'blocked' | 'working' | 'done';
  readonly deps?: Partial<HerdrDriverDeps>;
}

/** The `tool_use` id of the transcript entry {@link waitingOn} writes. */
export const ENTRY_ID = 'toolu_live';

/** A pane showing `screen`, blocked (or held by the registry), on a driven clock, after the evaluation settled. */
export async function waitingOn(screen: string, opts: PaneOpts = {}): Promise<Pane> {
  const clock = drivenClock();
  const fx = await makeDriver({
    transcript: userLine('work'),
    deps: {
      dialogLive: opts.level ?? 1, scheduler: clock.scheduler, screenCacheMs: 0, blockedPollMs: POLL_MS,
      sessionId: 'session-test', ...opts.deps,
    },
  });
  await waitFor(() => fx.events.some((e) => e.type === 'history'), 'history');
  const lines = opts.lines
    ?? (opts.entry === undefined ? undefined : toolUseLine(ENTRY_ID, opts.entry.name, opts.entry.input));
  if (lines !== undefined) {
    await appendFile(fx.transcript, lines);
    await waitFor(() => fx.driver.agentSessionId !== '', 'transcript');
    await new Promise((resolve) => { setTimeout(resolve, 30); });
  }
  fx.client.screenText = screen;
  if (opts.registry !== undefined) fx.driver.noteCliWaiting?.(opts.registry);
  const status = opts.status ?? 'blocked';
  if (status === 'blocked') fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 8, title: '' });
  else fx.emit({ type: 'status', status, stateChangeSeq: 8, title: '' });
  await clock.advance(SETTLE_MS);
  return { fx, advance: clock.advance };
}

/** The manager's side of today's cards of one pane: decisions and answers by card id, as the routes resolve them. */
export interface Ledger {
  /** A decision on the permission card `permId` (`POST …/permissions/:permId`). */
  decide(permId: string, decision: 'allow' | 'deny'): Promise<ResolveResult>;
  /** An answer to the question card `qId` (`POST …/answers/:qId`). */
  answer(qId: string, answers: string[][]): Promise<ResolveResult>;
  /**
   * A decision on the dialog addressed by the session (`POST …/permission` with the session id), through
   * `decideHerdrDialog`: `allow` throws while the session holds no recognised dialog.
   */
  decideDialog(decision: 'allow' | 'deny'): Promise<ResolveResult>;
  /** The recognised dialog the session holds now (`SessionSummary.herdrDialog`): the phone shows its button. */
  dialog(): KnownDialogId | undefined;
}

/**
 * The pending entries of the pane's cards in `PendingInteractions`, kept as the manager keeps them: each permission and
 * question card the driver showed registers under its card id with the driver as its responder, and a cleared card
 * expires the entries of the session. The recognised dialog of the session follows the same events: a card of the
 * screen sets it, a cleared card and any state but `blocked` clear it. The events are taken in order before each call,
 * so a card cleared during a decision counts from the next call on. `refused` keeps an entry, `stale` expires it for
 * good.
 */
export function ledgerOf(fx: Fixture): Ledger {
  const pending = new PendingInteractions();
  const session = fx.deps.sessionId ?? 'session-test';
  const at = new Date(0).toISOString();
  const card = new Session({
    id: session, cwd: fx.cwd, title: 'atlas', state: 'waiting-permission', stateSince: at, createdAt: at,
    lastActivityAt: at,
  });
  card.driver = fx.driver;
  let seen = 0;
  const sync = (): void => {
    for (const event of fx.events.slice(seen)) {
      if (event.type === 'permission-request') {
        pending.addPermission({
          permId: event.reqId, sessionId: session, toolName: event.toolName, displayText: event.displayText,
          risk: 'normal', cwd: fx.cwd, createdAt: at,
        }, (decision, message) => fx.driver.respondPermission(event.reqId, decision, message));
      } else if (event.type === 'question-request') {
        pending.addQuestion({
          qId: event.reqId, sessionId: session, questions: event.questions, createdAt: at,
        }, (answers, notes) => fx.driver.answerQuestion(event.reqId, answers, notes));
      } else if (event.type === 'screen-dialog') {
        card.herdrDialog = event.knownDialog;
      } else if (event.type === 'permission-cleared') {
        pending.expireSession(session, false);
        card.herdrDialog = undefined;
      } else if (event.type === 'agent-state' && event.state !== 'blocked') {
        card.herdrDialog = undefined;
      }
    }
    seen = fx.events.length;
  };
  return {
    decide: (permId, decision) => {
      sync();
      return pending.resolvePermission(session, permId, decision);
    },
    answer: (qId, answers) => {
      sync();
      return pending.resolveQuestion(session, qId, answers);
    },
    decideDialog: (decision) => {
      sync();
      return decideHerdrDialog(card, decision, {
        assertHerdrWritable: () => undefined, emitSessionChanged: () => undefined,
      });
    },
    dialog: () => {
      sync();
      return card.herdrDialog;
    },
  };
}

/** The fake client shows `after[key]` once a key went: the next screen of the test. */
export function paints(fx: Fixture, after: Readonly<Record<string, string>>): void {
  const paint = (key: string): void => {
    const next = after[key];
    if (next !== undefined) fx.client.screenText = next;
  };
  fx.client.sendDialogKey = (paneId, key) => {
    fx.client.calls.push({ method: 'dialog_key', paneId, keys: [key] });
    paint(key);
    return Promise.resolve();
  };
  fx.client.sendKeys = (paneId, keys) => {
    fx.client.calls.push({ method: 'send_keys', paneId, keys });
    for (const key of keys) paint(key);
    return Promise.resolve();
  };
}

/**
 * Holds the next screen read until `step` settles, then reads: another `await` of the driver before the step's key, in
 * which the driver takes what `step` brings (a transcript line the follower reads on real timers, say).
 */
export function holdNextRead(fx: Fixture, step: () => Promise<void>): void {
  const read = fx.client.readScreen.bind(fx.client);
  let armed = true;
  fx.client.readScreen = async (...args) => {
    if (armed) {
      armed = false;
      await step();
    }
    return read(...args);
  };
}

/** The next Esc's client call fails after it started: the key may have reached the pane. */
export function failNextEscape(fx: Fixture): void {
  const { client } = fx;
  const send = client.sendKeys;
  client.sendKeys = (paneId, sent) => {
    if (!sent.includes('escape')) return send(paneId, sent);
    client.sendKeys = send;
    client.calls.push({ method: 'send_keys', paneId, keys: sent });
    return Promise.reject(new Error('socket closed'));
  };
}

/** The dialog left the pane: herdr reports it idle, and the driver takes the status. */
export async function leavesBlock(pane: Pane): Promise<void> {
  pane.fx.emit({ type: 'status', status: 'idle', stateChangeSeq: 9, title: '' });
  await pane.advance(SETTLE_MS);
}

export type LiveEvent = Extract<DriverEvent, { type: 'dialog-live' }>;

export const liveEvents = (fx: Fixture): LiveEvent[] =>
  fx.events.filter((e): e is LiveEvent => e.type === 'dialog-live');

/**
 * The field the manager holds now: the `dialog-live` events folded under the manager's rules, so a field the driver
 * believes stands but the manager has dropped shows here as missing. A state other than `blocked` clears the field,
 * and a field that comes while the pane is not blocked does not stand (`sessions/live-dialog.ts`).
 */
export function fieldOf(fx: Fixture): HerdrDialogLive | undefined {
  let blocked = false;
  let field: HerdrDialogLive | undefined;
  for (const event of fx.events) {
    if (event.type === 'agent-state') {
      blocked = event.state === 'blocked';
      if (!blocked) field = undefined;
    } else if (event.type === 'dialog-live' && (event.live === undefined || blocked)) {
      field = event.live;
    }
  }
  return field;
}

export interface ModuleOpts {
  readonly level?: 1 | 2;
  readonly cliWaiting?: CliDialogClass;
  /** The effective consent channel mode; `off` by default. */
  readonly mode?: LiveConsentFacts['mode'];
  readonly screen?: string;
  readonly active?: ActiveReq | null;
  /** How long after the block began the module waits; `0` by default. */
  readonly graceMs?: number;
}

/** What the fake port shows now; a test changes it between looks. */
export interface ModuleWorld {
  /** The screen each read returns; `null` = the read fails. */
  screen: string | null;
  /** The card the driver holds. */
  active: ActiveReq | null;
  /** The driver clock, in milliseconds. */
  now: number;
  /** Driver clock when the block began. */
  blockedAt: number;
  blocked: boolean;
  /** A consent channel card stands for the session. */
  channel: boolean;
  /** The cards of a consent channel read; `null` = no read, only {@link channel}. */
  channelRead: LiveChannelRead | null;
  /** The window right after an own answer. */
  shielded: boolean;
  /** Engine session of the pane. */
  session: string;
  /** Runs inside each read, before it returns: a fact that changes while the module reads. */
  duringRead: (() => void) | null;
  /** The driver's screen cache is fresh and holds {@link screen}; `false` = the cache has expired. */
  cacheFresh: boolean;
}

export interface ModuleRig {
  readonly live: LiveDialogCards;
  readonly sent: (HerdrDialogLive | null)[];
  readonly lines: LiveCardFields[];
  /** The `live-none` lines. */
  readonly nones: LiveNoneFields[];
  readonly world: ModuleWorld;
  /** The registry fallback the module reads: class and episode. */
  readonly reserve: { cliWaiting: CliDialogClass | null; cliEpisode: number };
}

/**
 * The live card module on a fake port: a blocked pane (the driver's own poll evaluates it), no grace; by default on
 * {@link UNKNOWN} of registry class `dialog` with no card. Episodes get the keys `le:000000000001`, `le:000000000002`…
 */
export function cards(opts: ModuleOpts = {}): ModuleRig {
  const sent: (HerdrDialogLive | null)[] = [];
  const lines: LiveCardFields[] = [];
  const nones: LiveNoneFields[] = [];
  const world: ModuleWorld = {
    screen: opts.screen ?? UNKNOWN, active: opts.active ?? null, now: 1_000, blockedAt: 0, blocked: true,
    channel: false, channelRead: null, shielded: false, session: 'session-test', duringRead: null, cacheFresh: true,
  };
  const reserve = { cliWaiting: opts.cliWaiting ?? 'dialog', cliEpisode: 1 };
  let episodes = 0;
  const live = new LiveDialogCards({
    level: opts.level ?? 1, inScope: true, engine: 'claude', graceMs: opts.graceMs ?? 0, pollMs: POLL_MS,
    scheduler: { now: () => world.now, setTimeout: () => 0, clearTimeout: () => undefined },
    cliReserve: reserve,
    channel: () => (world.channelRead === null
      ? { read: false, holds: world.channel }
      : { read: true, ...world.channelRead }),
    startDialog: () => null, newId: () => 'lv:0123456789ab',
    newEpisodeId: () => `le:${String(++episodes).padStart(12, '0')}`,
    consentMode: () => (opts.mode === undefined ? 'off' : opts.mode),
  }, {
    disposed: () => false, blocked: () => world.blocked, consentDialog: () => null, evaluate: () => Promise.resolve(),
    blockedAt: () => world.blockedAt, activeReq: () => world.active, engineSession: () => world.session,
    shielded: () => world.shielded,
    readDialog: () => {
      world.duringRead?.();
      return Promise.resolve(world.screen);
    },
    screenCache: () => (world.cacheFresh ? world.screen : null),
    emit: (field) => { sent.push(field); },
    audit: (line) => {
      if (line.method === 'live-card') lines.push(line);
      else nones.push(line);
    },
    pendingCallId: () => world.active?.callId ?? null,
  });
  return { live, sent, lines, nones, world, reserve };
}

/** A question form in notes editing: a key would type into the note. */
export const NOTES = screenOf('dialog-askuserquestion-notes.txt');

/** A screen for each reason a screen gives no live card (`LIVE_SCREEN_WHYS`). */
export const SCREEN_WHY_CASES: readonly (readonly [LiveScreenWhy, string])[] = [
  ['empty', '\n   \n'],
  ['no-options', ' Thinking about the next step\n Still thinking'],
  // Options without digits whose only key line stands further right than the labels: a hint, not the footer.
  ['footer-as-hint', ' Pick one\n ❯ Alpha\n   Beta\n\n        Esc to cancel'],
  // Numbered options without a footer, and the last line is neither an option nor under the labels.
  ['tail-not-option', ' Do you want to proceed?\n ❯ 1. Yes\n   2. No\n Something else'],
  ['prompt-field', DRAFT],
  ['notes-editing', NOTES],
];

/**
 * A pane Rarog launched, blocked on `screen` in its start phase (the launcher ends its wait as `blocked` with a start
 * dialog), on a driven clock, after the evaluation settled.
 */
export async function startPane(
  screen: string, phase: HerdrStartPhase, deps: Partial<HerdrDriverDeps> = {},
): Promise<Pane> {
  const clock = drivenClock();
  const fx = await makeDriver({
    noTranscript: true,
    agent: { status: 'blocked', launchedByRarog: true, interactiveReady: false },
    screen,
    deps: {
      dialogLive: 1, scheduler: clock.scheduler, screenCacheMs: 0, blockedPollMs: POLL_MS,
      startPhase: () => phase, ...deps,
    },
  });
  fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 8, title: '' });
  await clock.advance(SETTLE_MS);
  return { fx, advance: clock.advance };
}

/** The trust dialog (CLI 2.1.319), `❯` on "No", and the same dialog after `down`. */
export const TRUST = readFileSync(join(FIXTURES, 'kontrolny', 'zaufanie-2.1.319.txt'), 'utf8');
export const TRUST_DOWN = readFileSync(join(FIXTURES, 'kontrolny', 'zaufanie-po-down-2.1.319.txt'), 'utf8');
/** The trust dialog from its `Quick safety check` line down: without its folder no signature knows it. */
const TRUST_CUT = TRUST.slice(TRUST.indexOf(' Quick safety check'));
/** The folder the trust dialog names, as the session's `cwd`. */
const TRUST_CWD = '/Users/u/projekt';

/** One key of the live card through the driver; the driver clock stands still. */
function liveKeyOn(
  pane: Pane, field: HerdrDialogLive | undefined, key: DialogKeyBody['key'],
): Promise<DialogKeyOutcome> {
  const send = pane.fx.driver.dialogKey?.bind(pane.fx.driver);
  if (send === undefined) throw new Error('the herdr driver takes keys of the live card');
  return send({ id: field?.id ?? '', rev: field?.rev ?? -1, key });
}

/**
 * A pane blocked on `screen` in the folder the trust dialog names, on a driven clock, after the evaluation settled:
 * on {@link TRUST} the trust card stands, on {@link TRUST_CUT} a live card.
 */
export async function trustPane(screen: string): Promise<Pane> {
  const clock = drivenClock();
  const fx = await makeDriver({
    noTranscript: true, agent: { status: 'blocked', cwd: TRUST_CWD }, screen,
    deps: {
      dialogLive: 1, scheduler: clock.scheduler, screenCacheMs: 0, blockedPollMs: POLL_MS, sessionId: 'session-test',
      formSubmitConfirmDelayMs: 0,
    },
  });
  fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 8, title: '' });
  await clock.advance(SETTLE_MS);
  return { fx, advance: clock.advance };
}

/**
 * The full trust dialog came back on {@link TRUST_CUT}: before the next evaluation, the first Esc of the live card is
 * refused and gives the next revision, and a second Esc fails in the client call and leaves the dialog; the evaluation
 * then recognises the trust dialog, whose card takes the approval from the phone. The re-issue block of that Esc runs.
 */
export async function trustAfterFailedEsc(): Promise<{ readonly pane: Pane; readonly ledger: Ledger }> {
  const pane = await trustPane(TRUST_CUT);
  const { client } = pane.fx;
  const cut = fieldOf(pane.fx);
  expect(cut?.keys).toEqual(['escape', 'up', 'down']);
  client.screenText = TRUST;
  expect(await liveKeyOn(pane, cut, 'escape')).toEqual({ kind: 'refused', reason: 'screen-changed' });
  const full = fieldOf(pane.fx);
  expect(full).toMatchObject({ id: cut?.id, rev: 1 });
  const send = client.sendKeys;
  client.sendKeys = (paneId, keys) => {
    client.calls.push({ method: 'send_keys', paneId, keys });
    return Promise.reject(new Error('herdr send failed'));
  };
  expect(await liveKeyOn(pane, full, 'escape')).toEqual({ kind: 'refused', reason: 'send-failed' });
  client.sendKeys = send;
  await pane.advance(POLL_MS);
  const ledger = ledgerOf(pane.fx);
  expect(ledger.dialog()).toBe('trust');
  client.sendTrustStep = (paneId, key) => {
    client.calls.push({ method: 'trust_step', paneId, keys: [key] });
    if (key === 'down') client.screenText = TRUST_DOWN;
    return Promise.resolve();
  };
  return { pane, ledger };
}
