/**
 * The Vertex gate of the voice agent. The voice conversation runs at OpenAI and a question about a session goes to
 * `claude -p` on the owner's subscription, so with the Vertex protection on (`rarog vertex set`) the voice agent sees
 * a session only while the server has a proof that its conversation is not from Google Vertex (`vertex: false` in
 * `sessions/vertex.ts`). "From Vertex" and "not known yet" close it alike. Without the protection every session is
 * open and nothing is read.
 *
 * Every route of the voice agent to a session takes it through {@link voiceAgentTarget}. The scope gate alone
 * (`companionTarget`) also serves the Inbox, whose card of a Vertex session stays on the server and the paired
 * devices. A caller awaits {@link settleForVoiceAgent} and then asks synchronously, right before content leaves: the
 * facts may change during any `await`.
 */
import type { VertexFacts } from '../sessions/vertex.ts';
import type { CompanionEntry } from './catalog.ts';

/** What the gate needs from the session manager (`ManagerApi`). */
export interface VertexGatePort {
  vertexProtection(): boolean;
  vertexOf(id: string): VertexFacts | null;
  settleVertex(id: string): Promise<VertexFacts | null>;
}

export interface VoiceAgentPort extends VertexGatePort {
  /** `null` = out of the voice agent's scope. */
  companionTarget(id: string): CompanionEntry | null;
}

/** Why a session is closed to the voice agent: out of its scope, or not proved to be from outside Vertex. */
export type VoiceAgentClosed = 'scope' | 'vertex';

/**
 * A proof can be gone for the moment in which Claude Code writes a line: the file then ends with half of it. So a fact
 * that a fresh read leaves unknown is read again, this many times in all with this pause, before the session counts
 * as closed. An ordinary conversation does not break off because of it.
 */
export const VERTEX_SETTLE_READS = 4;
export const VERTEX_SETTLE_PAUSE_MS = 50;

/** Whether content of the session may leave for the voice agent, as known now. */
export function openToVoiceAgent(port: VertexGatePort, id: string): boolean {
  return !port.vertexProtection() || port.vertexOf(id)?.vertex === false;
}

/** The session as the voice agent may see it now, or why it is closed. Throws what `companionTarget` throws. */
export function voiceAgentTarget(port: VoiceAgentPort, id: string): CompanionEntry | VoiceAgentClosed {
  const entry = port.companionTarget(id);
  if (entry === null) return 'scope';
  return openToVoiceAgent(port, id) ? entry : 'vertex';
}

/** Brings the facts of the session up to date before a decision; the decision itself is {@link openToVoiceAgent}. */
export async function settleForVoiceAgent(port: VertexGatePort, id: string): Promise<void> {
  if (!port.vertexProtection()) return;
  for (let reads = 1; ; reads += 1) {
    const facts = await port.settleVertex(id);
    if (facts === null || facts.vertex !== undefined || reads === VERTEX_SETTLE_READS) return;
    await new Promise<void>((resolve) => { setTimeout(resolve, VERTEX_SETTLE_PAUSE_MS); });
  }
}
