/**
 * The dependencies the herdr driver facade (`drivers/herdr-driver.ts`) is built with (`HerdrDriverDeps`), and the
 * function types injected through them: the text guard, the card snippet and the option resolver. Types only, with
 * no state and no code; the facade re-exports them, so the tests import them from there.
 */
import type { HerdrMode } from '@rarog/shared';
import type { ServerSystem } from '@rarog/shared/rest';
import type { Scheduler } from '../runtime.ts';
import type { HerdrClient, HerdrStartPhase } from '../../herdr/types.ts';
import type {
  AgentFileReader, PullRequestFilesReader, PullRequestFilesReaderOptions, ScheduledTaskFileReader,
  ScheduledTaskFileReaderOptions, WorkflowRunReader,
} from '../../herdr/background/index.ts';
import type { CommandCatalog, SendableText } from '../../herdr/commands/index.ts';
import type { FollowerFactory, PulseFactory } from './transcript.ts';
import type { PromptQueueDeps } from './prompt-queue.ts';
import type { QueueTakeBackDeps } from './queue-take-back.ts';
import type { ReturnedPromptDeps } from './returned-prompt.ts';
import type { ConsentObserveRequest } from './consent-channel.ts';
import type { ConsentNoHookSources } from './consent-no-hook.ts';
import type { LiveChannelRead } from './live-standing.ts';
import type { HerdrAuditLog } from './audit-fields.ts';
import type {
  ConsentDeskRelease, DecisionResolution, ExpectedDecision, HookAnswerChannel, PendingHookTool, RefusalDumper,
  ShadowConsentChannel,
} from '../../herdr/dialogs/index.ts';
import type { ConsentEffectiveMode } from '../../herdr/dialogs/layer1/mode.ts';
import type { HerdrFooterMode } from '../../herdr/dialogs/screen/mode-footer.ts';
import type { HerdrUploads } from '../../herdr/uploads.ts';
import type { CliWaitingSignal } from '../../cli-version.ts';

/**
 * `assertSendable` z `herdr/commands/guard.ts`: zwraca tekst po sanityzacji z klasyfikacją komendy
 * wobec katalogu sesji albo rzuca.
 */
export type PromptGuard = (
  text: string,
  opts: { mode: HerdrMode; cwd: string; yoloRoots: readonly string[]; catalog: CommandCatalog },
) => SendableText;

/**
 * `snippet` z `herdr/dialogs/screen/`: wycinek dialogu na KARTĘ.
 *
 * `hash` został w kontrakcie, choć nikt go tu nie czyta: służył deduplikacji
 * wycinków dopisywanych do transkryptu, a wycinek jest dziś polem karty i żyje tak długo,
 * jak ona. Zdejmowanie pola z funkcji w `herdr/dialogs/screen/` byłoby zmianą jej kontraktu
 * wyłącznie dla estetyki tej deklaracji.
 */
export type ScreenSnippet = (text: string) => { text: string; hash: string } | null;

/**
 * `resolveOptions` z `herdr/dialogs/screen/`: cross-check EKRANU z JSONL.
 *
 * Wstrzykiwane, choć domyślnie wskazuje na prawdziwą implementację — to jest jedyna funkcja
 * w driverze, której wynik decyduje o tym, czy karta dostanie przyciski, więc test musi umieć
 * podstawić za nią rozjazd i nieczytelny ekran bez budowania całego ekranu terminala.
 */
export type OptionResolver = (
  screenText: string, expected: ExpectedDecision | null,
) => DecisionResolution;

export interface HerdrDriverDeps extends Pick<PromptQueueDeps, 'promptStore' | 'sendGate'>,
  Pick<QueueTakeBackDeps, 'takeBackPopWaitMs'>,
  Pick<ReturnedPromptDeps, 'returnedPromptWaitMs' | 'fieldReadBeforeEscapeMs'> {
  client: HerdrClient;
  audit: HerdrAuditLog;
  /**
   * Bez tego `send` z załącznikami rzuca — zdjęcie i plik mają dojść albo nie dojść JAWNIE,
   * nigdy po cichu (prompt „przeczytaj ten log" bez logu jest gorszy niż brak wysyłki).
   */
  uploads?: HerdrUploads;
  /** Strażnik tekstu. Nieobecny = wołający gwarantuje, że tekst jest już zwalidowany. */
  guard?: PromptGuard;
  /**
   * Katalog komend sesji dla wysyłki BEZ klasyfikacji managera (`SendOptions.command`) — tylko
   * strażnik go czyta. Nieobecny = migawka z samego rejestru (`registryCatalog`): skille z dysku dostają
   * wtedy odmowę, nigdy przepuszczenie.
   */
  commandCatalog?: (cwd: string) => CommandCatalog;
  /** System maszyny serwera do słowa maszyny w zdaniach (Mac albo VPS). Nieobecny = `serverSystem()`. */
  system?: ServerSystem;
  yoloRoots: readonly string[];
  now: () => number;
  /** Parser ekranu (S-herdr). Nieobecny = wbudowany minimalny wycinek. */
  snippet?: ScreenSnippet;
  /** Cross-check ekran ↔ jsonl. Nieobecny = `resolveOptions` z `herdr/dialogs/screen/`. */
  resolveOptions?: OptionResolver;
  /** Start karencji `idle` w supervisorze po udanej wysyłce (`HerdrSupervisor.markSent`). */
  markSent?: (key: string) => void;
  /**
   * WYMUSZONY odczyt stopki trybu przez nadzorcę — po każdym `shift+tab` w pętli
   * `setMode`. Nadzorca jest właścicielem trybu (jego wpis karmi bramkę wysyłki), więc odczyt
   * ma iść przez niego, a nie obok. Nieobecny = driver czyta ekran sam (`parseMode`).
   */
  refreshMode?: () => Promise<HerdrFooterMode>;
  /**
   * „W tym panelu stoi (albo właśnie stał) dialog ZAUFANIA KATALOGU"
   *
   * Po zatwierdzeniu zaufania `claude` RE-EKSEKUUJE się: herdr na moment gubi agenta, a nadzorca
   * bez tej wiedzy ogłosiłby `gone` i zamknął kartę sesji, która za sekundę wraca. Driver jest
   * jedynym miejscem, które wie, CO stoi na ekranie — więc to on melduje, a karencję zniknięcia
   * trzyma nadzorca. Brak zależności = natychmiastowe `gone`.
   */
  markTrustDialog?: () => void;
  /** The launch before herdr knows its engine session (`HerdrAttachContext.startPhase`); absent = never. */
  startPhase?: () => HerdrStartPhase | null;
  /** Identyfikator sesji Raroga — tylko do dziennika (driver nie zna managera). */
  sessionId?: string;
  /**
   * Limit okna kontekstu, gdy RAROG sam podał `--model` z `KNOWN_CONTEXT_LIMITS`
   * („Session fields and herdr frames” w `docs/implementation-spec.md`).
   * Brak = okno `unknown` do pierwszej automatycznej kompakcji — nigdy zgadywane.
   */
  knownContextLimit?: number;
  /** Fabryka followera transkryptu (testy podstawiają katalog tymczasowy). */
  follow?: FollowerFactory;
  /** Fabryka pulsu katalogu sesji (S-live) — driver włącza go tylko na czas tury. */
  pulse?: PulseFactory;
  /**
   * Fabryka czytnika rozkładu workflow. Trzecie źródło obok followera i pulsu: czyta
   * skrypt i journal przebiegu, ale dopiero gdy follower zobaczył start z `runId`.
   */
  workflowRuns?: (opts: { cwd: string; agentSessionId: string }) => WorkflowRunReader;
  /**
   * Fabryka czytnika plików subagentów. Czwarte źródło: plik `subagents/agent-<id>.jsonl`
   * każdego OTWARTEGO subagenta, z którego wynika, że agent w postoju sam ruszył.
   */
  agentFiles?: (opts: { cwd: string; agentSessionId: string }) => AgentFileReader;
  /**
   * Czy wolno czytać pliki rozmów subagentów (`RAROG_AGENT_FILES`). `false` = czytnik nie
   * powstaje wcale, jak dla panelu poza zasięgiem: żaden plik subagenta nie jest otwierany, agent
   * po postoju stoi na „czeka" do wznowienia albo końca i nie ma `ownTasks`. Nieobecne = wolno.
   */
  readAgentFiles?: boolean;
  /**
   * Rozpoznanie promptu zablokowanego przez hook `UserPromptSubmit` (`RAROG_PROMPT_BLOCK`). `false` = follower
   * pomija wpis blokady, więc driver nie dostaje zdarzenia i żadnej flagi blokady nie ustawia: stall-guard,
   * watchdog i czyszczenie pola jak przed rozpoznaniem. Nieobecne = włączone.
   */
  promptBlock?: boolean;
  /**
   * Flaga warstwy 2 dialogów (`RAROG_DIALOG_LAYER2`), przeczytana raz przy starcie serwera (`config.dialogLayer2`).
   * Driver podaje ją decyzji polem `DecideInput.layer2`. `true` = karta ekranu bez opcji z cyframi niesie blok
   * z sufitem warstwy 2, ta sama karta z innym blokiem odświeża wycinek (`refresh`, zdarzenie `dialog-screen`), a wpis
   * `block-card` dostaje `layer2` i `layer2Why`. Nieobecne albo `false` = driver bez warstwy 2.
   */
  dialogLayer2?: boolean;
  /** `RAROG_DIALOG_LIVE` (`config.dialogLive`): level of the live dialog card, `drivers/herdr/live-dialog.ts`. */
  dialogLive?: 0 | 1 | 2;
  /**
   * Odstęp odczytu plików obok transkryptu: rozkładów workflow i plików subagentów (testy
   * skracają do milisekund). Domyślnie `TASKS_POLL_MS`.
   */
  tasksPollMs?: number;
  /**
   * Factory of the main conversation file reader for pull requests (`docs/pull-requests.md`): the linked set and the
   * conversation window. Tests give a temporary store.
   */
  pullRequestFiles?: (opts: PullRequestFilesReaderOptions) => PullRequestFilesReader;
  /** Odstęp odczytu plików rozmowy pod kątem PR-ów po sygnale (testy skracają). Domyślnie `PULL_REQUESTS_POLL_MS`. */
  pullRequestsPollMs?: number;
  /** Factory of the main file reader for scheduled tasks (`docs/scheduled-tasks.md`); tests give a temporary store. */
  scheduledTaskFiles?: (opts: ScheduledTaskFileReaderOptions) => ScheduledTaskFileReader;
  /** Delay of a scheduled task read after a signal (tests shorten it). Default `SCHEDULED_TASKS_POLL_MS`. */
  scheduledTasksPollMs?: number;
  /**
   * Czytnik zrzutu hooka `PreToolUse` (warstwa 1 uniwersalnej karty).
   *
   * jsonl NIE ZNA stojącego dialogu zgody (wpis `tool_use` powstaje po decyzji), ale pasywny
   * hook zrzuca czekające narzędzie do pliku ZANIM dialog stanie — Rarog dostaje wtedy pełny
   * `tool_input` na kartę, a nie tylko treść z ekranu. Nieobecny (hook niezainstalowany —
   * to świadoma decyzja operatora przy biurku, patrz `docs/security-model.md`) = karta
   * ekranowa z warstwy 2. Cross-check nazwy narzędzia z ekranem obowiązuje tak samo jak dla
   * jsonl: stęchły zrzut z cudzym narzędziem kończy się rozjazdem, nigdy złą cyfrą.
   */
  readPendingHook?: (engineSessionId: string) => PendingHookTool | null;
  /**
   * Sprzątnięcie zrzutu hooka po wysłanej decyzji — plik nie ma przeżyć dialogu.
   *
   * `answerKey` zawęża kasowanie do JEDNEJ generacji zrzutu: po odpowiedzi plikiem
   * kasujemy dokładnie ten zrzut, na który odpowiadaliśmy, a nie „plik tej sesji" — hook zapisuje
   * następne pytanie tej samej tury natychmiast i bezwarunkowe kasowanie zabierało mu treść.
   * Bez klucza (Esc, cyfra) zostaje kasowanie bezwarunkowe: tam dialog już nie stoi.
   */
  clearPendingHook?: (engineSessionId: string, answerKey?: string) => void;
  /**
   * Kanał ODPOWIEDZI na `AskUserQuestion` — kierunek odwrotny niż
   * `readPendingHook`: Rarog pisze plik, a śpiący hook `PermissionRequest` oddaje go CLI jako
   * `allow` z `updatedInput.answers`.
   *
   * Nieobecny = odpowiedź idzie CYFRĄ z ekranu i tak zostaje dla każdej
   * sesji bez hooka. Fabryka jest też miejscem killswitcha (`RAROG_HERDR_SEND=0`): kanał
   * omija klienta herdr, więc bramka „widzę, nie ruszam" musi stać U ŹRÓDŁA, a nie na gnieździe.
   */
  hookAnswers?: HookAnswerChannel;
  /**
   * Kanał cienia (`RAROG_CONSENT_CHANNEL=shadow`, `docs/dialogs.md`, „Server in shadow mode”): przed klawiszem
   * zgody albo odmowy z telefonu plik cienia pod kluczem prośby z dowodem „dialog stoi”. Brak = tryb `off`:
   * driver nie czyta zrzutów per wywołanie i nie pisze plików cienia. Kanał nie zmienia ani klawisza, ani jego
   * kolejności — błąd albo sufit czasu kroku daje wynik `error` w dzienniku, a klawisz idzie jak przy `off`.
   */
  shadow?: ShadowConsentChannel;
  /**
   * Tryb efektywny kanału zgód (`layer1/mode.ts`, `ConsentModeSource.current().effective`), czytany przy każdym
   * kroku. Kanał cienia ({@link shadow}) działa wyłącznie przy `shadow`; przy `main` i `all` klasa
   * `permission`/`sandbox` nie dostaje cyfry na żadnej ścieżce (`consentDigitBlocked`), a karta zgody z ekranu albo
   * jsonl idzie bez przycisku zgody. Wyjątek źródła = tryb nieznany, liczony jak `main` dla cyfry i cienia (bez cyfry,
   * bez cienia), a obserwacji kanału nie ma. Brak pola = kanał cienia działa, gdy jest, i cyfra jak przy `off`.
   */
  consentMode?: () => ConsentEffectiveMode;
  /**
   * Kanał zgód (warstwa 1) przy efektywnym `main` albo `all`: obserwacja zrzutów per wywołanie sesji w rytmie
   * odczytu rejestru (co 1,5 s), z sygnałami dowodu trybu cienia (rejestr, otwarte `tool_use`, ekran) i ostatnimi
   * zamkniętymi `tool_use` (czy transkrypt poszedł dalej niż prośba). Cykl zakłada z nich karty kanału i zdejmuje
   * je sygnałem. Nie rzuca i nie czeka: wynik idzie do cyklu. Brak = bez kanału.
   */
  consentObserve?: (request: ConsentObserveRequest) => Promise<void>;
  /**
   * Status rejestru sesji silnika `engineSessionId` bez `waiting: permission` z chwilą jego odczytu `at`: cykl
   * zdejmuje od razu dowód z kanału z odczytów rejestru nie późniejszych, także gdy obserwacja z takim odczytem trwa.
   * Wołany przy każdym takim odczycie, w każdym trybie: z taktu ({@link SessionDriver.noteCliWaiting}), ze
   * szturchnięcia i z odczytu obserwacji ({@link consentRegistryRead}, przed dalszą obserwacją). Wyjątek nic nie zmienia.
   */
  consentRegistryNotWaiting?: (engineSessionId: string, at: number) => void;
  /**
   * Czy w sesji silnika czeka prośba subagenta (rekord kanału z `agentId` w `pending`, `ConsentCycle.subagentPending`).
   * Przy trybie efektywnym `all` driver obserwuje wtedy kanał co najwyżej co {@link CONSENT_SUBAGENT_OBSERVE_MS},
   * także bez `waiting: permission`, a każda obserwacja czyta rejestr od nowa ({@link consentRegistryRead}).
   * Wyjątek = nie czeka. Brak = bez tej obserwacji (rytm odczytu rejestru managera jak przy `main`).
   */
  consentSubagentPending?: (engineSessionId: string) => boolean;
  /**
   * Odczyt rejestru sesji CLI dla obserwacji kanału przy czekającej prośbie subagenta i trybie `all`
   * ({@link consentSubagentPending}): sygnał rozmowy z odczytu rozpoczętego przy wywołaniu (ten sam czytnik co szybki
   * tik managera). Wyjątek albo brak = ostatni sygnał od managera z chwilą jego nadejścia. Ten sam świeży odczyt
   * sprawdza wysyłka w trakcie tury przed wklejeniem i przed Enterem: tik managera bywa
   * starszy o 1,5 s, a rejestr pokazuje dialog najszybciej ze wszystkich sygnałów (pomiar 0a).
   * A message to a Claude pane herdr reports idle reads it too, to choose that path (`PromptQueue.registryInTurn`).
   */
  consentRegistryRead?: (engineSessionId: string) => Promise<CliWaitingSignal>;
  /** Linia `server.log` wysyłki w trakcie tury. Brak = bez linii (testy). */
  logger?: (line: string) => void;
  /** Sufit czekania na wklejony tekst w polu promptu (testy go skracają; domyślnie {@link PROMPT_FIELD_WAIT_MS}). */
  promptFieldWaitMs?: number;
  /** Odstęp odczytów pola po wklejeniu (testy go skracają; domyślnie {@link PROMPT_FIELD_POLL_MS}). */
  promptFieldPollMs?: number;
  /** Odstęp ponownej próby wiadomości czekającej na koniec dialogu (domyślnie {@link PROMPT_RETRY_MS}). */
  promptRetryMs?: number;
  /** Sufit czekania na rozstrzygnięcie poprzedniego Entera z kolejki (domyślnie {@link PROMPT_SUBMIT_SETTLE_MS}). */
  promptSubmitSettleMs?: number;
  /**
   * Czy dialog sesji silnika trzyma karta kanału zgód (`pending`, `sent`: hook czeka na plik odpowiedzi). Wtedy karta
   * zgody z ekranu albo jsonl nie idzie do managera („jedna karta na dialog”), a klawisz decyzji z ekranu (`escape`
   * odmowy, cyfra zgody) nie idzie do panelu. Wyjątek = brak karty, poza cyfrą zgody (bez zgody przy wątpliwości).
   * Wysyłka w trakcie tury liczy taką kartę jak czekającą prośbę hooka: bez wklejenia i bez Entera;
   * wyjątek liczy jak kartę.
   */
  consentCardLive?: (engineSessionId: string) => boolean;
  /**
   * Chwila przyjęcia (ms epoki) najnowszej żywej rejestracji kanału zgód sesji silnika, która nie ma jeszcze karty
   * kanału; `null` = takiej nie ma. Karta zgody bez przycisku zgody (z ekranu albo jsonl) czeka wtedy na kartę kanału,
   * najwyżej {@link HERDR_CONSENT_CARD_WAIT_MS} od tej chwili, więc dialog nie dostaje najpierw karty „tylko Odrzuć”,
   * którą karta kanału zaraz zdejmuje. Wyjątek portu = karta nie czeka. Wysyłka w trakcie tury liczy taką rejestrację
   * w tym samym sufice jak czekającą prośbę hooka; wyjątek liczy jak rejestrację.
   */
  consentCardAwaited?: (engineSessionId: string) => number | null;
  /**
   * Whether the engine session has a live channel registration without a channel card, a subagent's too and of any age
   * (`registrationWithoutCard`, `layer1/registry.ts`): the "Yes" digit of a measured consent dialog does not go
   * out then (`PromptQueue.keyHookWaits`). An exception counts as waiting; absent = only a channel card blocks it.
   */
  consentRegistrationWaits?: (engineSessionId: string) => boolean;
  /**
   * The consent channel of the engine session for the live dialog card, in one synchronous read (`consentLiveChannel`,
   * `bootstrap/consent.ts`): each channel card with its wire state, whether it carries the approve button and, in
   * `claimed`, how long ago the hook took its answer (the live card's decided dialogs count from then). Absent
   * or an exception = only {@link consentCardLive}, and a card that holds the dialog counts as one with the approve
   * button (no live card while it holds).
   */
  consentLiveChannel?: (engineSessionId: string) => LiveChannelRead;
  /**
   * What the desk release of a subagent request kept (`ConsentCycle.deskRelease`), by the per-call key of the hook dump
   * a card came from: the reason of a consent card without the approve button (`screen-unavailable.ts`). Absent or an
   * exception = no release known (`no-channel`).
   */
  consentDeskRelease?: (engineSessionId: string, key: string) => ConsentDeskRelease | null;
  /** Sources of the consent-without-hook detector (`drivers/herdr/consent-no-hook.ts`); absent = no `no hook` line. */
  consentNoHook?: ConsentNoHookSources;
  /** Sufit czekania na kartę kanału (testy skracają go; domyślnie {@link HERDR_CONSENT_CARD_WAIT_MS}). */
  consentCardWaitMs?: number;
  /** Ile czekamy na zużycie pliku odpowiedzi przez hook (testy skracają do zera). */
  hookAnswerWaitMs?: number;
  /** Odstęp sprawdzania pliku odpowiedzi (testy skracają go). */
  hookAnswerPollMs?: number;
  /**
   * Zrzut diagnostyczny odmowy („Refusal diagnostics” w `docs/dialogs.md`) — tekst ekranu i stan obu źródeł treści, na dysk.
   *
   * Nieobecny (albo wyłączony przez `RAROG_REFUSAL_DUMPS=0`) = zostaje sam wpis w dzienniku:
   * powód bez ani jednego znaku z ekranu, po którym dałoby się
   * odtworzyć, CO Rarogowi nie wyszło.
   */
  dumpRefusal?: RefusalDumper;
  scheduler?: Scheduler;
  /** Okno uzgadniania jsonl ↔ herdr (testy skracają je do milisekund). */
  pendingDebounceMs?: number;
  /** Odstęp przed JEDYNYM ponownym odczytem ekranu. */
  pendingRetryMs?: number;
  /** Termin ważności zrzutu ekranu stojącego dialogu (testy skracają do zera). */
  screenCacheMs?: number;
  /** Odstęp ponownej oceny STOJĄCEGO dialogu (testy skracają go). */
  blockedPollMs?: number;
  /** Odstęp między próbami odczytu dialogu potwierdzenia `/model` (testy skracają go). */
  modelConfirmPollMs?: number;
  /** Pauza `shift+tab` → odczyt stopki w pętli zmiany trybu (testy skracają ją). */
  modeCycleSettleMs?: number;
  /** Odstęp „stalled → decyzja o ponowieniu" (testy skracają go). */
  stallSettleMs?: number;
  /** Pauza po parze `esc esc` czyszczącej composer (testy skracają ją). */
  escSettleMs?: number;
  /** Watchdog tury po wysyłce (testy skracają go). */
  turnWatchdogMs?: number;
  /** Life of the echo of a command sent inside a turn (`IN_TURN_COMMAND_ECHO_MS`; tests shorten it). */
  inTurnCommandEchoMs?: number;
  /** Opóźnienia sondy stanu po przerwaniu (testy skracają je albo dają `[]`). */
  interruptProbeDelaysMs?: readonly number[];
  /** Odstępy ponownej oceny po cyfrze w dialog z ekranu (testy skracają je). */
  screenAnswerRearmDelaysMs?: readonly number[];
  /** Termin osłony po własnej decyzji (`DECIDED_SHIELD_MS`; testy go skracają). */
  decidedShieldMs?: number;
  /**
   * Pauza cyfra → odczyt weryfikujący w formularzu z preview, a w dialogu zaufania bez cyfr `down` → odczyt przed
   * `enter`. Testy skracają ją do zera.
   */
  formSubmitConfirmDelayMs?: number;
  /** Katalog domowy do rozwinięcia `~` w folderze dialogu zaufania; domyślnie `os.homedir()`. */
  homeDir?: string;
  /** Ile wpis `degrade` czeka na wiersze panelu (`HERDR_PANE_ROWS_WAIT_MS`; testy go skracają). */
  paneRowsWaitMs?: number;
  /** Ponowienia wejścia w rezerwę formularza (testy skracają je albo dają `[]`). */
  formFallbackRetryDelaysMs?: readonly number[];
}
