/**
 * Engine registry of herdr agents: the only place that knows the agent kinds herdr reports (`agent` of an
 * `agent.list` record), which of them Rarog admits, which are state-only and how their pane title becomes a card
 * title, and which sentence refuses each action on a state-only card. It does not read the socket and keeps no state;
 * the input filter in `client.ts` and every gate on an entry, card or session ask it instead of comparing kind
 * literals themselves.
 */
import { basename } from 'node:path';
import { type ServerSentence, say } from '@rarog/shared/sentences';

/**
 * Engine of a pane as Rarog knows it.
 *
 * `claude` is the full integration (transcript, sending, permissions). `codex` and `agy` are STATE-ONLY entries:
 * a sidebar row, push, "Show in herdr", with no content, no sending and no screen reads; {@link engineOfAgent}
 * decides which of them enter. The distinction must be a FIELD, not a guess from other fields, because it decides
 * scope (`scopeOf`), the mode read and whether the session ID may be indexed as the writer of a jsonl file.
 */
export type HerdrEngine = 'claude' | 'codex' | 'agy';

/** An engine Rarog shows by state alone: no content, no sending, no screen reads. */
export type StateOnlyEngine = Exclude<HerdrEngine, 'claude'>;

/** Configuration flags that admit a state-only engine; each is an explicit opt-in. */
export interface EngineFlags {
  /** `RAROG_CODEX_STATUS`: Codex panes enter Rarog as state-only entries. */
  readonly codexStatus: boolean;
  /** `RAROG_AGY_STATUS`: Antigravity CLI (`agy`) panes enter Rarog as state-only entries. */
  readonly agyStatus: boolean;
}

/**
 * Whether an engine is state-only. The rule is "not Claude", so a new engine gets the state-only gates without
 * touching them. `undefined` is Claude: a session or summary without an `engine` field.
 */
export function isStateOnlyEngine(engine: HerdrEngine | undefined): engine is StateOnlyEngine {
  return engine !== undefined && engine !== 'claude';
}

/** The refusals of the actions a state-only card does not give, each naming the engine's own product. */
export interface StateOnlyRefusals {
  /** Closing the pane from the card (the manager and the supervisor's `closeTab`). */
  readonly close: ServerSentence;
  /** The working-tree diff and the git routes of the card. */
  readonly git: ServerSentence;
  /** Restarting the session. */
  readonly restart: ServerSentence;
  /** The session file routes (listing, file, index). */
  readonly files: ServerSentence;
}

/**
 * Refusal sentences per state-only engine: the one place that picks a sentence by engine. The gates that throw them
 * are the server's boundary, not the client's copy: an old client or `curl` may still ask for these actions, and a
 * state-only entry must give state alone.
 */
export const STATE_ONLY_REFUSALS: Readonly<Record<StateOnlyEngine, StateOnlyRefusals>> = {
  codex: {
    close: say('session.codex-close'), git: say('session.codex-git'), restart: say('restart.codex'),
    files: say('rest.files-codex'),
  },
  agy: {
    close: say('session.agy-close'), git: say('session.agy-git'), restart: say('restart.agy'),
    files: say('rest.files-agy'),
  },
};

/**
 * The engine of a raw herdr agent kind, or `null` when the pane does not exist for Rarog.
 *
 * Bramka silnika. `codex` i `agy` wchodzą WYŁĄCZNIE przy jawnej fladze, każdy przy swojej; każdy inny agent
 * (`future-agent`, `aider`, …) odpada tak jak dotąd — Rarog nie zna ani jego stopki, ani
 * jego pliku treści, więc wiersz w sidebarze byłby obietnicą bez pokrycia.
 */
export function engineOfAgent(agent: string | null | undefined, flags: EngineFlags): HerdrEngine | null {
  if (agent === 'claude') return 'claude';
  if (agent === 'codex' && flags.codexStatus) return 'codex';
  if (agent === 'agy' && flags.agyStatus) return 'agy';
  return null;
}

/** Klatka spinnera Codexa: znak brajlowski (U+2800–U+28FF) z odstępem za nim. */
const CODEX_SPINNER_RE = /^[⠀-⣿]+\s*/u;

/**
 * Prefix of a Codex title while an approval waits. Codex CLI 0.171.0 alternates the mark between `!` and `.` about
 * once a second at the same state number, so a kept prefix would change the card title every second.
 */
const CODEX_ACTION_REQUIRED_RE = /^\[ [!.] \] Action Required \| /u;

/**
 * Tytuł Codexa → tytuł dla karty. JEDNO miejsce, w którym znika spinner i katalog.
 *
 * Zmierzone na żywym herdr 0.9.0: `terminal_title_stripped` Codexa ma kształt
 * `<pierwszy prompt> | <katalog>`, w trakcie pracy z wiodącą klatką spinnera braille (`⠴ …`),
 * a przed pierwszym promptem jest SAMĄ nazwą katalogu.
 *
 * Normalizacja musi być tutaj, a nie w warstwie widoku, z dwóch powodów: nadzorca porównuje
 * tytuły między migawkami, więc kolejne klatki spinnera zgłaszałyby `titleChanged` kilka razy
 * na sekundę, a manager ma dostać w zdarzeniu tekst, który da się pokazać bez dalszej obróbki.
 * Sufiks katalogu zdejmujemy, bo nazwę projektu wiersz w kliencie i tak bierze z `cwd` — zostawiony
 * dublowałby ją w każdym wierszu.
 */
export function normalizeCodexTitle(raw: string, cwd: string): string {
  const dir = basename(cwd);
  let title = raw.replace(CODEX_SPINNER_RE, '').replace(CODEX_ACTION_REQUIRED_RE, '').trim();
  if (dir !== '' && title.endsWith(` | ${dir}`)) {
    title = title.slice(0, title.length - dir.length - 3).trim();
  }
  // Tytuł równy samej nazwie katalogu = panel PRZED pierwszym promptem. Pusty string znaczy
  // „nie ma tytułu", a manager zamienia go na nazwę katalogu tą samą regułą co dla Claude.
  return title === dir ? '' : title;
}

/**
 * The `agy` command line as a pane title: `agy` alone or followed by its arguments. herdr 0.9.5 reports the command
 * line as the title of an Antigravity CLI 1.5.18 pane for the whole life of the agent, also after a prompt.
 */
const AGY_COMMAND_LINE_RE = /^agy(?:\s|$)/u;

/** agy title → card title: the command line is no title (the card is named after its directory), any other passes. */
function normalizeAgyTitle(raw: string): string {
  return AGY_COMMAND_LINE_RE.test(raw.trim()) ? '' : raw;
}

/**
 * Pane title of a state-only engine → card title. An empty string means "no title": the manager then names the
 * card after its directory, as for Claude.
 */
export function normalizeEngineTitle(engine: StateOnlyEngine, title: string, cwd: string): string {
  switch (engine) {
    case 'codex': return normalizeCodexTitle(title, cwd);
    case 'agy': return normalizeAgyTitle(title);
  }
}
