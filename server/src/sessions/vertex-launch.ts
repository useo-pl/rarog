/**
 * New processes on Google Vertex: a session the user started there (`POST /api/sessions/vertex`), and every resume,
 * fork and restart of a conversation from Vertex. Such a process gets the server's own copy of the settings file or
 * does not start: there is no way from here to an ordinary start. The launch gate asks for every new process, and a
 * restart asks before `/exit`, because a refusal after it would leave the session without a process.
 *
 * With the protection off (`config` missing) the callers ask about no conversation, and a new session there is refused.
 */
import { randomUUID } from 'node:crypto';
import { say } from '@rarog/shared/sentences';
import type { CreateSessionOptions } from './manager-api.ts';
import type { ProcessFacts } from './process-facts.ts';
import type { VertexStart } from './vertex-copy.ts';
import { VertexStartRefusedError, vertexStart } from './vertex-gate.ts';
import type { VertexMarkers } from './vertex-store.ts';

/** What the starts read of the Vertex configuration (`bootstrap/vertex.ts`). */
export interface VertexLaunchConfig {
  readonly markers: Pick<VertexMarkers, 'mark'>;
  /** The copy a new process gets now, or why there is none (`prepareVertexStart`). */
  readonly prepareStart: () => Promise<VertexStart>;
  /** Whether {@link prepareStart} would give a copy now, at once whatever the disk does; for the capability `vertex`. */
  readonly ready: () => Promise<boolean>;
}

/** What a start on Vertex adds to `HerdrLaunchRequest`. */
export interface VertexLaunch {
  readonly vertexSettings: string;
  /** The id of a new conversation or a fork, marked already; absent for a resume, which keeps its own. */
  readonly sessionId?: string;
}

/**
 * The settings copy for a process that starts now. The first start with a new content of the file waits up to 3 s.
 *
 * @throws {VertexStartRefusedError} the settings are not ready; the sentence names the command that helps
 */
export async function vertexSettings(config: Pick<VertexLaunchConfig, 'prepareStart'> | undefined): Promise<string> {
  const start = await config?.prepareStart();
  if (start?.ok === true) return start.settings;
  throw new VertexStartRefusedError(start?.code === 'changed' || start?.code === 'never-checked'
    ? say('session.vertex-check-needed') : say('session.vertex-not-ready'));
}

/**
 * Whether a new process on an existing conversation has to run on Vertex; `known` = the caller knows that it does.
 *
 * @throws {VertexStartRefusedError} the conversation could not be read to its end
 */
export async function startsOnVertex(
  facts: Pick<ProcessFacts, 'vertexConversation'>, conversation: string, cwd: string, known = false,
): Promise<boolean> {
  const start = vertexStart(known || await facts.vertexConversation(conversation, cwd));
  if (start === 'unknown') throw new VertexStartRefusedError(say('session.vertex-start-unknown'));
  return start === 'vertex';
}

/**
 * Marks the conversation as from Vertex before its process starts: one cut before the first answer has no other trace.
 *
 * @throws {VertexStartRefusedError} the marker cannot be written
 */
export function markBeforeStart(config: VertexLaunchConfig, conversation: string): void {
  try {
    config.markers.mark(conversation);
  } catch {
    throw new VertexStartRefusedError(say('session.vertex-not-marked'));
  }
}

/** The last step before the launch: the conversation of the new process, marked, with its settings copy. */
export function vertexLaunch(
  config: VertexLaunchConfig, settings: string, opts: Pick<CreateSessionOptions, 'resumeFrom' | 'fork'>,
): VertexLaunch {
  const resumed = opts.fork === true ? undefined : opts.resumeFrom;
  const conversation = resumed ?? randomUUID();
  markBeforeStart(config, conversation);
  return { vertexSettings: settings, ...(resumed === undefined ? { sessionId: conversation } : {}) };
}
