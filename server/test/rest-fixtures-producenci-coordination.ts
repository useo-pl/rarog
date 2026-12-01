/**
 * Golden REST responses, producers of the coordinator's routes: `rest-fixtures-producenci.test.ts` runs them next to
 * its other producers and checks each body against `shared/fixtures/rest/`. `branch-diff.files.json` is the answer of
 * the real `GET /api/sessions/:id/branch-diff/files` route for a demo session (the demo branch diff,
 * `demoBranchDiffFiles`). `closed-threads.json` is the answer of the real `GET /api/sessions/:id/closed-threads`
 * route for a coordinator session over a synthetic project in the run's temporary directory: thread files, a
 * conversation store with artifact lines, and fixed merge times in place of git. The body carries no path.
 */
import { mkdir, mkdtemp, realpath, rm, writeFile } from 'node:fs/promises';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import path from 'node:path';
import type { ZodType } from 'zod';
import { branchDiffFileListSchema, closedThreadsResponseSchema } from '@rarog/shared/rest';
import { projectSlug } from '../src/cli-store.ts';
import { ClosedThreads } from '../src/coordination/closed-threads.ts';
import type { GitArgsRunner } from '../src/git-status.ts';
import { type RouterDeps, createRouter } from '../src/router.ts';
import { Session } from '../src/sessions/session.ts';
import { FakeManager, makeSummary } from './fake-manager.ts';
import { artifactGoneLine, artifactPublishedLine, turnLines, userLine } from './helpers/plik-rozmowy.ts';

interface Captured {
  status: number;
  body: unknown;
}

/** Schema names of the coordinator's responses in the manifest (the same names as in `shared/test/rest-fixtures.test.ts`). */
export const COORDINATION_REST_SCHEMAS: Record<string, ZodType> = {
  branchDiffFileList: branchDiffFileListSchema,
  closedThreadsResponse: closedThreadsResponseSchema,
};

async function serve<T>(deps: RouterDeps, call: (base: string) => Promise<T>): Promise<T> {
  const server = http.createServer(createRouter({ ...deps }));
  await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  try {
    return await call(`http://127.0.0.1:${String((server.address() as AddressInfo).port)}`);
  } finally {
    await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
  }
}

const MERGED = 'a'.repeat(40);
const MERGED_TIMES: Readonly<Record<string, string>> = { [MERGED]: '2026-11-20T12:00:00+01:00' };

/** Fixed committer times of the merged commits, in place of `git log -1 --format=%cI <sha>`. */
const fixedGit: GitArgsRunner = (command) => {
  const time = MERGED_TIMES[command.rest.find((arg) => /^[0-9a-f]{40}$/u.test(arg)) ?? ''];
  return Promise.resolve(time === undefined ? { ok: false, stdout: '' } : { ok: true, stdout: `${time}\n` });
};

/**
 * The synthetic project: a merged thread with two artifacts, one removed on claude.ai; an abandoned thread with
 * none; a merged thread without its conversation file and without a known merge time.
 */
async function syntheticProject(root: string): Promise<{ main: string; store: string }> {
  const main = path.join(root, 'atlas');
  const store = path.join(root, 'store');
  const threads = path.join(main, '.rarog', 'threads');
  await mkdir(threads, { recursive: true });
  const write = async (slug: string, name: string, session: string, close: { merged?: string; abandoned?: string }):
  Promise<{ file: string; opening: string }> => {
    const worktree = path.join(main, '.claude', 'worktrees', slug);
    await writeFile(path.join(threads, `${slug}.md`), [
      '---', 'format: 1', `name: ${name}`, `session: ${session}`, `branch: ${slug}`, `worktree: ${worktree}`,
      `base: ${'b'.repeat(40)}`, 'checked:', `merged: ${close.merged ?? ''}`,
      ...(close.abandoned === undefined ? [] : [`abandoned: ${close.abandoned}`]), '---', '',
    ].join('\n'));
    const dir = path.join(store, projectSlug(worktree));
    await mkdir(dir, { recursive: true });
    const file = path.join(dir, `${session}.jsonl`);
    // The opening entry names the thread's worktree, which proves the file is the thread's conversation.
    return { file, opening: userLine('start', 0, { cwd: worktree }) };
  };
  const mockups = await write('mockups', 'Atlas mockups', '00000000-0000-4000-8000-000000000001', { merged: MERGED });
  await writeFile(mockups.file, mockups.opening + turnLines(1, 1)
    + artifactPublishedLine('https://claude.ai/artifact/AtlasMockups01', 'Atlas mockups', 2)
    + artifactPublishedLine('https://claude.ai/artifact/AtlasDraft02', 'First draft', 3)
    + artifactGoneLine('https://claude.ai/artifact/AtlasDraft02', 'First draft', 9));
  const spike = await write('spike', 'Demo spike', '00000000-0000-4000-8000-000000000002', {
    abandoned: '2026-11-19T16:00:00.000Z',
  });
  await writeFile(spike.file, spike.opening + turnLines(1, 1));
  await write('cleanup', 'Old cleanup', '00000000-0000-4000-8000-000000000003', { merged: 'c'.repeat(40) });
  return { main, store };
}

/** `branch-diff.files.json` and `closed-threads.json`. */
export async function produceCoordinationRest(
  produced: Map<string, Captured>, deps: RouterDeps, headers: Record<string, string>,
): Promise<void> {
  await serve(deps, async (base) => {
    const res = await fetch(`${base}/api/sessions/demo-willow/branch-diff/files`, { headers });
    if (res.status !== 200) throw new Error(`branch-diff/files of the demo session answered ${String(res.status)}`);
    produced.set('branch-diff.files.json', { status: 200, body: await res.json() });
  });

  const root = await realpath(await mkdtemp(path.join(tmpdir(), 'rarog-rest-closed-')));
  try {
    const { main, store } = await syntheticProject(root);
    const manager = new FakeManager([makeSummary({ id: 'coordinator' })]);
    manager.branchDiffPortValue = {
      require: () => new Session({
        id: 'coordinator', cwd: main, title: 'coordinator', state: 'waiting-input',
        stateSince: '2026-11-20T10:00:00.000Z', createdAt: '2026-11-20T10:00:00.000Z',
        lastActivityAt: '2026-11-20T10:00:00.000Z',
      }),
      config: { demo: false, herdrRoots: [root], home: root },
      run: fixedGit, runNumstat: fixedGit, roots: [root], home: root,
      demoList: () => { throw new Error('not the demo'); }, demoFile: () => null,
    };
    await serve({ ...deps, manager, closedThreads: new ClosedThreads({ storeRoot: store }) }, async (base) => {
      const res = await fetch(`${base}/api/sessions/coordinator/closed-threads`, { headers });
      if (res.status !== 200) throw new Error(`closed-threads of the synthetic coordinator answered ${String(res.status)}`);
      produced.set('closed-threads.json', { status: 200, body: await res.json() });
    });
  } finally {
    await rm(root, { recursive: true, force: true });
  }
}
