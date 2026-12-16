/**
 * The live dialog card on the session (`docs/dialogs.md`, "Live dialog card"): the field `herdrDialogLive` of the
 * session summary and the manager's side of its keys. The driver owns the card's lifetime
 * (`drivers/herdr/live-dialog.ts`) and sends each new occurrence, revision and end as a `dialog-live` event; this
 * module puts it on the session and sends `session-changed`. A key of the card goes to the driver's key step under a
 * per-session lock that today's `deny` of the session holds too, and, while the driver issues live cards, every other
 * answer of the session (a consent digit, a question answer, a dialog addressed by the session), so one answer per
 * session is in flight at a time. It builds no card, checks no screen and does not import `manager.ts`. A card swap leaves the field; leaving the
 * blocked state clears it (`driver-events.ts`).
 */
import type { DialogKeyBody, HerdrDialogLive } from '@rarog/shared';
import type { DialogKeyOutcome, DriverEvent } from '../drivers/types.ts';
import type { ResolveResult } from '../permissions.ts';
import type { Session } from './session.ts';
import { DECISION_STATES } from './state-sentences.ts';

/** What the module needs from the manager. */
export interface LiveDialogPort {
  /** Sends the session's `session-changed` frame. */
  emitSessionChanged(session: Session): void;
}

/**
 * The driver's `dialog-live` event: the field of the new occurrence or revision, or its end. Only the session card
 * field, like `cli-dialog`: no pending, state transition or push. A late field after the session left the decision does
 * not bring the card back, because `agent-state` has just cleared it; the same occurrence and revision twice is a no-op.
 */
export function applyDialogLive(
  session: Session, event: Extract<DriverEvent, { type: 'dialog-live' }>, port: LiveDialogPort,
): void {
  const { live } = event;
  if (live !== undefined && !DECISION_STATES.includes(session.state)) return;
  if (sameRevision(session.herdrDialogLive, live)) return;
  session.herdrDialogLive = live;
  port.emitSessionChanged(session);
}

/** The driver sends a view only with a new occurrence or revision, so `id` and `rev` name the view. */
function sameRevision(a: HerdrDialogLive | undefined, b: HerdrDialogLive | undefined): boolean {
  if (a === undefined || b === undefined) return a === b;
  return a.id === b.id && a.rev === b.rev;
}

/**
 * Sessions with a live card key or an answer in flight. Keyed by the session object, so a session that a restart
 * replaced starts unlocked and two managers in one process never share a lock.
 */
const inFlight = new WeakSet<Session>();

const IN_FLIGHT_KEY: DialogKeyOutcome = { kind: 'refused', reason: 'in-flight' };
const IN_FLIGHT_DECISION: ResolveResult = { outcome: 'refused', reason: 'in-flight' };
const NOT_SHOWN: DialogKeyOutcome = { kind: 'not-shown' };
const SEND_OFF: DialogKeyOutcome = { kind: 'send-off' };

/**
 * Runs `step` holding the session's lock; `busy` when another key or answer of the session is in flight. The lock is
 * taken before `step` starts and goes when its promise settles, also when `step` throws on the call.
 */
function holding<T>(session: Session, busy: T, step: () => Promise<T>): Promise<T> {
  if (inFlight.has(session)) return Promise.resolve(busy);
  inFlight.add(session);
  const release = (): void => { inFlight.delete(session); };
  let pending: Promise<T>;
  try {
    pending = step();
  } catch (error: unknown) {
    release();
    throw error;
  }
  return pending.finally(release);
}

/**
 * One key of the live card to the session's driver. A closed write channel (`RAROG_HERDR_SEND=0` or a read-only
 * supervisor) answers `send-off` before the lock and the driver; a driver without live cards answers `not-shown`.
 * The manager checks the session, the restart and the work area before this call.
 */
export function pressDialogKey(session: Session, body: DialogKeyBody, writable: boolean): Promise<DialogKeyOutcome> {
  if (!writable) return Promise.resolve(SEND_OFF);
  const key = session.driver?.dialogKey?.bind(session.driver);
  if (key === undefined) return Promise.resolve(NOT_SHOWN);
  return holding(session, IN_FLIGHT_KEY, () => key(body));
}

/**
 * An answer of the session that goes to its driver, registered from the moment the manager accepts it: today's `deny`
 * (`POST /api/sessions/:id/permission` and `/permissions/:permId`) always under the same lock as a live key; a consent
 * digit, a question answer (`/answers/:qId`) and the approval of a dialog addressed by the session too while the driver
 * works at a live card level above `0`, whether a live card stands now or not. `in-flight` while a key or another
 * answer of the session is in flight; at level `0` those answers go as they did before the live card.
 */
export function answerUnderLock(
  session: Session, deny: boolean, answer: () => Promise<ResolveResult>,
): Promise<ResolveResult> {
  if (!deny && (session.driver?.dialogLive ?? 0) === 0) return answer();
  return holding(session, IN_FLIGHT_DECISION, answer);
}
