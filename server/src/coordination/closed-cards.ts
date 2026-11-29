/**
 * Cards of closed threads. After a successful read of a project's thread files, a card whose conversation is the
 * `session` of a merged or abandoned thread there, and that nothing holds any more, leaves the session list through
 * the manager's forget path. The decision rests on a positive read only: a failed read, a missing or damaged file and
 * another conversation in the card keep it. It reads no file and keeps no state; the summary overlay
 * (`summary.ts`) reads the projects and calls it.
 */
import path from 'node:path';
import { isClosed, type ProjectThreads } from './thread-file.ts';

/** The manager's side of the rule, bound with the overlay's port. */
export interface ClosedCardsPort {
  sessions(): Iterable<{ readonly id: string; readonly engineSessionId: string | undefined }>;
  /** The card is closed and nothing holds it: no driver, no pane under its key, no restart in progress. */
  cardReleased(id: string): boolean;
  /** Forgets these cards by the manager's forget path and sends one fresh list to all phones. */
  forgetCards(ids: readonly string[]): void;
}

/** Forgets, in one call, every released card whose conversation is a closed thread of this read. */
export function forgetClosedThreadCards(read: ProjectThreads, port: ClosedCardsPort): void {
  if (!read.ok) return;
  const closed = new Set(read.threads.filter(isClosed).map((thread) => thread.session));
  if (closed.size === 0) return;
  const ids: string[] = [];
  for (const card of port.sessions()) {
    if (card.engineSessionId !== undefined && closed.has(card.engineSessionId) && port.cardReleased(card.id)) {
      ids.push(card.id);
    }
  }
  if (ids.length > 0) port.forgetCards(ids);
}

const WORKTREES = `${path.sep}${path.join('.claude', 'worktrees')}${path.sep}`;

/**
 * The projects to read again when the pane of a card in `cwd` is gone: the projects already known for it, then the
 * main checkout its path names when it lies in a thread worktree (`<main>/.claude/worktrees/<slug>`), because a
 * closed thread's worktree may be removed before the pane's end is seen and its directory then names no repository.
 */
export function goneCardProjects(cwd: string, known: readonly (string | undefined)[]): string[] {
  const found = new Set<string>();
  for (const project of known) if (project !== undefined) found.add(project);
  const at = cwd.lastIndexOf(WORKTREES);
  if (at > 0) found.add(cwd.slice(0, at));
  return [...found];
}
