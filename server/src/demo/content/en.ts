/**
 * Zestaw treści demo po angielsku: ten sam kształt co `pl.ts` (identyfikatory sesji, stany, liczba
 * wiadomości i bloków, wyzwalacze z tym samym skutkiem), teksty po angielsku i fikcyjne projekty. Kontrakt:
 * `types.ts`; zgodność kształtu z zestawem polskim pilnuje `server/test/demo-tresc-en.test.ts`.
 *
 * Teksty udają rozmowę człowieka z agentem; ścieżki są fikcyjne (`/Users/demo/Projects/...`), a żaden projekt nie
 * nosi nazwy produktu ani klienta.
 */
import type { DemoSeed } from '../seeds.ts';
import { coordinatorSeeds } from './coordinator.ts';
import type { DemoCoordinatorText } from './coordinator.ts';
import type { DemoContent, DemoProjectKey, DemoSeedKit } from './types.ts';

const MIN = 60_000;

/** Nazwy projektów demo według roli: fikcyjne. */
const PROJECTS: Readonly<Record<DemoProjectKey, string>> = {
  main: 'quill',
  stream: 'beacon',
  cleanup: 'orbit-setup',
  import: 'ledger-import',
  bridge: 'pulse-bridge',
  panel: 'cedar-panel',
};

/**
 * Raport z importu zapisany przez agenta `ledger-import` — 50 linii, żeby karta edycji w demo
 * pokazała mini-diff z ogonem „… jeszcze N linii".
 */
const IMPORT_REPORT = [
  "import type { ImportRow } from './types.ts';",
  '',
  'export interface ImportReport {',
  '  total: number;',
  '  imported: number;',
  '  duplicates: number;',
  '  rejected: RejectedRow[];',
  '}',
  '',
  'export interface RejectedRow {',
  '  line: number;',
  '  reason: string;',
  '}',
  '',
  'export function buildReport(rows: ImportRow[], saved: Set<string>): ImportReport {',
  '  const seen = new Set<string>();',
  '  const rejected: RejectedRow[] = [];',
  '  let duplicates = 0;',
  '  rows.forEach((row, index) => {',
  "    if (row.id === '') {",
  "      rejected.push({ line: index + 2, reason: 'empty id' });",
  '      return;',
  '    }',
  '    if (seen.has(row.id)) {',
  '      duplicates += 1;',
  '      return;',
  '    }',
  '    seen.add(row.id);',
  '  });',
  '  const imported = [...seen].filter((id) => saved.has(id)).length;',
  '  return { total: rows.length, imported, duplicates, rejected };',
  '}',
  '',
  'export function formatReport(report: ImportReport): string {',
  '  const lines = [',
  '    `Records in file: ${report.total}`,',
  '    `Imported: ${report.imported}`,',
  '    `Duplicates: ${report.duplicates}`,',
  '  ];',
  '  if (report.rejected.length === 0) {',
  "    lines.push('Mismatches: none');",
  '  } else {',
  "    lines.push('Mismatches:');",
  '    for (const row of report.rejected) {',
  '      lines.push(`  line ${row.line}: ${row.reason}`);',
  '    }',
  '  }',
  "  return lines.join('\\n');",
  '}',
  '',
].join('\n');

/** Patch diffu demo — trzy pliki: modyfikacja, nowy plik, skasowany stary moduł (liczniki jak `DEMO_DIFF_FILES`). */
const DIFF_PATCH = [
  'diff --git a/src/notes.ts b/src/notes.ts',
  'index 8f4c1d2..3ab97e5 100644',
  '--- a/src/notes.ts',
  '+++ b/src/notes.ts',
  '@@ -12,8 +12,12 @@ export interface Note {',
  ' export async function saveNote(note: Note): Promise<void> {',
  '-  emitter.emit("note-saved", note.id);',
  '-  await store.write(note);',
  '+  await store.write(note);',
  '+  emitter.emit("note-saved", note.id);',
  ' }',
  '',
  'diff --git a/src/notes.test.ts b/src/notes.test.ts',
  'new file mode 100644',
  'index 0000000..7c1e4b8',
  '--- /dev/null',
  '+++ b/src/notes.test.ts',
  '@@ -0,0 +1,9 @@',
  '+import { describe, expect, it } from "vitest";',
  '+import { saveNote } from "./notes.ts";',
  '+',
  '+describe("saveNote", () => {',
  '+  it("writes before broadcasting", async () => {',
  '+    await saveNote({ id: "a", text: "x" });',
  '+    expect(store.written).toEqual(["a"]);',
  '+  });',
  '+});',
  '',
  'diff --git a/src/notes-legacy.ts b/src/notes-legacy.ts',
  'deleted file mode 100644',
  'index 5b2e9c4..0000000',
  '--- a/src/notes-legacy.ts',
  '+++ /dev/null',
  '@@ -1,4 +0,0 @@',
  '-export function saveNoteLegacy(note: Note): void {',
  '-  // Write without the queue — replaced by saveNote.',
  '-  fs.writeFileSync(note.path, note.text);',
  '-}',
  '',
].join('\n');

/** Odpowiedzi tury interaktywnej — ~60 słów, markdown z fence. */
const REPLIES: readonly string[] = [
  [
    '## Plan',
    '',
    'I start with the thinnest layer, so a test catches a regression before I touch the rest:',
    '',
    '1. pull a pure function out of the handler,',
    '2. add a test for the edge case (empty result),',
    '3. only then swap the call in the view.',
    '',
    'The swap looks like this:',
    '',
    '```ts',
    'export function normalize(input: string): string {',
    '  return input.trim().toLowerCase();',
    '}',
    '```',
    '',
    'If the test passes, all that is left is removing the old `if` branch and a short commit.',
  ].join('\n'),
  [
    '## What I found',
    '',
    'The bug is not in the render but in the write order: the state goes to the UI before the registry',
    'is saved. You only see it after a restart, so it is easy to miss.',
    '',
    '- the write to disk is asynchronous,',
    '- the broadcast is synchronous,',
    '- a restart in that window brings the entry back in its old state.',
    '',
    '```ts',
    'await store.save();',
    'broadcast(sessionChanged(summary));',
    '```',
    '',
    'The fix is one line of ordering plus a test that forces the write before the broadcast.',
  ].join('\n'),
  [
    '## Result',
    '',
    'Tests pass locally, including the one that used to flicker. The bottleneck was the',
    'timer in the test, not the production code: with an injected clock it is stable.',
    '',
    '- 34 tests, 0 skipped,',
    '- time: 1.8 s,',
    '- no type warnings.',
    '',
    '```sh',
    'pnpm vitest run server/test',
    '```',
    '',
    'I am leaving a summary in the commit and waiting for further instructions.',
  ].join('\n'),
];

/** Fragmenty strumienia dla scenariusza „streaming" (seed `demo-rarog`, projekt `beacon`). */
const STREAM_FRAGMENTS: readonly string[] = [
  '### Reviewing the sync module\n\n',
  'The server keeps a ring buffer per conversation, ',
  'so `Last-Event-ID` resumes exactly at the last closed message. ',
  'Deltas are ephemeral: they get no `id`, ',
  'so a reconnect never tries to rebuild half a sentence.\n\n',
  '- only the server computes state,\n',
  '- the client can be fully rebuilt,\n',
  '- pending decisions live in RAM.\n\n',
  '```ts\nconst seq = ring.push(event);\n```\n\n',
  // Cykl się zapętla, więc OSTATNI fragment musi domknąć akapit (jak w `pl.ts`): inaczej nagłówek
  // pierwszego fragmentu skleiłby się ze zdaniem i renderer pokazałby hasze jako tekst.
  'Next step: finish the integration test on the mock driver.\n\n',
];

/** The coordinator scene (`coordinator.ts`): project `atlas`, a coordinator and six threads. */
const COORDINATOR: DemoCoordinatorText = {
  coordinator: {
    label: 'Coordinator',
    prompt: 'Run the checkout, rate limit, invoice export, search, release notes and login copy work as threads.',
    reply: [
      'Six threads started, each on its own branch.',
      '',
      '- **Fix checkout** is checked and ready to merge.',
      '- **Login copy** is merged to `main` (not pushed).',
      '- **Invoice export** stopped on an error; I asked it for the failing test.',
    ].join('\n'),
    summary: 'Fix checkout is ready to merge; Login copy merged.',
  },
  threads: {
    'fix-checkout': {
      name: 'Fix checkout',
      brief: 'The checkout total ignores the discount after a coupon is removed. Fix it and add a test.',
      reply: 'Fixed in `cart/total.ts`; the coupon test covers removal. Done, over to the coordinator.',
      summary: 'Discount recalculated after coupon removal, 3 commits.',
    },
    'rate-limits': {
      name: 'Rate limits',
      brief: 'Add a per-key rate limit to the public API and document the headers.',
      reply: 'The limiter is in place; I want to run the load test before reporting.',
      summary: 'Limiter added, load test pending.',
    },
    'invoice-export': {
      name: 'Invoice export',
      brief: 'Export invoices as CSV with the tax columns the accountant asked for.',
      reply: 'The export test fails on the rounding of the tax column; I stopped here.',
      summary: 'Export test fails on tax rounding.',
    },
    'search-index': {
      name: 'Search index',
      brief: 'Split the search index per workspace so a rebuild does not block the others.',
      reply: 'Rebuilding the index per workspace and measuring the rebuild time.',
      summary: 'Index split per workspace, measuring.',
    },
    'release-notes': {
      name: 'Release notes',
      brief: 'Draft the release notes for the next version from the merged changes.',
      reply: 'The draft is in `docs/release-notes.txt`; checks have not run on it yet.',
      summary: 'Release notes drafted.',
    },
    'login-copy': {
      name: 'Login copy',
      brief: 'Rewrite the error messages of the login form in plain language.',
      reply: 'Messages rewritten and the form tests updated.',
      summary: 'Login messages rewritten.',
    },
  },
  permissionCommand: 'npm run load-test -- --rate 200',
};

/**
 * Definicje 8 sesji startowych (spec, sekcja „Demo mode"), kształt jak w `pl.ts`.
 *
 * Kolejność ma znaczenie dla demo: dwie sesje czekają na człowieka (pas uwagi pokazuje „2").
 */
function seeds(kit: DemoSeedKit): DemoSeed[] {
  const { project, text, toolStep, sync } = kit;
  return [
    {
      id: 'demo-willow',
      model: 'claude-fable-5-1',
      effort: 'high',
      engineSessionId: `demo-engine-${PROJECTS.main}-0`,
      cwd: project('main'),
      title: PROJECTS.main,
      label: 'note saving',
      state: 'waiting-permission',
      stateSinceAgoMs: 4 * MIN,
      createdAtAgoMs: 12 * MIN,
      lastActivityAgoMs: 4 * MIN,
      branch: 'main',
      dirtyCount: 2,
      ...sync('main'),
      messages: [
        {
          role: 'user',
          agoMs: 12 * MIN,
          blocks: text('Fix note saving: after a restart it loses the last change. Add a test.'),
        },
        {
          role: 'assistant',
          agoMs: 11 * MIN,
          blocks: text([
            '## Diagnosis',
            '',
            'The write to the file happens after the change is broadcast, so a restart in that window loses the last note.',
            '',
            '- the write is asynchronous,',
            '- the UI gets the confirmation right away,',
            '- there is no test for the order.',
          ].join('\n')),
        },
        {
          role: 'assistant',
          agoMs: 6 * MIN,
          blocks: text([
            'I am changing the order so the write finishes before the notification:',
            '',
            '```ts',
            'export async function saveNote(note: Note): Promise<void> {',
            '  await store.write(note);',
            '  emitter.emit("note-saved", note.id);',
            '}',
            '```',
            '',
            'Next I will run the unit tests of the notes module.',
          ].join('\n')),
        },
        {
          role: 'assistant',
          agoMs: 5 * MIN,
          blocks: kit.editStep(
            'src/notes.ts',
            '--- src/notes.ts\n+++ src/notes.ts\n@@\n-  emitter.emit("note-saved", note.id);\n-  await store.write(note);\n+  await store.write(note);\n+  emitter.emit("note-saved", note.id);',
          ),
        },
      ],
      permission: kit.shellPermission('demo-perm-willow', 'npm test -- --run src/notes.test.ts', 4 * MIN),
      live: { kind: 'awaiting-permission', reqId: 'demo-perm-willow' },
    },
    {
      // Druga sesja w TYM SAMYM projekcie co `demo-willow` (pigułki sióstr), stan `done` (jak w `pl.ts`).
      id: 'demo-willow-parser',
      model: 'claude-fable-5-1',
      cwd: project('main'),
      title: PROJECTS.main,
      label: 'date parser',
      state: 'done',
      stateSinceAgoMs: 33 * MIN,
      createdAtAgoMs: 64 * MIN,
      lastActivityAgoMs: 33 * MIN,
      branch: 'main',
      dirtyCount: 2,
      ...sync('main'),
      lastSummary: 'Date parser extracted, 9 tests green.',
      messages: [
        {
          role: 'user',
          agoMs: 64 * MIN,
          blocks: text('Move the date parser into its own module and add tests for the formats.'),
        },
        {
          role: 'assistant',
          agoMs: 33 * MIN,
          blocks: text([
            '## Done',
            '',
            'The parser lives in `src/dates.ts`, and the tests cover three input formats:',
            '',
            '- ISO 8601,',
            '- `DD.MM.YYYY`,',
            '- a Unix timestamp in seconds.',
          ].join('\n')),
        },
        {
          // Pełny markdown odpowiedzi, jak w `pl.ts`.
          role: 'assistant',
          agoMs: 33 * MIN,
          blocks: text([
            '### Formats in numbers',
            '',
            '| Format | Example | Tests |',
            '|:--|:--|--:|',
            '| ISO 8601 | `2026-10-05T09:00:00Z` | 4 |',
            '| `DD.MM.YYYY` | 05.10.2026 | 3 |',
            '| Unix | 1790000000 | 2 |',
            '',
            '> **Note:** the time zone comes from the device settings, so the test for the _Unix_ format'
              + ' pins `UTC`.',
            '',
            '---',
            '',
            '1. The parser returns `null` instead of throwing.',
            '2. The old ~~formatDate~~ helper is gone:',
            '   - callers moved to `parseDate`,',
            '   - types in `src/types.ts` unchanged.',
            '',
            'Format spec: https://www.rfc-editor.org/rfc/rfc3339.',
          ].join('\n')),
        },
      ],
    },
    {
      id: 'demo-rarog',
      model: 'claude-opus-4-6',
      effort: 'xhigh',
      ultracode: true,
      cwd: project('stream'),
      title: PROJECTS.stream,
      label: 'message sync',
      state: 'running',
      stateSinceAgoMs: 40_000,
      createdAtAgoMs: 3 * MIN,
      lastActivityAgoMs: 2_000,
      branch: 'main',
      dirtyCount: 3,
      ...sync('stream'),
      messages: [
        {
          role: 'user',
          agoMs: 3 * MIN,
          blocks: text('Explain how the conversation resyncs when the app comes back from the background on iPhone.'),
        },
      ],
      live: { kind: 'streaming' },
    },
    {
      id: 'demo-fleet-ops',
      model: 'claude-sonnet-5',
      effort: 'medium',
      cwd: project('cleanup'),
      title: PROJECTS.cleanup,
      label: 'build cleanup',
      state: 'waiting-permission',
      stateSinceAgoMs: 1 * MIN,
      createdAtAgoMs: 8 * MIN,
      lastActivityAgoMs: 1 * MIN,
      branch: 'main',
      dirtyCount: 1,
      messages: [
        {
          role: 'user',
          agoMs: 8 * MIN,
          blocks: text('Clean the build and push the fixed history to main.'),
        },
        {
          role: 'assistant',
          agoMs: 2 * MIN,
          blocks: text([
            '## Heads up',
            '',
            'This is a destructive operation: it deletes the `dist` directory and overwrites the history on the remote.',
            'I need an explicit confirmation before I run anything.',
          ].join('\n')),
        },
      ],
      permission: kit.shellPermission(
        'demo-perm-fleet-ops', 'rm -rf ./dist && git push --force origin main', 1 * MIN,
      ),
      // Jedyny seed z odmową drivera: „Allow” wraca 422 `terminal-only`, jak w `pl.ts`.
      live: {
        kind: 'awaiting-permission', reqId: 'demo-perm-fleet-ops', refuse: 'terminal-only',
      },
    },
    {
      id: 'demo-data-loader',
      model: 'claude-haiku-4-5',
      cwd: project('import'),
      title: PROJECTS.import,
      label: 'CSV import',
      state: 'done',
      stateSinceAgoMs: 26 * MIN,
      createdAtAgoMs: 55 * MIN,
      lastActivityAgoMs: 26 * MIN,
      branch: 'main',
      dirtyCount: 0,
      lastSummary: 'Imported 214 records, tests green.',
      messages: [
        {
          role: 'user',
          agoMs: 55 * MIN,
          blocks: text('Import the data from the CSV and check that we did not lose anything.'),
        },
        {
          role: 'assistant',
          agoMs: 50 * MIN,
          blocks: text([
            '## Plan',
            '',
            '1. Count the rows in the file and check the header.',
            '2. Run the import tests on a copy of the database.',
            '3. Write a mismatch report next to the import module.',
            '',
            'The export file format:',
            '',
            '```csv',
            'id;name;city;tax_id;created',
            '1042;Harper & Sons;Leeds;GB123456789;2024-03-11',
            '1043;Northwind Repairs;Bristol;GB234567890;2024-03-12',
            '1044;Maple Office;York;;2024-03-12',
            '```',
            '',
            'The `tax_id` column is sometimes empty: those rows go to the report, not to the database.',
          ].join('\n')),
        },
        // Seria kroków narzędzi (zwija się do najnowszego) i edycja z długim mini-diffem.
        {
          role: 'assistant',
          agoMs: 40 * MIN,
          blocks: toolStep('Read', 'data/customers.csv', { file_path: 'data/customers.csv' }),
        },
        {
          role: 'assistant',
          agoMs: 39 * MIN,
          blocks: toolStep('Grep', 'id;name', { pattern: 'id;name', path: 'data' }),
        },
        {
          role: 'assistant',
          agoMs: 38 * MIN,
          blocks: toolStep('Bash', 'wc -l data/customers.csv', { command: 'wc -l data/customers.csv' }),
        },
        {
          role: 'assistant',
          agoMs: 37 * MIN,
          blocks: toolStep('Bash', 'npm test -- import', {
            command: 'npm test -- import && open https://example.com/import-report',
          }),
        },
        {
          role: 'assistant',
          agoMs: 30 * MIN,
          blocks: kit.writeStep('src/import/report.ts', IMPORT_REPORT),
        },
        {
          role: 'assistant',
          agoMs: 26 * MIN,
          blocks: text([
            '## Import finished',
            '',
            '- 214 records in the database,',
            '- 0 duplicates,',
            '- 12 tests green.',
            '',
            'The mismatch report is empty: nothing fell out along the way.',
            '',
            'What I checked along the way:',
            '',
            '1. The file header matches the table schema.',
            '2. Empty `tax_id` values go to the report, not to the database; this file had none.',
            '3. Importing the same file again creates no duplicates.',
            '4. The `created` dates fall within the export range.',
            '',
            'The report is in `src/import/report.ts`; run it with `npm run import:report`.',
            'For the next export, replace the file in `data/` and run the same command.',
          ].join('\n')),
        },
      ],
    },
    {
      id: 'demo-pipe-link',
      model: 'claude-sonnet-5',
      effort: 'low',
      cwd: project('bridge'),
      title: PROJECTS.bridge,
      label: 'herdr bridge',
      state: 'resumable',
      stateDetail: kit.backendRestarted(),
      stateSinceAgoMs: 18 * MIN,
      createdAtAgoMs: 70 * MIN,
      lastActivityAgoMs: 18 * MIN,
      branch: 'feat/bridge',
      dirtyCount: 2,
      messages: [
        {
          role: 'user',
          agoMs: 70 * MIN,
          blocks: text('Build the bridge to herdr and a log of presence events.'),
        },
        // Notki harnessu i zdjęcia, jak w `pl.ts`.
        kit.commandCompleted(48 * MIN, 'pnpm test -- bridge'),
        {
          role: 'user',
          agoMs: 44 * MIN,
          blocks: text('This is the presence log on the iPad after a network switch: a screenshot and my test notes.'),
          attachments: kit.bridgeLogAttachments('presence-notes.pdf'),
        },
        {
          role: 'user',
          agoMs: 42 * MIN,
          blocks: text('One more screenshot from the phone, and the one from yesterday.'),
          attachments: kit.bridgePhoneAttachments(),
        },
        {
          role: 'assistant',
          agoMs: 36 * MIN,
          blocks: [
            { type: 'text', text: 'Presence events from the last hour: the gaps line up with the network switches:' },
            kit.chartImage('Chart of presence events'),
          ],
        },
        kit.agentStopped(30 * MIN, 'presence log review'),
        kit.commandFailed(22 * MIN, 'pnpm run e2e:presence', 1),
        {
          role: 'assistant',
          agoMs: 19 * MIN,
          blocks: text([
            'The bridge skeleton is in place and events go to a buffer. What is left is the',
            'retry on a dropped connection; I will get back to it after the restart.',
          ].join('\n')),
        },
      ],
    },
    {
      // Limit planu widoczny po ludzku na glance (jak w `pl.ts`).
      id: 'demo-map-view',
      model: 'claude-fable-5-1',
      effort: 'max',
      cwd: project('panel'),
      title: PROJECTS.panel,
      label: 'new panel layout',
      state: 'limit-reached',
      stateDetail: kit.limitReset(),
      stateSinceAgoMs: 9 * MIN,
      createdAtAgoMs: 95 * MIN,
      lastActivityAgoMs: 9 * MIN,
      branch: 'feat/panel',
      dirtyCount: 4,
      messages: [
        {
          role: 'user',
          agoMs: 95 * MIN,
          blocks: text('Rewrite the customer panel to the new layout and update the view tests.'),
        },
        {
          role: 'assistant',
          agoMs: 10 * MIN,
          blocks: text([
            '## Progress',
            '',
            'The layout is rewritten; two list views and the test migration are left:',
            '',
            '- header and navigation done,',
            '- customer table moved to the grid,',
            '- view tests halfway.',
          ].join('\n')),
        },
        {
          // Pytanie do użytkownika: pogrubione „To you:” jak „Do Ciebie:” w `pl.ts`.
          role: 'assistant',
          agoMs: 9 * MIN,
          blocks: text([
            'Before I move the last two list views, I need one decision.',
            '',
            '**To you:** do we move the lists to the new grid now, or keep them on the old layout'
              + ' until the next release?',
            '',
            '1. Grid now: one table component for the whole panel, view tests to rewrite.',
            '2. Old layout: fewer changes today, two components to maintain until the release.',
            '',
            'After the decision I will run the view tests:',
            '',
            '```bash',
            'pnpm test -- --run src/views',
            '```',
            '',
            '| Option | Files | Tests to change |',
            '| --- | --- | --- |',
            '| grid now | 6 | 14 |',
            '| old layout | 2 | 3 |',
          ].join('\n')),
        },
      ],
    },
    {
      // Tura do przerwania (2F: Stop i Esc), driver `idle`, jak w `pl.ts`.
      id: 'demo-rarog-stop',
      model: 'claude-opus-4-6',
      effort: 'high',
      cwd: project('stream'),
      title: PROJECTS.stream,
      label: 'coverage review',
      state: 'running',
      stateSinceAgoMs: 20_000,
      createdAtAgoMs: 4 * MIN,
      lastActivityAgoMs: 20_000,
      branch: 'main',
      dirtyCount: 3,
      ...sync('stream'),
      messages: [
        {
          role: 'user',
          agoMs: 20_000,
          blocks: text('Measure the test coverage of the conversation module and list the gaps.'),
        },
      ],
      live: { kind: 'idle' },
    },
  ];
}

export const demoContentEn: DemoContent = {
  projects: PROJECTS,
  // The 8 sessions of the roles, then the coordinator scene of project `atlas`.
  seeds: (kit) => [...seeds(kit), ...coordinatorSeeds(kit, COORDINATOR)],
  resumable: [
    {
      // Wpis `-0`: w projekcie `main` to rozmowa ŻYWEJ karty `demo-willow` (wiersz „otwarta”).
      firstPrompt: 'Save the note when leaving the editor.',
      agoMs: 4 * MIN,
      branch: 'main',
    },
    {
      firstPrompt: 'Move the CSV parser into its own module and add tests for empty columns.',
      agoMs: 35 * MIN,
      branch: 'feat/csv-parser',
    },
    {
      firstPrompt: 'Find out why the list loses its last item after a refresh.',
      agoMs: 4 * 60 * MIN,
      branch: 'fix/list-last-item',
    },
    {
      firstPrompt: 'Review the dependencies and list the ones without a release in a year.',
      agoMs: 26 * 60 * MIN,
      branch: 'main',
    },
  ],
  diffPatch: DIFF_PATCH,
  lastCommitSubject: 'feat(notes): save the note after every change',
  noteText: [
    '## Before deploying',
    '- `pnpm run restart` after every change in `server/`',
    '- check `/health`: `herdr: true`',
    '',
    'herdr changelog: https://herdr.dev',
  ].join('\n'),
  driver: {
    replies: REPLIES,
    streamFragments: STREAM_FRAGMENTS,
    questions: [
      {
        question: 'How do we store the session registry?',
        header: 'Storage',
        multiSelect: false,
        options: [
          { label: 'JSON + rename', description: 'Atomic write, zero dependencies.' },
          { label: 'SQLite', description: 'Transactions, but a new native dependency.' },
        ],
      },
      {
        question: 'Which tests should I add along the way?',
        header: 'Tests',
        multiSelect: true,
        options: [
          { label: 'Unit', description: 'Pure functions and the parser.' },
          { label: 'Integration', description: 'The manager on the mock driver.' },
          { label: 'Property-based', description: 'A state machine on random sequences.' },
        ],
      },
    ],
    // Słowa porównywane z tekstem promptu (podłańcuch po `toLowerCase`), pary PL: `pytanie`, `czerwone`, `limit`,
    // `błąd`. Rzadkie w zwykłym prompcie, żeby recenzent nie trafił w scenariusz przypadkiem.
    triggers: { question: ['question'], red: ['dangerous'], limit: ['limit'], error: ['crash'] },
    imagesEcho: (count) => `Got ${String(count)} ${count === 1 ? 'image' : 'images'}, echoing back what arrived:`,
    imageAlt: (index) => `Attachment ${String(index)}`,
    deniedReply: 'I will not run that command: denial accepted. Waiting for further instructions.',
    deniedSummary: 'Command denied by the user.',
    turnSummary: 'Change made, tests pass.',
  },
  review: { serverName: 'Demo Mac', model: 'claude-fable-5-1', effort: 'high' },
  tailnet: 'example.ts.net',
};
