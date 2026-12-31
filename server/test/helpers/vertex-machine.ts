/**
 * The Vertex facts of one session (`server/src/sessions/vertex.ts`) over a fake machine: conversation files, settings
 * files and markers are real files under `root`; herdr and the CLI process registry are {@link Machine}.
 */
import { mkdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { vi } from 'vitest';
import { projectSlug } from '../../src/cli-store.ts';
import { PaneProcesses } from '../../src/sessions/pane-process.ts';
import type { CliProcess, PaneProcess } from '../../src/sessions/pane-process.ts';
import { VertexMarkers } from '../../src/sessions/vertex-store.ts';
import { VertexSessions, vertexProcessFact } from '../../src/sessions/vertex.ts';
import type { VertexProcessFact, VertexSession } from '../../src/sessions/vertex.ts';
import { vertexSettings } from './vertex-settings-file.ts';

const CWD = '/Users/demo/Projects/atlas';
const PANE = 'w9:p72';
/** The conversation of the session, and another one. */
export const A = '5b1f0c2e-8d3a-4e71-9a62-1c4d7e0f2b93';
export const B = 'c7e2a914-3f60-4b8d-a1d5-6e9f0b2c4a17';

/** 10:00, when the tests happen; `at(n)` is n minutes later. */
export const NOON = Date.UTC(2026, 11, 1, 10, 0);
export const at = (minutes: number): string => new Date(NOON + minutes * 60_000).toISOString();

type Mutable<T> = { -readonly [K in keyof T]: T[K] };

export const settingsIn = (root: string): string => path.join(root, 'vertex.json');
export const conversationFileIn = (root: string, id: string): string =>
  path.join(root, 'store', projectSlug(CWD), `${id}.jsonl`);

/** Creates the store and the owner's settings file; `root` is a real path. */
export function prepareMachineRoot(root: string): void {
  mkdirSync(path.join(root, 'store', projectSlug(CWD)), { recursive: true });
  writeFileSync(settingsIn(root), JSON.stringify(vertexSettings()));
}

/** The processes of the machine: who runs in the pane with which argv, and what the registry lists. */
export class Machine {
  registry = new Map<string, readonly CliProcess[]>();
  pane: () => Promise<readonly PaneProcess[]> = () => Promise.resolve([]);
  clock = NOON;
  readonly log: string[] = [];

  /** `argv` runs in the pane and writes `conversation`. */
  run(pid: number, argv: string[], conversation = A, startedAt: number | null = this.clock): void {
    this.registry = new Map([[conversation, [{ pid, ...(startedAt === null ? {} : { startedAt }) }]]]);
    this.pane = () => Promise.resolve([{ pid, argv }]);
  }

  /** The same process moved to another conversation. */
  moveTo(conversation: string): void {
    this.registry = new Map([[conversation, [...this.registry.values()][0] ?? []]]);
  }
}

export interface MachineServer {
  readonly vertex: VertexSessions;
  readonly session: Mutable<VertexSession>;
  readonly reads: () => Promise<void>;
  readonly sweepsUntil: (holds: () => void) => Promise<void>;
}

/** A server that knows the settings file, with one session of the pane. */
export function serverOn(root: string, machine: Machine, session: Partial<VertexSession> = {}): MachineServer {
  const config = {
    markers: new VertexMarkers(path.join(root, 'data')), settingsFiles: [settingsIn(root)],
    copiesDir: path.join(root, 'data', 'vertex', 'settings'), storeRoot: path.join(root, 'store'),
    readProcesses: () => machine.pane(), log: (line: string) => { machine.log.push(line); }, now: () => machine.clock,
  };
  const port = { cliProcesses: (id: string) => machine.registry.get(id) ?? null };
  const processes = new PaneProcesses<VertexSession, VertexProcessFact>({
    readProcesses: config.readProcesses, factsOf: (argv) => vertexProcessFact(argv, config), now: config.now,
  }, port);
  const vertex = new VertexSessions(config, port, processes);
  const mine: Mutable<VertexSession> = {
    state: 'waiting-input', cwd: CWD, engineSessionId: A, paneId: PANE, engine: undefined, outOfScope: undefined,
    ...session,
  };
  return {
    vertex, session: mine,
    // Two readings of the registry with everything they start: the pane is read first, then what its argv allows.
    reads: async () => {
      for (let i = 0; i < 2; i += 1) {
        machine.clock += 1_500;
        vertex.sweep([mine]);
        await vertex.settle(mine);
      }
    },
    // Only the readings of the registry, as while nobody asks about the session; a sweep tells no one when it ended.
    sweepsUntil: (holds) => vi.waitFor(() => {
      machine.clock += 1_500;
      vertex.sweep([mine]);
      holds();
    }, { timeout: 3_000, interval: 5 }),
  };
}
