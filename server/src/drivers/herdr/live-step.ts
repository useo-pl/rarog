/**
 * Live dialog card key step (`docs/dialogs.md`, "Live dialog card"): the one function that sends a key of the live
 * card (Esc, an arrow, a side key or Enter) to the dialog its occurrence stands for, and the binding of a `deny` of
 * today's card to the same occurrence. One key per occurrence: Enter and Esc use it right before the key (an arrow or
 * a side key does not), a key while another one is in flight is refused, and a key never goes again after a failed
 * call. The facade sends the key through its client methods past the start gate and the pause gate, since the live
 * card shows the dialog as the terminal does; the occurrence and the view stay with `live-dialog.ts`. After the key a
 * short settle and a fresh read give the card the phone gets back and the `live-verify` line.
 *
 * Order (each refusal sends no key):
 * 0. the pane is a Claude Code pane (else `not-shown`, as `live-dialog.ts` issues no card for another engine);
 * 1. the occurrence takes keys (else `stale`, or `not-shown` when no card stands and the id was never issued), no
 *    other key is in flight, the key is among the keys or the side keys of the occurrence;
 * 2. in the driver queue, the same `rev`, then a fresh read of the registry of the engine session, which the driver
 *    takes as a registry signal (so the class and the episode of the key come from it), then a fresh screen read;
 * 3. with no `await` up to the key: the occurrence still takes keys at the same `rev`; the view of the fresh screen
 *    has the same binding (engine session, registry episode and the call of the card that stands, or pane and start
 *    dialog) and fingerprint, the transcript still holds that call as the waiting one when it is a transcript entry
 *    (or an evaluation of the driver since kept its card), no consent channel card holds the dialog, the key is among
 *    its keys or side keys, judged with no registry class when the registry read failed or was not made (a consent
 *    dialog), and no Enter or Esc of the live card went to the dialog of the fresh screen within the re-issue block;
 * 4. the late hook note (Enter on the dialog of a permission card's call), the occurrence used (Enter, Esc), one key;
 *    a key that went and ends the dialog of today's consent card built from the screen ends that card at once;
 * 5. after the settle, a fresh read: the next card or none, and the verify line.
 */
import type { CliDialogClass, DialogKeyBody, DialogKeyName, HerdrDialogLive } from '@rarog/shared';
import type { CliWaitingSignal } from '../../cli-version.ts';
import type { AuditCaseShape, HerdrRefuseReason, LiveKeyResult } from '../../herdr/audit.ts';
import type { ActiveReq } from '../../herdr/dialogs/cards/build.ts';
import { parseOptions } from '../../herdr/dialogs/index.ts';
import { LIVE_ENTER_KEY, LIVE_ESCAPE_KEY } from '../../herdr/dialogs/live/policy.ts';
import { LIVE_ANSWERED_TABS, LIVE_TAB_GLYPHS } from '../../herdr/dialogs/live/model.ts';
import type { LiveDialogView, LiveVerifyOutcome } from '../../herdr/dialogs/live/model.ts';
import { LIVE_CURSOR } from '../../herdr/dialogs/live/view.ts';
import { isStateOnlyEngine } from '../../herdr/types.ts';
import type { HerdrEngine } from '../../herdr/types.ts';
import { STALE, refused } from '../types.ts';
import type { DecisionOutcome, DialogKeyOutcome, DialogKeyRefusal } from '../types.ts';
import { ESC_SETTLE_MS } from './commands.ts';
import type { LiveDialogCards, LiveSight } from './live-dialog.ts';
import type { ScreenFallback } from './screen-fallback.ts';

/** What one client call of a live key gave: it went, herdr sending is off (no key went), or the call failed. */
export type LiveSendResult = 'sent' | 'off' | 'failed';

/** An audit line of the step: the key (`approve` for Enter, `send_keys` otherwise), the key request, the verify read. */
export interface LiveStepEntry extends AuditCaseShape {
  readonly method: 'approve' | 'send_keys' | 'live-key' | 'live-verify';
  readonly keys?: readonly string[];
  readonly toolName?: string;
  readonly optionLabel?: string;
  readonly reason?: HerdrRefuseReason;
  readonly cliDialog?: CliDialogClass;
}

/** What the step needs from the driver facade. */
export interface LiveStepPort {
  /** The driver was disposed (its data directory may be gone). */
  disposed(): boolean;
  /** Engine session of the pane now; empty before the session starts. */
  engineSession(): string;
  /** Takes a fresh registry read of the engine session as a registry signal of the manager (`noteCliWaiting`). */
  noteRegistry(signal: CliWaitingSignal): void;
  /** A fresh screen read past the cache; `null` = the read failed. */
  readFresh(): Promise<string | null>;
  /**
   * Sends one key past the start gate and the pause gate and writes `entry` as its line, also when the call fails.
   * The client call starts before the first `await`. `endsCard`: the key ends the dialog of today's card the driver
   * holds now ({@link endsCard}), so once the key went the card ends with it, as after a Deny of it; a call that failed
   * leaves the card to the next evaluation. `screen`: the fresh read the key was judged on.
   */
  sendLiveKey(key: DialogKeyName, entry: LiveStepEntry, endsCard: boolean, screen: string): Promise<LiveSendResult>;
  audit(entry: LiveStepEntry): void;
  /** Evaluates the pane again: today's card follows the screen after Enter or Esc. */
  reevaluate(): void;
  sleep(ms: number): Promise<void>;
  enqueue<T>(step: () => Promise<T>): Promise<T | undefined>;
  /** Today's card the driver holds now; `null` = none. */
  card(): ActiveReq | null;
  /**
   * The fingerprint of the dialog of {@link card} when it is a permission card, as the live card saw it shown
   * (`LiveDialogCards.permissionPrint`); `undefined` = no card, or a card of another kind.
   */
  cardPrint(): string | undefined;
}

export interface LiveStepConfig {
  readonly cards: Pick<
    LiveDialogCards,
    'occurrence' | 'boundNow' | 'bindingNow' | 'callMovedOn' | 'current' | 'issued' | 'decidedPrints' | 'usedOn'
    | 'viewOf' | 'use' | 'refresh' | 'promptFieldOn' | 'works' | 'showing'
  >;
  readonly screenFallback: Pick<ScreenFallback, 'liveKeyNoted'>;
  /** Engine of the pane: a key for a pane of another engine than Claude Code is `not-shown`, whatever stands. */
  readonly engine: HerdrEngine;
  /**
   * Registry read of an engine session (`HerdrDriverDeps.consentRegistryRead`); without it every key is judged with no
   * registry class.
   */
  readonly registryRead?: (engineSessionId: string) => Promise<CliWaitingSignal>;
  /** Wait from the key to the read after it; default {@link ESC_SETTLE_MS}. */
  readonly settleMs?: number;
}

/**
 * What a `deny` of today's card is bound to when the driver accepts it, before its queue step: the live occurrence
 * that takes keys then, or the one Enter or Esc used a moment ago (`null` = neither), and whether the binding holds the
 * in-flight lock until the deny settles.
 */
export interface LiveDenyBinding {
  readonly id: string | null;
  readonly holds: boolean;
  /**
   * Bound to none: the dialogs decided within the re-issue block when the deny came, by their fingerprints with the
   * cursor blanked (`LiveDialogCards.decidedPrints`); empty = none.
   */
  readonly decided: readonly string[];
  /**
   * Bound to none with a dialog {@link decided}: what an occurrence would have been bound to when the deny came (the
   * engine session, the registry episode and the call of the card that stands, or the pane and its start dialog).
   */
  readonly bind?: string;
  /** Today's card the driver held when the deny came: the card the deny was for. */
  readonly card?: ActiveReq;
  /** The fingerprint of {@link card} when it is a permission card (`LiveStepPort.cardPrint`). */
  readonly print?: string;
}

const NOT_SHOWN: DialogKeyOutcome = { kind: 'not-shown' };
const STALE_KEY: DialogKeyOutcome = { kind: 'stale' };
const SEND_OFF: DialogKeyOutcome = { kind: 'send-off' };
/** An answer or a `deny` refused before its key while its card stays (422): the screen did not prove the dialog. */
const SCREEN_CHANGED: DecisionOutcome = refused('screen-changed');
const refusedKey = (reason: DialogKeyRefusal): DialogKeyOutcome => ({ kind: 'refused', reason });

/** Whether a view takes the key: it is among the keys or the side keys of the view. */
const takes = (view: LiveDialogView, key: DialogKeyName): boolean => (view.keys as readonly string[]).includes(key)
  || (view.extraKeys as readonly string[] | undefined)?.includes(key) === true;

/** The region text with the cursor glyph blanked: two views that differ only there differ by the cursor. */
const withoutCursor = (text: string): string => text.replaceAll(LIVE_CURSOR, ' ');

/**
 * The first line of a region with a letter, without the checkbox glyphs of a form tab bar and the answered-tab marks
 * of the `Ask` look, each gap between tabs (two spaces or more) as two spaces: the dialog title. A toggled box (☐ to ☒
 * in the tab) and a tab answered on the way to the next one (`Flavor` to `Flavor ✔`, which also widens the gap) keep
 * the title, while a single space inside a tab name stays apart from a gap, so the same words split into other tabs
 * give another title; two forms whose tabs read alike share it.
 */
const titleOf = (text: string): string => (text.split('\n').find((line) => /\p{L}/u.test(line))?.trim() ?? '')
  .replace(LIVE_TAB_GLYPHS, '').replace(LIVE_ANSWERED_TABS, '').replace(/\s{2,}/gu, '  ').trim();

/**
 * What the read after a key saw against the view the key went to: a failed read (`unknown`), no live card (`gone`),
 * a consent channel card (`other-dialog`), the same view (`same`), the cursor alone moved (`cursor`), the same dialog
 * changed (`changed`, a toggled checkbox) or another dialog (`other-dialog`).
 */
export function liveVerifyOutcome(
  before: LiveDialogView, after: string | null, sight: LiveSight | 'channel' | null,
): LiveVerifyOutcome {
  if (after === null) return 'unknown';
  if (sight === null) return 'gone';
  if (sight === 'channel') return 'other-dialog';
  if (sight.view.print === before.print) return 'same';
  if (withoutCursor(sight.view.text) === withoutCursor(before.text)) return 'cursor';
  return titleOf(sight.view.text) === titleOf(before.text) ? 'changed' : 'other-dialog';
}

/**
 * Whether a key ends the dialog the fresh view shows: Esc does, and so does Enter unless it toggles a check box
 * (`enter: 'toggle'`), which leaves the form standing.
 */
const closes = (sight: LiveSight, key: DialogKeyName): boolean => key === LIVE_ESCAPE_KEY
  || (key === LIVE_ENTER_KEY && sight.view.enter !== 'toggle');

/**
 * Whether a key of the live card ends the dialog of today's card next to it, a consent card the driver built from the
 * screen: a card of a dialog with no transcript entry (`screen-dialog`), or a permission card without its approve
 * action whose dialog the fresh screen proves by the card's fingerprint (`proven`), with its transcript call or with
 * none, and the key {@link closes} the dialog. Another dialog than the card's (`no-card`), a permission card the screen
 * does not prove and a question answered in the terminal (`terminal`, where Enter on a tab brings the next one) leave
 * the card to the next evaluation.
 */
function endsCard(sight: LiveSight, key: DialogKeyName): boolean {
  return (sight.shape === 'screen-dialog' || sight.proven === true) && closes(sight, key);
}

export class LiveStep {
  readonly #config: LiveStepConfig;
  readonly #port: LiveStepPort;
  /** A key of the live card or a bound `deny` is in flight. */
  #busy = false;
  /** Bound denies that used an occurrence right before their Esc; its field ends when they settle. */
  readonly #denyUsed = new WeakSet<LiveDenyBinding>();
  /** The answer in the driver queue used an occurrence right before its key; its field ends when the answer settles. */
  #answerUsed = false;

  constructor(config: LiveStepConfig, port: LiveStepPort) {
    this.#config = config;
    this.#port = port;
  }

  /** One key of the live card. Never rejects. */
  key(body: DialogKeyBody): Promise<DialogKeyOutcome> {
    const { cards } = this.#config;
    if (isStateOnlyEngine(this.#config.engine)) {
      this.#note(body, {}, 'refused', null);
      return Promise.resolve(NOT_SHOWN);
    }
    const occurrence = cards.occurrence(body.id);
    if (occurrence === null) {
      const issued = cards.issued(body.id);
      const stale = issued || cards.current() !== null;
      this.#note(body, issued ? { reqId: body.id } : {}, 'refused', stale ? 'stale-card' : null);
      return Promise.resolve(stale ? STALE_KEY : NOT_SHOWN);
    }
    const known = { reqId: body.id };
    if (this.#busy) return Promise.resolve(this.#refuse(body, known, 'in-flight'));
    if (!takes(occurrence.view, body.key)) return Promise.resolve(this.#refuse(body, known, 'terminal-only'));
    this.#busy = true;
    return this.#port.enqueue(() => this.#run(body))
      .then((outcome) => outcome ?? STALE_KEY, () => STALE_KEY)
      .finally(() => { this.#busy = false; });
  }

  /**
   * Binds a `deny` of today's card when the driver accepts it, synchronously and before the driver queue. `null` = a
   * key of the live card is in flight: the deny is refused (`in-flight`). A binding to a live occurrence holds the
   * in-flight lock until {@link release}. With none standing it binds to none and keeps the dialogs decided within the
   * re-issue block, with the binding of that moment; whether one of them is the dialog the Esc would go to is known
   * only from the screen right before the Esc ({@link denyKey}).
   */
  bindDeny(): LiveDenyBinding | null {
    if (this.#busy) return null;
    const { cards } = this.#config;
    const card = this.#port.card();
    const print = card === null ? undefined : this.#port.cardPrint();
    const held = card === null ? {} : { card, ...(print === undefined ? {} : { print }) };
    const standing = cards.current();
    if (standing !== null) {
      this.#busy = true;
      return { id: standing.id, holds: true, decided: [], ...held };
    }
    const decided = cards.decidedPrints();
    return { id: null, holds: false, decided, ...held, ...(decided.length === 0 ? {} : { bind: cards.bindingNow() }) };
  }

  /**
   * A bound `deny` right before its Esc, with no `await` up to the key. `screen` is the fresh read right before the
   * Esc, which the driver makes while the pane is blocked and, for a deny bound to an occurrence, also on a pane herdr
   * reports idle (a CLI consent dialog herdr does not block on), the same read that judges the pause "Session paused"
   * (`null` = no read, or with `read` a read that failed); when the live card works for the pane and judges that
   * the prompt field on it would take a key (the field shown, or a numbered draft in a field whose bottom rule is off
   * screen), or the read failed, the Esc would or might go to the field, so the deny ends without a key and uses
   * nothing. That refusal (`screen-changed`) keeps the card: one read does not prove its dialog gone, and the card goes
   * when the driver's sources show it gone (the block left, the supervisor's read of an idle pane under a CLI consent
   * dialog). A deny, bound or not, also ends without a key when Enter or Esc of the live card went within the re-issue
   * block to the dialog on `screen`, or, for a deny bound to none, went when the deny came to that dialog (a refusal
   * that keeps the card, `screen-changed`): on a screen the CLI has not repainted yet the Esc would go to whatever comes
   * next, while the live key may have failed, so past the block a deny of a dialog still standing goes. An occurrence
   * that stands for another dialog does not lift that refusal: it may have been issued after the live key, before the
   * screen showed the decided dialog again. A deny whose `screen` shows another dialog than the permission card it is
   * for ({@link #otherDialog}) ends the same way, and the pane is evaluated again, so the card of the dialog on screen
   * comes in its place. Otherwise the occurrence it was bound to
   * accepts keys, still stands for the pane as it is now (the same engine session, registry episode and call of the card
   * that stands, a call of a transcript entry the transcript still holds as waiting unless an evaluation of the driver
   * since kept its card, or the same start dialog) and is
   * used now, so a key of the live card for it gets `stale`; a used, replaced or rebound one ends the deny without a
   * key (`stale`). An occurrence a deny uses is used on `screen`, the screen its Esc goes to, so the re-issue block
   * knows that dialog also when its cursor moved since the card's last revision. A deny
   * bound to none uses the occurrence that accepts keys now, unless Enter or Esc of the live card went when the deny
   * came and the call moved on since: another binding now, or a transcript past the call of the card that stands
   * ({@link LiveDialogCards.callMovedOn}), so the Esc would go to the dialog of the next call (`stale`). Both of
   * those ends without a key are `stale` only once the driver let go of the card the deny was for (`#moved`). `null` =
   * today's Esc goes.
   */
  denyKey(binding: LiveDenyBinding, screen: string | null, read = false): Promise<DecisionOutcome> | null {
    const { cards } = this.#config;
    if (cards.promptFieldOn(screen) || (read && screen === null && cards.works())) {
      return Promise.resolve(SCREEN_CHANGED);
    }
    // A deny bound to an occurrence keeps no fingerprint of its own (`decided` is empty).
    if (cards.usedOn(screen, binding.decided)) return Promise.resolve(SCREEN_CHANGED);
    if (this.#otherDialog(binding, screen)) {
      this.#port.reevaluate();
      return Promise.resolve(SCREEN_CHANGED);
    }
    if (binding.id !== null) {
      if (cards.boundNow(binding.id) === null) return Promise.resolve(this.#moved(binding));
      cards.use(binding.id, screen);
      this.#denyUsed.add(binding);
      return null;
    }
    if (binding.decided.length > 0 && (cards.bindingNow() !== binding.bind || cards.callMovedOn())) {
      return Promise.resolve(this.#moved(binding));
    }
    const standing = cards.current();
    if (standing !== null) {
      cards.use(standing.id, screen);
      this.#denyUsed.add(binding);
    }
    return null;
  }

  /**
   * While the live card works for the pane, `screen` (the fresh read right before the Esc) shows another dialog than
   * the one of the permission card the deny is for: both have a fingerprint (`LiveDenyBinding.print`, the one a digit
   * of the card is checked by), and they differ. The CLI moved on to the next dialog before the driver looked again,
   * and the Esc would deny that one. Only a permission card is compared: a question card's fingerprint is that of one
   * tab (one read with the labels of its call), while its Esc ends the whole form, and a question answered through the
   * hook stands for every tab of its call.
   */
  #otherDialog(binding: LiveDenyBinding, screen: string | null): boolean {
    const { print } = binding;
    if (print === undefined || screen === null || !this.#config.cards.works()) return false;
    const shown = parseOptions(screen)?.bodyPrint ?? null;
    return shown !== null && shown !== print;
  }

  /**
   * A bound `deny` that ends without a key because what it was bound to moved: the occurrence lost its binding, or the
   * call moved on since a live Enter or Esc. The phone drops a card for good on `stale` (410), while a rebinding does not
   * prove the dialog gone (the registry episode is part of it). So while the driver still holds today's card the deny
   * was for and the live card works for the pane, the deny is refused with the card kept (`screen-changed`) and the pane
   * is evaluated again: the card answers again while its dialog stands, or clears once it is gone. Otherwise `stale`.
   */
  #moved(binding: LiveDenyBinding): DecisionOutcome {
    const port = this.#port;
    if (binding.card === undefined || port.disposed() || !this.#config.cards.works()
      || port.card() !== binding.card) return STALE;
    port.reevaluate();
    return SCREEN_CHANGED;
  }

  /**
   * The bound `deny` settled: the lock it holds goes, and an occurrence it used ends with its field, as after Enter or
   * Esc of the live card (the Esc went, or may have reached the pane), so the phone holds no card whose keys are stale.
   * Returns `outcome`.
   */
  release(binding: LiveDenyBinding, outcome: DecisionOutcome): DecisionOutcome {
    if (binding.holds) this.#busy = false;
    if (this.#denyUsed.delete(binding)) this.#config.cards.refresh(null);
    return outcome;
  }

  /**
   * An answer of today's card (a consent or question digit, a key of the trust dialog) right before its key, with no
   * `await` up to the key; `screen` is the fresh read the answer proved its dialog on. When the live card works for the
   * pane and judges that the prompt field on that screen would take a key, the text of the dialog above the field is
   * what is left of it on screen and the key would go to the field, so the answer ends without a key and keeps its
   * card (`screen-changed`), as a `deny` does there. When Enter or Esc of the live
   * card went within the re-issue block to the dialog `screen` shows, the answer ends without a key in the same way:
   * the live key decided that dialog, and on a screen the CLI has not repainted yet the key would go to whatever comes
   * next, while a live key that failed may have left the dialog standing, so past the block the card's next answer
   * goes. Otherwise the occurrence that accepts keys now is used when it shows the same dialog (the same region
   * fingerprint), as by Enter of the live card, so a live key for it gets `stale` and never goes after the answer, also
   * when the answer's key fails; its field ends as the answer settles ({@link answerSettled}). An occurrence of another
   * dialog stays and accepts keys. `null` = the answer's key goes.
   */
  answerKey(screen: string | null): DecisionOutcome | null {
    const { cards } = this.#config;
    if (cards.promptFieldOn(screen) || cards.usedOn(screen)) return SCREEN_CHANGED;
    const standing = screen === null ? null : cards.showing(screen);
    if (standing !== null) {
      cards.use(standing.id, screen);
      this.#answerUsed = true;
    }
    return null;
  }

  /**
   * The answer settled: an occurrence it used ends with its field, as after Enter of the live card, whether its key went
   * or failed. An occurrence issued since for another dialog stays. Returns `outcome`.
   */
  answerSettled(outcome: DecisionOutcome): DecisionOutcome {
    if (this.#answerUsed) {
      this.#answerUsed = false;
      this.#config.cards.refresh(null);
    }
    return outcome;
  }

  async #run(body: DialogKeyBody): Promise<DialogKeyOutcome> {
    const { cards } = this.#config;
    const port = this.#port;
    const before = cards.occurrence(body.id);
    if (port.disposed() || before === null) return this.#stale(body);
    if (before.rev !== body.rev) return this.#refuse(body, { reqId: body.id }, 'screen-changed');
    const noted = await this.#noteFreshRegistry();
    const screen = await port.readFresh();
    // No `await` from here to the key.
    const occurrence = cards.occurrence(body.id);
    if (port.disposed() || occurrence === null) return this.#stale(body);
    if (occurrence.rev !== body.rev || screen === null) return this.#changed(body, screen);
    const sight = cards.viewOf(screen, !noted);
    if (sight === 'channel') return this.#refuse(body, { reqId: body.id }, 'consent-dialog');
    if (sight === null || sight.view.print !== occurrence.view.print) return this.#changed(body, screen);
    if (sight.bind !== occurrence.bind) {
      cards.refresh(screen);
      return this.#stale(body);
    }
    // The transcript already holds the next call while the card of this one stands and no evaluation has looked at the
    // screen since: the key would answer the next.
    if (cards.callMovedOn()) return this.#stale(body);
    const fields: AuditCaseShape & { cliDialog?: CliDialogClass } = {
      reqId: body.id,
      ...(sight.cliDialog === null ? {} : { cliDialog: sight.cliDialog }),
      ...(sight.call === undefined ? {} : { toolUseId: sight.call.toolUseId }),
    };
    if (!takes(sight.view, body.key)) {
      cards.refresh(screen);
      return this.#refuse(body, fields, 'terminal-only');
    }
    // The dialog on this screen was decided within the re-issue block: the CLI has not repainted it yet, and the key
    // would go to whatever comes next.
    if (cards.usedOn(screen)) return this.#changed(body, screen);
    const enter = body.key === LIVE_ENTER_KEY;
    const ends = enter || body.key === LIVE_ESCAPE_KEY;
    if (enter && sight.call !== undefined) {
      this.#config.screenFallback.liveKeyNoted(sight.call.toolName, sight.call.input);
    }
    if (ends) cards.use(body.id, screen, closes(sight, body.key));
    // The engine session the key goes to: its line keeps it when another session comes during the call.
    const engine = port.engineSession();
    const sent = await port.sendLiveKey(body.key, enter
      ? {
        method: 'approve', keys: [body.key], ...fields,
        ...(sight.call === undefined ? {} : { toolName: sight.call.toolName }),
        ...(sight.view.cursorLabel === null ? {} : { optionLabel: sight.view.cursorLabel }),
      }
      : { method: 'send_keys', keys: [body.key], ...fields }, ends && endsCard(sight, body.key), screen);
    if (sent !== 'sent') {
      // The key may have reached the pane: the used occurrence ends with its field, and the key never goes again.
      if (ends) cards.refresh(null);
      if (sent === 'off') {
        this.#note(body, fields, 'refused', null, engine);
        return SEND_OFF;
      }
      this.#note(body, fields, 'failed', 'send-failed', engine);
      return refusedKey('send-failed');
    }
    this.#note(body, fields, 'sent', null, engine);
    return this.#after(body, occurrence.view, ends);
  }

  /**
   * A fresh registry read of the engine session goes to the driver as a registry signal: the class and the episode the
   * key is judged by are the ones it gives, not those of the last manager signal. `false` = no read reached the
   * driver (no reader, no engine session, a failed read, a signal that knows no class of the session, or another
   * engine session by the time it came back), so the key is judged with no registry class.
   */
  async #noteFreshRegistry(): Promise<boolean> {
    const read = this.#config.registryRead;
    const port = this.#port;
    const engine = port.engineSession();
    if (read === undefined || engine === '') return false;
    let signal: CliWaitingSignal;
    try {
      signal = await read(engine);
    } catch {
      return false;
    }
    if (signal.kind === 'unknown' || port.disposed() || port.engineSession() !== engine) return false;
    port.noteRegistry(signal);
    return true;
  }

  /** The read after a key that went: the card the phone gets back and the verify line. */
  async #after(body: DialogKeyBody, before: LiveDialogView, ends: boolean): Promise<DialogKeyOutcome> {
    const port = this.#port;
    await port.sleep(this.#config.settleMs ?? ESC_SETTLE_MS);
    const after = await port.readFresh();
    const { cards } = this.#config;
    const outcome = liveVerifyOutcome(before, after, after === null ? null : cards.viewOf(after));
    const live: HerdrDialogLive | null = cards.refresh(after);
    // A driver disposed during the wait writes nothing: its data directory may already be gone.
    if (!port.disposed()) {
      port.audit({ method: 'live-verify', reqId: body.id, liveKey: body.key, liveOutcome: outcome });
    }
    if (ends) port.reevaluate();
    return { kind: 'sent', live };
  }

  /** The occurrence no longer takes keys, or no longer stands for the session on screen. */
  #stale(body: DialogKeyBody): DialogKeyOutcome {
    this.#note(body, { reqId: body.id }, 'refused', 'stale-card');
    return STALE_KEY;
  }

  /** The view under the card changed: the phone gets the view the step read, the key none. */
  #changed(body: DialogKeyBody, screen: string | null): DialogKeyOutcome {
    if (screen !== null) this.#config.cards.refresh(screen);
    return this.#refuse(body, { reqId: body.id }, 'screen-changed');
  }

  #refuse(body: DialogKeyBody, fields: AuditCaseShape, reason: DialogKeyRefusal): DialogKeyOutcome {
    this.#note(body, fields, 'refused', reason);
    return refusedKey(reason);
  }

  /**
   * The `live-key` line of one key request. `engine`: the engine session the line names; after a client call, the one
   * of the moment before the call, else the one now.
   */
  #note(
    body: DialogKeyBody, fields: AuditCaseShape & { cliDialog?: CliDialogClass }, result: LiveKeyResult,
    reason: HerdrRefuseReason | null, engine = this.#port.engineSession(),
  ): void {
    if (this.#port.disposed()) return;
    this.#port.audit({
      method: 'live-key', liveKey: body.key, liveRev: body.rev, liveResult: result, ...fields,
      ...(engine === '' ? {} : { engineSessionId: engine }),
      ...(reason === null ? {} : { reason }),
    });
  }
}
