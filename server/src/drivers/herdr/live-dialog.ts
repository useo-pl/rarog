/**
 * Live dialog card on the driver (`docs/dialogs.md`, "Live dialog card"): while the pane waits on a dialog and no card
 * with key buttons, consent channel card with the approve button or layer 2 card stands for the dialog on screen, the
 * dialog region goes to the phone as `SessionSummary.herdrDialogLive`, next to today's card or a channel card without
 * that button, under an occurrence `lv:<12 hex>` whose revision grows
 * when the view changes. The module issues, refreshes and ends occurrences, writes the `live-card` audit line, tells
 * the waiting episode (`live-episode.ts`) why a look gave no card, and orders the evaluation of a pane under a CLI
 * consent dialog herdr does not block on. For the key step
 * (`live-step.ts`) it computes the view of a fresh screen, consumes an occurrence on Enter and Esc and applies the read
 * after a key. It sends no key and builds no card; the view and the key rule are the pure module
 * `herdr/dialogs/live/`, and what stands for the dialog on screen comes from `live-standing.ts`.
 */
import { randomBytes } from 'node:crypto';
import type { CliDialogClass, DialogKeyName, HerdrDialogLive } from '@rarog/shared';
import type { AuditCaseShape } from '../../herdr/audit.ts';
import type { ActiveReq } from '../../herdr/dialogs/cards/build.ts';
import { parseOptions } from '../../herdr/dialogs/index.ts';
import type { ScreenConsentDialogId, StartDialog } from '../../herdr/dialogs/index.ts';
import { ANSWERED_HOOK_SHIELD_MS } from '../../herdr/dialogs/timing.ts';
import { liveClass, liveDialogWhy, liveDialogWire, promptFieldTakesKeys } from '../../herdr/dialogs/live/model.ts';
import type { LiveCardShape, LiveDialogView, LivePlace } from '../../herdr/dialogs/live/model.ts';
import { ownProofOf, ownScreenPrint } from '../../herdr/dialogs/live/none.ts';
import type { LiveNoneWhy } from '../../herdr/dialogs/live/none.ts';
import type { LiveConsentFacts } from '../../herdr/dialogs/live/policy.ts';
import { liveRegion } from '../../herdr/dialogs/live/view.ts';
import type { LiveRegion } from '../../herdr/dialogs/live/view.ts';
import { isStateOnlyEngine } from '../../herdr/types.ts';
import type { HerdrEngine } from '../../herdr/types.ts';
import type { Scheduler, TimerHandle } from '../runtime.ts';
import type { DriverEvent } from '../types.ts';
import { LiveEpisode } from './live-episode.ts';
import type { EpisodeFacts, LiveNoneFields, OwnNote } from './live-episode.ts';
import {
  ANOTHER_DIALOG, approveHolds, callIdentityOf, channelAnswers, kindOf, ownOf, provenOn, standingOf,
} from './live-standing.ts';
import type {
  CallIdentity, CardStanding, LiveCall, LiveChannel, OwnCard, Shown, Standing,
} from './live-standing.ts';

/** Why a look at the screen gave no live card, with the card with buttons that stood in its place. */
interface LiveMiss {
  readonly why: LiveNoneWhy;
  readonly own?: OwnNote;
}

/** One dialog decided within {@link LIVE_REISSUE_BLOCK_MS}. */
interface Decided {
  /**
   * `LiveRegion.dialogPrint`: whichever row its cursor stands on, a region with this value is the decided dialog;
   * `null` = the answer of a consent channel card whose call no fresh read bound to a dialog: every dialog is decided.
   */
  readonly dialogPrint: string | null;
  readonly at: number;
  /** What decided it, as the `live-none` line names it: a key of the live card, today's card or a channel card. */
  readonly why: Extract<LiveNoneWhy, 'reissue-block' | 'answer-shield' | 'channel-answered'>;
  /**
   * The consent channel answer that wrote the entry: its call (`hook:<key>`) and whether the hook took it. A fresh read
   * that does not show the dialog ends such an entry ({@link LiveDialogCards.#noteRead}).
   */
  readonly answer?: { readonly call: string; readonly claimed: boolean };
}

/** Prefix of a live card occurrence id. */
export const LIVE_ID_PREFIX = 'lv:';

/**
 * How long after Enter or Esc of the live card the same fingerprint gets no new occurrence: a screen the CLI has not
 * repainted yet still shows the answered dialog, and a second Enter on it would answer the next one.
 */
export const LIVE_REISSUE_BLOCK_MS = ANSWERED_HOOK_SHIELD_MS;

/** Issued ids the module remembers, so a key for an id it issued earlier is stale rather than unknown. */
const ISSUED_KEPT = 64;

/** Calls the module remembers the dialog of, and answers the hook took, each map at most this many, oldest out. */
const CALLS_KEPT = 64;

/** One issued live card: the occurrence and the view the phone was sent last. */
export interface LiveOccurrence {
  /** `lv:<12 hex>`, random: the same dialog reopened or in another session gets another id. */
  readonly id: string;
  /**
   * What the occurrence is bound to: the engine session, the registry episode and the call of the card that stands for
   * the dialog when it has one, or the pane and its start dialog.
   */
  readonly bind: string;
  readonly rev: number;
  /** The view of revision {@link rev}; its fingerprint stays on the server. */
  readonly view: LiveDialogView;
  /** The field as sent, without `id` and `rev`: another one is the next revision. */
  readonly body: string;
  readonly shape: LiveCardShape;
  /** Enter or Esc went to it: it takes no key, and its field stays until the next read replaces or ends it. */
  readonly used: boolean;
}

/** The live card a screen gives now: its view, what it binds to, what stands next to it. */
export interface LiveSight {
  readonly view: LiveDialogView;
  readonly bind: string;
  readonly shape: LiveCardShape;
  /** The class the view was judged by and the audit lines carry (`liveClass`): the registry's or the start dialog's. */
  readonly cliDialog: CliDialogClass | null;
  /** The call of the permission card next to it, when the screen proves the card's dialog. */
  readonly call?: LiveCall;
  /**
   * Today's permission card without the approve button stands for this dialog: the screen shows the card's fingerprint
   * and the card's transcript call, if it has one, is still the waiting one. Also a card the driver built from the
   * screen alone, which has no {@link call}.
   */
  readonly proven?: true;
}

/** Fields of a `live-card` audit line. */
export type LiveCardFields = Required<Pick<AuditCaseShape, 'reqId' | 'liveShape' | 'liveKeys'>>
  & Pick<AuditCaseShape, 'liveExtraKeys' | 'liveWhy' | 'liveEpisode'> & { readonly cliDialog?: CliDialogClass };

/** One audit line of the module: a live card, or the end of a waiting episode without one. */
export type LiveAuditLine = (LiveCardFields & { readonly method: 'live-card' })
  | (LiveNoneFields & { readonly method: 'live-none' });

export interface LiveDialogConfig {
  /** `RAROG_DIALOG_LIVE`: `0` = the module reads, issues and writes nothing. */
  readonly level: 0 | 1 | 2;
  /**
   * The pane is inside the work area. A pane outside it gets no live card at any level, and the module reads nothing
   * for it: Rarog gives no content of such a pane, neither from a file nor from the screen.
   */
  readonly inScope: boolean;
  /**
   * Engine of the pane. Only a Claude Code pane gets a live card: the region and the guards are measured on Claude Code
   * screens, so for any other engine the module reads, issues and writes nothing, as outside the work area.
   */
  readonly engine: HerdrEngine;
  /** Driver clock (the one of `blockedAt`) and its timers. */
  readonly scheduler: Scheduler;
  /** How long after the block began the module waits: today's card waits as long for a late transcript entry. */
  readonly graceMs: number;
  /**
   * How often the module orders an evaluation of a pane under a CLI consent dialog herdr does not block on: the
   * interval of the driver's own poll, which runs only through a block.
   */
  readonly pollMs: number;
  /** The registry fallback: the class of the standing dialog and the number of its `waiting` episode. */
  readonly cliReserve: { readonly cliWaiting: CliDialogClass | null; readonly cliEpisode: number };
  /** The consent channel of the session now (`ConsentChannel.liveChannel`): one read for each look and each key. */
  readonly channel: () => LiveChannel;
  /** The effective consent channel mode now (`consentModeNow`); `null` = the mode source failed. */
  readonly consentMode: () => LiveConsentFacts['mode'];
  /** The start dialog the start gate remembers (`StartDialogGate.standing`); `null` outside the start phase. */
  readonly startDialog: () => StartDialog | null;
  /** Occurrence id source; tests pass their own. */
  readonly newId?: () => string;
  /** Waiting episode key source (`live-episode.ts`); tests pass their own. */
  readonly newEpisodeId?: () => string;
}

/** What the module needs from the driver facade. */
export interface LiveDialogPort {
  disposed(): boolean;
  /** The effective block of the driver (herdr `blocked` or a dialog a fallback holds): its own poll evaluates it. */
  blocked(): boolean;
  /** The CLI consent dialog that stands, one herdr does not report as a block (the pane is `idle` under it). */
  consentDialog(): ScreenConsentDialogId | null;
  /**
   * Orders one evaluation of the driver; its decision reaches {@link LiveDialogCards.evaluated} and it ends with
   * {@link LiveDialogCards.observe}.
   */
  evaluate(): Promise<void>;
  /** Driver clock when the current block began. */
  blockedAt(): number;
  /** The card the driver holds for the pane; `null` = none. */
  activeReq(): ActiveReq | null;
  /** Engine session of the pane. */
  engineSession(): string;
  /**
   * The window right after an own answer or decision the module could not take by its dialog ({@link
   * LiveDialogCards.decided} gave `false`), when the screen may still show the answered dialog.
   */
  shielded(): boolean;
  /** The driver's screen read, from the screen cache while it is fresh; `null` = the read failed. */
  readDialog(): Promise<string | null>;
  /** The screen the driver read last, while its screen cache is fresh; `null` = none. No read. */
  screenCache(): string | null;
  /** Sends the field to the manager; `null` = the live card is gone. */
  emit(live: HerdrDialogLive | null): void;
  /** Writes one `live-card` or `live-none` audit line. */
  audit(line: LiveAuditLine): void;
  /** `tool_use.id` of the transcript entry the driver holds as the waiting call now; `null` = none. */
  pendingCallId(): string | null;
}

export class LiveDialogCards {
  readonly #config: LiveDialogConfig;
  readonly #port: LiveDialogPort;
  #occurrence: LiveOccurrence | null = null;
  #shown: Shown | null = null;
  /** The last state the driver told the manager was not `blocked`: the manager holds no field now. */
  #unblocked = false;
  /** The evaluation the module ordered for a pane under a CLI consent dialog without a block; `null` = none. */
  #followTimer: TimerHandle | null = null;
  /** The pane stood under such a dialog at the last check: a dialog that just came up is looked at once. */
  #following = false;
  /** The ids issued last, oldest first, at most {@link ISSUED_KEPT}. */
  readonly #issued: string[] = [];
  /** The last Enter or Esc: the occurrence it used, the exact view it went to (the fingerprint with the cursor), when. */
  #lastUse: { readonly id: string; readonly print: string; readonly at: number } | null = null;
  /**
   * The dialogs decided within {@link LIVE_REISSUE_BLOCK_MS}, oldest first, by their fingerprint with the cursor blanked:
   * the one place the issue of an occurrence, the checks before a key ({@link usedOn}) and the CLI consent card's return
   * ({@link decidedOn}) ask ({@link #decidedWhy}). Written by Enter or Esc of the live card ({@link use}), a decision of
   * today's card ({@link decided}) and the answers of consent channel cards ({@link #noteAnswers}).
   */
  #decided: readonly Decided[] = [];
  /** The dialog a fresh read last bound to each call (`hook:<key>`, `transcript:<id>`), by its `dialogPrint`. */
  readonly #calls = new Map<string, string>();
  /**
   * Answers the hook took (`claimed`), by call: when the module first saw one taken, on the driver clock, or `null` once
   * a fresh read without its dialog ended its entry, so the same dialog shown again is no longer decided by it.
   */
  readonly #taken = new Map<string, number | null>();
  /**
   * The transcript's waiting call the last evaluation of the driver decided the card by, since the card that stands
   * was shown or held ({@link evaluated}); `undefined` = no evaluation decided since.
   */
  #evaluatedCall: string | null | undefined = undefined;
  /** The waiting episode and its `live-none` line. */
  readonly #episode: LiveEpisode;

  constructor(config: LiveDialogConfig, port: LiveDialogPort) {
    this.#config = config;
    this.#port = port;
    this.#episode = new LiveEpisode(
      () => config.scheduler.now(), (fields) => { port.audit({ method: 'live-none', ...fields }); },
      config.newEpisodeId,
    );
  }

  /** The standing occurrence with this id that takes keys; `null` = unknown, replaced, ended or used. */
  occurrence(id: string): LiveOccurrence | null {
    const standing = this.#occurrence;
    return standing?.id === id && !standing.used ? standing : null;
  }

  /**
   * The standing occurrence with this id that takes keys and still stands for the pane as it is now: its binding is
   * the one the facts give now (engine session, registry episode and the call of the card that stands, or pane and
   * start dialog), and the transcript has not moved past that call unseen by an evaluation ({@link callMovedOn}).
   * `null` = unknown, replaced, ended, used, or bound elsewhere now. No read.
   */
  boundNow(id: string): LiveOccurrence | null {
    const standing = this.occurrence(id);
    return standing !== null && standing.bind === this.bindingNow() && !this.callMovedOn() ? standing : null;
  }

  /**
   * What an occurrence issued now would be bound to: the engine session, the registry episode and the call of the card
   * that stands, or the pane and its start dialog. No read.
   */
  bindingNow(): string {
    return this.#bindOf(this.#config.startDialog(), this.#standing());
  }

  /**
   * Whether the transcript has moved past the call of the card that stands for the dialog, with key buttons or
   * without, and no evaluation of the driver has decided the card since: the card came from a transcript entry the
   * driver no longer holds as the waiting call, and the driver has read the next call (or the end of this one) but not
   * yet evaluated the screen with it, so the binding still names the old call while a key would go to the dialog of
   * the next one. Once an evaluation decided by the waiting call now ({@link evaluated}), the card that stands is the
   * one the driver keeps for the screen, and a key goes to the dialog the live card shows. A call known only from a
   * hook dump is not compared: the waiting call is the main thread's transcript entry, which moves on while a
   * subagent's dialog stands. So between the next hook dump and the evaluation that publishes its card, a key for the
   * old card still goes. No read.
   */
  callMovedOn(): boolean {
    const call = this.#standing().identity;
    const waiting = this.#port.pendingCallId();
    return call?.source === 'transcript' && waiting !== call.id && waiting !== this.#evaluatedCall;
  }

  /**
   * The driver applied the decision of one evaluation (a card shown, held, kept or cleared), which it made with
   * `waiting` as the transcript's waiting call: the one it took before its reads, so a call read during them is not
   * taken as evaluated ({@link callMovedOn}).
   */
  evaluated(waiting: string | null): void {
    this.#evaluatedCall = waiting;
  }

  /** The standing occurrence that takes keys; `null` = none. */
  current(): LiveOccurrence | null {
    const standing = this.#occurrence;
    return standing === null || standing.used ? null : standing;
  }

  /**
   * The standing occurrence that takes keys when `screen` shows its dialog (the same region fingerprint, the one
   * {@link usedOn} compares); `null` = none, or it shows another dialog. No read.
   */
  showing(screen: string): LiveOccurrence | null {
    const standing = this.current();
    return standing !== null && liveRegion(screen)?.print === standing.view.print ? standing : null;
  }

  /** Whether the module issued this id (among the last ones it remembers). */
  issued(id: string): boolean {
    return this.#issued.includes(id);
  }

  /**
   * The id of the occurrence Enter or Esc went to within {@link LIVE_REISSUE_BLOCK_MS}; `null` = none. A key that comes
   * then for the same dialog was decided over the card that answered it.
   */
  recentlyUsed(): string | null {
    const last = this.#lastUse;
    return last !== null && this.#config.scheduler.now() - last.at < LIVE_REISSUE_BLOCK_MS ? last.id : null;
  }

  /** The exact view (the fingerprint with the cursor) Enter or Esc went to within the block; `null` = none. */
  #recentPrint(): string | null {
    return this.recentlyUsed() === null ? null : this.#lastUse?.print ?? null;
  }

  /**
   * The fingerprints with the cursor blanked of the dialogs decided within {@link LIVE_REISSUE_BLOCK_MS} now: a key of
   * the live card that ended its dialog, a decision of today's card, an answer through the hook file, the answer of a
   * consent channel card whose call a fresh read bound to its dialog. An answer whose dialog is unknown decides every
   * dialog and has no fingerprint here; {@link usedOn} asks it. No screen read.
   */
  decidedPrints(): readonly string[] {
    this.#answersNow();
    return this.#decidedNow().flatMap((entry) => (entry.dialogPrint === null ? [] : [entry.dialogPrint]));
  }

  /**
   * A key now would go past a decided dialog: `bound` (the fingerprints {@link decidedPrints} gave when the caller took
   * the request), a dialog decided within the block now (every dialog, while the answer of a consent channel card
   * whose dialog is unknown stands), or the exact view the last Enter or Esc went to ({@link #decidedWhy}), and `screen`
   * shows that dialog, no dialog, or was not read (`null`). Another dialog on screen is not decided, and the block
   * running out while the request waits does not free a key for the dialog it decided. No screen read.
   */
  usedOn(screen: string | null, bound: readonly string[] = []): boolean {
    this.#answersNow();
    if (bound.length === 0 && this.#decidedNow().length === 0 && this.recentlyUsed() === null) return false;
    if (screen === null) return true;
    const region = liveRegion(screen);
    return region === null || bound.includes(region.dialogPrint) || this.#decidedWhy(region) !== null;
  }

  /**
   * `screen` shows a dialog decided within {@link LIVE_REISSUE_BLOCK_MS} ({@link #decidedWhy}): the CLI has not repainted
   * it yet, so a card for it would answer a decided dialog. A screen without a dialog region shows none. No screen read.
   */
  decidedOn(screen: string): boolean {
    this.#answersNow();
    const region = liveRegion(screen);
    return region !== null && this.#decidedWhy(region) !== null;
  }

  /**
   * The module works for the pane and `screen` (a fresh read; `null` = none) has a prompt field that would take a key
   * (`promptFieldTakesKeys`, the test the live card uses): a key now would go to the field, not to a dialog. No read.
   */
  promptFieldOn(screen: string | null): boolean {
    return this.#works() && screen !== null && promptFieldTakesKeys(screen);
  }

  /** The module works for the pane: a level above `0` and a Claude Code pane inside the work area. */
  works(): boolean {
    return this.#works();
  }

  /**
   * The live card a fresh `screen` gives under what stands for the dialog now: the view the key step compares with the
   * occurrence. `noClass`: the registry class is in doubt, so a dialog in the session is judged with no class (a
   * consent dialog); a start dialog keeps the class of its signature. `channel` = a consent channel card with the
   * approve button stands, or a card is held back for it; `null` = no live card (the level, the pane does not wait, a
   * card with key buttons, no dialog). No read; the fresh screen is noted as every look notes it ({@link #noteRead}),
   * and the occurrence does not change.
   */
  viewOf(screen: string, noClass = false): LiveSight | 'channel' | null {
    if (!this.#works() || !this.#waiting() || this.#unblocked) return null;
    const channel = this.#config.channel();
    if (approveHolds(channel)) {
      this.#noteRead(screen, this.#standing(channel).identity, channel);
      return 'channel';
    }
    const sight = this.#sight(screen, noClass, channel);
    return sight === 'held' ? 'channel' : sight;
  }

  /**
   * Enter or Esc is about to go to occurrence `id`: it takes no further key. The field stays with the manager until the
   * next read ({@link refresh} or an evaluation) replaces or ends it. The dialog region of `screen`, the fresh read the
   * key goes to (with no screen or no region on it, the view the phone was sent last), is decided for
   * {@link LIVE_REISSUE_BLOCK_MS} when the key ends the dialog (`ends`: Esc, and Enter unless it toggles a check box),
   * whichever row its cursor shows: on a pane not repainted yet a cursor move that came late is still that dialog. An
   * Enter that toggles decides nothing, and only its exact view gets no new occurrence in that time, so the same box
   * toggled back is a new view.
   */
  use(id: string, screen: string | null = null, ends = true): void {
    const standing = this.occurrence(id);
    if (standing === null) return;
    this.#occurrence = { ...standing, used: true };
    const region = screen === null ? null : liveRegion(screen);
    this.#lastUse = { id, print: region?.print ?? standing.view.print, at: this.#config.scheduler.now() };
    if (ends) this.#decide(region?.dialogPrint ?? standing.view.dialogPrint, 'reissue-block');
  }

  /**
   * Today's card decided the dialog `screen` shows (the screen the decision was judged on; `null` = none at hand): a
   * Deny, a digit or a key of the card, or an answer through the hook file. For {@link LIVE_REISSUE_BLOCK_MS} that
   * dialog gets no occurrence and takes no key ({@link usedOn}), as after Enter or Esc of the live card, while another
   * dialog gets its live card at once. The fingerprint has the cursor blanked: whether the cursor moves on the decided
   * dialog before the screen is repainted (a digit, the Enter after a preview form's digit) is unmeasured, and that
   * dialog is decided whichever row it shows. `false` = nothing taken (the module does not work for the pane, or
   * `screen` shows no dialog region): the caller holds the live card by time instead.
   */
  decided(screen: string | null): boolean {
    const region = this.#works() && screen !== null ? liveRegion(screen) : null;
    if (region === null) return false;
    this.#decide(region.dialogPrint, 'answer-shield');
    return true;
  }

  /**
   * A read after a key of the step (`null` = the read failed): the next revision, a new occurrence or the end, with the
   * field to the manager as an evaluation sends it, but without the grace and the shield of an own answer, which stand
   * right after the key. A used occurrence always ends here unless a new one replaces it, so the manager never keeps a
   * field the step consumed. Returns the field that stands now; `null` = none.
   */
  refresh(screen: string | null): HerdrDialogLive | null {
    if (!this.#works()) return null;
    if (this.#port.disposed() || !this.#waiting() || this.#unblocked) {
      this.#waitEnded();
    } else if (screen !== null) {
      this.#apply(screen);
    }
    if (this.#occurrence?.used === true) this.#end();
    const standing = this.current();
    return standing === null ? null : liveDialogWire(standing.view, standing.id, standing.rev);
  }

  /**
   * The driver published a card for the pane (`#showCard`), or kept a consent card without the approve button
   * unpublished under a consent channel card, which counts as one without buttons too: what it is decides whether the
   * live card stands next to it, and the call it stands for, of any kind of card, binds the occurrence. Only a
   * permission card of a transcript entry with its call input counts for the `approve` line and the late hook. An
   * evaluation decided before it no longer counts ({@link evaluated}).
   */
  cardShown(active: ActiveReq, event: DriverEvent): void {
    this.#evaluatedCall = undefined;
    const kind = kindOf(active, event);
    const callId = event.type === 'permission-request' ? active.callId : undefined;
    const toolUse = event.type === 'permission-request' && event.input !== null && callId !== undefined;
    const identity = callIdentityOf(active);
    this.#shown = {
      active, kind, toolUse, at: this.#config.scheduler.now(),
      ...(kind === 'own' ? { own: ownOf(active, event) } : {}),
      ...(event.type === 'permission-request' && active.bodyPrint !== undefined ? { print: active.bodyPrint } : {}),
      ...(event.type === 'permission-request' && event.input !== null && callId !== undefined
        ? { call: { toolName: event.toolName, toolUseId: callId, input: event.input } }
        : {}),
      ...(identity === undefined ? {} : { identity }),
    };
  }

  /**
   * The driver held a card back instead of publishing it: the live card waits as long as that card does. An evaluation
   * decided before it no longer counts ({@link evaluated}).
   */
  cardHeld(active: ActiveReq): void {
    this.#evaluatedCall = undefined;
    this.#shown = { active, kind: 'held', toolUse: false, at: this.#config.scheduler.now() };
  }

  /**
   * The fingerprint of the dialog `active` came from ({@link Shown.print}) when it is the card the driver last published
   * as a permission card, with key buttons or without ({@link cardShown}); `undefined` = another card, a card of
   * another kind, or a permission card without a fingerprint. No read.
   */
  permissionPrint(active: ActiveReq): string | undefined {
    const shown = this.#shown;
    return shown?.active === active ? shown.print : undefined;
  }

  /**
   * The driver told the manager a state (`agent-state`). Any state but `blocked` clears the manager's field, so the
   * occurrence ends with it; until the manager hears `blocked` again a new field would be dropped, so none is issued.
   * The driver tells one at each change of a CLI consent dialog, so here the module starts or stops following it.
   */
  stateSent(state: 'working' | 'idle' | 'blocked'): void {
    this.#unblocked = state !== 'blocked';
    if (this.#unblocked) this.#waitEnded();
    this.#follow();
  }

  /** The driver is detached: no evaluation is ordered any more, and the waiting episode ends. */
  dispose(): void {
    this.#following = false;
    this.#stopFollowing();
    if (this.#works()) this.#episode.end();
  }

  /**
   * One look at the pane after an evaluation of the driver. The pane does not wait, or the manager was last told it does
   * not: the occurrence ends. Within the grace of the block, of a held card or of an own answer nothing new is issued.
   * A card with key buttons, a consent channel card with the approve button or a layer 2 card ends the occurrence,
   * unless the screen proves another dialog than the one of an own permission card (a desk decision in a queue leaves
   * that card standing). The
   * transcript entry of a permission card without buttons counts only while the screen shows its fingerprint. Otherwise the view of a fresh screen issues an occurrence, the next revision of the standing one,
   * or ends it when the screen has no dialog. A failed read changes nothing. Never throws.
   */
  async observe(): Promise<void> {
    if (!this.#works()) return;
    try {
      await this.#observe();
    } catch {
      // A doubt leaves the card as it was; the next evaluation looks again.
    } finally {
      this.#follow();
    }
  }

  async #observe(): Promise<void> {
    if (!this.#waiting() || this.#unblocked) {
      this.#waitEnded();
      return;
    }
    this.#episode.enter(this.#episodeKey(), this.#facts());
    if (this.#config.scheduler.now() - this.#port.blockedAt() < this.#config.graceMs) {
      this.#none('block-grace');
      return;
    }
    if (this.#occurrence === null && this.#port.shielded()) {
      this.#none('answer-shield');
      return;
    }
    const before = this.#standing();
    if (before.kind === 'held') {
      this.#none('held');
      return;
    }
    if (before.kind === 'own' && before.print === undefined) {
      this.#end();
      this.#noteOwn(before.own, this.#port.screenCache());
      return;
    }
    const scope = this.#scope();
    // The episode the read begins in, with its facts: a change of scope during the read closes it with them.
    const episode = this.#episode.id();
    const facts = this.#facts();
    const screen = await this.#port.readDialog();
    if (this.#port.disposed() || !this.#waiting() || this.#unblocked) return;
    if (this.#scope() !== scope) {
      this.#episode.close(episode, { why: 'scope-changed', ...facts });
      return;
    }
    if (screen === null) {
      this.#none('read-failed');
      return;
    }
    this.#apply(screen);
  }

  /** One screen applied: the view issues an occurrence or its next revision, or ends it; a held card keeps it. */
  #apply(screen: string): void {
    this.#episode.enter(this.#episodeKey(), this.#facts());
    this.#episode.read(screen);
    const sight = this.#look(screen);
    if (sight === 'held') {
      this.#none('held');
      return;
    }
    if ('why' in sight) {
      this.#end();
      this.#none(sight.why, sight.own);
      return;
    }
    this.#show(sight, screen);
  }

  /**
   * The live card of `screen` under what stands for the dialog now; the one place the view is computed. `noClass`: a
   * dialog in the session is judged with no registry class.
   */
  #sight(screen: string, noClass = false, channel = this.#config.channel()): LiveSight | 'held' | null {
    const sight = this.#look(screen, noClass, channel);
    return sight !== 'held' && 'why' in sight ? null : sight;
  }

  /**
   * {@link #sight}, with why no live card stands when none does; `channel` is the one read of the look. The one place a
   * fresh screen is judged, so the one place it is noted ({@link #noteRead}).
   */
  #look(screen: string, noClass = false, channel = this.#config.channel()): LiveSight | 'held' | LiveMiss {
    const stands = this.#standing(channel);
    let standing = stands;
    let proven = false;
    if (standing.kind === 'held') {
      this.#noteRead(screen, undefined, channel);
      return 'held';
    }
    if (standing.kind === 'own') {
      const print = standing.print === undefined ? null : parseOptions(screen)?.bodyPrint ?? null;
      if (print === null || print === standing.print) {
        // A card with a fingerprint binds its call only to a screen that shows that fingerprint.
        this.#noteRead(screen, standing.print === undefined || print !== null ? standing.identity : undefined, channel);
        return this.#ownMiss(standing.own, screen, channel);
      }
      // The own permission card describes another dialog than the one on screen: no card stands for this one.
      standing = ANOTHER_DIALOG;
    } else if (standing.shape === 'degraded') {
      const waiting = this.#port.pendingCallId();
      proven = cardOnScreen(screen, standing, waiting);
      standing = provenOn(screen, standing, waiting);
    }
    this.#noteRead(screen, standing.identity, channel);
    const start = this.#config.startDialog();
    const place: LivePlace = start === null
      ? { kind: 'session', cliDialog: noClass ? null : this.#config.cliReserve.cliWaiting }
      : { kind: 'start', startDialog: start.id };
    // The module works only above level `0` (`#works`), and no card with buttons stands here.
    const view = liveDialogWhy(screen, {
      level: this.#config.level === 2 ? 2 : 1, place, consent: { mode: this.#config.consentMode() },
    });
    if (typeof view === 'string') return { why: view };
    // The call of the card that stands binds also while the screen does not prove the card's dialog: another dialog
    // coming up over it gives the next revision of the same occurrence, as without a call.
    const bind = this.#bindOf(start, stands);
    const call = standing.toolUse ? standing.call : undefined;
    return {
      view, bind, shape: standing.shape, cliDialog: liveClass(place), ...(call === undefined ? {} : { call }),
      ...(proven ? { proven: true } : {}),
    };
  }

  /**
   * A card with key buttons stands for the dialog: a consent channel card with the approve button, or a card the driver
   * published, with its fingerprint against the one `screen` gives (`null` = no screen).
   */
  #ownMiss(own: OwnCard | undefined, screen: string | null, channel = this.#config.channel()): LiveMiss {
    if (own === undefined || approveHolds(channel)) return { why: 'channel-card' };
    const proof = ownProofOf(own.print, screen === null ? null : ownScreenPrint(screen, own.source));
    return { why: 'own-card', own: { kind: own.kind, proof } };
  }

  /**
   * A card with key buttons without a fingerprint ended the live card before any read. The line takes `screen`, the
   * screen the driver read last while its screen cache is fresh, so it says what stood and whether that screen proves
   * it; with none the proof is `unproven`. The log reads nothing: a read here would refresh the cache, the gates and
   * the block number the driver's next evaluation decides by.
   */
  #noteOwn(own: OwnCard | undefined, screen: string | null): void {
    if (screen !== null) this.#episode.read(screen);
    const miss = this.#ownMiss(own, screen);
    this.#none(miss.why, miss.own);
  }

  /** The pane no longer waits, or the manager heard so: the occurrence and the waiting episode end. */
  #waitEnded(): void {
    this.#end();
    this.#episode.end();
  }

  /** One look gave no live card: the reason goes to the waiting episode with the class and the engine session. */
  #none(why: LiveNoneWhy, own?: OwnNote): void {
    this.#episode.none({ why, ...this.#facts(), ...(own === undefined ? {} : { own }) });
  }

  /** The class a look judges by (the registry's or the start dialog's) and the engine session, as the line names. */
  #facts(): EpisodeFacts {
    const start = this.#config.startDialog();
    const cliDialog = start === null
      ? this.#config.cliReserve.cliWaiting
      : liveClass({ kind: 'start', startDialog: start.id });
    return { cliDialog, engineSessionId: this.#port.engineSession() };
  }

  /**
   * What a waiting episode is bound to: the block (its start on the driver clock), the registry episode and the start
   * dialog. Two blocks without a registry class share the registry episode, so the block tells them apart.
   */
  #episodeKey(): string {
    const start = this.#config.startDialog();
    const dialog = start === null ? 'session' : `start:${start.id ?? start.title ?? ''}`;
    return `${String(this.#port.blockedAt())}|${String(this.#config.cliReserve.cliEpisode)}|${dialog}`;
  }

  /** The card that stands for the dialog now, from the driver's state and `channel`, the caller's read; no read. */
  #standing(channel = this.#config.channel()): Standing {
    return standingOf({
      channel: () => channel,
      activeReq: () => this.#port.activeReq(),
      shown: () => this.#shown,
      now: () => this.#config.scheduler.now(),
    });
  }

  /**
   * What an occurrence is bound to under the facts now: the pane and its start dialog before the session starts, else
   * the engine session, the registry episode and, when the card that stands for the dialog knows its call (the
   * transcript entry it was built from or the per-call key of its hook dump, `callIdentityOf`), that call with its
   * source: for any kind of card, with key buttons under another dialog too. The next call under an identical screen so
   * gets another occurrence once its card is published, and a key sent for the one before is stale. Without such a
   * card nothing tells two identical dialogs apart when the pane shows only `blocked` between them: they share one
   * occurrence, and a key goes to the dialog the card shows.
   */
  #bindOf(start: StartDialog | null, standing: Standing): string {
    if (start !== null) return `pane|${start.id ?? start.title ?? ''}`;
    const call = standing.identity;
    return call === undefined ? this.#scope() : `${this.#scope()}|${callKey(call)}`;
  }

  /**
   * The engine session and the registry episode: the part of a session binding an evaluation compares across its
   * screen read. The call stays out, so a card the driver publishes for the same dialog during the read does not throw
   * the read away.
   */
  #scope(): string {
    return `session|${this.#port.engineSession()}|${String(this.#config.cliReserve.cliEpisode)}`;
  }

  /** The module works for the pane: a level above `0` and a Claude Code pane inside the work area. */
  #works(): boolean {
    return this.#config.level !== 0 && this.#config.inScope && !isStateOnlyEngine(this.#config.engine);
  }

  /** The pane waits on a dialog now: the effective block of the driver or a CLI consent dialog. */
  #waiting(): boolean {
    return this.#port.blocked() || this.#port.consentDialog() !== null;
  }

  /**
   * The driver's own poll evaluates the pane only through a block, so a consent dialog under herdr `idle` would get its
   * field only at the next status event. While such a dialog stands without a block, the module orders the
   * evaluation: at once for a dialog that just came up, then every `pollMs`, until the dialog closes, a block begins
   * (the driver's poll takes over) or the driver is detached.
   */
  #follow(): void {
    if (!this.#works()) return;
    if (this.#port.disposed() || this.#port.consentDialog() === null || this.#port.blocked()) {
      this.#following = false;
      this.#stopFollowing();
      return;
    }
    const first = !this.#following;
    this.#following = true;
    if (this.#followTimer !== null) return;
    this.#followTimer = this.#config.scheduler.setTimeout(() => {
      this.#followTimer = null;
      void this.#port.evaluate().catch(() => undefined);
    }, first ? 0 : this.#config.pollMs);
  }

  #stopFollowing(): void {
    if (this.#followTimer === null) return;
    this.#config.scheduler.clearTimeout(this.#followTimer);
    this.#followTimer = null;
  }

  /** The dialogs decided within {@link LIVE_REISSUE_BLOCK_MS} now; older ones are dropped. */
  #decidedNow(): readonly Decided[] {
    const now = this.#config.scheduler.now();
    this.#decided = this.#decided.filter((entry) => now - entry.at < LIVE_REISSUE_BLOCK_MS);
    return this.#decided;
  }

  /**
   * One more decided dialog, from now, by a key of the live card or a decision of today's card; an earlier entry of the
   * same dialog by either gives way to it.
   */
  #decide(dialogPrint: string, why: Exclude<Decided['why'], 'channel-answered'>): void {
    const others = this.#decidedNow()
      .filter((entry) => entry.answer !== undefined || entry.dialogPrint !== dialogPrint);
    this.#decided = [...others, { dialogPrint, at: this.#config.scheduler.now(), why }];
  }

  /**
   * One fresh read, judged with `channel`, the channel read of the same look or key: the dialog on `screen` is bound to
   * `call` (the call of the card that stands for it, unless the screen disproves that card), the channel's answers
   * join the decided dialogs ({@link #noteAnswers}), and the entry of an answer ends when the screen does not show its
   * dialog (another dialog, none, the prompt field); the entry of an answer whose dialog is unknown ends only on a
   * screen without a dialog region. An answer the hook took then decides nothing more: the same dialog shown again is
   * the next call's. Only a screen read gives such proof, so a dialog the CLI repaints out of sight of the module's
   * reads (the pane stops waiting and the next call's dialog comes) stays decided for its time.
   */
  #noteRead(screen: string, call: CallIdentity | undefined, channel: LiveChannel): void {
    const region = liveRegion(screen);
    if (call !== undefined && region !== null) remember(this.#calls, callKey(call), region.dialogPrint);
    this.#noteAnswers(channel);
    this.#decided = this.#decided.filter((entry) => {
      const { answer } = entry;
      if (answer === undefined) return true;
      if (entry.dialogPrint === null ? region !== null : region?.dialogPrint === entry.dialogPrint) return true;
      if (answer.claimed) remember(this.#taken, answer.call, null);
      return false;
    });
  }

  /** The answers of the consent channel now join the decided dialogs, from one read, while the module works. */
  #answersNow(): void {
    if (this.#works()) this.#noteAnswers(this.#config.channel());
  }

  /**
   * The answers of one channel read ({@link channelAnswers}) join the decided dialogs while the module works for the
   * pane: the dialog a fresh read last bound to the answer's call, or every dialog when none did. An answer that lies
   * for the hook counts from now at each read, so it holds while it lies there and its time after; an answer the
   * channel no longer gives that way (`released`, `revoked`, the card gone) takes its entry with it. An answer the hook
   * took counts from when it was taken, as the module first saw it (the record's time and the driver clock need not
   * move together), and never earlier than the entry it had while it lay for the hook; it stays for its time.
   */
  #noteAnswers(channel: LiveChannel): void {
    if (!this.#works() || !channel.read) return;
    const now = this.#config.scheduler.now();
    const answers = channelAnswers(channel);
    const calls = new Set(answers.map((answer) => hookCall(answer.key)));
    let decided = this.#decided
      .filter(({ answer }) => answer === undefined || answer.claimed || calls.has(answer.call));
    for (const answer of answers) {
      const call = hookCall(answer.key);
      const before = decided.find((entry) => entry.answer?.call === call);
      let at = now;
      if (answer.claimed) {
        const taken = this.#taken.get(call);
        if (taken === null) continue;
        at = taken ?? Math.max(now - answer.age, before?.at ?? Number.NEGATIVE_INFINITY);
        if (taken === undefined) remember(this.#taken, call, at);
      }
      const entry: Decided = {
        dialogPrint: this.#calls.get(call) ?? null, at, why: 'channel-answered',
        answer: { call, claimed: answer.claimed },
      };
      decided = [...decided.filter((other) => other !== before), entry];
    }
    this.#decided = decided;
  }

  /**
   * Why `region` gets no occurrence and takes no key now: it shows a dialog decided within {@link LIVE_REISSUE_BLOCK_MS}
   * whichever row its cursor stands on (any dialog, while the answer of a consent channel card whose dialog is unknown
   * stands), or the exact view the last Enter or Esc went to (on a screen not repainted yet an Enter that toggled a box
   * takes no second Enter). `null` = neither.
   */
  #decidedWhy(region: LiveRegion): Decided['why'] | null {
    if (region.print === this.#recentPrint()) return 'reissue-block';
    return this.#decidedNow()
      .find((entry) => entry.dialogPrint === null || entry.dialogPrint === region.dialogPrint)?.why ?? null;
  }

  /**
   * A view of `screen` for the phone: a new occurrence when none stands, it is bound elsewhere or it is used, else the
   * next revision when the fingerprint or the field changed. A decided dialog ({@link #decidedWhy}) gets no occurrence,
   * neither a new one nor the next revision of one that stands (another dialog's, issued within the block), which ends
   * instead: no occurrence takes keys for a decided dialog until its block is over, and the first view of it after
   * that issues one. The field goes out only with a new occurrence or revision; the audit line at the issue and when
   * the keys or the side keys change.
   */
  #show({ view, bind, shape, cliDialog }: LiveSight, screen: string): void {
    const region = liveRegion(screen);
    const decided = region === null ? null : this.#decidedWhy(region);
    if (decided !== null) {
      this.#end();
      this.#none(decided);
      return;
    }
    const body = JSON.stringify(liveDialogWire(view, '', 0));
    const standing = this.#occurrence;
    if (standing !== null && !standing.used && standing.bind === bind) {
      this.#episode.stood();
      if (standing.view.print === view.print && standing.body === body) return;
      this.#occurrence = { ...standing, rev: standing.rev + 1, view, body, shape };
      this.#port.emit(liveDialogWire(view, standing.id, standing.rev + 1));
      const keysChanged = !sameKeys(standing.view.keys, view.keys)
        || !sameKeys(standing.view.extraKeys ?? [], view.extraKeys ?? []);
      if (keysChanged) this.#note(this.#occurrence, cliDialog);
      return;
    }
    const id = this.#config.newId?.() ?? `${LIVE_ID_PREFIX}${randomBytes(6).toString('hex')}`;
    this.#occurrence = { id, bind, rev: 0, view, body, shape, used: false };
    this.#issued.push(id);
    if (this.#issued.length > ISSUED_KEPT) this.#issued.shift();
    this.#episode.stood();
    this.#port.emit(liveDialogWire(view, id, 0));
    this.#note(this.#occurrence, cliDialog);
  }

  #note(occurrence: LiveOccurrence, cliDialog: CliDialogClass | null): void {
    const { view } = occurrence;
    const episode = this.#episode.id();
    this.#port.audit({
      method: 'live-card', reqId: occurrence.id, liveShape: occurrence.shape, liveKeys: [...view.keys],
      ...(view.extraKeys === undefined ? {} : { liveExtraKeys: [...view.extraKeys] }),
      ...(view.why === undefined ? {} : { liveWhy: view.why }),
      ...(cliDialog === null ? {} : { cliDialog }),
      ...(episode === null ? {} : { liveEpisode: episode }),
    });
  }

  /** The occurrence ends and the field goes out. */
  #end(): void {
    if (this.#occurrence === null) return;
    this.#occurrence = null;
    this.#port.emit(null);
  }
}

function sameKeys<K extends DialogKeyName>(a: readonly K[], b: readonly K[]): boolean {
  return a.length === b.length && a.every((key, i) => key === b[i]);
}

/** A call a card stands for, with where it is known from: the part of a binding that names the call. */
function callKey(call: CallIdentity): string {
  return `${call.source}:${call.id}`;
}

/**
 * `screen` proves the dialog of a permission card without the approve button: it shows the card's fingerprint, and
 * the card's transcript call, if it has one, is `waiting`, the transcript's waiting call (the case in which
 * {@link provenOn} keeps the card's call).
 */
function cardOnScreen(screen: string, standing: CardStanding, waiting: string | null): boolean {
  if (standing.print === undefined) return false;
  const ended = standing.identity?.source === 'transcript' && standing.identity.id !== waiting;
  return !ended && parseOptions(screen)?.bodyPrint === standing.print;
}

/** The call of a consent channel card, by its key: the per-call key of the hook dump. */
function hookCall(key: string): string {
  return callKey({ source: 'hook', id: key });
}

/** `key` takes `value` as the newest entry of `map`; past {@link CALLS_KEPT} entries the oldest goes. */
function remember<V>(map: Map<string, V>, key: string, value: V): void {
  map.delete(key);
  map.set(key, value);
  const oldest = map.keys().next();
  if (map.size > CALLS_KEPT && oldest.done !== true) map.delete(oldest.value);
}
