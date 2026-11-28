/**
 * Live dialog card on the driver (`docs/dialogs.md`, "Live dialog card"): while the pane waits on a dialog and no card
 * with key buttons, consent channel card or layer 2 card stands for the dialog on screen, the dialog region goes to the
 * phone as `SessionSummary.herdrDialogLive`, next to today's card, under an occurrence `lv:<12 hex>` whose revision grows
 * when the view changes. The module issues, refreshes and ends occurrences, writes the `live-card` audit line and
 * orders the evaluation of a pane under a CLI consent dialog herdr does not block on. For the key step
 * (`live-step.ts`) it computes the view of a fresh screen, consumes an occurrence on Enter and Esc and applies the read
 * after a key. It sends no key and builds no card; the view and the key rule are the pure module
 * `herdr/dialogs/live/`.
 */
import { randomBytes } from 'node:crypto';
import type { CliDialogClass, DialogLiveKey, HerdrDialogLive } from '@rarog/shared';
import type { AuditCaseShape } from '../../herdr/audit.ts';
import type { ActiveReq } from '../../herdr/dialogs/cards/build.ts';
import { parseOptions } from '../../herdr/dialogs/index.ts';
import type { ScreenConsentDialogId, StartDialog } from '../../herdr/dialogs/index.ts';
import { ANSWERED_HOOK_SHIELD_MS } from '../../herdr/dialogs/timing.ts';
import { liveClass, liveDialogView, liveDialogWire } from '../../herdr/dialogs/live/model.ts';
import type { LiveCardShape, LiveDialogView, LivePlace } from '../../herdr/dialogs/live/model.ts';
import type { LiveConsentFacts } from '../../herdr/dialogs/live/policy.ts';
import { liveRegion } from '../../herdr/dialogs/live/view.ts';
import { isStateOnlyEngine } from '../../herdr/types.ts';
import type { HerdrEngine } from '../../herdr/types.ts';
import type { Scheduler, TimerHandle } from '../runtime.ts';
import { cardShowsAll } from '../tool-text.ts';
import type { DriverEvent } from '../types.ts';

/** Prefix of a live card occurrence id. */
export const LIVE_ID_PREFIX = 'lv:';

/**
 * How long a card the driver holds back (it waits for the consent channel card or for the judgement of its no-hook
 * episode) keeps the live card away. Both waits are a few seconds; a held mark the driver never resolved expires here.
 */
export const LIVE_HELD_MAX_MS = 10_000;

/**
 * How long after Enter or Esc of the live card the same fingerprint gets no new occurrence: a screen the CLI has not
 * repainted yet still shows the answered dialog, and a second Enter on it would answer the next one.
 */
export const LIVE_REISSUE_BLOCK_MS = ANSWERED_HOOK_SHIELD_MS;

/** Issued ids the module remembers, so a key for an id it issued earlier is stale rather than unknown. */
const ISSUED_KEPT = 64;

/** One issued live card: the occurrence and the view the phone was sent last. */
export interface LiveOccurrence {
  /** `lv:<12 hex>`, random: the same dialog reopened or in another session gets another id. */
  readonly id: string;
  /** What the occurrence is bound to: the engine session and the registry episode, or the pane and its start dialog. */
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

/** The call of a permission card whose fingerprint the screen shows: for the `approve` line and the late hook. */
export interface LiveCall {
  readonly toolName: string;
  readonly toolUseId: string;
  readonly input: unknown;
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
}

/** Fields of a `live-card` audit line. */
export type LiveCardFields = Required<Pick<AuditCaseShape, 'reqId' | 'liveShape' | 'liveKeys'>>
  & Pick<AuditCaseShape, 'liveWhy'> & { readonly cliDialog?: CliDialogClass };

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
  /** Whether a consent channel card stands for the session (`ConsentChannel.consentCardStands`). */
  readonly channelCard: (onError: boolean) => boolean;
  /**
   * Consent channel facts of the dialog (`ScreenFallback.liveFacts`). `toolUse`: the transcript entry of the dialog on
   * screen is known; `episode: false`: the standing no-hook episode came with a card of another dialog.
   */
  readonly consentFacts: (toolUse: boolean, episode: boolean) => LiveConsentFacts;
  /** The start dialog the start gate remembers (`StartDialogGate.standing`); `null` outside the start phase. */
  readonly startDialog: () => StartDialog | null;
  /** Occurrence id source; tests pass their own. */
  readonly newId?: () => string;
}

/** What the module needs from the driver facade. */
export interface LiveDialogPort {
  disposed(): boolean;
  /** The effective block of the driver (herdr `blocked` or a dialog a fallback holds): its own poll evaluates it. */
  blocked(): boolean;
  /** The CLI consent dialog that stands, one herdr does not report as a block (the pane is `idle` under it). */
  consentDialog(): ScreenConsentDialogId | null;
  /** Orders one evaluation of the driver; it ends with {@link LiveDialogCards.observe}. */
  evaluate(): Promise<void>;
  /** Driver clock when the current block began. */
  blockedAt(): number;
  /** The card the driver holds for the pane; `null` = none. */
  activeReq(): ActiveReq | null;
  /** Engine session of the pane. */
  engineSession(): string;
  /** The window right after an own answer or decision, when the screen may still show the answered dialog. */
  shielded(): boolean;
  /** The driver's screen read, from the screen cache while it is fresh; `null` = the read failed. */
  readDialog(): Promise<string | null>;
  /** Sends the field to the manager; `null` = the live card is gone. */
  emit(live: HerdrDialogLive | null): void;
  /** Writes one `live-card` audit line. */
  audit(fields: LiveCardFields): void;
}

/** The card the driver last published or held, as the live card sees it. */
interface Shown {
  readonly active: ActiveReq;
  /** `own` = a card with key buttons; `held` = held back, not published. */
  readonly kind: 'own' | 'held' | Exclude<LiveCardShape, 'no-card'>;
  /** Fingerprint of the dialog a permission card came from (`ActiveReq.bodyPrint`), with key buttons or without. */
  readonly print?: string;
  /** The card stands for a transcript entry the screen confirmed (its call input). */
  readonly toolUse: boolean;
  /** The call of a permission card with its input. */
  readonly call?: LiveCall;
  readonly at: number;
}

/** What stands for the dialog on screen, as far as the live card is concerned. */
type Standing =
  | { readonly kind: 'own'; readonly print?: string }
  | { readonly kind: 'held' }
  | {
    readonly kind: 'card'; readonly shape: LiveCardShape; readonly toolUse: boolean;
    /** The standing no-hook episode may be the one of this dialog; `false` = it is not proven to be. */
    readonly episode: boolean;
    /** Fingerprint of the dialog the card without buttons came from; the screen must show it for its evidence. */
    readonly print?: string;
    readonly call?: LiveCall;
  };
type CardStanding = Extract<Standing, { kind: 'card' }>;

/** No card stands for the dialog on screen, and no fact of another dialog's card counts for it. */
const ANOTHER_DIALOG: CardStanding = { kind: 'card', shape: 'no-card', toolUse: false, episode: false };

/**
 * A permission card without buttons over the fresh screen. Its transcript entry and its no-hook episode count only for
 * the dialog whose fingerprint the screen shows: another fingerprint means no card stands for the dialog on screen, and
 * a card or a screen without a fingerprint proves no dialog, so the card stands without them.
 */
function provenOn(screen: string, standing: CardStanding): CardStanding {
  const print = standing.print === undefined ? null : parseOptions(screen)?.bodyPrint ?? null;
  if (print === null) return { ...standing, toolUse: false, episode: false };
  return print === standing.print ? standing : ANOTHER_DIALOG;
}

/** The kind of a published card: a card with key buttons, or one of the three shapes without them. */
function kindOf(active: ActiveReq, event: DriverEvent): Shown['kind'] {
  if (event.type === 'permission-request') {
    const withoutApprove = event.input === null || event.canAllow === false
      || !cardShowsAll(event.displayText, event.truncation);
    return withoutApprove ? 'degraded' : 'own';
  }
  if (event.type === 'screen-dialog') return event.knownDialog === undefined ? 'screen-dialog' : 'own';
  if (event.type === 'question-request') {
    if (active.layer2Card !== undefined) return 'own';
    const answered = event.questions.every((question) => question.options.every((option) => option.terminalOnly));
    return answered ? 'terminal' : 'own';
  }
  return 'own';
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
  /** The last Enter or Esc: the fingerprint it went to and when (the re-issue block). */
  #lastUse: { readonly id: string; readonly print: string; readonly at: number } | null = null;

  constructor(config: LiveDialogConfig, port: LiveDialogPort) {
    this.#config = config;
    this.#port = port;
  }

  /** The standing occurrence with this id that takes keys; `null` = unknown, replaced, ended or used. */
  occurrence(id: string): LiveOccurrence | null {
    const standing = this.#occurrence;
    return standing?.id === id && !standing.used ? standing : null;
  }

  /**
   * The standing occurrence with this id that takes keys and still stands for the pane as it is now: its binding is
   * the one the facts give now (engine session and registry episode, or pane and start dialog). `null` = unknown,
   * replaced, ended, used, or bound elsewhere now. No read.
   */
  boundNow(id: string): LiveOccurrence | null {
    const standing = this.occurrence(id);
    return standing !== null && standing.bind === this.#bindOf(this.#config.startDialog()) ? standing : null;
  }

  /** The standing occurrence that takes keys; `null` = none. */
  current(): LiveOccurrence | null {
    const standing = this.#occurrence;
    return standing === null || standing.used ? null : standing;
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

  /** The fingerprint Enter or Esc went to within {@link LIVE_REISSUE_BLOCK_MS}; `null` = none. */
  recentPrint(): string | null {
    return this.recentlyUsed() === null ? null : this.#lastUse?.print ?? null;
  }

  /**
   * A key now would go past a dialog a live Enter or Esc decided: `bound` (the fingerprint {@link recentPrint} gave
   * when the caller took the request) or the fingerprint used within the block now, and `screen` shows that dialog (the
   * same fingerprint), no dialog, or was not read (`null`). Another dialog on screen is not decided by those keys, and
   * the block running out while the request waits does not free a key for the dialog it decided. No read.
   */
  usedOn(screen: string | null, bound: string | null): boolean {
    const decided = [bound, this.recentPrint()].filter((print): print is string => print !== null);
    if (decided.length === 0) return false;
    if (screen === null) return true;
    const region = liveRegion(screen);
    return region === null || decided.includes(region.print);
  }

  /**
   * The live card a fresh `screen` gives under what stands for the dialog now: the view the key step compares with the
   * occurrence. `noClass`: the registry class is in doubt, so a dialog in the session is judged with no class (a
   * consent dialog); a start dialog keeps the class of its signature. `channel` = a consent channel card stands or a
   * card is held back for it; `null` = no live card (the level, the pane does not wait, a card with key buttons, no
   * dialog). No read, no state change.
   */
  viewOf(screen: string, noClass = false): LiveSight | 'channel' | null {
    if (!this.#works() || !this.#waiting() || this.#unblocked) return null;
    if (this.#config.channelCard(true)) return 'channel';
    const sight = this.#sight(screen, noClass);
    return sight === 'held' ? 'channel' : sight;
  }

  /**
   * Enter or Esc is about to go to occurrence `id`: it takes no further key. The field stays with the manager until the
   * next read ({@link refresh} or an evaluation) replaces or ends it; the same fingerprint gets no new occurrence for
   * {@link LIVE_REISSUE_BLOCK_MS}.
   */
  use(id: string): void {
    const standing = this.occurrence(id);
    if (standing === null) return;
    this.#occurrence = { ...standing, used: true };
    this.#lastUse = { id, print: standing.view.print, at: this.#config.scheduler.now() };
  }

  /**
   * A read after a key of the step (`null` = the read failed): the next revision, a new occurrence or the end, with the
   * field to the manager as an evaluation sends it, but without the grace and the shield of an own answer, which stand
   * right after the key. A used occurrence always ends here unless a new one replaces it, so the manager never keeps a
   * field the step consumed. Returns the field that stands now; `null` = none.
   */
  refresh(screen: string | null): HerdrDialogLive | null {
    if (!this.#works()) return null;
    if (this.#port.disposed() || !this.#waiting() || this.#unblocked) this.#end();
    else if (screen !== null) this.#apply(screen);
    if (this.#occurrence?.used === true) this.#end();
    const standing = this.current();
    return standing === null ? null : liveDialogWire(standing.view, standing.id, standing.rev);
  }

  /** The driver published a card for the pane (`#showCard`): what it is decides whether the live card stands next to it. */
  cardShown(active: ActiveReq, event: DriverEvent): void {
    const kind = kindOf(active, event);
    const toolUse = event.type === 'permission-request' && event.input !== null && active.callId !== undefined;
    this.#shown = {
      active, kind, toolUse, at: this.#config.scheduler.now(),
      ...(event.type === 'permission-request' && active.bodyPrint !== undefined ? { print: active.bodyPrint } : {}),
      ...(event.type === 'permission-request' && event.input !== null && active.callId !== undefined
        ? { call: { toolName: event.toolName, toolUseId: active.callId, input: event.input } }
        : {}),
    };
  }

  /** The driver held a card back instead of publishing it: the live card waits as long as that card does. */
  cardHeld(active: ActiveReq): void {
    this.#shown = { active, kind: 'held', toolUse: false, at: this.#config.scheduler.now() };
  }

  /**
   * The driver told the manager a state (`agent-state`). Any state but `blocked` clears the manager's field, so the
   * occurrence ends with it; until the manager hears `blocked` again a new field would be dropped, so none is issued.
   * The driver tells one at each change of a CLI consent dialog, so here the module starts or stops following it.
   */
  stateSent(state: 'working' | 'idle' | 'blocked'): void {
    this.#unblocked = state !== 'blocked';
    if (this.#unblocked) this.#end();
    this.#follow();
  }

  /** The driver is detached: no evaluation is ordered any more. */
  dispose(): void {
    this.#following = false;
    this.#stopFollowing();
  }

  /**
   * One look at the pane after an evaluation of the driver. The pane does not wait, or the manager was last told it does
   * not: the occurrence ends. Within the grace of the block, of a held card or of an own answer nothing new is issued.
   * A card with key buttons, a consent channel card or a layer 2 card ends the occurrence, unless the screen proves
   * another dialog than the one of an own permission card (a desk decision in a queue leaves that card standing). The
   * transcript entry and the no-hook episode of a permission card without buttons count only while the screen shows
   * its fingerprint. Otherwise the view of a fresh screen issues an occurrence, the next revision of the standing one,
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
      this.#end();
      return;
    }
    if (this.#config.scheduler.now() - this.#port.blockedAt() < this.#config.graceMs) return;
    if (this.#occurrence === null && this.#port.shielded()) return;
    const before = this.#standing();
    if (before.kind === 'held') return;
    if (before.kind === 'own' && before.print === undefined) {
      this.#end();
      return;
    }
    const scope = this.#scope();
    const screen = await this.#port.readDialog();
    if (this.#port.disposed() || !this.#waiting() || this.#unblocked || this.#scope() !== scope || screen === null) {
      return;
    }
    this.#apply(screen);
  }

  /** One screen applied: the view issues an occurrence or its next revision, or ends it; a held card keeps it. */
  #apply(screen: string): void {
    const sight = this.#sight(screen);
    if (sight === 'held') return;
    if (sight === null) {
      this.#end();
      return;
    }
    this.#show(sight);
  }

  /**
   * The live card of `screen` under what stands for the dialog now; the one place the view is computed. `noClass`: a
   * dialog in the session is judged with no registry class.
   */
  #sight(screen: string, noClass = false): LiveSight | 'held' | null {
    let standing = this.#standing();
    if (standing.kind === 'held') return 'held';
    if (standing.kind === 'own') {
      const print = standing.print === undefined ? null : parseOptions(screen)?.bodyPrint ?? null;
      if (print === null || print === standing.print) return null;
      // The own permission card describes another dialog than the one on screen: no card stands for this one.
      standing = ANOTHER_DIALOG;
    } else if (standing.shape === 'degraded') {
      standing = provenOn(screen, standing);
    }
    const start = this.#config.startDialog();
    const place: LivePlace = start === null
      ? { kind: 'session', cliDialog: noClass ? null : this.#config.cliReserve.cliWaiting }
      : { kind: 'start', startDialog: start.id };
    const view = liveDialogView(screen, {
      level: this.#config.level, place, ownCard: false,
      consent: this.#config.consentFacts(standing.toolUse, standing.episode),
    });
    if (view === null) return null;
    const bind = this.#bindOf(start);
    const call = standing.toolUse ? standing.call : undefined;
    return { view, bind, shape: standing.shape, cliDialog: liveClass(place), ...(call === undefined ? {} : { call }) };
  }

  /** The card that stands for the dialog now, from the driver's state; no read. */
  #standing(): Standing {
    if (this.#config.channelCard(true)) return { kind: 'own' };
    const active = this.#port.activeReq();
    const shown = this.#shown;
    if (active === null) {
      if (shown?.kind === 'held' && this.#config.scheduler.now() - shown.at < LIVE_HELD_MAX_MS) return { kind: 'held' };
      return { kind: 'card', shape: 'no-card', toolUse: false, episode: true };
    }
    // A card the module did not see published counts as one with buttons.
    if (shown === null || shown.active !== active || shown.kind === 'held') return { kind: 'own' };
    const print = shown.print === undefined ? {} : { print: shown.print };
    if (shown.kind === 'own') return { kind: 'own', ...print };
    const call = shown.call === undefined ? {} : { call: shown.call };
    return { kind: 'card', shape: shown.kind, toolUse: shown.toolUse, episode: true, ...print, ...call };
  }

  /**
   * What an occurrence is bound to under the facts now: the pane and its start dialog before the session starts, else
   * the engine session and the registry episode.
   */
  #bindOf(start: StartDialog | null): string {
    return start === null ? this.#scope() : `pane|${start.id ?? start.title ?? ''}`;
  }

  /** What a session occurrence is bound to: the engine session and the registry episode. */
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

  /**
   * A view for the phone: a new occurrence when none stands, it is bound elsewhere or it is used, else the next
   * revision when the fingerprint or the field changed. Within {@link LIVE_REISSUE_BLOCK_MS} after Enter or Esc the
   * fingerprint they went to gets no new occurrence, and a used one ends. The field goes out only with a new occurrence
   * or revision; the audit line at the issue and when the keys change.
   */
  #show({ view, bind, shape, cliDialog }: LiveSight): void {
    const body = JSON.stringify(liveDialogWire(view, '', 0));
    const standing = this.#occurrence;
    if (standing !== null && !standing.used && standing.bind === bind) {
      if (standing.view.print === view.print && standing.body === body) return;
      this.#occurrence = { ...standing, rev: standing.rev + 1, view, body, shape };
      this.#port.emit(liveDialogWire(view, standing.id, standing.rev + 1));
      if (!sameKeys(standing.view.keys, view.keys)) this.#note(this.#occurrence, cliDialog);
      return;
    }
    if (this.recentlyUsed() !== null && this.#lastUse?.print === view.print) {
      this.#end();
      return;
    }
    const id = this.#config.newId?.() ?? `${LIVE_ID_PREFIX}${randomBytes(6).toString('hex')}`;
    this.#occurrence = { id, bind, rev: 0, view, body, shape, used: false };
    this.#issued.push(id);
    if (this.#issued.length > ISSUED_KEPT) this.#issued.shift();
    this.#port.emit(liveDialogWire(view, id, 0));
    this.#note(this.#occurrence, cliDialog);
  }

  #note(occurrence: LiveOccurrence, cliDialog: CliDialogClass | null): void {
    const { view } = occurrence;
    this.#port.audit({
      reqId: occurrence.id, liveShape: occurrence.shape, liveKeys: [...view.keys],
      ...(view.why === undefined ? {} : { liveWhy: view.why }),
      ...(cliDialog === null ? {} : { cliDialog }),
    });
  }

  /** The occurrence ends and the field goes out. */
  #end(): void {
    if (this.#occurrence === null) return;
    this.#occurrence = null;
    this.#port.emit(null);
  }
}

function sameKeys(a: readonly DialogLiveKey[], b: readonly DialogLiveKey[]): boolean {
  return a.length === b.length && a.every((key, i) => key === b[i]);
}
