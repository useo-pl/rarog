/**
 * What a Google Vertex conversation refuses, so that nothing of it reaches the subscription. Pure decisions over the
 * facts of `vertex.ts`; the caller asks right before it acts, with no `await` between the answer and the act.
 * `null` facts = the protection is off, so nothing is refused.
 */
import { say } from '@rarog/shared/sentences';
import type { ServerSentence } from '@rarog/shared/sentences';
import type { SendGate } from '../herdr/types.ts';
import { BadStateError } from './errors.ts';
import type { VertexFacts } from './vertex.ts';

/**
 * Why a new text of the user must not go into the pane of the session; `null` = it may. Only a conversation known to
 * be from Vertex refuses: one that is not, or of which nothing is known yet, takes messages as without the protection.
 */
export function vertexSendRefusal(facts: VertexFacts | null): ServerSentence | null {
  if (facts?.vertex !== true || facts.vertexProcess === true) return null;
  return facts.vertexProcess === false
    ? say('session.vertex-not-running')
    : say('session.vertex-process-unknown');
}

/**
 * How a new process on an existing conversation starts: as any other (`ordinary`), only through Vertex (`vertex`,
 * `vertex-launch.ts`), or not at all, because nothing could tell which of the two (`unknown`).
 */
export type VertexStart = 'ordinary' | 'vertex' | 'unknown';

/** `vertex`: whether the conversation is from Vertex, as `ProcessFacts.vertexConversation` answers. */
export function vertexStart(vertex: boolean | undefined | null): VertexStart {
  if (vertex === undefined) return 'unknown';
  return vertex === true ? 'vertex' : 'ordinary';
}

/**
 * A start that Google Vertex stopped: it cannot go there now, or nothing could tell whether it has to → 409 with the
 * sentence, also from the routes that give other refusals only a general one (`errorBodyOf`).
 */
export class VertexStartRefusedError extends BadStateError {}

/**
 * 409 for a model change in a Vertex conversation: Claude Code saves the model of `/model` as the default of the
 * account, so the next session on the subscription would start on it. A change of the effort alone passes.
 */
export function assertVertexModel(facts: VertexFacts | null, patch: { readonly model?: string | undefined }): void {
  if (patch.model !== undefined && facts?.vertex === true) throw new BadStateError(say('session.vertex-model'));
}

/**
 * {@link vertexSendRefusal} for the driver of one session, asked again for a message already accepted: the process can
 * leave Vertex while the message waits. `facts` reads the facts of now.
 */
export function vertexSendGate(facts: () => VertexFacts | null): SendGate {
  return () => vertexSendRefusal(facts());
}

/**
 * {@link vertexSendRefusal} as the 409 of `POST /api/sessions/:id/messages`. `before`: the facts read earlier in the
 * same send. A text written in a Vertex conversation needs a process on Vertex also when the pane has moved to an
 * ordinary conversation meanwhile.
 */
export function assertVertexSend(facts: VertexFacts | null, ...before: (VertexFacts | null)[]): void {
  const written = before.some((earlier) => earlier?.vertex === true);
  const refusal = vertexSendRefusal(facts !== null && written ? { ...facts, vertex: true } : facts);
  if (refusal !== null) throw new BadStateError(refusal);
}
