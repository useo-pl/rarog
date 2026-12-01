/**
 * The observer of the open projects (`projects/observer.ts`) over the real `ProjectRoots` and the real store: a session
 * opens its project at start and on every summary, a worktree session opens the main checkout, a second spelling of a
 * project adds nothing, a refused read or a session outside the work area opens nothing, a state-only engine (always
 * out of scope) opens its project when its directory is in the work area, and the last session going
 * leaves the project open. The worktree layout is written as git writes it (`.git` file, `commondir`), so no git runs.
 */
import { mkdirSync, mkdtempSync, realpathSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import type { ServerEvent, SessionSummary } from '@rarog/shared';
import { ProjectRoots, type ProjectResolver } from '../src/project-root.ts';
import { type ObservedSessions, observeOpenProjects } from '../src/projects/observer.ts';
import { openProjectStore } from '../src/projects/store.ts';

/** A work area with a main checkout `main`, its linked worktree `wt` and a plain directory `plain`. */
function workArea(): { area: string; main: string; tree: string; plain: string } {
  const area = realpathSync(mkdtempSync(join(tmpdir(), 'oobs-')));
  const main = join(area, 'main');
  const tree = join(area, 'wt');
  const plain = join(area, 'plain');
  mkdirSync(join(main, '.git', 'worktrees', 'wt'), { recursive: true });
  writeFileSync(join(main, '.git', 'worktrees', 'wt', 'commondir'), '../..\n');
  mkdirSync(tree);
  writeFileSync(join(tree, '.git'), `gitdir: ${join(main, '.git', 'worktrees', 'wt')}\n`);
  mkdirSync(plain);
  return { area, main, tree, plain };
}

/** A session summary with only what the observer reads. */
function summary(id: string, cwd: string, extra: Partial<SessionSummary> = {}): SessionSummary {
  return { id, cwd, ...extra } as SessionSummary;
}

/** The manager's side: the sessions loaded now and a global stream the test feeds. */
class Sessions implements ObservedSessions {
  readonly #listeners: ((scope: string, seq: number | null, ev: ServerEvent) => void)[] = [];
  constructor(public loaded: SessionSummary[] = []) {}
  list(): SessionSummary[] { return this.loaded; }
  onEvent(cb: (scope: string, seq: number | null, ev: ServerEvent) => void): void { this.#listeners.push(cb); }
  emit(event: ServerEvent, scope = 'global'): void { for (const cb of this.#listeners) cb(scope, null, event); }
  changed(session: SessionSummary): void { this.emit({ type: 'session-changed', session } as ServerEvent); }
}

function setup(
  roots: readonly string[], loaded: SessionSummary[] = [], resolver?: ProjectResolver,
  inWorkArea?: (cwd: string) => boolean,
) {
  const sessions = new Sessions(loaded);
  const store = openProjectStore({ log: () => undefined });
  const projectRoots = new ProjectRoots({ roots, home: tmpdir(), changed: () => undefined });
  const observer = observeOpenProjects({
    store, resolver: resolver ?? projectRoots, sessions, ...(inWorkArea === undefined ? {} : { inWorkArea }),
  });
  const keys = async (): Promise<string[]> => {
    await observer.settled();
    return store.list().map((project) => project.key);
  };
  return { sessions, store, keys };
}

describe('open projects observer', () => {
  it('a new session in a new directory puts its key on the list', async () => {
    const { area, plain } = workArea();
    const { sessions, keys } = setup([area]);
    expect(await keys()).toEqual([]);
    sessions.changed(summary('s1', plain));
    expect(await keys()).toEqual([plain]);
  });

  it('a session in a worktree opens the main checkout, never the worktree', async () => {
    const { area, main, tree } = workArea();
    const { sessions, keys } = setup([area]);
    // The summary has no `projectRoot` yet while the first read runs; the key still comes from the read.
    sessions.changed(summary('s1', tree));
    expect(await keys()).toEqual([main]);
  });

  it('a second spelling of the same directory adds no entry; the first spelling stays the key', async () => {
    const { area, main } = workArea();
    const link = join(area, 'link');
    symlinkSync(main, link);
    const { sessions, keys } = setup([area]);
    sessions.changed(summary('s1', `${link}/`));
    expect(await keys()).toEqual([link]);
    sessions.changed(summary('s2', main));
    sessions.changed(summary('s3', `${main}/`));
    expect(await keys()).toEqual([link]);
  });

  it('a refused read and a session outside the work area open nothing', async () => {
    const { area, plain } = workArea();
    const refused: ProjectResolver = { resolve: () => Promise.resolve({ kind: 'refused' }) };
    const { sessions, keys } = setup([area], [], refused);
    sessions.changed(summary('s1', plain));
    expect(await keys()).toEqual([]);

    const other = setup([area]);
    other.sessions.changed(summary('s2', plain, { outOfScope: true }));
    expect(await other.keys()).toEqual([]);
  });

  it('a Codex session, always out of scope, opens its project when its directory is in the work area', async () => {
    const { area, plain } = workArea();
    const { sessions, keys } = setup([area], [], undefined, (cwd) => cwd.startsWith(`${area}/`));
    sessions.changed(summary('s1', plain, { engine: 'codex', outOfScope: true }));
    expect(await keys()).toEqual([plain]);
  });

  it('a Codex session outside the work area opens nothing', async () => {
    const { area, plain } = workArea();
    const { sessions, keys } = setup([area], [], undefined, () => false);
    sessions.changed(summary('s1', plain, { engine: 'codex', outOfScope: true }));
    expect(await keys()).toEqual([]);
  });

  it('a Claude session out of scope opens nothing, even in the work area', async () => {
    const { area, plain } = workArea();
    const { sessions, keys } = setup([area], [], undefined, () => true);
    // A Claude summary carries no `engine`.
    sessions.changed(summary('s1', plain, { outOfScope: true }));
    expect(await keys()).toEqual([]);
  });

  it('the sessions already loaded at start open their projects, without a file', async () => {
    const { area, main, tree, plain } = workArea();
    const { keys } = setup([area], [summary('s1', tree), summary('s2', plain)]);
    expect(await keys()).toEqual([main, plain].sort());
  });

  it('the last session of a project going leaves the project open', async () => {
    const { area, plain } = workArea();
    const { sessions, keys } = setup([area], [summary('s1', plain)]);
    expect(await keys()).toEqual([plain]);
    sessions.loaded = [];
    sessions.emit({ type: 'sessions-snapshot', sessions: [] } as ServerEvent);
    expect(await keys()).toEqual([plain]);
  });

  it('a summary on a session stream is not read; a snapshot opens every project it lists', async () => {
    const { area, main, plain } = workArea();
    const { sessions, keys } = setup([area]);
    sessions.emit({ type: 'session-changed', session: summary('s1', plain) } as ServerEvent, 's1');
    expect(await keys()).toEqual([]);
    sessions.emit({ type: 'sessions-snapshot', sessions: [summary('s1', plain), summary('s2', main)] } as ServerEvent);
    expect(await keys()).toEqual([main, plain].sort());
  });
});
