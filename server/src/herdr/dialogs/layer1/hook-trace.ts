/**
 * The trace of Rarog's `PermissionRequest` hook for one session, the fact the consent-without-hook detector
 * (`drivers/herdr/consent-no-hook.ts`) asks for through the sources the server start wires. It reads the consent
 * cycle, the secret registry and the hook's per-call dumps and request markers on disk; it writes nothing and keeps
 * no state of its own.
 */
import { scanCallDumps, scanMarkers } from '../shadow/files.ts';
import { CONSENT_HOLDING_STATES, CONSENT_POOL_MAX } from './contract.ts';
import type { ConsentCycleState } from './contract.ts';
import type { ConsentCycle } from './cycle.ts';
import type { ConsentRegistry } from './registry.ts';

/** Record states of a request the hook still waits on: anything later is answered or settled. */
const CONSENT_UNSETTLED_STATES: ReadonlySet<ConsentCycleState> = new Set(['pending', 'deciding', 'sent']);

/**
 * Whether a trace of Rarog's `PermissionRequest` hook stands for the session (the consent-without-hook detector,
 * `drivers/herdr/consent-no-hook.ts`): a live registration accepted at or after `since` (ms of the epoch, the end of
 * the previous dialog episode), a channel card holding a dialog, a request of the channel pool (dump or request
 * marker) without an exit whose record is not settled, a pool past its cap, a per-call dump on disk whose record is
 * not settled (the hook deletes it on every exit, so it stands while the hook lives), or a request marker on disk the
 * pool has not taken whose record is not settled; an incomplete read of the dumps or markers counts too. Settled
 * records, and dumps and requests under them, are no trace. Throws on a read error of the dump or marker directory.
 */
export function consentHookTrace(
  link: { readonly cycle: ConsentCycle | null; readonly registry: ConsentRegistry | null },
  dataDir: string, sessionId: string, since: number,
): boolean {
  const { cycle, registry } = link;
  if (registry?.entries().some((entry) => entry.sessionId === sessionId && entry.acceptedAt >= since) === true) {
    return true;
  }
  // Without the cycle there is no record to settle a request: every request counts.
  const open = (key: string): boolean => {
    const record = cycle?.record(sessionId, key) ?? null;
    return record === null || CONSENT_UNSETTLED_STATES.has(record.state);
  };
  if (cycle !== null) {
    if (cycle.cards(sessionId).some((card) => (CONSENT_HOLDING_STATES as readonly string[]).includes(card.state))) {
      return true;
    }
    const pool = cycle.pool(sessionId);
    if (pool.overflow) return true;
    if (pool.candidates.some((candidate) => candidate.exitAt === null && open(candidate.dump.key))) return true;
  }
  const dumps = scanCallDumps(dataDir, sessionId);
  if (!dumps.complete || dumps.dumps.some((dump) => open(dump.key))) return true;
  // Request markers the pool has not taken yet (written after the last channel observation). A marker under a dump
  // key or a name the pool knows is decided above; a marker without a call key has no record that settles it.
  const dumpKeys = new Set(dumps.dumps.map((dump) => dump.key));
  const markers = scanMarkers(
    dataDir, sessionId, (name) => dumpKeys.has(name) || cycle?.poolKnows(sessionId, name) === true, CONSENT_POOL_MAX,
  );
  return !markers.complete || markers.markers.some((marker) => marker.key === null || open(marker.key));
}
