/**
 * Subagent files for the consent channel observation (layer 1): the facts of each subagent request's run, read with
 * the scanner of `consent-subagent-file.ts`, together with the main file's facts about the agent from
 * `consent-evidence.ts`. Description: `docs/dialogs.md`, "Channel cycle".
 *
 * - {@link createSubagentObservation}: fakty plików subagentów dla obserwacji kanału zgód przy trybie `all`
 *   (`subagentTurns` w `dialogs/layer1/observe.ts`, dowód z wierzchu prośby subagenta, 5.4): jeden przebieg
 *   na agenta i obserwację, odczyty jednej sesji po kolei. Do faktów pliku subagenta dochodzą fakty pliku głównego
 *   o agencie (`agent`, dowód ukryty, 5.3): przebieg celu z `agentId` przeglądu
 *   `consent-evidence.ts` od linii wywołania `Agent`, które agenta uruchomiło (`toolUseId` z pliku
 *   `agent-<agentId>.meta.json` obok pliku agenta, szukane wstecz od końca pliku głównego, raz na prośbę); bez pliku
 *   meta albo bez tej linii w oknach szukania od tury głównej `promptId` hooka. Rozmiar pliku głównego jest
 *   sprawdzony przed przebiegiem i po nim, razem z ostatnim bajtem: inny rozmiar, plik bez końca linii na końcu
 *   albo pełna linia od checkpointu, której nie dało się sparsować (`unparsedLine` przeglądu) = odczyt nieznany do
 *   końca (`settled: false`). Plik agenta workflow (`subagents/workflows/wf_<id>/agent-<id>.jsonl`, zmierzone)
 *   czyta się tak samo, gdy pod ścieżką `subagentFileOf` pliku nie ma, a agent ma plik w dokładnie jednym
 *   przebiegu ({@link agentFileOf}).
 */
import type { ConsentCheckpoint } from './dialogs/layer1/contract.ts';
import type { ConsentSubagentLaunch } from './dialogs/layer1/proof.ts';
import { createConsentEvidenceScanner, locateConsentCall, locateConsentCheckpoint } from './consent-evidence.ts';
import type { ConsentEvidenceIo } from './consent-evidence.ts';
import { agentFileOf, createSubagentTurnScanner } from './consent-subagent-file.ts';
import type { SubagentTurnPass } from './consent-subagent-file.ts';
import { TRANSCRIPT_EXT } from './transcript-path.ts';

/** Suffix of the agent's meta file next to its transcript (`agent-<id>.meta.json`, CLI 2.1.322). */
const META_SUFFIX = '.meta.json';

/** Largest meta file read; the measured ones hold a few short fields (CLI 2.1.322). */
const META_MAX_BYTES = 64 * 1024;

/** Grammar of a call id taken from the meta file (`toolu_…` on CLI 2.1.322); anything else is not looked for. */
const CALL_ID = /^[A-Za-z0-9_-]{1,128}$/;

/**
 * `toolUseId` of the agent's meta file (the main-thread `Agent` call that started the agent, CLI 2.1.322) or `null`:
 * no file, a file too large or not JSON, or no id in the grammar.
 */
async function startCallOf(agentFile: string, io: ConsentEvidenceIo): Promise<string | null> {
  if (!agentFile.endsWith(TRANSCRIPT_EXT)) return null;
  const metaFile = `${agentFile.slice(0, -TRANSCRIPT_EXT.length)}${META_SUFFIX}`;
  const info = await io.stat(metaFile);
  if (info === null || info.size === 0 || info.size > META_MAX_BYTES) return null;
  const buffer = await io.read(metaFile, 0, info.size);
  if (buffer === null) return null;
  let value: unknown;
  try {
    value = JSON.parse(buffer.toString('utf8'));
  } catch {
    return null;
  }
  if (value === null || typeof value !== 'object' || Array.isArray(value)) return null;
  const id = (value as Record<string, unknown>)['toolUseId'];
  return typeof id === 'string' && CALL_ID.test(id) ? id : null;
}

/**
 * Prośba subagenta, której fakty pliku czyta obserwacja: agent i `promptId` zrzutu hooka (tylko do zapasowego
 * checkpointu pliku głównego, opis modułu).
 */
export interface SubagentObservationRequest {
  readonly agentId: string;
  readonly promptId: string;
}

export interface SubagentObservationOptions {
  readonly io: ConsentEvidenceIo;
  /** Plik wątku głównego sesji (`consentTranscriptOf` w serwerze) z ostatnią znaną ścieżką albo `null`. */
  readonly locate: (sessionId: string, known: string | null) => Promise<string | null>;
  /** `RAROG_AGENT_FILES`: `false` = pliki subagentów nieczytane, każda prośba bez faktów. */
  readonly agentFiles: boolean;
  /** Sufit bajtów jednego przebiegu. */
  readonly maxBytes: number;
}

/** Fakty biegu prośby z pliku subagenta i fakty pliku głównego o agencie (`null` = nieznane). */
export type SubagentObservationFile = SubagentTurnPass & { readonly agent: ConsentSubagentLaunch | null };

export interface SubagentObservation {
  /**
   * Fakty biegu agenta każdej prośby sesji, w kolejności próśb; `null` = brak pliku (także plik agenta workflow
   * w dwóch przebiegach), pliki wyłączone albo błąd odczytu. Stan przeglądów próśb sesji, których w `requests` już
   * nie ma, idzie do kosza; puste `requests` zapomina sesję.
   */
  read(sessionId: string, requests: readonly SubagentObservationRequest[]): Promise<(SubagentObservationFile | null)[]>;
}

/** Przegląd jednej prośby: plik subagenta, agent i `promptId` hooka. */
interface Slot {
  readonly file: string;
  readonly agentId: string;
  readonly promptId: string;
}

export function createSubagentObservation(options: SubagentObservationOptions): SubagentObservation {
  const scanner = createSubagentTurnScanner(options.io, 'run');
  /** Przegląd pliku głównego o agencie (start w tle, końce biegów) per prośba. */
  const launches = createConsentEvidenceScanner({ io: options.io, maxBytes: options.maxBytes, agentFiles: true });
  /** Checkpoint pliku głównego prośby (`sesja\nagent\npromptId`): the agent's start call, or the hook's main turn. */
  const checkpoints = new Map<string, ConsentCheckpoint>();
  const launchSlot = (sessionId: string, slot: Slot): string => `${sessionId}\n${slot.agentId}\n${slot.promptId}`;
  /** Ostatnia znana ścieżka pliku wątku głównego sesji. */
  const mainFiles = new Map<string, string>();
  /** Przeglądy sesji: plik, agent i `promptId` każdej prośby z ostatniego odczytu. */
  const slots = new Map<string, Slot[]>();
  /** Odczyty jednej sesji po kolei: przebiegi tego samego przeglądu nie mogą się przeplatać. */
  const queues = new Map<string, Promise<unknown>>();

  function forgetUnasked(sessionId: string, kept: readonly Slot[]): void {
    for (const old of slots.get(sessionId) ?? []) {
      const still = kept.some((slot) => slot.file === old.file && slot.agentId === old.agentId
        && slot.promptId === old.promptId);
      if (still) continue;
      // The agent's file scan is shared by its requests: it goes when no kept request reads that file.
      if (!kept.some((slot) => slot.file === old.file && slot.agentId === old.agentId)) {
        scanner.forget(old.file, old.agentId);
      }
      launches.forget(sessionId, old.promptId, old.agentId);
      checkpoints.delete(launchSlot(sessionId, old));
    }
    if (kept.length === 0) {
      slots.delete(sessionId);
      mainFiles.delete(sessionId);
    } else {
      slots.set(sessionId, [...kept]);
    }
  }

  /**
   * Checkpoint of the request in the main file (module description): the line of the agent's start call from its
   * meta file, else the main turn of the hook's `promptId`; `null` = no main file.
   */
  async function checkpointOf(
    mainFile: string, sessionId: string, slot: Slot, size: number,
  ): Promise<ConsentCheckpoint | null> {
    const call = await startCallOf(slot.file, options.io);
    const found = call === null ? null : await locateConsentCall(mainFile, sessionId, call, options.io);
    return found ?? locateConsentCheckpoint(mainFile, sessionId, slot.promptId, size, options.io);
  }

  /** Fakty pliku głównego o agencie prośby od checkpointu prośby (opis modułu); `null` = nieznane. */
  async function launchOf(mainFile: string, sessionId: string, slot: Slot): Promise<ConsentSubagentLaunch | null> {
    const id = launchSlot(sessionId, slot);
    try {
      const before = await options.io.stat(mainFile);
      if (before === null) return null;
      let point = checkpoints.get(id);
      if (point === undefined || point.file !== mainFile || point.inode !== before.ino) {
        // A scan from another file or inode would restart at the top of the file, not at the new checkpoint.
        if (point !== undefined) launches.forget(sessionId, slot.promptId, slot.agentId);
        const found = await checkpointOf(mainFile, sessionId, slot, before.size);
        if (found === null) return null;
        point = found;
        checkpoints.set(id, point);
      }
      const result = await launches.pass({
        sessionId, agentId: slot.agentId, promptId: slot.promptId, file: mainFile, checkpoint: point,
      });
      const agent = result.status === 'ok' ? result.facts.agent : undefined;
      if (result.status !== 'ok' || agent === undefined) return null;
      const after = await options.io.stat(mainFile);
      const tail = after === null || after.size === 0 ? null : await options.io.read(mainFile, after.size - 1, 1);
      // Pole `unparsedLine` nieobecne = nie ustalone, więc tylko jawne `false` przepuszcza.
      const settled = result.caughtUp && result.unparsedLine === false && after !== null
        && after.ino === before.ino && after.size === before.size
        && (after.size === 0 || (tail !== null && tail.length === 1 && tail[0] === 0x0a));
      return { launch: agent.launch, ends: agent.ends, settled };
    } catch {
      // Przegląd mógł zostać w połowie linii: następny zaczyna od nowa.
      launches.forget(sessionId, slot.promptId, slot.agentId);
      checkpoints.delete(id);
      return null;
    }
  }

  async function readNow(
    sessionId: string, requests: readonly SubagentObservationRequest[],
  ): Promise<(SubagentObservationFile | null)[]> {
    if (!options.agentFiles || requests.length === 0) {
      forgetUnasked(sessionId, []);
      return requests.map(() => null);
    }
    const mainFile = await options.locate(sessionId, mainFiles.get(sessionId) ?? null);
    if (mainFile === null) {
      forgetUnasked(sessionId, []);
      return requests.map(() => null);
    }
    mainFiles.set(sessionId, mainFile);
    const kept: Slot[] = [];
    const out: (SubagentObservationFile | null)[] = [];
    /** One pass per agent file in this read: requests of one agent get the same run facts. */
    const runs = new Map<string, SubagentTurnPass | null>();
    for (const request of requests) {
      const file = await agentFileOf(mainFile, request.agentId, options.io);
      if (file === null) {
        out.push(null);
        continue;
      }
      const slot: Slot = { file, agentId: request.agentId, promptId: request.promptId };
      kept.push(slot);
      const runSlot = `${file}\n${request.agentId}`;
      try {
        let run = runs.get(runSlot);
        if (run === undefined) {
          run = await scanner.pass(file, request.agentId, options.maxBytes);
          runs.set(runSlot, run);
        }
        out.push(run === null ? null : { ...run, agent: await launchOf(mainFile, sessionId, slot) });
      } catch {
        // Przegląd mógł zostać w połowie linii: następny zaczyna od nowa.
        scanner.forget(file, request.agentId);
        runs.set(runSlot, null);
        out.push(null);
      }
    }
    forgetUnasked(sessionId, kept);
    return out;
  }

  return {
    read(sessionId, requests) {
      const previous = queues.get(sessionId) ?? Promise.resolve();
      const next = previous.then(() => readNow(sessionId, requests));
      const done = next.then(() => undefined, () => undefined);
      queues.set(sessionId, done);
      void done.then(() => {
        if (queues.get(sessionId) === done) queues.delete(sessionId);
      });
      return next;
    },
  };
}
