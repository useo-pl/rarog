/**
 * The voice agent's session catalog behind `GET /api/companion/sessions`: one row per session the voice agent may see,
 * built from the server's memory. A session the scope gate refuses (a Codex session, a pane out of scope, a directory
 * outside the work area) or the Vertex gate closes (`vertex-gate.ts`) has no row, so it never reaches the voice model
 * in any form. It keeps nothing between reads; the route checks the flags and awaits {@link settleCatalog} first,
 * which reads conversation files only with the Vertex protection on.
 */
import type { SessionSummary, TranscriptMessage } from '@rarog/shared';
import type { CompanionSessions } from '@rarog/shared/rest';
import type { CompanionTarget } from './ask.ts';
import { messageAsksOwner } from '../asks-owner.ts';
import { type VoiceAgentPort, settleForVoiceAgent, voiceAgentTarget } from './vertex-gate.ts';

/** A session as the voice agent may see it: the question target and the last message the server holds. */
export interface CompanionEntry extends CompanionTarget {
  /** The newest message of the session's transcript in the server's memory; `undefined` = none. */
  readonly lastMessage: TranscriptMessage | undefined;
  /**
   * Opaque name of the newest message in the server's memory of the session and of its `stateSince`
   * (`Session.readMark`), for the turns route's `readMark`. The catalog row does not carry it: a pick-up needs a turns
   * read.
   */
  readonly readMark: string;
}

/** What the catalog needs from the session manager (`ManagerApi`). */
export interface CompanionCatalogPort extends VoiceAgentPort {
  list(): SessionSummary[];
}

/** Brings the Vertex facts of every session in scope up to date; without the protection it reads nothing. */
export async function settleCatalog(port: CompanionCatalogPort): Promise<void> {
  if (!port.vertexProtection()) return;
  await Promise.all(port.list().filter(({ id }) => port.companionTarget(id) !== null)
    .map(({ id }) => settleForVoiceAgent(port, id)));
}

/**
 * The catalog now. A row carries the session id, `conversation` (the token of its engine conversation, the same
 * function as the turns route), `stateSince` as the session list carries it and `asksOwner: true` only while the
 * session waits for input and its last message is an agent message that asks the owner (`asks-owner.ts`).
 */
export function companionCatalog(
  port: CompanionCatalogPort, token: (agentSessionId: string | undefined) => string,
): CompanionSessions {
  const sessions: CompanionSessions['sessions'] = [];
  for (const summary of port.list()) {
    const entry = voiceAgentTarget(port, summary.id);
    if (typeof entry === 'string') continue;
    const asksOwner = summary.state === 'waiting-input' && messageAsksOwner(entry.lastMessage);
    sessions.push({
      id: summary.id,
      ...(asksOwner ? { asksOwner: true as const } : {}),
      conversation: token(entry.agentSessionId),
      stateSince: summary.stateSince,
    });
  }
  return { sessions };
}
