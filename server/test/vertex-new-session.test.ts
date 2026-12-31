/**
 * A new session through Google Vertex, `POST /api/sessions/vertex`: it gets the settings of Vertex or does not start,
 * and no other session gets them. A real manager and the real router with real files in a temporary directory; herdr is
 * a fake, and the argv is what the launcher builds from the request it got. A resume, a fork and a restart of a Vertex
 * conversation: `vertex-launch.test.ts`, `vertex-restart.test.ts`.
 */
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { projectSlug } from '../src/cli-store.ts';
import { buildClaudeArgs } from '../src/herdr/argv.ts';
import type { HerdrLaunchRequest } from '../src/herdr/types.ts';
import type { ManagerConfig } from '../src/sessions/manager.ts';
import { flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';
import { promptLine, subscriptionAnswer, vertexAnswer } from './helpers/vertex-lines.ts';
import {
  CONVERSATION, copyIn, markersIn, passTrial, prepareVertexRoot, requestTo, settingsFileIn, startVertexServer,
  writeConversation, writeSettings,
} from './helpers/vertex-server.ts';
import type { PaneRun, Reply, VertexServer } from './helpers/vertex-server.ts';

/** The id a launcher draws when the request names none. */
const DRAWN = '99999999-aaaa-4bbb-8ccc-dddddddddddd';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

let root = '';
let dataDir = '';
const stops: (() => Promise<void>)[] = [];

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-new-vertex-')));
  dataDir = path.join(root, 'data');
  mkdirSync(dataDir);
  prepareVertexRoot(root);
  writeConversation(root, promptLine(), subscriptionAnswer());
});
afterEach(async () => {
  for (const stop of stops.splice(0)) await stop();
  // A write of the stopped manager may still land here.
  rmSync(root, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 });
});

const project = (): string => path.join(root, 'atlas');

/** The settings file is good and passed the trial question; returns the copy a process gets. */
function vertexOn(): string {
  const sha256 = writeSettings(root);
  passTrial(root, dataDir, sha256);
  return copyIn(dataDir, sha256);
}

/** A server that has one ordinary session of its own, in a pane it found. */
async function serverWith(opts: {
  settingsFile?: string | undefined; panes?: ReadonlyMap<string, PaneRun>; config?: Partial<ManagerConfig>;
  settling?: () => Promise<void>;
} = {}): Promise<VertexServer> {
  const { panes = new Map<string, PaneRun>(), config = {}, settling } = opts;
  const settingsFile = 'settingsFile' in opts ? opts.settingsFile : settingsFileIn(root);
  const herdrDeps = makeDeps();
  const file = path.join(root, 'store', projectSlug(project()), `${CONVERSATION}.jsonl`);
  herdrDeps.transcripts.set(CONVERSATION, file);
  herdrDeps.cwdByFile.set(file, project());
  const server = await startVertexServer({
    root, dataDir, argv: ['claude', '--resume', CONVERSATION], vertexSettingsFile: settingsFile, panes, herdrDeps,
    ...(settling === undefined ? {} : { settling }),
    config: { launchThrottle: { minIntervalMs: 0 }, liveSessionsReader: () => Promise.resolve(null), ...config },
  });
  stops.push(server.stop);
  return server;
}

const startVertex = (server: VertexServer, body: Record<string, unknown> = {}): Promise<Reply> =>
  requestTo(server, { root, dataDir }, 'POST', '/api/sessions/vertex', { cwd: project(), ...body });
const startOrdinary = (server: VertexServer, body: Record<string, unknown> = {}): Promise<Reply> =>
  requestTo(server, { root, dataDir }, 'POST', '/api/sessions', { cwd: project(), ...body });

const argvOf = (req: HerdrLaunchRequest | undefined): string[] => {
  if (req === undefined) throw new Error('nothing was launched');
  return buildClaudeArgs(req, req.sessionId ?? DRAWN);
};
const refused = (code: string): Record<string, unknown> => ({
  status: 409, body: { error: 'bad-state', messageRef: { code } },
});

describe('a new session through Vertex', () => {
  it('starts with the server\'s copy of the settings file and without a model', async () => {
    const copy = vertexOn();
    const server = await serverWith();

    const reply = await startVertex(server, { prompt: 'hello', effort: 'high', permissionMode: 'plan' });
    expect(reply).toEqual({ status: 202, body: { sessionId: expect.any(String), state: 'starting' } });
    expect(server.supervisor.launches).toHaveLength(1);
    const [request] = server.supervisor.launches;
    expect(request?.sessionId).toMatch(UUID);
    expect(argvOf(request)).toEqual([
      '--session-id', request?.sessionId, '--effort', 'high', '--permission-mode', 'plan',
      '--strict-mcp-config', '--settings', copy,
    ]);
  });

  it('has its conversation marked before anything exists in herdr, and its card says so at once', async () => {
    vertexOn();
    const server = await serverWith();
    const before: string[][] = [];
    server.supervisor.onLaunch = () => { before.push(markersIn(dataDir)); };

    const { body } = await startVertex(server);
    expect(before).toEqual([[server.supervisor.launches[0]?.sessionId]]);
    expect(server.manager.get(String(body['sessionId']))).toMatchObject({ vertex: true, vertexProcess: true });
  });

  it('gets its start prompt once the pane is ready', async () => {
    vertexOn();
    const server = await serverWith();
    await startVertex(server, { prompt: 'hello' });
    server.supervisor.settleLaunch();
    await vi.waitFor(() => {
      expect(server.supervisor.log.calls.filter((call) => call.method === 'send')).toMatchObject([{ text: 'hello' }]);
    });
  });

  it('shows no model of the subscription account on its card', async () => {
    vertexOn();
    const server = await serverWith({
      config: { accountDefaultModel: () => 'opus[1m]', accountDefaultEffort: () => 'xhigh' },
    });
    const { body } = await startVertex(server);
    const card = server.manager.get(String(body['sessionId']));
    expect(card?.model).toBeUndefined();
    expect(card?.effort).toBeUndefined();
  });
});

describe('a new session through Vertex that cannot start', () => {
  it.each<[string, string, () => { settingsFile?: string | undefined }]>([
    ['no settings file is configured', 'session.vertex-not-ready', () => { vertexOn(); return { settingsFile: undefined }; }],
    ['the file is gone', 'session.vertex-not-ready', () => { vertexOn(); rmSync(settingsFileIn(root)); return {}; }],
    ['the file is broken', 'session.vertex-not-ready', () => {
      vertexOn();
      writeFileSync(settingsFileIn(root), '{');
      return {};
    }],
    ['the file sends it outside the EU', 'session.vertex-not-ready', () => {
      passTrial(root, dataDir, writeSettings(root, { env: { CLOUD_ML_REGION: 'us-east5' } }));
      return {};
    }],
    ['the file changed after the trial question', 'session.vertex-check-needed', () => {
      vertexOn();
      writeSettings(root, { env: { ANTHROPIC_MODEL: 'claude-opus-5-6' } });
      return {};
    }],
    ['the trial question passed with another file', 'session.vertex-check-needed', () => {
      vertexOn();
      const other = path.join(root, 'other.json');
      writeFileSync(other, readFileSync(settingsFileIn(root)));
      return { settingsFile: other };
    }],
    ['no trial question passed', 'session.vertex-check-needed', () => {
      vertexOn();
      rmSync(path.join(dataDir, 'vertex', 'checked.json'));
      return {};
    }],
  ])('is refused when %s, and nothing exists in herdr', async (_case, code, prepare) => {
    const server = await serverWith(prepare());
    expect(await startVertex(server)).toMatchObject(refused(code));
    expect(server.supervisor.launches).toEqual([]);
    expect(server.manager.list()).toHaveLength(1);
    expect(markersIn(dataDir)).toEqual([]);
  });

  it('is refused on a server without the protection', async () => {
    writeSettings(root);
    const server = await serverWith();
    expect(await startVertex(server)).toMatchObject(refused('session.vertex-not-ready'));
    expect(server.supervisor.launches).toEqual([]);
  });

  it('is refused when its conversation cannot be marked', async () => {
    vertexOn();
    const markers = path.join(dataDir, 'vertex', 'conversations');
    mkdirSync(markers);
    chmodSync(markers, 0o500);
    stops.push(() => { chmodSync(markers, 0o700); return Promise.resolve(); });
    const server = await serverWith();

    expect(await startVertex(server)).toMatchObject(refused('session.vertex-not-marked'));
    expect(server.supervisor.launches).toEqual([]);
    expect(server.manager.list()).toHaveLength(1);
  });

  it('takes no launch slot when its conversation cannot be marked', async () => {
    vertexOn();
    const markers = path.join(dataDir, 'vertex', 'conversations');
    mkdirSync(markers);
    chmodSync(markers, 0o500);
    stops.push(() => { chmodSync(markers, 0o700); return Promise.resolve(); });
    const server = await serverWith({ config: { launchThrottle: { minIntervalMs: 60_000 } } });

    expect(await startVertex(server)).toMatchObject(refused('session.vertex-not-marked'));
    expect((await startOrdinary(server)).status).toBe(202);
  });

  it('is refused when the panes ran out while new settings got ready', async () => {
    vertexOn();
    let full = (): void => undefined;
    const server = await serverWith({ settling: () => { full(); return Promise.resolve(); } });
    full = () => { server.supervisor.paneCount = 6; };
    expect(await startVertex(server)).toMatchObject({ status: 409, body: { messageRef: { code: 'herdr.pane-cap' } } });
    expect(server.supervisor.launches).toEqual([]);
    expect(markersIn(dataDir)).toEqual([]);
  });

  it.each<[string, Record<string, unknown>]>([
    ['a model', { model: 'opus[1m]' }],
    ['the coordinator', { coordinator: true }],
    ['ultracode', { ultracode: true }],
    ['a conversation to resume', { resumeFrom: CONVERSATION }],
    ['settings', { vertexSettings: '/tmp/vertex/settings/x.json' }],
  ])('takes no %s', async (_case, field) => {
    vertexOn();
    const server = await serverWith();
    expect(await startVertex(server, field)).toMatchObject({ status: 400, body: { error: 'bad-request' } });
    expect(server.supervisor.launches).toEqual([]);
  });

  it('outside the project roots is refused like any other session', async () => {
    vertexOn();
    const server = await serverWith();
    expect(await startVertex(server, { cwd: '/' })).toMatchObject({ status: 400, body: { error: 'cwd-not-allowed' } });
    expect(server.supervisor.launches).toEqual([]);
  });

  it('counts to the limits of new sessions', async () => {
    vertexOn();
    const server = await serverWith({ config: { launchThrottle: { minIntervalMs: 60_000 } } });
    expect((await startVertex(server)).status).toBe(202);
    expect((await startVertex(server)).status).toBe(429);
    expect((await startOrdinary(server)).status).toBe(429);
    server.supervisor.paneCount = 6;
    expect(await startVertex(server)).toMatchObject({ status: 409, body: { messageRef: { code: 'herdr.pane-cap' } } });
    expect(server.supervisor.launches).toHaveLength(1);
    expect(markersIn(dataDir)).toHaveLength(1);
  });
});

describe('every start decides on the settings file of its moment', () => {
  it('a file replaced between two starts stops the second one until it passes a new trial', async () => {
    const first = vertexOn();
    const server = await serverWith();
    expect((await startVertex(server)).status).toBe(202);

    const sha256 = writeSettings(root, { env: { ANTHROPIC_MODEL: 'claude-opus-5-6' } });
    expect(await startVertex(server)).toMatchObject(refused('session.vertex-check-needed'));
    expect((await startOrdinary(server)).status).toBe(202);

    passTrial(root, dataDir, sha256);
    expect((await startVertex(server)).status).toBe(202);
    expect(server.supervisor.launches.map((req) => req.vertexSettings))
      .toEqual([first, undefined, copyIn(dataDir, sha256)]);
  });
});

describe('an ordinary session', () => {
  const STARTS: readonly [Record<string, unknown>, string[]][] = [
    [{}, ['--session-id', DRAWN]],
    [
      { model: 'opus[1m]', effort: 'high', permissionMode: 'acceptEdits', prompt: 'hello' },
      ['--session-id', DRAWN, '--model', 'opus[1m]', '--effort', 'high', '--permission-mode', 'acceptEdits'],
    ],
    [{ ultracode: true }, ['--session-id', DRAWN, '--effort', 'ultracode']],
    [{ resumeFrom: CONVERSATION }, ['--resume', CONVERSATION]],
    [
      { resumeFrom: CONVERSATION, fork: true, model: 'opus[1m]' },
      ['--session-id', DRAWN, '--resume', CONVERSATION, '--fork-session', '--model', 'opus[1m]'],
    ],
    // Names of Vertex in the body of an ordinary start mean nothing.
    [{ vertex: true, vertexSettings: '/tmp/vertex/settings/x.json', sessionId: CONVERSATION }, ['--session-id', DRAWN]],
  ];

  it('has the same argv without Vertex, with Vertex turned on, and right after a session through Vertex', async () => {
    const argvs = async (server: VertexServer): Promise<string[][]> => {
      const from = server.supervisor.launches.length;
      for (const [body] of STARTS) expect((await startOrdinary(server, body)).status).toBe(202);
      return server.supervisor.launches.slice(from).map(argvOf);
    };
    const expected = STARTS.map(([, argv]) => argv);
    expect(await argvs(await serverWith())).toEqual(expected);

    vertexOn();
    const server = await serverWith({ config: { launchThrottle: { minIntervalMs: 0 }, maxPanes: 60 } });
    expect(await argvs(server)).toEqual(expected);
    expect((await startVertex(server)).status).toBe(202);
    expect(await argvs(server)).toEqual(expected);
  });

  it('is not from Vertex when it starts right after a session through Vertex', async () => {
    vertexOn();
    const server = await serverWith();
    await startVertex(server);
    const { body } = await startOrdinary(server);
    const card = server.manager.get(String(body['sessionId']));
    expect(card?.vertex).not.toBe(true);
    expect(card?.vertexProcess).not.toBe(true);
    expect(markersIn(dataDir)).toEqual([server.supervisor.launches[0]?.sessionId]);
  });
});

describe('the process of a session the server started through Vertex', () => {
  /** A started session with its pane, conversation and settings copy. */
  async function started(): Promise<{
    server: VertexServer; id: string; conversation: string; copy: string; panes: Map<string, PaneRun>; pane: string;
  }> {
    const copy = vertexOn();
    const panes = new Map<string, PaneRun>();
    const server = await serverWith({ panes });
    const { body } = await startVertex(server);
    const conversation = server.supervisor.launches[0]?.sessionId ?? '';
    const id = String(body['sessionId']);
    return { server, id, conversation, copy, panes, pane: server.manager.get(id)?.paneId ?? '' };
  }
  const facts = (server: VertexServer, id: string): unknown => server.manager.vertexOf(id);
  const pollsOfRegistry = async (): Promise<void> => {
    await new Promise((resolve) => { setTimeout(resolve, 100); });
    await flush(8);
  };

  it('stays on Vertex once its argv is read', async () => {
    const { server, id, conversation, copy, panes, pane } = await started();
    panes.set(pane, {
      conversation, pid: 5001, startedAt: Date.now(),
      argv: ['claude', '--session-id', conversation, '--strict-mcp-config', '--settings', copy],
    });
    await vi.waitFor(() => { expect(server.asked).toContain(pane); });
    await pollsOfRegistry();
    expect(facts(server, id)).toEqual({ vertex: true, vertexProcess: true });
  });

  it('is on Vertex also when herdr never tells its argv', async () => {
    const { server, id, conversation, panes, pane } = await started();
    panes.set(pane, { conversation, pid: 5001, startedAt: Date.now(), argv: null });
    await vi.waitFor(() => { expect(server.asked).toContain(pane); });
    await pollsOfRegistry();
    expect(facts(server, id)).toEqual({ vertex: true, vertexProcess: true });
  });

  it('is not on Vertex when its argv says otherwise', async () => {
    const { server, id, conversation, panes, pane } = await started();
    panes.set(pane, { conversation, pid: 5001, startedAt: Date.now(), argv: ['claude', '--resume', conversation] });
    await vi.waitFor(() => { expect(facts(server, id)).toEqual({ vertex: true, vertexProcess: false }); });
  });

  it('is unknown again once another process runs in the pane and herdr does not tell its argv', async () => {
    const { server, id, conversation, panes, pane } = await started();
    panes.set(pane, { conversation, pid: 5001, startedAt: Date.now(), argv: null });
    await vi.waitFor(() => { expect(server.asked).toContain(pane); });
    panes.set(pane, { conversation, pid: 5002, startedAt: Date.now() + 1, argv: null });
    await vi.waitFor(() => { expect(facts(server, id)).toEqual({ vertex: true, vertexProcess: undefined }); });
  });

  it('is not on Vertex after an answer that did not come from there', async () => {
    const { server, id, conversation, panes, pane } = await started();
    panes.set(pane, { conversation, pid: 5001, startedAt: Date.now(), argv: null });
    writeFileSync(
      path.join(root, 'store', projectSlug(project()), `${conversation}.jsonl`),
      promptLine() + vertexAnswer({ at: new Date().toISOString() })
        + subscriptionAnswer({ at: new Date(Date.now() + 1_000).toISOString() }),
    );
    await vi.waitFor(() => { expect(facts(server, id)).toEqual({ vertex: true, vertexProcess: false }); },
      { timeout: 5_000 });
  });

  it('is unknown after herdr came back, because herdr starts it again without the settings', async () => {
    const { server, id, conversation, pane } = await started();
    server.supervisor.emit({
      type: 're-attached', agent: makeAgent({ key: pane, paneId: pane, agentSessionId: conversation, cwd: project() }),
    });
    await vi.waitFor(() => { expect(facts(server, id)).toEqual({ vertex: true, vertexProcess: undefined }); });
  });
});
