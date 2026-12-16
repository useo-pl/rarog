/**
 * What stands for the dialog on screen as far as the live card is concerned (`live-dialog.ts`): the kind of a card the
 * driver published or held and the call it stands for, and from the driver's state whether a card with key buttons, a
 * held card or a card without buttons stands now, with the evidence of a card without buttons checked against a fresh
 * screen, and how a consent channel card holds the dialog. No read, no timer, no occurrence state: the caller passes
 * what it knows.
 */
import { EXIT_PLAN_MODE_TOOL } from '@rarog/shared';
import type { ActiveReq } from '../../herdr/dialogs/cards/build.ts';
import { parseOptions } from '../../herdr/dialogs/index.ts';
import { CONSENT_HOLDING_STATES } from '../../herdr/dialogs/layer1/contract.ts';
import type { ConsentWireState } from '../../herdr/dialogs/layer1/contract.ts';
import type { LiveCardShape } from '../../herdr/dialogs/live/model.ts';
import type { OwnKind, OwnPrintSource } from '../../herdr/dialogs/live/none.ts';
import { cardShowsAll } from '../tool-text.ts';
import type { DriverEvent } from '../types.ts';

/**
 * How long a card the driver holds back (it waits for the consent channel card or for the judgement of its no-hook
 * episode) keeps the live card away. Both waits are a few seconds; a held mark the driver never resolved expires here.
 */
export const LIVE_HELD_MAX_MS = 10_000;

/** The call of a permission card whose fingerprint the screen shows: for the `approve` line and the late hook. */
export interface LiveCall {
  readonly toolName: string;
  readonly toolUseId: string;
  readonly input: unknown;
}

/**
 * The call a card stands for, with where it is known from: `transcript` = the `tool_use.id` of the transcript entry
 * the card was built from (`ActiveReq.callId`, or the `toolUseId` of its origin from the transcript), `hook` = the
 * per-call key of the hook dump it was built from (`CardOrigin.callKey`). Only a transcript entry can be the driver's
 * waiting call, so the source stays with the id.
 */
export interface CallIdentity {
  readonly source: 'transcript' | 'hook';
  readonly id: string;
}

/**
 * The call `active` stands for, whatever the card (a permission, a question, a screen dialog, with key buttons or
 * without); `undefined` = a card of the screen alone or of a dump without a per-call key (the question form's). A card
 * may name its transcript entry only in its origin (the card without buttons of a form tab no question of the entry
 * matches); an origin from a hook dump binds by its per-call key alone, never by the `toolUseId` it carries.
 */
export function callIdentityOf(active: ActiveReq): CallIdentity | undefined {
  if (active.callId !== undefined) return { source: 'transcript', id: active.callId };
  const { origin } = active;
  if (origin?.source === 'jsonl' && origin.toolUseId !== undefined) {
    return { source: 'transcript', id: origin.toolUseId };
  }
  const key = origin?.callKey;
  return key === undefined ? undefined : { source: 'hook', id: key };
}

/**
 * A card with key buttons as the `live-none` line counts it (`herdr/dialogs/live/none.ts`): its kind and its
 * fingerprint at publication with the parser a fresh screen is read by. For the log only: what decides the live card
 * next to a permission card stays {@link Shown.print}.
 */
export interface OwnCard {
  readonly kind: OwnKind;
  /** The card's fingerprint; `null` = none (a question answered through the hook stands for its whole call). */
  readonly print: string | null;
  readonly source: OwnPrintSource;
}

/** A card the module did not see published: no fingerprint. */
export const UNSEEN: OwnCard = { kind: 'unseen', print: null, source: 'none' };

/**
 * A published card with key buttons as an {@link OwnCard}: a permission with its approve button, a layer 2 card (its
 * block print), the trust dialog without digits, a known screen dialog, or a question. A question answered by a key
 * carries the body print of the tab it was built from; one answered through the hook (its channel, whatever source the
 * card names as its origin) stands for every tab of its call, so it carries none. A card the phone cannot operate (a
 * degraded consent, a plan card without its auto option, a question the phone cannot answer) is no card with key
 * buttons ({@link kindOf}).
 */
export function ownOf(active: ActiveReq, event: DriverEvent): OwnCard {
  const body = active.bodyPrint ?? null;
  if (event.type === 'permission-request') return { kind: 'permission', print: body, source: 'body' };
  if (event.type === 'question-request') {
    if (active.layer2Card !== undefined) return { kind: 'layer2', print: active.layer2Card.print, source: 'block' };
    if (event.channel === 'hook' || active.hookAnswer !== undefined) {
      return { kind: 'question', print: null, source: 'none' };
    }
    return { kind: 'question', print: body, source: 'body' };
  }
  if (event.type === 'screen-dialog' && active.trustArrow !== undefined) {
    return { kind: 'trust', print: body, source: 'trust' };
  }
  if (event.type === 'screen-dialog' && event.knownDialog !== undefined) {
    return { kind: 'known', print: body, source: 'body' };
  }
  return UNSEEN;
}

/**
 * The card the driver last published or held, as the live card sees it; a consent card the driver keeps unpublished
 * under a consent channel card counts as published, a card without buttons.
 */
export interface Shown {
  readonly active: ActiveReq;
  /** `own` = a card with key buttons; `held` = held back, not published. */
  readonly kind: 'own' | 'held' | Exclude<LiveCardShape, 'no-card'>;
  /** A card with key buttons as the log counts it. */
  readonly own?: OwnCard;
  /** Fingerprint of the dialog a permission card came from (`ActiveReq.bodyPrint`), with key buttons or without. */
  readonly print?: string;
  /** The card stands for a transcript entry the screen confirmed (its call input). */
  readonly toolUse: boolean;
  /** The call of a permission card with its input. */
  readonly call?: LiveCall;
  /** The call a published card stands for ({@link callIdentityOf}): what the occurrence binds to. */
  readonly identity?: CallIdentity;
  readonly at: number;
}

/** What stands for the dialog on screen, as far as the live card is concerned. */
export type Standing =
  | {
    readonly kind: 'own'; readonly print?: string; readonly identity?: CallIdentity;
    /** The card as the log counts it; absent for a consent channel card. */
    readonly own?: OwnCard;
  }
  /** A held card binds to no call: the live card waits for it. */
  | { readonly kind: 'held'; readonly identity?: never }
  | {
    readonly kind: 'card'; readonly shape: LiveCardShape; readonly toolUse: boolean;
    /** Fingerprint of the dialog the card without buttons came from; the screen must show it for its evidence. */
    readonly print?: string;
    readonly call?: LiveCall;
    /** The call the card stands for, with its input or without it. */
    readonly identity?: CallIdentity;
  };
export type CardStanding = Extract<Standing, { kind: 'card' }>;

/** No card stands for the dialog on screen, and no fact of another dialog's card counts for it. */
export const ANOTHER_DIALOG: CardStanding = { kind: 'card', shape: 'no-card', toolUse: false };

/**
 * A permission card without buttons over the fresh screen. Its transcript entry counts only for the dialog whose
 * fingerprint the screen shows: another fingerprint means no card stands for the dialog on screen, and a card or a
 * screen without a fingerprint proves no dialog, so the card stands without it. It also counts only while the
 * transcript holds the card's call as the waiting one (`waiting`) when the card came from a transcript entry: a call
 * that ended or gave way to the next one answers no dialog on screen, whatever it shows.
 */
export function provenOn(screen: string, standing: CardStanding, waiting: string | null): CardStanding {
  const print = standing.print === undefined ? null : parseOptions(screen)?.bodyPrint ?? null;
  const ended = standing.identity?.source === 'transcript' && standing.identity.id !== waiting;
  if (print === null || (ended && print === standing.print)) return { ...standing, toolUse: false };
  return print === standing.print ? standing : ANOTHER_DIALOG;
}

/** A permission or question card as the driver publishes it. */
type DecisionEvent = Extract<DriverEvent, { type: 'permission-request' | 'question-request' }>;

/**
 * Whether the phone operates the dialog from today's card, by the rule the app draws the card with: a permission card
 * with its approve action (the manager's `canAllow`), which a plan card has only with the auto option the app approves
 * a plan with (`alwaysLabel`); a question with an answer the phone may pick (`role` answer or none, not
 * `terminalOnly`), the exit of a one-question card, or the free-text field, which the phone has only for a question
 * answered through the hook (it hides the free-text row of a card answered by a key). A card without such a control is
 * a card without buttons: the live card stands next to it.
 */
function phoneOperates(event: DecisionEvent): boolean {
  if (event.type === 'permission-request') {
    const approves = event.input !== null && event.canAllow !== false
      && cardShowsAll(event.displayText, event.truncation);
    return approves && (event.toolName !== EXIT_PLAN_MODE_TOOL || (event.alwaysLabel ?? '').trim() !== '');
  }
  if (event.channel === 'hook') return true;
  const [first, ...rest] = event.questions;
  const exit = first?.options.find((option) => option.role === 'exit');
  if (rest.length === 0 && exit !== undefined && exit.terminalOnly !== true) return true;
  return event.questions.some((question) => question.options.some(
    (option) => (option.role ?? 'answer') === 'answer' && option.terminalOnly !== true,
  ));
}

/** The kind of a published card: a card with key buttons, or one of the three shapes without them. */
export function kindOf(active: ActiveReq, event: DriverEvent): Shown['kind'] {
  if (event.type === 'permission-request') return phoneOperates(event) ? 'own' : 'degraded';
  if (event.type === 'screen-dialog') return event.knownDialog === undefined ? 'screen-dialog' : 'own';
  if (event.type === 'question-request') {
    if (active.layer2Card !== undefined) return 'own';
    return phoneOperates(event) ? 'own' : 'terminal';
  }
  return 'own';
}

/** One consent channel card of the engine session as the live card reads it (`HerdrDriverDeps.consentLiveChannel`). */
export interface LiveChannelCard {
  /** The card's `permId`: the per-call key of the hook dump the card stands for. */
  readonly key: string;
  /** The card's state on the wire: an answer still being written goes as `sent`. */
  readonly state: ConsentWireState;
  /** The card carries the approve button (`canAllow` on the wire). */
  readonly approve: boolean;
  /** Ms since the hook took the card's answer (`claimed`), from the record's claim time; absent in other states. */
  readonly claimedAge?: number;
}

/** The consent channel of an engine session in one synchronous read. */
export interface LiveChannelRead {
  readonly cards: readonly LiveChannelCard[];
}

/**
 * What the live card knows of the consent channel now: the cards of one read, or, with no read (no source, no engine
 * session, an exception), only whether a channel card holds the dialog, which then counts as one with the approve
 * button.
 */
export type LiveChannel =
  | ({ readonly read: true } & LiveChannelRead)
  | { readonly read: false; readonly holds: boolean };

/**
 * How the consent channel holds the dialog: by a card with the approve button (the phone answers with it, so no live
 * card stands), by cards without it (an answer that waits for the hook, or a card with only Deny: the live card stands
 * next to them), or not at all. A card holds while the hook waits for its answer file (`CONSENT_HOLDING_STATES`). The
 * call is named only when exactly one card holds: the screen shows one dialog, and with more cards nothing says whose.
 */
type ChannelHold =
  | { readonly kind: 'approve' | 'card'; readonly identity?: CallIdentity }
  | { readonly kind: 'none' };

function holdOf(channel: LiveChannel): ChannelHold {
  if (!channel.read) return { kind: channel.holds ? 'approve' : 'none' };
  const holding = channel.cards.filter((card) => (CONSENT_HOLDING_STATES as readonly string[]).includes(card.state));
  const only = holding.length === 1 ? holding[0] : undefined;
  const identity = only === undefined ? {} : { identity: { source: 'hook', id: only.key } as const };
  if (holding.some((card) => card.approve)) return { kind: 'approve', ...identity };
  return holding.length === 0 ? { kind: 'none' } : { kind: 'card', ...identity };
}

/** A consent channel card with the approve button holds the dialog, or the cards were not read while one holds. */
export function approveHolds(channel: LiveChannel): boolean {
  return holdOf(channel).kind === 'approve';
}

/** The answer of one consent channel card to its dialog ({@link channelAnswers}). */
export interface ChannelAnswer {
  /** The card's key: the call is the hook's per-call key, `hook:<key>` in a binding. */
  readonly key: string;
  /** The hook took the answer (`claimed`); `false` = it lies for the hook (`sent`). */
  readonly claimed: boolean;
  /** Ms since the hook took it; `0` while it lies for the hook. */
  readonly age: number;
}

/**
 * The one place that takes a consent channel card as an answer to its dialog, from one read of the channel: a card in
 * `sent` (the answer lies for the hook, which hands it to the terminal next) or in `claimed` (the hook took it). A key
 * that reached the terminal after that answer would go to the next dialog. `released` and `revoked` are no answer, nor
 * is a card that waits (`pending`, with the approve button or with only Deny), nor a card past its dialog (`running`
 * and the final states). With no read, none: a card in `sent` holds the dialog then, and no live card stands
 * ({@link approveHolds}).
 */
export function channelAnswers(channel: LiveChannel): readonly ChannelAnswer[] {
  if (!channel.read) return [];
  return channel.cards.flatMap((card): ChannelAnswer[] => {
    if (card.state === 'sent') return [{ key: card.key, claimed: false, age: 0 }];
    if (card.state === 'claimed') return [{ key: card.key, claimed: true, age: Math.max(0, card.claimedAge ?? 0) }];
    return [];
  });
}

/** What {@link standingOf} reads from the driver, each when it needs it. */
export interface StandingFacts {
  /** The consent channel of the session now. */
  readonly channel: () => LiveChannel;
  /** The card the driver holds for the pane; `null` = none. */
  readonly activeReq: () => ActiveReq | null;
  /** The card the driver last published or held. */
  readonly shown: () => Shown | null;
  /** Driver clock. */
  readonly now: () => number;
}

/**
 * The card that stands for the dialog now, from the driver's state; no read. A consent channel card with the approve
 * button stands as a card with key buttons. Channel cards without it stand as a card without buttons, unless a card
 * with key buttons the driver published stands for the dialog (a question, a layer 2 card, a known dialog): a card the
 * driver keeps under a channel card unpublished does not hide them.
 */
export function standingOf(facts: StandingFacts): Standing {
  const hold = holdOf(facts.channel());
  const named = hold.kind === 'none' || hold.identity === undefined ? {} : { identity: hold.identity };
  if (hold.kind === 'approve') return { kind: 'own', ...named };
  const active = facts.activeReq();
  const shown = facts.shown();
  const published = active !== null && shown !== null && shown.active === active && shown.kind === 'own';
  if (hold.kind === 'card' && !published) {
    return { kind: 'card', shape: 'degraded', toolUse: false, ...named };
  }
  if (active === null) {
    if (shown?.kind === 'held' && facts.now() - shown.at < LIVE_HELD_MAX_MS) return { kind: 'held' };
    return { kind: 'card', shape: 'no-card', toolUse: false };
  }
  // A card the module did not see published counts as one with buttons.
  if (shown === null || shown.active !== active || shown.kind === 'held') return { kind: 'own', own: UNSEEN };
  const print = shown.print === undefined ? {} : { print: shown.print };
  const identity = shown.identity === undefined ? {} : { identity: shown.identity };
  if (shown.kind === 'own') return { kind: 'own', ...print, ...identity, own: shown.own ?? UNSEEN };
  const call = shown.call === undefined ? {} : { call: shown.call };
  return { kind: 'card', shape: shown.kind, toolUse: shown.toolUse, ...print, ...call, ...identity };
}
