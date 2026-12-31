/**
 * The capability `vertex` (`server/src/sessions/vertex-ready.ts`): the server announces it while a session can start
 * on Google Vertex, follows the settings file and its check without a restart, and never waits for the disk. Also the
 * settings copies that go when the server starts (`server/src/bootstrap/vertex.ts`).
 */
import { mkdirSync, mkdtempSync, readdirSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { pruneUnusedVertexCopies, vertexConfig } from '../src/bootstrap/vertex.ts';
import { boundedVertexReady } from '../src/sessions/vertex-ready.ts';
import {
  CONVERSATION, copyIn, passTrial, prepareVertexRoot, requestTo, settingsFileIn, startVertexServer, writeSettings,
} from './helpers/vertex-server.ts';

let root = '';
let dataDir = '';
const stops: (() => Promise<void>)[] = [];

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-ready-')));
  dataDir = path.join(root, 'data');
  mkdirSync(dataDir);
  prepareVertexRoot(root);
});
afterEach(async () => {
  for (const stop of stops.splice(0)) await stop();
  rmSync(root, { recursive: true, force: true });
});

const DEPS = { readProcesses: () => Promise.resolve([]), log: () => undefined };

describe('GET /api/version', () => {
  /** A running server; the function gives the Vertex capabilities it announces now. */
  async function running(): Promise<() => Promise<unknown>> {
    const server = await startVertexServer({
      root, dataDir, argv: ['claude', '--resume', CONVERSATION], vertexSettingsFile: settingsFileIn(root),
    });
    stops.push(server.stop);
    const ready = vertexConfig({ demo: false, dataDir, vertexSettingsFile: settingsFileIn(root) }, DEPS)?.ready;
    const deps = ready === undefined ? {} : { vertexReady: ready };
    return async () => {
      const { status, body } = await requestTo(server, { root, dataDir, deps }, 'GET', '/api/version');
      expect(status).toBe(200);
      return (body['capabilities'] as string[]).filter((name) => name.startsWith('vertex'));
    };
  }

  it('announces `vertex` while the settings file is the one of the last trial, without a restart', async () => {
    passTrial(root, dataDir, writeSettings(root));
    const announced = await running();
    expect(await announced()).toEqual(['vertex-sessions', 'vertex']);

    const sha256 = writeSettings(root, { env: { ANTHROPIC_MODEL: 'claude-opus-5-6' } });
    expect(await announced()).toEqual(['vertex-sessions']);
    passTrial(root, dataDir, sha256);
    expect(await announced()).toEqual(['vertex-sessions', 'vertex']);
    rmSync(settingsFileIn(root));
    expect(await announced()).toEqual(['vertex-sessions']);
  });

  it('announces neither without the protection', async () => {
    writeSettings(root);
    expect(await (await running())()).toEqual([]);
  });
});

describe('the answer under a time limit', () => {
  it('is the last known one while the disk does not answer, and the read is not started again', async () => {
    let reads = 0;
    let answer = Promise.resolve(true);
    const ready = boundedVertexReady(() => { reads += 1; return answer; }, 20);
    expect(await ready()).toBe(true);

    let finish = (_answer: boolean): void => undefined;
    answer = new Promise<boolean>((resolve) => { finish = resolve; });
    expect([await ready(), await ready()]).toEqual([true, true]);
    expect(reads).toBe(2);
    finish(false);
    expect(await ready()).toBe(false);
  });

  it('is "no" before the first read ends, and after a read that failed', async () => {
    expect(await boundedVertexReady(() => new Promise(() => undefined), 20)()).toBe(false);
    expect(await boundedVertexReady(() => Promise.reject(new Error('EIO')), 20)()).toBe(false);
  });
});

describe('old settings copies at the start of the server', () => {
  const [OLD, USED, CHECKED] = ['a', 'b', 'c'].map((letter) => letter.repeat(64)) as [string, string, string];
  const copies = (): string[] => readdirSync(path.join(dataDir, 'vertex', 'settings')).sort();
  const logged: string[] = [];
  const prune = (processes: string | null): Promise<void> => pruneUnusedVertexCopies(
    { dataDir, log: (line) => { logged.push(line); } }, () => Promise.resolve(processes),
  );

  beforeEach(() => {
    logged.length = 0;
    passTrial(root, dataDir, CHECKED);
    mkdirSync(path.join(dataDir, 'vertex', 'settings'), { mode: 0o700 });
    for (const sum of [OLD, USED, CHECKED]) writeFileSync(copyIn(dataDir, sum), '{}', { mode: 0o400 });
  });

  it('go unless a live process was started with them or they are of the last trial', async () => {
    await prune([
      '/sbin/launchd', `claude --resume ${CONVERSATION} --strict-mcp-config --settings ${copyIn(dataDir, USED)}`, 'ps',
    ].join('\n'));
    expect(copies()).toEqual([`${USED}.json`, `${CHECKED}.json`]);
    expect(logged).toEqual(['vertex: removed 1 old settings copy']);
  });

  it.each<[string, string | null]>([['cannot be listed', null], ['are listed as none', '\n']])(
    'all stay when the processes %s', async (_case, processes) => {
      await prune(processes);
      expect(copies()).toHaveLength(3);
      expect(logged).toEqual([]);
    },
  );
});
