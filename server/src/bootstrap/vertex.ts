/**
 * Server start: the recognition of Google Vertex conversations (`sessions/vertex.ts`) and the starts of new processes
 * there (`sessions/vertex-launch.ts`). Both run only when the owner turned the protection on with `rarog vertex set`,
 * read once at start; without it the manager gets no configuration, so no pane is asked, no conversation file is read
 * and nothing is written. The demo never has it.
 */
import { execFile } from 'node:child_process';
import type { RarogConfig } from '../config.ts';
import type { PaneProcessesRead } from '../sessions/pane-process.ts';
import { createVertexReady, prepareVertexStart, pruneVertexCopies } from '../sessions/vertex-copy.ts';
import type { VertexCopyClock } from '../sessions/vertex-copy.ts';
import type { VertexLaunchConfig } from '../sessions/vertex-launch.ts';
import { boundedVertexReady } from '../sessions/vertex-ready.ts';
import type { VertexConfig } from '../sessions/vertex.ts';
import { VertexMarkers, readCheckedSettings, vertexCopiesDir, vertexProtected } from '../sessions/vertex-store.ts';

export interface VertexDeps {
  readonly readProcesses: PaneProcessesRead;
  readonly log: (line: string) => void;
  /** Tests: the clock of the wait for a new settings copy. */
  readonly copyClock?: VertexCopyClock;
}

/** The configuration of the manager's Vertex module; `null` = the protection is off. */
export function vertexConfig(
  config: Pick<RarogConfig, 'demo' | 'dataDir' | 'vertexSettingsFile'>, { copyClock, ...deps }: VertexDeps,
): (VertexConfig & VertexLaunchConfig) | null {
  if (config.demo || !vertexProtected(config.dataDir)) return null;
  const checked = readCheckedSettings(config.dataDir);
  const source = { dataDir: config.dataDir, settingsFile: config.vertexSettingsFile };
  return {
    markers: new VertexMarkers(config.dataDir),
    // The checked file stays also when no file is configured any more: a process started with it is still on Vertex.
    // Without either no process counts as started there; answers with the Vertex id still do.
    settingsFiles: [config.vertexSettingsFile, checked?.file].filter((file) => file !== undefined),
    copiesDir: vertexCopiesDir(config.dataDir),
    prepareStart: () => prepareVertexStart(source, copyClock),
    ready: boundedVertexReady(createVertexReady(source)),
    ...deps,
  };
}

/** The arguments of every process of the machine, or `null` when `ps` did not list them. */
export type ProcessArguments = () => Promise<string | null>;

/** `ps` from an absolute path (macOS and Linux), without the server's `PATH`. */
const processArguments: ProcessArguments = () => new Promise((resolve) => {
  execFile('/bin/ps', ['-A', '-ww', '-o', 'args='], { timeout: 5_000, maxBuffer: 8 * 1024 * 1024, encoding: 'utf8' },
    (error, out) => { resolve(error === null ? out : null); });
});

const COPY_IN_ARGUMENTS = /\/vertex\/settings\/([0-9a-f]{64}\.json)/g;

/**
 * Removes the settings copies no live process was started with, once at the start of the server, when no start is
 * under way. The processes come from `ps`, not from the sessions: a pane Rarog has not read yet, or does not show, may
 * run on an older copy. Of the arguments only the names of the copies are read. Without a list nothing goes.
 */
export async function pruneUnusedVertexCopies(
  { dataDir, log }: { readonly dataDir: string; readonly log: (line: string) => void },
  list: ProcessArguments = processArguments,
): Promise<void> {
  const processes = await list();
  if (processes === null || processes.trim() === '') return;
  const inUse = new Set([...processes.matchAll(COPY_IN_ARGUMENTS)].map(([, name = '']) => name));
  const removed = pruneVertexCopies(dataDir, inUse).length;
  if (removed > 0) log(`vertex: removed ${String(removed)} old settings ${removed === 1 ? 'copy' : 'copies'}`);
}
