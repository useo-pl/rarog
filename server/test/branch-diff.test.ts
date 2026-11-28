/**
 * The branch diff routes of a coordinator's thread (`server/src/sessions/branch-diff.ts`): the session gate, the main
 * checkout read fresh for the session, the refusals with their sentences, and the HTTP layer (status, code, sentence,
 * device check). The collectors themselves are checked on real git in `git-branch-diff.test.ts`; here a real project
 * stands in a temporary directory, with git config cut off from the Mac as there.
 */
import { execFileSync } from 'node:child_process';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { mkdir, mkdtemp, realpath, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { PROTOCOL_VERSION } from '@rarog/shared';
import { branchDiffFileListSchema } from '@rarog/shared/rest';
import { say, textOf } from '@rarog/shared/sentences';
import { loadConfig } from '../src/config.ts';
import { demoBranchDiffFiles } from '../src/demo/seeds.ts';
import { gitReadEnv, spawnGitArgs } from '../src/git-status.ts';
import { createRouter } from '../src/router.ts';
import { type BranchDiffPort, branchDiffFile, branchDiffFiles } from '../src/sessions/branch-diff.ts';
import { BadRequestError } from '../src/sessions/errors.ts';
import { Session } from '../src/sessions/session.ts';
import { SseHub } from '../src/sse.ts';
import { FakeManager, makeSummary } from './fake-manager.ts';
import { createTestDevice } from './helpers/urzadzenie.ts';

let root = '';

const env = (): NodeJS.ProcessEnv => gitReadEnv({
  PATH: process.env['PATH'] ?? '', HOME: root, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1',
});

function git(cwd: string, ...args: string[]): string {
  return execFileSync('git', [
    '-c', 'user.name=Rarog', '-c', 'user.email=rarog@example.com', '-c', 'commit.gpgsign=false',
    '-c', 'init.defaultBranch=main', ...args,
  ], { cwd, env: env(), encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
}

/** A main checkout on `main` and a thread worktree on `fix` with one commit past it. */
async function project(name: string): Promise<{ main: string; worktree: string }> {
  const main = join(root, name);
  await mkdir(main, { recursive: true });
  git(main, 'init', '-q');
  await writeFile(join(main, 'keep.txt'), 'stays\n');
  git(main, 'add', '-A');
  git(main, 'commit', '-qm', 'Start');
  const worktree = join(main, '.claude', 'worktrees', 'fix');
  git(main, 'worktree', 'add', '-q', '-b', 'fix', worktree);
  await writeFile(join(worktree, 'new.ts'), 'export const x = 1;\n');
  git(worktree, 'add', '-A');
  git(worktree, 'commit', '-qm', 'Add x');
  return { main, worktree };
}

/** A port over one session in `cwd` (id `t`), with the production git runners and `root` as the work area. */
function portFor(cwd: string, opts: { roots?: readonly string[]; demo?: boolean } = {}): BranchDiffPort {
  return {
    require: (id) => {
      if (id !== 't') throw Object.assign(new Error('no session'), { status: 404 });
      return new Session({
        id: 't', cwd, title: 'fix', state: 'waiting-input', stateSince: '2026-10-08T10:00:00.000Z',
        createdAt: '2026-10-08T10:00:00.000Z', lastActivityAt: '2026-10-08T10:00:00.000Z',
      });
    },
    config: { demo: opts.demo ?? false, herdrRoots: opts.roots ?? [root], home: root },
    run: spawnGitArgs(env()), runNumstat: spawnGitArgs(env()),
    roots: opts.roots ?? [root], home: root,
    demoList: demoBranchDiffFiles, demoFile: (path) => (path === 'src/notes.ts' ? { path, patch: 'p\n', truncated: false } : null),
  };
}

/** The sentence of a refusal, or a failed test when the call did not refuse with a `BadRequestError`. */
async function refusal(call: Promise<unknown>): Promise<unknown> {
  try {
    await call;
  } catch (error) {
    if (error instanceof BadRequestError) return error.sentence;
    throw error;
  }
  throw new Error('no refusal');
}

beforeAll(async () => {
  root = await realpath(await mkdtemp(join(tmpdir(), 'rarog-branch-diff-routes-')));
});

afterAll(async () => {
  await rm(root, { recursive: true, force: true });
});

describe('branch diff of a thread session', () => {
  it('a thread worktree -> its branch files and commits past main, the head; a file of the list -> its patch', async () => {
    const { worktree } = await project('thread');
    const list = await branchDiffFiles('t', portFor(worktree));
    expect(branchDiffFileListSchema.parse(list)).toEqual(list);
    expect(list.files.map((file) => file.path)).toEqual(['new.ts']);
    expect(list.commits.map((commit) => commit.subject)).toEqual(['Add x']);
    expect(list.base).toEqual({ branch: 'main' });
    expect(list.head).toBe(git(worktree, 'rev-parse', 'HEAD').trim());
    const patch = await branchDiffFile('t', 'new.ts', portFor(worktree));
    expect(patch.patch).toContain('+export const x = 1;');
  });

  it('the main checkout itself, and a directory without git -> no project, with its sentence; no git read', async () => {
    const { main } = await project('itself');
    const bare = join(root, 'plain');
    await mkdir(bare, { recursive: true });
    for (const cwd of [main, bare]) {
      expect(await refusal(branchDiffFiles('t', portFor(cwd))), cwd).toEqual(say('rest.branch-diff-no-project'));
      expect(await refusal(branchDiffFile('t', 'keep.txt', portFor(cwd))), cwd)
        .toEqual(say('rest.branch-diff-no-project'));
    }
  });

  it('a main checkout outside the work area -> no project, though the worktree session is inside it', async () => {
    const { worktree } = await project('outside');
    const roots = [join(root, 'outside', '.claude')];
    expect(await refusal(branchDiffFiles('t', portFor(worktree, { roots })))).toEqual(say('rest.branch-diff-no-project'));
  });

  it('the main checkout on a detached HEAD -> no base, with its sentence', async () => {
    const { main, worktree } = await project('detached');
    git(main, 'checkout', '-q', '--detach');
    expect(await refusal(branchDiffFiles('t', portFor(worktree)))).toEqual(say('rest.branch-diff-no-base'));
  });

  it('a worktree removed after a read -> the next request reads the main checkout again and refuses', async () => {
    const { main, worktree } = await project('removed');
    const port = portFor(worktree);
    expect((await branchDiffFiles('t', port)).files).toHaveLength(1);
    git(main, 'worktree', 'remove', '--force', worktree);
    expect(await refusal(branchDiffFiles('t', port))).toEqual(say('rest.branch-diff-no-project'));
  });

  it('a path off the list -> diff-file-not-found; a bad path -> bad-path before any read', async () => {
    const { worktree } = await project('paths');
    await expect(branchDiffFile('t', 'keep.txt', portFor(worktree))).rejects.toMatchObject({ code: 'diff-file-not-found' });
    await expect(branchDiffFile('t', '../x', portFor(join(root, 'nowhere')))).rejects.toMatchObject({ code: 'bad-path' });
  });

  it('demo -> the demo branch diff and its file patches; a bad path is 400 there too', async () => {
    const port = portFor('/demo/willow', { demo: true });
    expect(await branchDiffFiles('t', port)).toEqual(demoBranchDiffFiles());
    expect((await branchDiffFile('t', 'src/notes.ts', port)).patch).toBe('p\n');
    await expect(branchDiffFile('t', 'gone.ts', port)).rejects.toMatchObject({ code: 'diff-file-not-found' });
    await expect(branchDiffFile('t', '/abs', port)).rejects.toMatchObject({ code: 'bad-path' });
  });
});

describe('GET /api/sessions/:id/branch-diff/files and /branch-diff/file', () => {
  interface Harness { base: string; auth: string; manager: FakeManager; close(): Promise<void> }

  async function start(): Promise<Harness> {
    const config = loadConfig({ RAROG_DEMO: '1', RAROG_DATA_DIR: join(root, 'data') });
    const device = createTestDevice(config.dataDir, { epoch: config.epoch });
    const manager = new FakeManager([makeSummary({ id: 't' })]);
    const hub = new SseHub({ manager, serverStartId: 's', protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0 });
    hub.start();
    const server = http.createServer(createRouter({
      config, manager, hub, serverStartId: 's', startedAtMs: Date.now(), logger: { info: () => {}, error: () => {} },
      devices: device.identity,
    }));
    await new Promise<void>((resolve, reject) => {
      server.once('error', reject);
      server.listen(0, '127.0.0.1', () => { resolve(); });
    });
    return {
      base: `http://127.0.0.1:${String((server.address() as AddressInfo).port)}`, auth: device.authorization, manager,
      close: async () => {
        hub.closeAll();
        await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
      },
    };
  }

  it('list and file answer 200; a session that is no thread -> 400 bad-request with the sentence', async () => {
    const h = await start();
    try {
      const { main, worktree } = await project('http');
      h.manager.branchDiffPortValue = portFor(worktree);
      const list = await fetch(`${h.base}/api/sessions/t/branch-diff/files`, { headers: { Authorization: h.auth } });
      expect(list.status).toBe(200);
      expect(list.headers.get('cache-control')).toBe('no-store');
      expect(((await list.json()) as { files: { path: string }[] }).files.map((file) => file.path)).toEqual(['new.ts']);
      const file = await fetch(`${h.base}/api/sessions/t/branch-diff/file?path=${encodeURIComponent('new.ts')}`, {
        headers: { Authorization: h.auth },
      });
      expect(file.status).toBe(200);
      h.manager.branchDiffPortValue = portFor(main);
      const refused = await fetch(`${h.base}/api/sessions/t/branch-diff/files`, { headers: { Authorization: h.auth } });
      expect(refused.status).toBe(400);
      expect(await refused.json()).toEqual({
        error: 'bad-request', message: textOf(say('rest.branch-diff-no-project')),
        messageRef: { code: 'rest.branch-diff-no-project' },
      });
    } finally {
      await h.close();
    }
  });

  it('codes of the session diff routes: bad-path 400, diff-file-not-found 404, unknown session 404', async () => {
    const h = await start();
    try {
      const get = (path: string): Promise<Response> => fetch(`${h.base}${path}`, { headers: { Authorization: h.auth } });
      const bad = await get('/api/sessions/t/branch-diff/file?path=..%2Fx');
      expect([bad.status, ((await bad.json()) as { error: string }).error]).toEqual([400, 'bad-path']);
      const gone = await get('/api/sessions/t/branch-diff/file?path=gone.ts');
      expect([gone.status, ((await gone.json()) as { error: string }).error]).toEqual([404, 'diff-file-not-found']);
      for (const path of ['/api/sessions/none/branch-diff/files', '/api/sessions/none/branch-diff/file?path=a.ts']) {
        const res = await get(path);
        expect([res.status, ((await res.json()) as { error: string }).error], path).toEqual([404, 'session-not-found']);
      }
    } finally {
      await h.close();
    }
  });

  it('both routes are reads only (405 on POST) and need the device key (401)', async () => {
    const h = await start();
    try {
      for (const path of ['/api/sessions/t/branch-diff/files', '/api/sessions/t/branch-diff/file?path=a.ts']) {
        const post = await fetch(`${h.base}${path}`, {
          method: 'POST', body: '{}',
          headers: { Authorization: h.auth, 'Content-Type': 'application/json', Origin: 'http://localhost:8930' },
        });
        expect(post.status, path).toBe(405);
        expect((await fetch(`${h.base}${path}`)).status, path).toBe(401);
      }
    } finally {
      await h.close();
    }
  });
});
