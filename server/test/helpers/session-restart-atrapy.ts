/**
 * Fakes for the session restart tests of the manager: the driver with the restart probe and `/exit`, the supervisor
 * that starts a new pane, the herdr dependencies and the "world" (CLI registry, `claude agents`, the installed
 * release) that the fake `/exit` changes the way a real process does.
 */
import type { FileAttachment, HerdrMode, HerdrStatus } from '@rarog/shared';
import type { HerdrManagerDeps } from '../../src/sessions/manager.ts';
import type {
  BlockedLeftoverClear, HeldLeftover, HeldLeftoverItem, RestartProbe, SendOptions,
} from '../../src/drivers/types.ts';
import type { HerdrAgent, HerdrLaunchHandle, HerdrLaunchRequest } from '../../src/herdr/types.ts';
import type { CliRegistryEntry, CliVersionSnapshot } from '../../src/cli-version.ts';
import { AtrapaDrivera, AtrapaNadzorcy } from './atrapa-sesji.ts';

export const PROJECT = '/Users/u/Projects/atlas';
export const ENGINE_SESSION = '11111111-1111-4111-8111-111111111111';
export const KEY = 'w9:p72';
export const OLD_TAB = 'w9:t3';

/** Rejestr CLI, `claude agents --json` i zainstalowane wydanie — jedno miejsce prawdy. */
export interface World {
  registry: Map<string, CliRegistryEntry[]> | null;
  installed: string | null;
  cliLive: Set<string> | null;
}

export class FakeDriver extends AtrapaDrivera {
  probe: RestartProbe = {
    agent: { agentSessionId: ENGINE_SESSION, status: 'idle' }, composer: 'empty', mode: 'auto',
  };
  exits = 0;
  /** Co `requestExit` ZWRACA — niezależnie od tego, czy `/exit` zadziałał (`onExit`). */
  exitResult = true;
  onExit: (() => void) | null = null;
  /** Wołane przy każdej wysyłce — test sprawdza w niej, czy rezerwacja restartu jeszcze stoi. */
  onSend: ((text: string) => void) | null = null;
  /** Zgoda na wyczyszczenie pola z zablokowanym promptem — w prawdziwym driverze daje ją blokada. */
  blockedLeftover = false;
  /** Wynik następnego czyszczenia; `empty` czyści też pole w sondzie. */
  clearResult: BlockedLeftoverClear = 'empty';
  /** Rozmowy, dla których poszło czyszczenie — liczba to liczba zadań z klawiszami. */
  readonly clears: string[] = [];
  onClear: (() => void) | null = null;
  /** Odczyt pola po turze: obietnica trzymana przez test, który odpowiada na nią sam. */
  heldCheck: {
    readonly items: readonly HeldLeftoverItem[];
    readonly valid: () => boolean;
    readonly resolve: (verdicts: ReadonlyMap<string, HeldLeftover> | null) => void;
  } | null = null;

  override send(text: string, images?: readonly string[], files?: readonly FileAttachment[], opts?: SendOptions): void {
    super.send(text, images, files, opts);
    this.onSend?.(text);
  }

  /** Echo odroczone działa tylko z `queueEcho` w konfiguracji — domyślnie `build()` go nie włącza. */
  defersEcho(): boolean {
    return true;
  }

  checkHeldLeftover(
    items: readonly HeldLeftoverItem[], valid: () => boolean,
  ): Promise<ReadonlyMap<string, HeldLeftover> | null> {
    return new Promise((resolve) => { this.heldCheck = { items: [...items], valid, resolve }; });
  }

  clearBlockedLeftover(engineSessionId: string): Promise<BlockedLeftoverClear> {
    this.clears.push(engineSessionId);
    this.onClear?.();
    const result = this.clearResult;
    // Jak w prawdziwym driverze: zgoda gaśnie po każdej próbie z klawiszami (`busy`/`changed`/`stale` bez nich).
    if (result === 'empty' || result === 'filled' || result === 'unknown') this.blockedLeftover = false;
    if (result === 'empty') this.probe = { ...this.probe, composer: 'empty' };
    return Promise.resolve(result);
  }

  restartProbe(): Promise<RestartProbe> {
    return Promise.resolve(this.probe);
  }

  requestExit(): Promise<boolean> {
    this.exits += 1;
    this.onExit?.();
    return Promise.resolve(this.exitResult);
  }
}

export class FakeSupervisor extends AtrapaNadzorcy<FakeDriver> {
  readonly live = new Map<string, HerdrAgent>();
  readonly engineLive = new Set<string>();
  readonly launches: HerdrLaunchRequest[] = [];
  readonly closedShellTabs: string[] = [];
  readonly restartLog: string[] = [];
  /** Wynik `ready` następnego startu: `null` = sukces. */
  launchError: Error | null = null;
  /** Gdy ustawione — `ready` następnego startu czeka na tę obietnicę (wyścig z `gone`). */
  launchReady: Promise<void> | null = null;
  /** Co launcher zobaczył na nowym panelu; `blocked` bez gotowości = start stanął na dialogu zaufania. */
  launchSeen: { status: 'idle' | 'blocked'; interactiveReady: boolean } = { status: 'idle', interactiveReady: true };
  paneCount = 0;
  canLaunch = true;
  launchOk = true;
  /** Gdy ustawione — odczyt stopki przy wysyłce czeka na tę obietnicę (mutacja „w locie"). */
  modeGate: Promise<void> | null = null;
  /** Wołane przy każdym podpięciu drivera — test ustawia w nim `onSend` nowego panelu. */
  onAttach: ((key: string, driver: FakeDriver) => void) | null = null;
  #launchNo = 0;

  constructor(private readonly world: World) {
    super();
  }

  override status(): HerdrStatus {
    return { available: true, agentCount: 0, readOnly: false, canLaunch: this.canLaunch };
  }

  protected nowyDriver(key: string): FakeDriver {
    return new FakeDriver(key, { dziennik: this.log });
  }

  override attach(key: string): FakeDriver {
    const driver = super.attach(key);
    driver.queue.push({ type: 'agent-state', state: 'idle', seen: true });
    this.onAttach?.(key, driver);
    return driver;
  }

  override async ensureFreshMode(): Promise<HerdrMode> {
    if (this.modeGate !== null) await this.modeGate;
    return 'auto';
  }

  override rarogPaneCount(): number {
    return this.paneCount;
  }

  launchAvailable(): boolean {
    return this.launchOk;
  }

  agentFor(key: string): HerdrAgent | undefined {
    return this.live.get(key);
  }

  override async liveEngineSessions(): Promise<ReadonlySet<string>> {
    return new Set(this.engineLive);
  }

  override launch(req: HerdrLaunchRequest): Promise<HerdrLaunchHandle> {
    this.launches.push(req);
    this.#launchNo += 1;
    const key = `w9:pN${String(this.#launchNo)}`;
    const agentSessionId = req.resumeFrom ?? 'nowa';
    const error = this.launchError;
    if (error === null) {
      // Nowy proces melduje się w rejestrze na zainstalowanym wydaniu.
      this.world.registry?.set(agentSessionId, [
        { pid: 9000 + this.#launchNo, version: this.world.installed ?? '0.0.0', status: 'idle' },
      ]);
    }
    const gate = this.launchReady ?? Promise.resolve();
    const seen = this.launchSeen;
    return Promise.resolve({
      key, paneId: key, tabId: `w9:tN${String(this.#launchNo)}`, agentSessionId,
      ready: gate.then(() => {
        if (error !== null) throw error;
        return {
          key, paneId: key, tabId: 'w9:tN', agentSessionId, createdWorkspace: false, argv: [], ...seen,
        };
      }),
    });
  }

  async closeShellTab(tabId: string): Promise<boolean> {
    this.closedShellTabs.push(tabId);
    return true;
  }

  logRestart(key: string, reason: string, versions?: string): void {
    this.restartLog.push(versions === undefined ? `${key} ${reason}` : `${key} ${reason} ${versions}`);
  }

  appear(agent: HerdrAgent): void {
    this.live.set(agent.key, agent);
    this.engineLive.add(agent.agentSessionId);
    this.lifecycle.push({ type: 'appeared', agent });
  }

  gone(key: string): void {
    const agent = this.live.get(key);
    this.live.delete(key);
    if (agent !== undefined) this.engineLive.delete(agent.agentSessionId);
    this.lifecycle.push({ type: 'gone', key });
  }
}

export function makeDeps(): HerdrManagerDeps {
  const aliases = new Map<string, string>();
  return {
    sessionIdFor: (key: string) => `herdr-${key.replace(/[^a-z0-9]/gi, '-')}`,
    aliasFor: (engine) => aliases.get(engine),
    rememberAlias: (engine, id) => { aliases.set(engine, id); },
    // Magazyn CLI w atrapie: rozmowa ma plik i ten plik należy do katalogu karty.
    resumeSource: {
      locate: (_root, _cwd, uuid) => Promise.resolve(uuid === ENGINE_SESSION ? '/store/a.jsonl' : null),
      cwdOf: () => Promise.resolve(PROJECT),
    },
    assertSendable: (text) => ({ text: text.trim(), slash: null }),
    takeSendSlot: () => true,
    writeUploads: async () => [],
    writeUploadFiles: async () => [],
    sweepUploads: async () => undefined,
  };
}

/** Atrapa magazynu, w której ostatnia linia pliku rozmowy niesie podany `cwd`. */
export function depsWithTail(tail: string): HerdrManagerDeps {
  const deps = makeDeps();
  const source = deps.resumeSource;
  if (source === undefined) throw new Error('atrapa bez resumeSource');
  return { ...deps, resumeSource: { ...source, cwdOf: () => Promise.resolve(tail) } };
}

export function makeAgent(overrides: Partial<HerdrAgent> = {}): HerdrAgent {
  return {
    key: KEY,
    paneId: KEY,
    agentSessionId: ENGINE_SESSION,
    engine: 'claude',
    termId: null,
    cwd: PROJECT,
    status: 'idle',
    title: 's3-back',
    stateChangeSeq: 1,
    mode: 'auto',
    modeReadAt: 0,
    inScope: true,
    tabId: OLD_TAB,
    launchedByRarog: false,
    interactiveReady: true,
    ...overrides,
  };
}

/** Oddaje sterowanie pętli zdarzeń, żeby pompy managera przetrawiły kolejki. */
export async function flush(rounds = 4): Promise<void> {
  for (let i = 0; i < rounds; i += 1) {
    await new Promise<void>((resolve) => { setImmediate(resolve); });
  }
}

/** Czeka, aż warunek stanie się prawdą — restart biegnie w tle na prawdziwych zegarach. */
export async function until(condition: () => boolean, ms = 2_000): Promise<void> {
  const deadline = Date.now() + ms;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error('warunek nie spełniony w czasie');
    await new Promise<void>((resolve) => { setTimeout(resolve, 5); });
  }
}

/** Świat z jednym procesem tej rozmowy na `running`, zainstalowane `installed`. */
export function makeWorld(running = '2.1.280', installed = '2.1.283'): World {
  return {
    registry: new Map([[ENGINE_SESSION, [{ pid: 4242, version: running, status: 'idle' }]]]),
    installed,
    cliLive: new Set([ENGINE_SESSION]),
  };
}

export function snapshotOf(world: World): CliVersionSnapshot {
  return { installed: world.installed, registry: world.registry };
}
