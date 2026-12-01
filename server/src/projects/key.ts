/**
 * The identity and the key of an open project, from the three-state resolution of a directory
 * (`ProjectResolver` in `project-root.ts`). The identity is the real path of the main checkout: two spellings of one
 * project share it. The key is the string the app groups sessions by, `projectRoot ?? cwd` of a session summary
 * without a trailing `/`. One function serves every caller that asks which project a directory belongs to (sessions
 * and terminals), so a terminal in a worktree belongs to the main checkout too. It reads no disk itself.
 */
import type { ProjectResolution } from '../project-root.ts';

/** An open project: its identity (the real path of the main checkout) and the key the app sees. */
export interface ProjectId {
  readonly identity: string;
  readonly key: string;
}

/** A path without its trailing `/`, as the app normalizes a project key; `/` itself stays. */
export function trimTrailingSlash(path: string): string {
  let end = path.length;
  while (end > 1 && path[end - 1] === '/') end -= 1;
  return path.slice(0, end);
}

/**
 * The project a directory `cwd` belongs to: a worktree of a main checkout gives the main checkout (identity and key
 * alike, the key the summary carries as `projectRoot`), a directory that is its own project gives its real path as
 * the identity and `cwd` as written as the key; `null` for a refused read, which opens no project.
 */
export function projectIdOf(resolution: ProjectResolution, cwd: string): ProjectId | null {
  switch (resolution.kind) {
    case 'refused':
      return null;
    case 'root':
      return { identity: resolution.root, key: trimTrailingSlash(resolution.root) };
    case 'none':
      return { identity: resolution.real, key: trimTrailingSlash(cwd) };
  }
}
