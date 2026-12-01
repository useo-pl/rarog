/**
 * Mock-driver w izolacji: wstrzykiwany zegar, determinizm, sprzątanie timerów.
 *
 * Tu zegar jest RĘCZNY (nie fake timery vitest) — to dowód, że driver nie sięga po globalny
 * `setTimeout` na skróty i da się go przewijać z dowolnego harnessa.
 */
import { EXIT_PLAN_MODE_TOOL } from '@rarog/shared';
import type { Block, Question } from '@rarog/shared';
import { describe, expect, it } from 'vitest';
import { APPLIED, STALE } from '../src/drivers/types.ts';
import type { DriverEvent } from '../src/drivers/types.ts';
import type { Scheduler, TimerHandle } from '../src/drivers/runtime.ts';
import {
  DEFAULT_MOCK_MODEL, DEMO_CONTEXT_LIMIT, DEMO_CONTEXT_STEP, MockDriver, REPLY_DELAY_MS, STEP_MS,
  DEMO_DIFF_FILES, chunkText, createMockDriverFactory, demoAheadBehind, demoFileDetails, demoFileKinds,
  demoGitStatus,
} from '../src/drivers/mock-driver.ts';
import type { MockScenario, MockSceneEvent, MockScript } from '../src/drivers/mock-driver.ts';
import { demoContentEn } from '../src/demo/content/en.ts';
import { demoContentPl } from '../src/demo/content/pl.ts';

/** 1×1 px png — treść nieistotna, liczy się poprawny data URL. */
const PNG = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==';

/** Zegar sterowany z testu: `tick(ms)` odpala wszystko, co miało wystrzelić do tego czasu. */
class ManualScheduler implements Scheduler {
  #now = 0;
  #next = 1;
  readonly #timers = new Map<number, { at: number; fn: () => void }>();

  setTimeout(fn: () => void, ms: number): TimerHandle {
    const id = this.#next++;
    this.#timers.set(id, { at: this.#now + ms, fn });
    return id;
  }

  clearTimeout(handle: TimerHandle): void {
    this.#timers.delete(handle as number);
  }

  now(): number {
    return this.#now;
  }

  get pending(): number {
    return this.#timers.size;
  }

  tick(ms: number): void {
    const target = this.#now + ms;
    for (;;) {
      const due = [...this.#timers.entries()]
        .filter(([, timer]) => timer.at <= target)
        .sort((a, b) => a[1].at - b[1].at || a[0] - b[0]);
      if (due.length === 0) break;
      for (const [id, timer] of due) {
        this.#timers.delete(id);
        this.#now = timer.at;
        timer.fn();
      }
    }
    this.#now = target;
  }
}

/** Zbiera eventy z drivera bez blokowania testu. */
function collect(driver: { events: AsyncIterable<DriverEvent> }): DriverEvent[] {
  const out: DriverEvent[] = [];
  void (async () => {
    for await (const event of driver.events) out.push(event);
  })();
  return out;
}

/**
 * Oddaje sterowanie pętli zdarzeń, żeby konsument `for await` zdążył odebrać WSZYSTKO,
 * co driver wrzucił do kolejki (jeden `queueMicrotask` by nie wystarczył — konsument
 * potrzebuje kilku tur mikrozadań na event).
 */
const flush = (): Promise<void> => new Promise((resolve) => { setImmediate(resolve); });

describe('chunkText', () => {
  it('dzieli tekst na fragmenty i zachowuje treść', () => {
    const text = 'jeden dwa trzy cztery pięć sześć siedem';
    expect(chunkText(text, 3).join('')).toBe(text);
    expect(chunkText(text, 3)).toHaveLength(3);
  });

  it('pusty tekst daje jeden pusty fragment', () => {
    expect(chunkText('')).toEqual(['']);
  });
});

describe('MockDriver — wstrzykiwany zegar', () => {
  it('nic nie emituje bez tyknięcia zegara', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl, cwd: '/x', scenario: { kind: 'idle' }, scheduler });
    const events = collect(driver);

    await flush();
    expect(events).toHaveLength(0);

    scheduler.tick(0);
    await flush();
    expect(events[0])
      .toEqual({ type: 'init', engineSessionId: 'mock-engine-session', model: DEFAULT_MOCK_MODEL });
    driver.dispose();
  });

  it('tura interaktywna: delty → wiadomość → tool-call → git-status → result', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl,
      cwd: '/x', scenario: { kind: 'interactive', prompt: 'zrób coś' }, scheduler,
    });
    const events = collect(driver);

    scheduler.tick(REPLY_DELAY_MS - 1);
    await flush();
    expect(events.some((e) => e.type === 'delta')).toBe(false);

    scheduler.tick(10_000);
    await flush();

    const types = events.map((e) => e.type);
    expect(types[0]).toBe('init');
    expect(types).toContain('delta');
    expect(types).toContain('message');
    expect(types).toContain('git-status');
    // Tura kończy się parą `result` → `usage` (tak samo jak w realnym silniku).
    expect(types.slice(-2)).toEqual(['result', 'usage']);

    const git = events.find((e) => e.type === 'git-status');
    expect(git).toMatchObject({
      branch: 'main', dirtyCount: 1, fileKinds: demoFileKinds(1), fileDetails: demoFileDetails(1),
    });
    driver.dispose();
  });

  /*
   * Demo ma ĆWICZYĆ kanał aktywności — inaczej ścieżka driver → manager →
   * SSE → wiersz nie ma jak się zepsuć głośno. Kolejność jest ta sama co w realnym silniku:
   * myślenie PRZED pierwszym tekstem, nazwa narzędzia PRZED domkniętą wiadomością z tool-callem,
   * `idle` PRZED `result`.
   */
  it('demo emituje aktywność: myślenie przed tekstem, narzędzie przed tool-callem', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl,
      cwd: '/x', scenario: { kind: 'interactive', prompt: 'zrób coś' }, scheduler,
    });
    const events = collect(driver);

    scheduler.tick(10_000);
    await flush();

    const types = events.map((e) => e.type);
    const thinking = events.findIndex((e) => e.type === 'activity' && e.kind === 'thinking');
    const tool = events.findIndex((e) => e.type === 'activity' && e.kind === 'tool');
    expect(thinking).toBeGreaterThanOrEqual(0);
    expect(thinking).toBeLessThan(types.indexOf('delta'));
    expect(tool).toBeGreaterThan(thinking);
    // Wskaźnik gaśnie ZANIM tura zostanie domknięta.
    const idle = events.findIndex((e) => e.type === 'activity' && e.kind === 'idle');
    expect(idle).toBeGreaterThan(tool);
    expect(idle).toBeLessThan(types.indexOf('result'));
    driver.dispose();
  });

  it('usage rośnie po każdej turze i nie przekracza limitu demo', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl,
      cwd: '/x', scenario: { kind: 'interactive', prompt: 'start' }, scheduler,
    });
    const events = collect(driver);

    for (let turn = 0; turn < 3; turn += 1) {
      scheduler.tick(10_000);
      await flush();
      driver.send('dalej');
    }
    scheduler.tick(10_000);
    await flush();

    const usage = events.filter((e) => e.type === 'usage');
    expect(usage.length).toBeGreaterThanOrEqual(3);
    // Demo jest jedynym miejscem, w którym limit okna jest ZNANY: mock sam go wymyślił.
    for (const event of usage) {
      expect(event.context.kind).toBe('known');
      expect(event.context.kind === 'known' && event.context.limit).toBe(DEMO_CONTEXT_LIMIT);
    }

    const tokens = usage.map((e) => e.context.tokens);
    expect(tokens[0]).toBe(DEMO_CONTEXT_STEP);
    for (let i = 1; i < tokens.length; i += 1) {
      expect(tokens[i]!).toBeGreaterThan(tokens[i - 1]!);
      expect(tokens[i]!).toBeLessThanOrEqual(DEMO_CONTEXT_LIMIT);
    }
    driver.dispose();
  });

  it('pusta sesja (start bez promptu): tylko init, żadnej tury', async () => {
    const scheduler = new ManualScheduler();
    const factory = createMockDriverFactory({ content: demoContentPl, scheduler });
    const driver = factory.startScenario({ kind: 'idle' }, { cwd: '/x' });
    const events = collect(driver);

    scheduler.tick(10_000);
    await flush();
    expect(events.map((e) => e.type)).toEqual(['init']);

    // Dopiero pierwsza wiadomość użytkownika uruchamia turę.
    driver.send('teraz zaczynamy');
    scheduler.tick(10_000);
    await flush();
    expect(events.some((e) => e.type === 'result')).toBe(true);
    driver.dispose();
  });

  it('dirtyCount rośnie 1 → 3 i nie idzie wyżej', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl,
      cwd: '/x', scenario: { kind: 'interactive', prompt: 'start' }, scheduler,
    });
    const events = collect(driver);

    for (let turn = 0; turn < 5; turn += 1) {
      scheduler.tick(10_000);
      await flush();
      driver.send('dalej');
    }
    scheduler.tick(10_000);
    await flush();

    const counts = events.filter((e) => e.type === 'git-status').map((e) => e.dirtyCount);
    expect(counts.slice(0, 3)).toEqual([1, 2, 3]);
    expect(Math.max(...counts)).toBe(3);
  });

  it('scenariusz streaming domyka wiadomość co ~15 s', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl, cwd: '/x', scenario: { kind: 'streaming' }, scheduler });
    const events = collect(driver);

    scheduler.tick(16_000);
    await flush();

    expect(events.filter((e) => e.type === 'delta').length).toBeGreaterThan(10);
    expect(events.filter((e) => e.type === 'message')).toHaveLength(1);
    driver.dispose();
  });

  it('jest deterministyczny: dwa drivery z tym samym ziarnem dają ten sam ciąg', async () => {
    const run = async (): Promise<DriverEvent[]> => {
      const scheduler = new ManualScheduler();
      const driver = new MockDriver({ content: demoContentPl,
        cwd: '/x', scenario: { kind: 'streaming' }, scheduler, seed: 42,
      });
      const events = collect(driver);
      scheduler.tick(20_000);
      await flush();
      driver.dispose();
      return events;
    };

    expect(JSON.stringify(await run())).toBe(JSON.stringify(await run()));
  });

  it('interrupt kasuje zaplanowane kroki, dispose domyka strumień', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl,
      cwd: '/x', scenario: { kind: 'interactive', prompt: 'zrób coś' }, scheduler,
    });
    const events = collect(driver);

    scheduler.tick(0);
    await flush();
    driver.interrupt();
    expect(scheduler.pending).toBe(0);

    scheduler.tick(10_000);
    await flush();
    expect(events).toHaveLength(1);

    driver.dispose();
    driver.dispose(); // idempotentne
  });

  it('obrazki z send() wracają jako bloki image w wiadomości asystenta', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl, cwd: '/x', scenario: { kind: 'idle' }, scheduler });
    const events = collect(driver);

    scheduler.tick(0);
    await flush();
    driver.send('co tu jest nie tak?', [PNG, PNG]);
    scheduler.tick(10_000);
    await flush();

    const echo = events.find((e) => e.type === 'message'
      && e.blocks.some((b) => b.type === 'image'));
    expect(echo).toBeDefined();
    if (echo?.type !== 'message') throw new Error('brak echa obrazków');
    expect(echo.blocks[0]).toMatchObject({ type: 'text' });
    expect(echo.blocks.slice(1)).toEqual([
      { type: 'image', dataUrl: PNG, alt: 'Załącznik 1' },
      { type: 'image', dataUrl: PNG, alt: 'Załącznik 2' },
    ]);

    // Echo idzie PRZED odpowiedzią — inaczej miniatury wpadałyby w środek strumienia delt.
    const indexEcho = events.indexOf(echo);
    const indexDelta = events.findIndex((e) => e.type === 'delta');
    expect(indexDelta).toBeGreaterThan(indexEcho);
  });

  it('send() bez obrazków nie emituje żadnego bloku image', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl, cwd: '/x', scenario: { kind: 'idle' }, scheduler });
    const events = collect(driver);

    scheduler.tick(0);
    await flush();
    driver.send('bez załączników', []);
    scheduler.tick(10_000);
    await flush();

    expect(events.some((e) => e.type === 'message'
      && e.blocks.some((b) => b.type === 'image'))).toBe(false);
  });

  it('git-status niesie ahead/behind wg tabeli demo (willow 2/0, rarog 0/1)', async () => {
    const gitFor = async (cwd: string): Promise<DriverEvent | undefined> => {
      const scheduler = new ManualScheduler();
      const driver = new MockDriver({ content: demoContentPl,
        cwd, scenario: { kind: 'interactive', prompt: 'zrób coś' }, scheduler,
      });
      const events = collect(driver);
      scheduler.tick(10_000);
      await flush();
      driver.dispose();
      return events.find((e) => e.type === 'git-status');
    };

    expect(await gitFor('/Users/demo/Projects/willow'))
      .toMatchObject({ branch: 'main', ahead: 2, behind: 0 });
    expect(await gitFor('/Users/demo/Projects/rarog'))
      .toMatchObject({ branch: 'main', ahead: 0, behind: 1 });

    // Projekt spoza tabeli = gałąź bez upstreamu: żadnych ahead/behind w evencie.
    const inny = await gitFor('/Users/demo/Projects/pipe-link');
    expect(inny).toBeDefined();
    expect(inny && 'ahead' in inny).toBe(false);
  });

  it('demoAheadBehind ignoruje końcowy ukośnik i nieznane projekty', () => {
    expect(demoAheadBehind('/Users/demo/Projects/willow/', demoContentPl)).toEqual({ ahead: 2, behind: 0 });
    expect(demoAheadBehind('/Users/demo/Projects/nieznany', demoContentPl)).toBeUndefined();
  });

  /*
   * Demo musi trzymać ten sam niezmiennik co parser (suma trójki = dirtyCount), inaczej
   * ekran demo pokazywałby układ segmentów, który w produkcji nie ma prawa powstać.
   */
  it('demoFileKinds sumuje się do liczby brudnych plików i rośnie po segmencie', () => {
    for (const dirty of [0, 1, 2, 3]) {
      const kinds = demoFileKinds(dirty);
      expect(kinds.added + kinds.modified + kinds.deleted).toBe(dirty);
    }
    expect(demoFileKinds(1)).toEqual({ added: 0, modified: 1, deleted: 0 });
    expect(demoFileKinds(3)).toEqual({ added: 1, modified: 1, deleted: 1 });
  });

  /*
   * Panel „zmiany w katalogu" rysuje `fileDetails`, a „Pokaż diff" — `demoDiff`. W demo oba
   * biorą się z JEDNEJ tabeli, więc rodzaj, liczniki i kolejność muszą się zgadzać co do pliku.
   */
  it('git-status demo: pliki, trójka i szczegóły z tej samej tabeli co `demoDiff`', () => {
    const event = demoGitStatus('/Users/demo/Projects/willow', 3);
    expect(event.files).toEqual(DEMO_DIFF_FILES.map((file) => file.path));
    expect(event.fileDetails).toEqual([
      { path: 'src/notes.ts', kind: 'modified', linesAdded: 2, linesDeleted: 2 },
      { path: 'src/notes.test.ts', kind: 'added', linesAdded: 9, linesDeleted: 0 },
      { path: 'src/notes-legacy.ts', kind: 'deleted', linesAdded: 0, linesDeleted: 4 },
    ]);
    expect(event.fileKinds).toEqual(demoFileKinds(3));
    expect(event).toMatchObject({ dirtyCount: 3, ahead: 2, behind: 0 });
    expect(demoGitStatus('/Users/demo/Projects/inny', 1)).not.toHaveProperty('ahead');
    expect(demoFileDetails(2).map((d) => d.path)).toEqual(['src/notes.ts', 'src/notes.test.ts']);
  });

  it('decyzja o nieznanym reqId jest bezpiecznym no-opem', async () => {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentPl, cwd: '/x', scenario: { kind: 'idle' }, scheduler });
    const events = collect(driver);

    driver.respondPermission('nie-ma-takiego', 'allow');
    driver.answerQuestion('nie-ma-takiego', [['A']]);
    scheduler.tick(1_000);
    await flush();

    expect(events).toHaveLength(1); // tylko init
    driver.dispose();
  });
});

describe('createMockDriverFactory', () => {
  it('każdy driver dostaje własny engineSessionId', async () => {
    const scheduler = new ManualScheduler();
    const factory = createMockDriverFactory({ content: demoContentPl, scheduler });
    const first = factory.startScenario({ kind: 'interactive', prompt: 'a' }, { cwd: '/x' });
    const second = factory.startScenario({ kind: 'interactive', prompt: 'b' }, { cwd: '/y' });
    const events = [collect(first), collect(second)];

    scheduler.tick(0);
    await flush();

    expect(events[0]?.[0])
      .toEqual({ type: 'init', engineSessionId: 'mock-engine-1', model: DEFAULT_MOCK_MODEL });
    expect(events[1]?.[0])
      .toEqual({ type: 'init', engineSessionId: 'mock-engine-2', model: DEFAULT_MOCK_MODEL });
    first.dispose();
    second.dispose();
  });

  it('startScenario buduje driver seeda z gotową kartą zgody', async () => {
    const scheduler = new ManualScheduler();
    const factory = createMockDriverFactory({ content: demoContentPl, scheduler });
    const driver = factory.startScenario({ kind: 'awaiting-permission', reqId: 'p1' }, { cwd: '/x' });
    const events = collect(driver);

    // Decyzja jeszcze przed pierwszym tyknięciem zegara — driver musi ją przyjąć.
    driver.respondPermission('p1', 'allow');
    scheduler.tick(10_000);
    await flush();

    expect(events.some((e) => e.type === 'message')).toBe(true);
    expect(events.map((e) => e.type).slice(-2)).toEqual(['result', 'usage']);
    driver.dispose();
  });
});

describe('mock driver: scene events of a scenario', () => {
  it('right after `init`, in order, as copies', async () => {
    const scene: MockSceneEvent[] = [
      { type: 'agent-state', state: 'blocked', mode: 'plan' },
      { type: 'artifacts', artifacts: [{ url: 'https://claude.ai/artifact/Abc1', title: 'A', publishedAt: 'x' }] },
    ];
    const driver = new MockDriver({
      cwd: '/Users/demo/Projects/journal', scenario: { kind: 'idle', scene }, content: demoContentEn,
    });
    const events: DriverEvent[] = [];
    for await (const event of driver.events) {
      events.push(event);
      if (events.length === 3) break;
    }
    driver.dispose();
    expect(events.map((event) => event.type)).toEqual(['init', 'agent-state', 'artifacts']);
    expect(events.slice(1)).toEqual(scene);
    expect(events[2]).not.toBe(scene[1]);
  });

  it('a `permission-request` of the scene is a pending approval of the driver: answered once, then stale', async () => {
    const request: MockSceneEvent = {
      type: 'permission-request', reqId: 'scene-plan', toolName: EXIT_PLAN_MODE_TOOL, input: { plan: 'P' },
      displayText: 'P', alwaysLabel: 'Yes, and use auto mode',
    };
    const driver = new MockDriver({
      cwd: '/Users/demo/Projects/journal', scenario: { kind: 'idle', scene: [request] }, content: demoContentEn,
    });
    const events: DriverEvent[] = [];
    for await (const event of driver.events) {
      events.push(event);
      if (events.length === 2) break;
    }
    expect(events[1]).toEqual(request);
    expect(await driver.respondPermission('scene-plan', 'allow-always')).toEqual(APPLIED);
    expect(await driver.respondPermission('scene-plan', 'allow-always')).toEqual(STALE);
    driver.dispose();
  });
});

describe('mock driver: the script of a scenario', () => {
  const CWD = '/Users/demo/Projects/csv-import';
  const text = (value: string): Block[] => [{ type: 'text', text: value }];
  const bash = (command: string): Block[] => [{ type: 'tool-call', toolName: 'Bash', summary: command, detail: command }];
  const question: Question = {
    question: 'Which separator?', header: 'Separator', multiSelect: false,
    options: [{ label: 'Comma', description: '' }, { label: 'Semicolon', description: '' }],
  };
  const git: Extract<DriverEvent, { type: 'git-status' }> = {
    type: 'git-status', branch: 'main', dirtyCount: 1, files: ['src/parse.ts'],
    fileKinds: { added: 0, modified: 1, deleted: 0 },
    fileDetails: [{ path: 'src/parse.ts', kind: 'modified', linesAdded: 3, linesDeleted: 1 }],
  };
  /** Working at start, then a question, a permission, a result with a git row, and one more result. */
  const script: MockScript = {
    startAtInit: true,
    turns: [
      { messages: [text('Reading the export.'), bash('head -3 export.csv')], end: { kind: 'working' } },
      { messages: [text('One question first:')], end: { kind: 'question', questions: [question], channel: 'keys' } },
      {
        messages: [text('Both separators then.')],
        end: { kind: 'permission', toolName: 'Bash', input: { command: 'npm test' }, displayText: 'npm test' },
      },
      { messages: [bash('npm test'), text('All tests pass.')], gitStatus: git, end: { kind: 'result', summary: 'S1' } },
      { messages: [text('Broken rows are skipped now.')], end: { kind: 'result', summary: 'S2' } },
    ],
  };

  const texts = (events: readonly DriverEvent[]): string[] => events.flatMap((event) => (event.type === 'message'
    ? event.blocks.flatMap((block) => (block.type === 'text' ? [block.text.text] : [])) : []));
  const sharedReply = (events: readonly DriverEvent[]): boolean => texts(events)
    .some((value) => demoContentEn.driver.replies.includes(value) || value === demoContentEn.driver.imagesEcho(1));

  function start(scenario: MockScenario): { driver: MockDriver; events: DriverEvent[]; scheduler: ManualScheduler } {
    const scheduler = new ManualScheduler();
    const driver = new MockDriver({ content: demoContentEn, cwd: CWD, scenario, scheduler });
    return { driver, events: collect(driver), scheduler };
  }

  it('each trigger runs the next turn: the start, `advance()`, the answer, the approval and a prompt', async () => {
    const { driver, events, scheduler } = start({ kind: 'idle', script });
    scheduler.tick(10_000);
    await flush();
    expect(texts(events)).toEqual(['Reading the export.']);
    expect(events.at(-1)).toEqual({ type: 'activity', kind: 'thinking' });
    expect(events.some((event) => event.type === 'result')).toBe(false);

    expect(driver.advance()).toBe(true);
    scheduler.tick(10_000);
    await flush();
    const asked = events.at(-1);
    if (asked?.type !== 'question-request') throw new Error('no question card');
    expect(asked).toMatchObject({ questions: [question], channel: 'keys' });

    expect(await driver.answerQuestion(asked.reqId, [['Semicolon']])).toEqual(APPLIED);
    scheduler.tick(10_000);
    await flush();
    const approval = events.at(-1);
    if (approval?.type !== 'permission-request') throw new Error('no approval card');
    expect(approval).toMatchObject({ toolName: 'Bash', input: { command: 'npm test' }, displayText: 'npm test' });

    expect(await driver.respondPermission(approval.reqId, 'allow')).toEqual(APPLIED);
    scheduler.tick(10_000);
    await flush();
    expect(events.filter((event) => event.type === 'git-status')).toEqual([git]);
    expect(events.find((event) => event.type === 'result')).toEqual({ type: 'result', subtype: 'success', summary: 'S1' });

    // The words of the shared triggers ("question", "limit") and an image change nothing: the script answers.
    driver.send('Also the limit question from this screenshot', [PNG]);
    scheduler.tick(10_000);
    await flush();
    expect(texts(events)).toEqual([
      'Reading the export.', 'One question first:', 'Both separators then.', 'All tests pass.',
      'Broken rows are skipped now.',
    ]);
    expect(events.filter((event) => event.type === 'result').map((event) => event.type === 'result' && event.summary))
      .toEqual(['S1', 'S2']);
    expect(events.some((event) => event.type === 'limit-reached')).toBe(false);
    expect(events.filter((event) => event.type === 'question-request')).toHaveLength(1);
    expect(events.some((event) => event.type === 'message' && event.blocks.some((block) => block.type === 'image')))
      .toBe(false);
    expect(sharedReply(events)).toBe(false);
    driver.dispose();
  });

  it('a turn streams its text as deltas, names its tool before the call and waits `delayMs`', async () => {
    const { driver, events, scheduler } = start({
      kind: 'idle', script: { turns: [{ delayMs: 100, messages: [text('one two'), bash('ls')], end: { kind: 'result', summary: 'S' } }] },
    });
    scheduler.tick(0);
    await flush();
    driver.send('go');
    scheduler.tick(99);
    await flush();
    expect(events.some((event) => event.type === 'delta')).toBe(false);
    scheduler.tick(10_000);
    await flush();
    const types = events.map((event) => (event.type === 'activity' ? `activity:${event.kind}` : event.type));
    expect(types).toEqual([
      'init', 'activity:thinking', 'delta', 'message', 'activity:tool', 'message', 'activity:idle', 'result', 'usage',
    ]);
    driver.dispose();
  });

  it('`advance()` refuses without a script, while a turn runs or a card waits, and past the last turn', async () => {
    const plain = start({ kind: 'idle' });
    plain.scheduler.tick(0);
    expect(plain.driver.advance()).toBe(false);
    plain.driver.dispose();

    const { driver, scheduler } = start({ kind: 'idle', script: { turns: script.turns.slice(1, 2) } });
    scheduler.tick(0);
    expect(driver.advance()).toBe(true);
    // The turn still runs.
    expect(driver.advance()).toBe(false);
    scheduler.tick(10_000);
    await flush();
    // The question waits, and the script has no turn left.
    expect(driver.advance()).toBe(false);
    driver.dispose();
  });

  it('past the last turn a prompt runs the last turn again, not a shared reply', async () => {
    const { driver, events, scheduler } = start({ kind: 'idle', script: { turns: script.turns.slice(4) } });
    scheduler.tick(0);
    driver.send('first');
    scheduler.tick(10_000);
    driver.send('second');
    scheduler.tick(10_000);
    await flush();
    expect(texts(events)).toEqual(['Broken rows are skipped now.', 'Broken rows are skipped now.']);
    expect(sharedReply(events)).toBe(false);
    driver.dispose();
  });

  it('a seed card: the approval runs the first turn, a denial keeps the shared denial and the turn', async () => {
    const turns = script.turns.slice(4);
    const allowed = start({ kind: 'awaiting-permission', reqId: 'p1', script: { turns } });
    expect(await allowed.driver.respondPermission('p1', 'allow')).toEqual(APPLIED);
    allowed.scheduler.tick(10_000);
    await flush();
    expect(texts(allowed.events)).toEqual(['Broken rows are skipped now.']);
    allowed.driver.dispose();

    const denied = start({ kind: 'awaiting-permission', reqId: 'p1', script: { turns } });
    expect(await denied.driver.respondPermission('p1', 'deny')).toEqual(APPLIED);
    denied.scheduler.tick(10_000);
    denied.driver.send('try again');
    denied.scheduler.tick(10_000);
    await flush();
    expect(texts(denied.events)).toEqual([demoContentEn.driver.deniedReply, 'Broken rows are skipped now.']);
    denied.driver.dispose();
  });

  /** Texts of the streamed messages whose deltas do not add up to the message: deltas of two turns mixed. */
  const brokenStreams = (events: readonly DriverEvent[]): string[] => {
    const broken: string[] = [];
    let streamed = '';
    for (const event of events) {
      if (event.type === 'delta') streamed += event.text;
      if (event.type !== 'message') continue;
      const [only] = event.blocks;
      if (streamed !== '' && (event.blocks.length !== 1 || only?.type !== 'text' || only.text.text !== streamed)) {
        broken.push(streamed);
      }
      streamed = '';
    }
    return broken;
  };
  const count = (events: readonly DriverEvent[], type: DriverEvent['type']): number => events
    .filter((event) => event.type === type).length;
  const summaries = (events: readonly DriverEvent[]): string[] => events
    .flatMap((event) => (event.type === 'result' ? [event.summary ?? ''] : []));

  it('a prompt while a turn runs waits for the end of the turns its cards run, then takes the next turn',
    async () => {
      const { driver, events, scheduler } = start({ kind: 'idle', script });
      scheduler.tick(10_000);
      await flush();
      expect(driver.advance()).toBe(true);
      scheduler.tick(REPLY_DELAY_MS + 100);
      driver.send('Also handle broken rows');
      scheduler.tick(10_000);
      await flush();
      // The question waits alone: the prompt took neither the approval turn nor its card.
      expect(count(events, 'question-request')).toBe(1);
      expect(count(events, 'permission-request')).toBe(0);
      expect(texts(events)).toEqual(['Reading the export.', 'One question first:']);
      // The demo control refuses while the card waits; the waiting prompt does not count as a turn.
      expect(driver.advance()).toBe(false);

      const asked = events.find((event) => event.type === 'question-request');
      if (asked?.type !== 'question-request') throw new Error('no question card');
      await driver.answerQuestion(asked.reqId, [['Comma']]);
      scheduler.tick(10_000);
      await flush();
      // The answer runs the approval turn; the prompt still waits behind the approval card.
      expect(count(events, 'permission-request')).toBe(1);
      expect(count(events, 'result')).toBe(0);

      const approval = events.find((event) => event.type === 'permission-request');
      if (approval?.type !== 'permission-request') throw new Error('no approval card');
      await driver.respondPermission(approval.reqId, 'allow');
      scheduler.tick(10_000);
      await flush();
      expect(texts(events)).toEqual([
        'Reading the export.', 'One question first:', 'Both separators then.', 'All tests pass.',
        'Broken rows are skipped now.',
      ]);
      expect(summaries(events)).toEqual(['S1', 'S2']);
      expect(brokenStreams(events)).toEqual([]);
      driver.dispose();
    });

  it('two quick prompts: the second waits, deltas stay in order, no early approval card', async () => {
    const { driver, events, scheduler } = start({ kind: 'idle', script: { turns: script.turns.slice(1) } });
    scheduler.tick(0);
    driver.send('first');
    driver.send('second');
    scheduler.tick(10_000);
    await flush();
    expect(count(events, 'question-request')).toBe(1);
    expect(count(events, 'permission-request')).toBe(0);
    expect(brokenStreams(events)).toEqual([]);

    const asked = events.find((event) => event.type === 'question-request');
    if (asked?.type !== 'question-request') throw new Error('no question card');
    await driver.answerQuestion(asked.reqId, [['Comma']]);
    scheduler.tick(10_000);
    await flush();
    const approval = events.find((event) => event.type === 'permission-request');
    if (approval?.type !== 'permission-request') throw new Error('no approval card');
    await driver.respondPermission(approval.reqId, 'allow');
    scheduler.tick(10_000);
    await flush();
    expect(texts(events)).toEqual([
      'One question first:', 'Both separators then.', 'All tests pass.', 'Broken rows are skipped now.',
    ]);
    expect(summaries(events)).toEqual(['S1', 'S2']);
    expect(brokenStreams(events)).toEqual([]);
    driver.dispose();
  });

  it('a prompt that waits at a card runs after the shared denial of that card', async () => {
    const { driver, events, scheduler } = start({ kind: 'idle', script: { turns: script.turns.slice(2) } });
    scheduler.tick(0);
    driver.send('first');
    scheduler.tick(10_000);
    await flush();
    const approval = events.find((event) => event.type === 'permission-request');
    if (approval?.type !== 'permission-request') throw new Error('no approval card');
    driver.send('second');
    await driver.respondPermission(approval.reqId, 'deny');
    // A prompt during the denial note waits for its end too.
    scheduler.tick(STEP_MS);
    driver.send('third');
    scheduler.tick(10_000);
    await flush();
    expect(texts(events)).toEqual([
      'Both separators then.', demoContentEn.driver.deniedReply, 'All tests pass.', 'Broken rows are skipped now.',
    ]);
    expect(summaries(events)).toEqual([demoContentEn.driver.deniedSummary, 'S1', 'S2']);
    expect(brokenStreams(events)).toEqual([]);
    driver.dispose();
  });

  /** Event types from the first `result` on, `agent-state` with its state. */
  const afterFirstResult = (events: readonly DriverEvent[]): string[] => events
    .slice(events.findIndex((event) => event.type === 'result'))
    .map((event) => (event.type === 'agent-state' ? `agent-state:${event.state}` : event.type));

  it('a waiting prompt after a `result` or a denial reopens the turn (`agent-state` working) before its activity',
    async () => {
      // After the result of the running turn.
      const done = start({ kind: 'idle', script: { turns: script.turns.slice(3) } });
      done.scheduler.tick(0);
      done.driver.send('first');
      done.driver.send('second');
      done.scheduler.tick(10_000);
      await flush();
      expect(summaries(done.events)).toEqual(['S1', 'S2']);
      expect(afterFirstResult(done.events).slice(0, 4)).toEqual(['result', 'usage', 'agent-state:working', 'activity']);
      // One reopening per waiting prompt, never for a turn its prompt starts itself.
      expect(done.events.filter((event) => event.type === 'agent-state')).toHaveLength(1);
      done.driver.dispose();

      // After the shared denial of a scripted card.
      const denied = start({ kind: 'idle', script: { turns: script.turns.slice(2) } });
      denied.scheduler.tick(0);
      denied.driver.send('first');
      denied.scheduler.tick(10_000);
      await flush();
      const approval = denied.events.find((event) => event.type === 'permission-request');
      if (approval?.type !== 'permission-request') throw new Error('no approval card');
      denied.driver.send('second');
      await denied.driver.respondPermission(approval.reqId, 'deny');
      denied.scheduler.tick(10_000);
      await flush();
      expect(summaries(denied.events)).toEqual([demoContentEn.driver.deniedSummary, 'S1']);
      expect(afterFirstResult(denied.events).slice(0, 4))
        .toEqual(['result', 'usage', 'agent-state:working', 'activity']);
      denied.driver.dispose();
    });

  it('`interrupt()` drops the waiting prompts', async () => {
    const { driver, events, scheduler } = start({ kind: 'idle', script: { turns: script.turns.slice(3) } });
    scheduler.tick(0);
    driver.send('first');
    driver.send('second');
    await driver.interrupt();
    scheduler.tick(10_000);
    driver.send('third');
    scheduler.tick(10_000);
    await flush();
    expect(summaries(events)).toEqual(['S2']);
    driver.dispose();
  });
});
