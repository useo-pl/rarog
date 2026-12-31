/**
 * A server under a temporary root that finds one conversation running in a pane, for the tests of the Vertex
 * protection: `<root>/atlas` is the project, `<root>/store` the conversation files and `<root>/vertex.json` the
 * owner's settings file. {@link requestTo} asks it over the real router.
 */
import { createHash } from 'node:crypto';
import { mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import path from 'node:path';
import { vi } from 'vitest';
import { vertexConfig } from '../../src/bootstrap/vertex.ts';
import { projectSlug } from '../../src/cli-store.ts';
import type { CliRegistryEntry } from '../../src/cli-version.ts';
import { loadConfig } from '../../src/config.ts';
import { createRouter } from '../../src/router.ts';
import type { RouterDeps } from '../../src/router.ts';
import { createManager } from '../../src/sessions/manager.ts';
import type { Manager, ManagerConfig } from '../../src/sessions/manager.ts';
import { writeCheckedSettings } from '../../src/sessions/vertex-store.ts';
import { SseHub } from '../../src/sse.ts';
import { FakeSupervisor, makeAgent, makeDeps } from './manager-herdr-atrapy.ts';
import type { FakeDeps } from './manager-herdr-atrapy.ts';
import { createTestDevice } from './urzadzenie.ts';
import { vertexSettings } from './vertex-settings-file.ts';
import type { VertexSettingsChange } from './vertex-settings-file.ts';

export const CONVERSATION = '5b1f0c2e-8d3a-4e71-9a62-1c4d7e0f2b93';
const PID = 4242;

const projectOf = (root: string): string => path.join(root, 'atlas');
const conversationDir = (root: string): string => path.join(root, 'store', projectSlug(projectOf(root)));

/** Creates the project and the store; `root` is a real path. */
export function prepareVertexRoot(root: string): void {
  for (const dir of [projectOf(root), conversationDir(root)]) mkdirSync(dir, { recursive: true });
}

/** Writes the file of the conversation. */
export function writeConversation(root: string, ...lines: string[]): void {
  writeFileSync(path.join(conversationDir(root), `${CONVERSATION}.jsonl`), lines.join(''));
}

export const settingsFileIn = (root: string): string => path.join(root, 'vertex.json');

/** Writes the owner's settings file as the user would edit it; returns the sum of its content. */
export function writeSettings(root: string, change: VertexSettingsChange = {}): string {
  const text = JSON.stringify(vertexSettings(change));
  writeFileSync(settingsFileIn(root), text, { mode: 0o600 });
  return createHash('sha256').update(text).digest('hex');
}

/** What `rarog vertex check` leaves after an answer from Vertex for the content with the sum `sha256`. */
export function passTrial(root: string, dataDir: string, sha256: string): void {
  writeCheckedSettings(dataDir, { file: settingsFileIn(root), sha256 }).commit();
}

/** The value of `--settings` for the content with the sum `sha256`: the server's own copy. */
export const copyIn = (dataDir: string, sha256: string): string =>
  path.join(dataDir, 'vertex', 'settings', `${sha256}.json`);

/** The conversations marked as from Vertex. */
export function markersIn(dataDir: string): string[] {
  try {
    return readdirSync(path.join(dataDir, 'vertex', 'conversations')).sort();
  } catch {
    return [];
  }
}

export interface VertexServer {
  readonly manager: Manager;
  /** Id of the card of the found session. */
  readonly id: string;
  /** Panes the server asked herdr about. */
  readonly asked: string[];
  /** The fake herdr; its `log` holds everything the server told the session's driver. */
  readonly supervisor: FakeSupervisor;
  readonly stop: () => Promise<void>;
}

/** A process the test runs in a pane the server started. */
export interface PaneRun {
  readonly conversation: string;
  readonly pid: number;
  readonly startedAt: number;
  /** `null` = herdr does not tell it. */
  readonly argv: string[] | null;
}

/** Starts the server; `argv` is the process of the pane, `null` = herdr does not tell it. */
export async function startVertexServer(opts: {
  readonly root: string; readonly dataDir: string; readonly argv: string[] | null;
  readonly vertexSettingsFile?: string | undefined;
  readonly herdrDeps?: FakeDeps;
  /** Processes of other panes by the pane id; a test adds and replaces them while the server runs. */
  readonly panes?: ReadonlyMap<string, PaneRun>;
  /** The wait for a new settings copy to age; by default none (it is measured in `vertex-copy.test.ts`). */
  readonly settling?: () => Promise<void>;
  /** More of the manager's configuration. */
  readonly config?: Partial<ManagerConfig>;
}): Promise<VertexServer> {
  const {
    root, dataDir, argv, vertexSettingsFile, herdrDeps = makeDeps(), panes = new Map(), config = {},
    settling = () => Promise.resolve(),
  } = opts;
  const asked: string[] = [];
  const supervisor = new FakeSupervisor();
  supervisor.resumeKeepsId = true;
  const vertex = vertexConfig({
    demo: false, dataDir, ...(vertexSettingsFile === undefined ? {} : { vertexSettingsFile }),
  }, {
    readProcesses: (paneId) => {
      asked.push(paneId);
      return Promise.resolve([panes.get(paneId) ?? { pid: PID, argv }]);
    },
    log: () => undefined,
    copyClock: { now: Date.now, sleep: settling },
  });
  const manager = await createManager({
    demo: false, dataDir, projects: [{ path: projectOf(root), name: 'atlas' }], projectRoots: [], gitStatus: null,
    maxPanes: 6, herdrSupervisor: supervisor, herdrRoots: [root], herdrSend: true, herdrDeps,
    transcriptRoot: path.join(root, 'store'),
    cliVersionReader: () => Promise.resolve({
      installed: '2.1.357',
      registry: new Map([
        [CONVERSATION, [{ pid: PID, version: '2.1.357', status: 'idle', startedAt: 1 }]],
        ...[...panes.values()].map(({ conversation, pid, startedAt }): [string, CliRegistryEntry[]] => [
          conversation, [{ pid, version: '2.1.357', status: 'idle', startedAt }],
        ]),
      ]),
    }),
    cliWaiting: true, cliWaitingPollMs: 20,
    ...(vertex === null ? {} : { vertex: { ...vertex, storeRoot: path.join(root, 'store') } }),
    ...config,
  });
  const stop = async (): Promise<void> => {
    await manager.dispose();
    supervisor.dispose();
  };
  await manager.ready;
  supervisor.appear(makeAgent({ agentSessionId: CONVERSATION, cwd: projectOf(root) }));
  await vi.waitFor(() => {
    if (manager.list().length !== 1) throw new Error('the found session has no card yet');
  });
  return { manager, id: manager.list()[0]?.id ?? '', asked, supervisor, stop };
}

export interface Reply {
  readonly status: number;
  readonly body: Record<string, unknown>;
}

const ORIGIN = 'http://localhost:8930';

/** The answer of the real router over the manager of the server to a paired device. */
export async function requestTo(
  { manager }: Pick<VertexServer, 'manager'>,
  at: { readonly root: string; readonly dataDir: string; readonly deps?: Partial<RouterDeps> },
  method: string, pathname: string, body?: unknown,
): Promise<Reply> {
  const { root, dataDir, deps = {} } = at;
  const config = loadConfig({ RAROG_ORIGINS: ORIGIN, RAROG_PROJECT_ROOTS: root, RAROG_DATA_DIR: dataDir });
  const device = createTestDevice(dataDir, { epoch: config.epoch });
  const hub = new SseHub({ manager, serverStartId: 'start', protocolVersion: 1, heartbeatMs: 0 });
  const app = http.createServer(createRouter({
    config, manager, hub, serverStartId: 'start', startedAtMs: Date.now(), devices: device.identity,
    logger: { info: () => undefined, error: () => undefined }, ...deps,
  }));
  await new Promise<void>((resolve) => { app.listen(0, '127.0.0.1', resolve); });
  try {
    const { port } = app.address() as AddressInfo;
    const res = await fetch(`http://127.0.0.1:${String(port)}${pathname}`, {
      method,
      headers: {
        Authorization: device.authorization, Origin: ORIGIN,
        ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
      },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    return { status: res.status, body: await res.json() as Record<string, unknown> };
  } finally {
    app.closeAllConnections();
    await new Promise<void>((resolve) => { app.close(() => { resolve(); }); });
    hub.closeAll();
  }
}
