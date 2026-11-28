/**
 * Protocol contract, context window area: the context usage of an engine session, the known or unknown window and
 * the table of windows known for sure.
 *
 * Re-exported unchanged by `shared/src/protocol.ts`; code imports the names from there.
 */
import { z } from 'zod';

/**
 * Zużycie okna kontekstu sesji silnika — źródło widgetu `⌁ 34%` w nagłówku sesji.
 *
 * `contextLimit` jest zawsze dodatni (UI dzieli przez niego), a `contextTokens` może go
 * przekroczyć: silnik potrafi raportować stan sprzed kompakcji.
 */
export interface SessionUsage {
  contextTokens: number;
  contextLimit: number;
}

export const sessionUsageSchema = z.object({
  contextTokens: z.number(),
  contextLimit: z.number(),
});

/**
 * Okno kontekstu jest ZNANE albo NIEZNANE — trzeciej możliwości nie ma.
 *
 * W jsonl nie ma limitu okna, a identyfikator modelu (`message.model`) okna nie rozstrzyga: ten sam
 * `claude-fable-5` ma domyślnie 1M, a przy `CLAUDE_CODE_DISABLE_1M_CONTEXT=1` 200K (docs
 * `model-config.md`, „Turn off 1M context”; skan 906 transkryptów, wersja CLI nieznana: max 885 852
 * dla `claude-fable-5`). Zgadywanie „najmniejszy próg ≥ maksimum"
 * pokazywałoby sesji 1M ~92 % przy 185k, a potem skok na 18 % — czyli alarm bez powodu
 * i kompaktowanie, którego nikt nie potrzebuje. Dopóki limit nie jest POTWIERDZONY,
 * pokazujemy liczbę bezwzględną bez paska i bez procentu.
 */
export type ContextLimitState =
  | {
      kind: 'unknown';
      tokens: number;
      /**
       * DOLNA GRANICA okna: tyle tokenów ta sesja już UNIOSŁA (największa suma z transkryptu
       * albo `preTokens` którejś z jej kompakcji). Nie jest limitem i nie czyni go znanym —
       * pilnuje tylko, żeby UI nie założyło okna MNIEJSZEGO, niż plik już udowodnił.
       * Nieobecne = sesja nie pokazała jeszcze żadnej liczby.
       */
      atLeast?: number;
    }
  | {
      kind: 'known';
      tokens: number;
      limit: number;
      /**
       * `statusline` = liczba WPROST OD SILNIKA (`context_window.context_window_size` z payloadu
       * komendy `statusLine`) i dlatego bije tabelę modelu. `model` — okno z `KNOWN_CONTEXT_LIMITS`
       * (flaga Raroga albo identyfikator modelu z jsonl). `compact-boundary` serwer nie wysyła:
       * granica kompakcji limitu nie potwierdza, a wartość zostaje dla zgodności dekodera apki.
       */
      source: 'compact-boundary' | 'model' | 'statusline';
    };

export const contextLimitStateSchema = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('unknown'), tokens: z.number(), atLeast: z.number().optional() }),
  z.object({
    kind: z.literal('known'),
    tokens: z.number(),
    limit: z.number(),
    source: z.enum(['compact-boundary', 'model', 'statusline']),
  }),
]);

type _ContextLimitSchemaMatchesType =
  z.infer<typeof contextLimitStateSchema> extends ContextLimitState ? true : never;
type _ContextLimitTypeMatchesSchema =
  ContextLimitState extends z.infer<typeof contextLimitStateSchema> ? true : never;
const _contextLimitSchemaMatchesType: _ContextLimitSchemaMatchesType = true;
const _contextLimitTypeMatchesSchema: _ContextLimitTypeMatchesSchema = true;
void _contextLimitSchemaMatchesType;
void _contextLimitTypeMatchesSchema;

/**
 * Okna kontekstu, które znamy na pewno — dla aliasów z flag Raroga (`fable`, `opus[1m]`, …) oraz
 * dla pełnych identyfikatorów Fable ROZWIĄZANYCH z jsonl (follower potwierdza nimi limit sesji).
 * `opus[1m]` = 1M (`contextWindow: 1000000` in `--output-format json`).
 * The bare alias `opus` = 1M (Claude Code 2.1.280): `claude --model opus` resolves to
 * `claude-opus-5-5` with `contextWindow: 1000000`, and `opus[1m]` to `claude-opus-5-5[1m]` with the
 * SAME window — Opus 5.5 has 1M without a variant, like Fable 5.1. The full id `claude-opus-5-5`
 * is in the table because a session on the account's default model (`opus`, no flag) gets its
 * window only from jsonl and without this entry would stay `unknown`.
 *
 * The model list carries only the `fable` alias, yet the full Fable ids stay in this table on
 * purpose: Rarog also reads sessions started outside it, and transcripts with these ids exist.
 * Dropping an entry would not revoke the model — it would take the known window from those
 * sessions and drop the context bar to `unknown`.
 *
 * Fable = 1M, measured on THIS account: the account has the `claude-fable-5[1m]` variant,
 * transcripts carry window sums up to 885 852, manual compactions at `preTokens` 744 448,
 * and herdr shows 14% exactly when the window sum is 148 704 (148 704 / 1M). A 200 000 limit
 * would understate the window fivefold and raise the colour alarm at a third of the session.
 *
 * Sesja bez flagi `--model` na innym modelu niż fable startuje jako `unknown`: aliasy flag
 * (`fable`/`sonnet`/`opus`/`haiku`) nigdy nie są identyfikatorem z jsonl, a wariantu `[1m]`
 * modeli spoza rodziny Fable jsonl nie odróżnia. Alias `fable` = 1M, bo obie znane wersje
 * (5 z pomiaru, 5.1 z dokumentacji) mają to samo okno.
 *
 * Fable 5.1 = 1M z dokumentacji API: 1M to dla `claude-fable-5-1` maksimum
 * I domyślne okno zarazem, więc wariantu `[1m]` ten model nie ma i czysty identyfikator
 * nie zaniża limitu tak, jak robił to `claude-fable-5` bez nawiasu.
 */
export const KNOWN_CONTEXT_LIMITS: Readonly<Record<string, number>> = {
  fable: 1_000_000, 'opus[1m]': 1_000_000, opus: 1_000_000, sonnet: 200_000, haiku: 200_000,
  'claude-fable-5': 1_000_000, 'claude-fable-5-1': 1_000_000, 'claude-opus-5-5': 1_000_000,
};
