/**
 * Live dialog card key step (`docs/dialogs.md`, "Live dialog card"): the one function that sends a key of the live
 * card (Esc, an arrow or Enter) to the dialog its occurrence stands for, and the binding of a `deny` of today's card
 * to the same occurrence. One key per occurrence: Enter and Esc use it right before the key, a key while another one
 * is in flight is refused, and a key never goes again after a failed call. The facade sends the key through its client
 * methods past the start gate and the pause gate, since the live card shows the dialog as the terminal does; the
 * occurrence and the view stay with `live-dialog.ts`. After the key a short settle and a fresh read give the card the
 * phone gets back and the `live-verify` line.
 *
 * Order (each refusal sends no key):
 * 0. the pane is a Claude Code pane (else `not-shown`, as `live-dialog.ts` issues no card for another engine);
 * 1. the occurrence takes keys (else `stale`, or `not-shown` when no card stands and the id was never issued), no
 *    other key is in flight, the key is among the keys of the occurrence;
 * 2. in the driver queue, the same `rev`, then a fresh read of the registry of the engine session, which the driver
 *    takes as a registry signal (so the class and the episode of the key come from it), then a fresh screen read;
 * 3. with no `await` up to the key: the occurrence still takes keys at the same `rev`; the view of the fresh screen
 *    has the same binding (engine session and registry episode, or pane and start dialog) and fingerprint, no consent
 *    channel card holds the dialog, and the key is among its keys, judged with no registry class when the registry
 *    read failed or was not made (a consent dialog);
 * 4. the late hook note (Enter on the dialog of a permission card's call), the occurrence used (Enter, Esc), one key;
 * 5. after the settle, a fresh read: the next card or none, and the verify line.
 */
import type { CliDialogClass, DialogKeyBody, DialogLiveKey, HerdrDialogLive } from '@rarog/shared';
import type { CliWaitingSignal } from '../../cli-version.ts';
import type { AuditCaseShape, HerdrRefuseReason, LiveKeyResult } from '../../herdr/audit.ts';
import { LIVE_ENTER_KEY, LIVE_ESCAPE_KEY } from '../../herdr/dialogs/live/policy.ts';
import { LIVE_TAB_GLYPHS } from '../../herdr/dialogs/live/model.ts';
import type { LiveDialogView, LiveVerifyOutcome } from '../../herdr/dialogs/live/model.ts';
import { LIVE_CURSOR } from '../../herdr/dialogs/live/view.ts';
import { isStateOnlyEngine } from '../../herdr/types.ts';
import type { HerdrEngine } from '../../herdr/types.ts';
import { STALE } from '../types.ts';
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
   * The client call starts before the first `await`.
   */
  sendLiveKey(key: DialogLiveKey, entry: LiveStepEntry): Promise<LiveSendResult>;
  audit(entry: LiveStepEntry): void;
  /** Evaluates the pane again: today's card follows the screen after Enter or Esc. */
  reevaluate(): void;
  sleep(ms: number): Promise<void>;
  enqueue<T>(step: () => Promise<T>): Promise<T | undefined>;
}

export interface LiveStepConfig {
  readonly cards: Pick<
    LiveDialogCards,
    'occurrence' | 'boundNow' | 'current' | 'issued' | 'recentPrint' | 'usedOn' | 'viewOf' | 'use' | 'refresh'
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
  /** Bound to none: the fingerprint a live Enter or Esc went to within the re-issue block when the deny came. */
  readonly decided: string | null;
}

const NOT_SHOWN: DialogKeyOutcome = { kind: 'not-shown' };
const STALE_KEY: DialogKeyOutcome = { kind: 'stale' };
const SEND_OFF: DialogKeyOutcome = { kind: 'send-off' };
const refusedKey = (reason: DialogKeyRefusal): DialogKeyOutcome => ({ kind: 'refused', reason });

/** The region text with the cursor glyph blanked: two views that differ only there differ by the cursor. */
const withoutCursor = (text: string): string => text.replaceAll(LIVE_CURSOR, ' ');

/**
 * The first line of a region with a letter, without the checkbox glyphs of a form tab bar: the dialog title. A toggled
 * box (☐ to ☒ in the tab) keeps the title; two forms whose tabs read alike then share it.
 */
const titleOf = (text: string): string => (text.split('\n').find((line) => /\p{L}/u.test(line))?.trim() ?? '')
  .replace(LIVE_TAB_GLYPHS, '');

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

export class LiveStep {
  readonly #config: LiveStepConfig;
  readonly #port: LiveStepPort;
  /** A key of the live card or a bound `deny` is in flight. */
  #busy = false;
  /** Bound denies that used an occurrence right before their Esc; its field ends when they settle. */
  readonly #denyUsed = new WeakSet<LiveDenyBinding>();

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
    if (!occurrence.view.keys.includes(body.key)) return Promise.resolve(this.#refuse(body, known, 'terminal-only'));
    this.#busy = true;
    return this.#port.enqueue(() => this.#run(body))
      .then((outcome) => outcome ?? STALE_KEY, () => STALE_KEY)
      .finally(() => { this.#busy = false; });
  }

  /**
   * Binds a `deny` of today's card when the driver accepts it, synchronously and before the driver queue. `null` = a
   * key of the live card is in flight: the deny is refused (`in-flight`). A binding to a live occurrence holds the
   * in-flight lock until {@link release}. With none standing it binds to none and keeps the fingerprint a live Enter or
   * Esc went to within the re-issue block; whether that key decided the dialog is known only from the screen right
   * before the Esc ({@link denyKey}).
   */
  bindDeny(): LiveDenyBinding | null {
    if (this.#busy) return null;
    const { cards } = this.#config;
    const standing = cards.current();
    if (standing !== null) {
      this.#busy = true;
      return { id: standing.id, holds: true, decided: null };
    }
    return { id: null, holds: false, decided: cards.recentPrint() };
  }

  /**
   * A bound `deny` right before its Esc, with no `await` up to the key: the occurrence it was bound to takes keys,
   * still stands for the pane as it is now (the same engine session and registry episode, or the same start dialog)
   * and is used now, so a key of the live card for it gets `stale`; a used, replaced or rebound one ends the deny
   * without a key (`stale`). A deny bound to none uses the occurrence that takes keys now, unless Enter or Esc of the
   * live card went a moment ago, or when the deny came, to the dialog on `screen` (the fresh read right before the Esc;
   * `null` = no read).
   * `null` = today's Esc goes.
   */
  denyKey(binding: LiveDenyBinding, screen: string | null): Promise<DecisionOutcome> | null {
    const { cards } = this.#config;
    if (binding.id !== null) {
      if (cards.boundNow(binding.id) === null) return Promise.resolve(STALE);
      cards.use(binding.id);
      this.#denyUsed.add(binding);
      return null;
    }
    if (cards.usedOn(screen, binding.decided)) return Promise.resolve(STALE);
    const standing = cards.current();
    if (standing !== null) {
      cards.use(standing.id);
      this.#denyUsed.add(binding);
    }
    return null;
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
    const fields: AuditCaseShape & { cliDialog?: CliDialogClass } = {
      reqId: body.id,
      ...(sight.cliDialog === null ? {} : { cliDialog: sight.cliDialog }),
      ...(sight.call === undefined ? {} : { toolUseId: sight.call.toolUseId }),
    };
    if (!sight.view.keys.includes(body.key)) {
      cards.refresh(screen);
      return this.#refuse(body, fields, 'terminal-only');
    }
    const enter = body.key === LIVE_ENTER_KEY;
    const ends = enter || body.key === LIVE_ESCAPE_KEY;
    if (enter && sight.call !== undefined) {
      this.#config.screenFallback.liveKeyNoted(sight.call.toolName, sight.call.input);
    }
    if (ends) cards.use(body.id);
    // The engine session the key goes to: its line keeps it when another session comes during the call.
    const engine = port.engineSession();
    const sent = await port.sendLiveKey(body.key, enter
      ? {
        method: 'approve', keys: [body.key], ...fields,
        ...(sight.call === undefined ? {} : { toolName: sight.call.toolName }),
        ...(sight.view.cursorLabel === null ? {} : { optionLabel: sight.view.cursorLabel }),
      }
      : { method: 'send_keys', keys: [body.key], ...fields });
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
