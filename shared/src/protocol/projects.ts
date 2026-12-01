/**
 * Protocol contract, open projects area: the `open-projects` SSE frame (`OpenProjectsEvent`), the projects the server
 * keeps open until the user closes them, also with no session left in them.
 *
 * The full list goes in every frame, sorted by `key`. The server sends it on every global stream right after
 * `sessions-snapshot`, also empty, and again on every change of the list. The frame is fleeting: `seq: null`, outside
 * every ring buffer. A server without the `open-projects` capability never sends it.
 *
 * Re-exported unchanged by `shared/src/protocol.ts`; code imports the names from there.
 */
import { z } from 'zod';

/** Longest project key the server accepts; macOS `PATH_MAX` is 1024, Linux 4096. */
export const PROJECT_KEY_MAX_CHARS = 4096;

/**
 * One open project. `key` is the string the app groups sessions by (`projectRoot ?? cwd` of a session summary,
 * without a trailing `/`): the spelling of the first session that opened the project. `closing: true` while a close of
 * the project runs; the app hides such a project before its sessions go.
 */
export interface OpenProject {
  key: string;
  closing?: true;
}

export const openProjectSchema = z.object({
  key: z.string().min(1).max(PROJECT_KEY_MAX_CHARS),
  closing: z.literal(true).optional(),
});

/** Every open project, sorted by `key`; an empty list means no project is open. */
export interface OpenProjectsEvent {
  type: 'open-projects';
  projects: OpenProject[];
}

export const openProjectsEventSchema = z.object({
  type: z.literal('open-projects'),
  projects: z.array(openProjectSchema),
});
