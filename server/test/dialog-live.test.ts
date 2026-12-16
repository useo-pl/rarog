/**
 * The live dialog card model (`server/src/herdr/dialogs/live/`): from a raw pane screen and the inputs of the driver
 * (level, place, registry class, a card with buttons, consent channel facts), the region, its fingerprint, the text,
 * the label under the cursor, the keys the server takes and why Enter is not among them.
 *
 * The table runs on the fixture corpus (`server/test/fixtures/herdr/`). A variant that never stood on a live pane (a
 * moved cursor, a second `❯`, a bidi mark, a cut footer) is built here from a capture, never stored as a capture.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { DIALOG_LIVE_KEYS, herdrDialogLiveSchema } from '@rarog/shared';
import type { CliDialogClass, DialogLiveKey, QuestionOption } from '@rarog/shared';
import type { LiveSight } from '../src/drivers/herdr/live-dialog.ts';
import type { DriverEvent } from '../src/drivers/types.ts';
import { kindOf, standingOf } from '../src/drivers/herdr/live-standing.ts';
import type { Shown } from '../src/drivers/herdr/live-standing.ts';
import { liveVerifyOutcome } from '../src/drivers/herdr/live-step.ts';
import type { ActiveReq } from '../src/herdr/dialogs/cards/build.ts';
import { readBlock } from '../src/herdr/dialogs/layer2/read-block.ts';
import { layer2Verdict } from '../src/herdr/dialogs/layer2/verdict.ts';
import {
  LIVE_ENTER_KEY, LIVE_ESCAPE_KEY, LIVE_NAVIGATION_KEYS, LIVE_SCREEN_WHYS, liveDialogView, liveDialogWhy, liveDialogWire,
  promptFieldTakesKeys,
} from '../src/herdr/dialogs/live/model.ts';
import type { LiveDialogInput, LiveDialogView } from '../src/herdr/dialogs/live/model.ts';
import { LIVE_ENTER_WHYS, LIVE_REFUSE } from '../src/herdr/dialogs/live/policy.ts';
import type { LiveConsentFacts } from '../src/herdr/dialogs/live/policy.ts';
import { resolveOptions } from '../src/herdr/dialogs/screen/resolve.ts';
import {
  DRAFT, FORM_TABS, FORM_TABS_NEXT, NOTES, SCREEN_WHY_CASES, promptWith,
} from './helpers/live-dialog-atrapy.ts';

const FIXTURES = join(import.meta.dirname, 'fixtures', 'herdr');
const DUMP_MARK = '\n--- ekran ---\n';

/** A fixture screen; a refusal dump loses its header. */
function screen(name: string): string {
  const raw = readFileSync(join(FIXTURES, name), 'utf8');
  const at = raw.indexOf(DUMP_MARK);
  return at === -1 ? raw : raw.slice(at + DUMP_MARK.length);
}

const lines = (text: string): string[] => text.split('\n');

/** Index of the dialog cursor line: the lowest line that starts with `❯` (prompt echoes stand above the dialog). */
function cursorLine(text: string): number {
  return lines(text).findLastIndex((line) => line.trimStart().startsWith('❯'));
}

/**
 * The same screen with the dialog cursor on the line that contains `target`: the old `❯` becomes a space and the new
 * one stands two columns before the first character of the target line (`kontrolny/zaufanie-po-down-2.1.319.txt`).
 */
function moveCursor(text: string, target: string): string {
  const rows = lines(text);
  const old = cursorLine(text);
  rows[old] = (rows[old] ?? '').replace('❯', ' ');
  const at = rows.findIndex((line) => line.includes(target));
  if (at === -1) throw new Error(`no line with ${target}`);
  const row = rows[at] ?? '';
  const first = row.length - row.trimStart().length;
  if (first < 2) throw new Error(`no room for the cursor before ${target}`);
  rows[at] = `${row.slice(0, first - 2)}❯${row.slice(first - 1)}`;
  return rows.join('\n');
}

/** The screen with one line replaced (exact line text). */
function replaceLine(text: string, from: string, to: string): string {
  const rows = lines(text);
  const at = rows.indexOf(from);
  if (at === -1) throw new Error(`no line ${from}`);
  rows[at] = to;
  return rows.join('\n');
}

/** The screen without the lines that contain any of `parts`. */
function dropLines(text: string, ...parts: string[]): string {
  return lines(text).filter((line) => !parts.some((part) => line.includes(part))).join('\n');
}

/** Channel mode `main`, no channel card holding an answer for the hook. */
const CLEAR: LiveConsentFacts = { mode: 'main' };

/** Channel mode `off`. */
const OFF: LiveConsentFacts = { mode: 'off' };

interface Args {
  readonly level?: 0 | 1 | 2;
  readonly cls?: CliDialogClass | null;
  readonly start?: 'external-imports' | null;
  readonly ownCard?: boolean;
  readonly consent?: LiveConsentFacts;
}

function input(args: Args = {}): LiveDialogInput {
  return {
    level: args.level ?? 2,
    place: args.start === undefined
      ? { kind: 'session', cliDialog: args.cls === undefined ? 'dialog' : args.cls }
      : { kind: 'start', startDialog: args.start },
    ownCard: args.ownCard ?? false,
    consent: args.consent ?? OFF,
  };
}

function view(text: string, args: Args = {}): LiveDialogView {
  const model = liveDialogView(text, input(args));
  if (model === null) throw new Error('no model');
  return model;
}

const hasEnter = (model: LiveDialogView): boolean => model.keys.includes(LIVE_ENTER_KEY);

const EDIT = screen('measured/zgoda-edit-2.1.328.txt');
const WRITE_278 = screen('measured/zgoda-write-2.1.278.txt');
const PLAN = screen('measured/exitplanmode-2.1.328.txt');
const CUT_EDIT = screen('refusals/zgoda-edit-uciety-naglowek-63x28.txt');
const TALL_BASH = screen('measured/zgoda-bash-wysoka-2.1.328.txt');
const LONG_QUESTION = screen('live/pytanie-dlugie-opisy-83x29-2.1.332.txt');
const MULTI = screen('measured/multiselect-2.1.328.txt');
const COUNTDOWN = screen('dialog-bash-licznik-block-2.1.316.txt');
const TRUST = screen('kontrolny/zaufanie-2.1.319.txt');
const PAUSE = screen('kontrolny/pauza-2.1.322.txt');
const IMPORTS = screen('kontrolny/importy-zewnetrzne-2.1.332.txt');
const IMPORTS_341 = screen('kontrolny/importy-zewnetrzne-2.1.341.txt');
const BYPASS = screen('kontrolny/tryb-bypass-2.1.319.txt');
const FORM = screen('live/multi-form-2.1.332.txt');
const FORM_CHECKED = screen('live/multi-form-checked-2.1.332.txt');
const FORM_FREE_TEXT = screen('live/multi-form-free-text-2.1.332.txt');
const FORM_SUBMIT = screen('dialog-askuserquestion-multi-live-submit.txt');
const PREVIEW = screen('dialog-askuserquestion-preview.txt');
const QUESTION = { cls: 'input', level: 1 } as const;

describe('live dialog keys: one list from the contract', () => {
  it('Esc, the arrows and Enter are the keys of `DIALOG_LIVE_KEYS`, named by position', () => {
    expect(LIVE_ESCAPE_KEY).toBe('escape');
    expect(LIVE_NAVIGATION_KEYS).toEqual(['up', 'down']);
    expect(LIVE_ENTER_KEY).toBe('enter');
    expect([LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS, LIVE_ENTER_KEY].sort())
      .toEqual([...DIALOG_LIVE_KEYS].sort());
  });

  it('every reason has a refusal word of the contract', () => {
    for (const why of LIVE_ENTER_WHYS) expect(LIVE_REFUSE[why], why).toBeDefined();
  });
});

describe('live dialog model: permissions', () => {
  it('`Edit` in channel mode `main`, the cursor on "1. Yes": Esc ↑ ↓ Enter at level 2, Enter sends "Yes"', () => {
    const two = view(EDIT, { cls: 'permission', level: 2, consent: CLEAR });
    expect(two.keys).toEqual([LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS, LIVE_ENTER_KEY]);
    expect(two.cursorLabel).toBe('Yes');
    expect(two.why).toBeUndefined();
    expect(two.lasting).toBeUndefined();
    expect(two.hiddenAbove).toBeUndefined();
  });

  it('`Write` with the cursor on the wrapped option 2: the whole label, Enter, `lasting`', () => {
    const model = view(moveCursor(WRITE_278, '2. Yes, and switch to accept edits'), { cls: 'permission' });
    expect(model.cursorLabel).toBe('Yes, and switch to accept edits (auto-approve file edits and common file '
      + 'commands) for this session (shift+tab)');
    expect(hasEnter(model)).toBe(true);
    expect(model.lasting).toBe(true);
  });

  it('a lasting effect in the dialog content with a neutral "Yes": `lasting`', () => {
    const model = view(moveCursor(BYPASS, 'Yes, I accept'), { cls: 'dialog', level: 1 });
    expect(model.cursorLabel).toBe('Yes, I accept');
    expect(hasEnter(model)).toBe(true);
    expect(model.lasting).toBe(true);
    // The negative option of the same dialog saves nothing.
    expect(view(BYPASS, { cls: 'dialog', level: 1 }).lasting).toBeUndefined();
  });

  it('plan: the default cursor on "Yes, and use auto mode" is lasting, "manually approve" is not', () => {
    const auto = view(PLAN, { cls: 'permission' });
    expect(auto.cursorLabel).toBe('Yes, and use auto mode');
    expect(hasEnter(auto)).toBe(true);
    expect(auto.lasting).toBe(true);
    // The top is the first rule of the block, not the rule of the same width between the plan text and the question.
    expect(auto.text.trimStart()).toMatch(/^Ready to code\?/u);
    const manual = view(moveCursor(PLAN, '2. Yes, manually approve edits'), { cls: 'permission' });
    expect(manual.cursorLabel).toBe('Yes, manually approve edits');
    expect(hasEnter(manual)).toBe(true);
    expect(manual.lasting).toBeUndefined();
  });

  it('a plan taller than the pane: the rule above the question is not the top, `hiddenAbove: null`', () => {
    const rows = lines(PLAN);
    const cut = rows.slice(rows.findIndex((line) => line.includes('Pomiar ekranu dialogu.'))).join('\n');
    const model = view(cut, { cls: 'permission' });
    expect(hasEnter(model)).toBe(true);
    expect(model.hiddenAbove).toBeNull();
    expect(model.text.split('\n')[0]).toBe(lines(cut)[0]);
    expect(model.cursorLabel).toBe('Yes, and use auto mode');
  });

  it('`Edit` with the title above the pane edge: no top rule, Enter at level 2, `hiddenAbove: null`', () => {
    const model = view(CUT_EDIT, { cls: 'permission' });
    expect(hasEnter(model)).toBe(true);
    expect(model.hiddenAbove).toBeNull();
    expect(model.text.split('\n')[0]).toBe(lines(CUT_EDIT)[0]);
    expect(model.cursorLabel).toBe('Yes');
  });

  it('"↑ 20 more lines" between the options and the footer: Enter, `hiddenAbove: 20`', () => {
    const marked = replaceLine(TALL_BASH, ' ↑ 54 more lines', ' ↑ 20 more lines');
    const model = view(marked, { cls: 'permission' });
    expect(hasEnter(model)).toBe(true);
    expect(model.hiddenAbove).toBe(20);
    expect(model.cursorLabel).toBe('Yes');
  });

  it('a region over 60 lines: the text is cut at the top, the cut lines add to `hiddenAbove`', () => {
    const extra = Array.from({ length: 30 }, (_, k) => ` │ extra-line-${String(k).padStart(2, '0')} \\`);
    const tall = [...extra, TALL_BASH].join('\n');
    const model = view(tall, { cls: 'permission' });
    // Every row of the region counts, empty ones too; the final newline only ends the last row.
    const regionRows = lines(tall).length - (tall.endsWith('\n') ? 1 : 0);
    expect(model.text.split('\n')).toHaveLength(60);
    expect(hasEnter(model)).toBe(true);
    expect(model.hiddenAbove).toBe(54 + (regionRows - 60));
  });

  it('a region over 4000 characters: the text is cut at the top below the ceiling', () => {
    const wide = lines(TALL_BASH).map((line) => (line.startsWith(' │ pomiar-linia-') ? `${line} ${'x'.repeat(100)}` : line))
      .join('\n');
    const model = view(wide, { cls: 'permission' });
    expect(model.text.length).toBeLessThanOrEqual(4000);
    expect(hasEnter(model)).toBe(true);
    expect(model.hiddenAbove).toBeGreaterThan(54);
  });

  it('a region over the ceiling with the top rule visible: `hiddenAbove` is the number of cut lines', () => {
    const rows = lines(EDIT);
    const frame = rows.findIndex((line) => line.startsWith(' 1 -stara'));
    const diff = Array.from({ length: 70 }, (_, k) => ` ${String(k + 2)} +line ${String(k)}`);
    const tall = [...rows.slice(0, frame + 2), ...diff, ...rows.slice(frame + 2)].join('\n');
    const model = view(tall, { cls: 'permission' });
    expect(model.text.split('\n')).toHaveLength(60);
    expect(typeof model.hiddenAbove).toBe('number');
    expect(hasEnter(model)).toBe(true);
  });

  it('options cut at the bottom (no footer, no last option): no Enter', () => {
    const model = view(dropLines(EDIT, 'Esc to cancel', '3. No'), { cls: 'permission' });
    expect(hasEnter(model)).toBe(false);
    expect(model.refuse).toBe('unreadable');
    expect(model.keys).toContain(LIVE_ESCAPE_KEY);
  });

  it('options cut at the top (the screen starts at option 2, the cursor on it): a model, no Enter', () => {
    const rows = lines(EDIT);
    const cut = rows.slice(rows.findIndex((line) => line.includes('2. Yes, and switch'))).join('\n')
      .replace('   2. Yes, and switch', ' ❯ 2. Yes, and switch');
    const model = view(cut, { cls: 'permission' });
    expect(hasEnter(model)).toBe(false);
    expect(model.why).toBe('options-cut');
    expect(model.refuse).toBe('unreadable');
    expect(model.keys).toEqual([LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS]);
    expect(model.hiddenAbove).toBeNull();
  });

  it('a label under the cursor cut by `…`, on its own row or on a continuation row: no Enter', () => {
    const own = view(EDIT.replace('❯ 1. Yes', '❯ 1. Yes…'), { cls: 'permission' });
    expect(hasEnter(own)).toBe(false);
    expect(own.why).toBe('options-cut');
    expect(own.refuse).toBe('unreadable');
    const wrapped = moveCursor(WRITE_278.replace('(auto-approve file edits\n', '(auto-approve fil…\n'), '2. Yes, and switch');
    expect(view(wrapped, { cls: 'permission' }).why).toBe('options-cut');
  });

  it('a `…` in the operation above the options: Enter stays', () => {
    const model = view(EDIT.replace(' 1 +nowa wartosc', ' 1 +nowa warto…'), { cls: 'permission' });
    expect(hasEnter(model)).toBe(true);
    expect(model.cursorLabel).toBe('Yes');
  });

  it('a bidi control in the label under the cursor: no Enter', () => {
    const model = view(EDIT.replace('❯ 1. Yes', '❯ 1. Y‮es'), { cls: 'permission' });
    expect(hasEnter(model)).toBe(false);
    expect(model.why).toBe('hidden-char');
  });

  it('no `❯`, two `❯` or `❯` in the diff: no Enter', () => {
    const none = view(EDIT.replace('❯ 1. Yes', '  1. Yes'), { cls: 'permission' });
    expect(hasEnter(none)).toBe(false);
    expect(none.why).toBe('no-cursor');
    const two = view(EDIT.replace('   3. No', ' ❯ 3. No'), { cls: 'permission' });
    expect(hasEnter(two)).toBe(false);
    expect(two.why).toBe('cursors');
    const inDiff = view(EDIT.replace(' 1 +nowa wartosc', ' 1 +nowa ❯ wartosc'), { cls: 'permission' });
    expect(hasEnter(inDiff)).toBe(false);
    expect(inDiff.why).toBe('cursors');
    const diffOnly = view(EDIT.replace('❯ 1. Yes', '  1. Yes').replace(' 1 +nowa wartosc', '❯ 1 +nowa wartosc'),
      { cls: 'permission' });
    expect(hasEnter(diffOnly)).toBe(false);
    expect(diffOnly.why).toBe('cursor-off-options');
  });

  it('`❯` on a continuation row of the last numbered option: no choice without digits, no Enter', () => {
    const wrapped = replaceLine(WRITE_278, '   3. No', '   3. No, and tell Claude what\n      to do differently\n      (esc)');
    const model = view(moveCursor(wrapped, 'to do differently'), { cls: 'permission' });
    expect(hasEnter(model)).toBe(false);
    expect(model.why).toBe('cursor-off-options');
  });

  it('a permission look without a registry class: the consent guards at level 2', () => {
    expect(hasEnter(view(EDIT, { cls: null, level: 2, consent: CLEAR }))).toBe(true);
    // An input class needs a readable channel mode for the light guards.
    expect(hasEnter(view(EDIT, { cls: 'input', level: 1, consent: { ...OFF, mode: null } }))).toBe(false);
  });
});

describe('live dialog model: Enter on a consent dialog', () => {
  const SUBAGENT = screen('dialog-bash-subagent-naglowek-2.1.302.txt');
  const ALL_KEYS = [LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS, LIVE_ENTER_KEY];
  const NO_ENTER = [LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS];
  const guarded = (consent: Partial<LiveConsentFacts>): LiveDialogView =>
    view(EDIT, { cls: 'permission', level: 2, consent: { ...CLEAR, ...consent } });

  it.each([
    ['class `other`', EDIT, { cls: 'other' }],
    ['no registry class', EDIT, { cls: null }],
    ['class `sandbox`', EDIT, { cls: 'sandbox' }],
    ['a subagent\'s dialog', SUBAGENT, { cls: 'permission' }],
    ['an unreadable channel mode', EDIT, { cls: 'permission', consent: { ...CLEAR, mode: null } }],
    ['an unreadable channel mode on class `input`', EDIT, { cls: 'input', consent: { ...CLEAR, mode: null } }],
    ['mode `all`', EDIT, { cls: 'permission', consent: { ...CLEAR, mode: 'all' } }],
  ] as const)('%s at level 2: Esc ↑ ↓ Enter, Enter sends "Yes"', (_name, text, args) => {
    const model = view(text, { consent: CLEAR, ...args, level: 2 });
    expect(model.keys).toEqual(ALL_KEYS);
    expect(model.cursorLabel).toBe('Yes');
  });

  it.each([
    ['the cursor off the options',
      EDIT.replace('❯ 1. Yes', '  1. Yes').replace(' 1 +nowa wartosc', '❯ 1 +nowa wartosc'), 'cursor-off-options'],
    ['a label cut by `…`', EDIT.replace('❯ 1. Yes', '❯ 1. Yes…'), 'options-cut'],
    ['a hidden character in the label', EDIT.replace('❯ 1. Yes', '❯ 1. Y‮es'), 'hidden-char'],
  ])('%s at level 2: Esc ↑ ↓ and the screen reason', (_name, text, why) => {
    const model = view(text, { cls: 'permission', level: 2, consent: CLEAR });
    expect(model.keys).toEqual(NO_ENTER);
    expect(model.why).toBe(why);
    expect(model.refuse).toBe('unreadable');
  });

  it('modes `off` and `shadow` keep only the screen rules: the hook answers no dialog there', () => {
    expect(hasEnter(guarded({ mode: 'off' }))).toBe(true);
    expect(hasEnter(guarded({ mode: 'shadow' }))).toBe(true);
  });

  it.each([['permission'], ['sandbox'], ['other'], [null]] as const)('class %s at level 1: Esc ↑ ↓', (cls) => {
    const model = view(EDIT, { cls, level: 1, consent: CLEAR });
    expect(model.keys).toEqual(NO_ENTER);
    expect(model.why).toBe('level');
    expect(model.refuse).toBe('terminal-only');
    expect(model.cursorLabel).toBeNull();
  });
});

describe('live dialog model: dialogs without a key footer', () => {
  const FETCH = screen('measured/zgoda-webfetch-2.1.322.txt');
  const NETWORK = screen('measured/zgoda-siec-2.1.328.txt');
  const NARROW_FETCH = screen('measured/zgoda-webfetch-waski-2.1.311.txt');
  const PLAN_NO_PLAN = screen('measured/exitplanmode-bez-planu-2.1.328.txt');

  it.each([
    ['WebFetch', FETCH, 'Yes, and don\'t ask again for example.com'],
    ['sandbox network', NETWORK, 'Yes, and don\'t ask again for example.org'],
  ])('%s: the options end on a declining one, so the set is whole: Enter at level 2', (_, text, always) => {
    const yes = view(text, { cls: 'permission' });
    expect(yes.cursorLabel).toBe('Yes');
    expect(hasEnter(yes)).toBe(true);
    expect(yes.lasting).toBeUndefined();
    const lasting = view(moveCursor(text, `2. ${always}`), { cls: 'permission' });
    expect(lasting.cursorLabel).toBe(always);
    expect(hasEnter(lasting)).toBe(true);
    expect(lasting.lasting).toBe(true);
    expect(hasEnter(view(text, { cls: 'permission', level: 1 }))).toBe(false);
  });

  it('a narrow pane: the last option wraps over three rows and still ends the screen', () => {
    const always = view(moveCursor(NARROW_FETCH, '2. Yes, and don\'t ask'), { cls: 'permission' });
    expect(always.cursorLabel).toBe('Yes, and don\'t ask again for example.com');
    expect(always.lasting).toBe(true);
    const no = view(moveCursor(NARROW_FETCH, '3. No, and tell Claude'), { cls: 'permission' });
    expect(no.cursorLabel).toBe('No, and tell Claude what to do differently (esc)');
    expect(hasEnter(no)).toBe(true);
  });

  it('exit plan mode without a plan: Enter; without its last option row the set is cut', () => {
    const model = view(PLAN_NO_PLAN, { cls: 'permission' });
    expect(model.cursorLabel).toBe('Yes, and switch to default (ask each time) for this session');
    expect(hasEnter(model)).toBe(true);
    const cut = view(dropLines(PLAN_NO_PLAN, '2. No'), { cls: 'permission' });
    expect(hasEnter(cut)).toBe(false);
    expect(cut.why).toBe('options-cut');
  });

  it('a row after the last option that does not continue its label: the set is not proven whole', () => {
    const model = view(`${FETCH}\n\n      More text under the options`, { cls: 'permission' });
    expect(hasEnter(model)).toBe(false);
    expect(model.why).toBe('options-cut');
  });
});

describe('live dialog model: questions', () => {
  it('long option descriptions: Enter at level 1, the label without its description', () => {
    const model = view(LONG_QUESTION, { cls: 'input', level: 1 });
    expect(hasEnter(model)).toBe(true);
    expect(model.cursorLabel).toBe('Refresh on open (recommended)');
    expect(model.hiddenAbove).toBeUndefined();
    expect(model.enter).toBe('choose');
  });

  it('the same form with its top rule above the pane edge: Enter at level 1, `hiddenAbove: null`', () => {
    const rows = lines(LONG_QUESTION);
    const cut = rows.slice(rows.findIndex((line) => line.startsWith('│ The atlas demo'))).join('\n');
    const model = view(cut, { cls: 'input', level: 1 });
    expect(hasEnter(model)).toBe(true);
    expect(model.hiddenAbove).toBeNull();
    expect(model.cursorLabel).toBe('Refresh on open (recommended)');
  });

  it('a description under the cursor option cut by `…`: not part of the label, Enter stays', () => {
    const cut = LONG_QUESTION.replace('keeps the counter in sync with\n', 'keeps the counter in sync…\n');
    expect(cut).not.toBe(LONG_QUESTION);
    const model = view(cut, { cls: 'input', level: 1 });
    expect(hasEnter(model)).toBe(true);
    expect(model.cursorLabel).toBe('Refresh on open (recommended)');
  });

  it('the same geometry as a permission: no Enter at level 1', () => {
    expect(hasEnter(view(LONG_QUESTION, { cls: 'permission', level: 1 }))).toBe(false);
  });

  it('a scroll marker on an option row (hidden options): no Enter', () => {
    const scrolled = LONG_QUESTION.replace('  2. Keep the schedule', '↓ 2. Keep the schedule');
    const model = view(scrolled, { cls: 'input', level: 1 });
    expect(hasEnter(model)).toBe(false);
    expect(model.refuse).toBe('unreadable');
  });

  it('multi-select form: the cursor moving from option 1 to 2 changes the fingerprint', () => {
    const first = view(MULTI, { cls: 'input', level: 1 });
    const second = view(moveCursor(MULTI, '2. [ ] Polewa'), { cls: 'input', level: 1 });
    expect(first.print).not.toBe(second.print);
    expect(second.cursorLabel).toBe('[ ] Polewa');
  });

  it('multi-select form: two screens that differ only in the `⏺` line above the dialog share the fingerprint', () => {
    const other = MULTI.replace("⏺ Declined to answer Claude's questions:", "· Declined to answer Claude's questions:");
    expect(other).not.toBe(MULTI);
    expect(view(other, { cls: 'input' }).print).toBe(view(MULTI, { cls: 'input' }).print);
  });

  it('multi-select form: the label under the cursor with its checkbox, Enter toggles it', () => {
    const model = view(MULTI, { cls: 'input', level: 1 });
    expect(model.cursorLabel).toBe('[ ] Posypka');
    expect(hasEnter(model)).toBe(true);
    expect(model.enter).toBe('toggle');
  });

  it('multi-select form: the cursor on the Submit row, Enter submits the form', () => {
    // The geometry of the cursor on Submit as measured: `❯` in column 0, the word in the label column.
    const onSubmit = replaceLine(MULTI.replace('❯ 1. [ ] Posypka', '  1. [ ] Posypka'), '     Submit', '❯    Submit');
    const model = view(onSubmit, { cls: 'input', level: 1 });
    expect(hasEnter(model)).toBe(true);
    expect(model.cursorLabel).toBe('Submit');
    expect(model.enter).toBe('submit');
  });

  it('`❯` at the start of an option description: the cursor is off the options, no Enter', () => {
    const model = view(moveCursor(LONG_QUESTION, 'The card refreshes the label'), { cls: 'input', level: 1 });
    expect(hasEnter(model)).toBe(false);
    expect(model.why).toBe('cursor-off-options');
    expect(model.cursorLabel).toBeNull();
  });

  it('`❯` before a description that reads "Next": not the Next row of a form, no Enter', () => {
    const single = replaceLine(LONG_QUESTION, '     a short note about it.', '     Next');
    expect(view(moveCursor(single, 'Next'), { cls: 'input', level: 1 }).why).toBe('cursor-off-options');
    // A multi-select form draws its Next row in the label column; a description stands further right.
    const multi = replaceLine(MULTI, '         Polewa', '         Next');
    expect(view(moveCursor(multi, 'Next'), { cls: 'input', level: 1 }).why).toBe('cursor-off-options');
  });

  it('notes editing mode: no model', () => {
    expect(liveDialogView(screen('dialog-askuserquestion-notes.txt'), input({ cls: 'input' }))).toBeNull();
  });

  it('the form is known by its key footer: words of a permission footer in the question or a description', () => {
    // The question reads like the line of a permission dialog; the form is still in notes editing mode.
    const notes = screen('dialog-askuserquestion-notes.txt').replace('Pomiar C — który wariant?', 'Do you want to proceed?');
    expect(liveDialogView(notes, input({ cls: 'input' }))).toBeNull();
    // A description with a footer phrase keeps the label of a question form: the cursor row alone.
    const described = LONG_QUESTION.replace('needs no scheduled step.', 'needs no step, tab to amend.');
    expect(view(described, { cls: 'input', level: 1 }).cursorLabel).toBe('Refresh on open (recommended)');
  });
});

describe('live dialog model: side keys under the tab switch footer of a question form', () => {
  /** A tab of a several-question form in the `Ask` look (CLI 2.1.341): its footer reads `←/→ to switch`. */
  const TABS = screen('measured/wielopytaniowy-jednokrotne-2.1.341.txt');
  const SIDE = ['left', 'right'];
  const ARROWS = expect.arrayContaining(['up', 'down']);

  it.each([
    ['a question at level 1', { cls: 'input', level: 1 }],
    ['a consent dialog at level 2', { cls: 'permission', level: 2 }],
    ['class `other` at level 2', { cls: 'other', level: 2 }],
  ] as const)('`←/→ to switch` in the footer, %s: the arrows and the side keys, also on the wire', (_name, args) => {
    const model = view(TABS, args);
    expect(model.keys).toEqual(ARROWS);
    expect(model.extraKeys).toEqual(SIDE);
    expect(herdrDialogLiveSchema.parse(liveDialogWire(model, 'lv:0123456789ab', 0)).extraKeys).toEqual(SIDE);
  });

  it('a footer wrapped right before the dot after the segment keeps the side keys', () => {
    const wrapped = TABS.replace('←/→ to switch · ', '←/→ to switch\n  · ');
    expect(wrapped).not.toBe(TABS);
    expect(view(wrapped, QUESTION).extraKeys).toEqual(SIDE);
  });

  it.each([
    ['`←/→ to adjust`', TABS.replace('←/→ to switch', '←/→ to adjust')],
    ['`← to change usage`', TABS.replace('←/→ to switch', '← to change usage')],
    ['no arrow segment', TABS.replace(' · ←/→ to switch', '')],
    ['the segment in an option description, not in the footer',
      TABS.replace(' · ←/→ to switch', '').replace('       Czekolada\n', '       ←/→ to switch\n')],
    ['the segment split by a wrap over two footer rows', TABS.replace('←/→ to switch', '←/→ to\n  switch')],
    ['a longer segment wrapped right after the words', TABS.replace('←/→ to switch', '←/→ to switch\n  modes')],
    ['the auto mode teaching dialog (`←/→ to change usage`)', screen('dialog-automode-teach-2.1.258.txt')],
  ])('%s: the arrows without side keys', (_name, text) => {
    expect(text).not.toBe(TABS);
    const model = view(text, QUESTION);
    expect(model.keys).toEqual(ARROWS);
    expect(model.extraKeys).toBeUndefined();
    expect(liveDialogWire(model, 'lv:0123456789ab', 0)).not.toHaveProperty('extraKeys');
  });

  it.each([['permission'], ['other'], [null]] as const)(
    'class %s at level 1 under `←/→ to switch`: the arrows without Enter, and the side keys',
    (cls) => {
      const model = view(TABS, { cls, level: 1 });
      expect(model.keys).toEqual([LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS]);
      expect(model.extraKeys).toEqual(SIDE);
    },
  );
});

describe('live dialog model: the free-text row and the `ctrl+g` footer of a question form', () => {
  it('the cursor on "Type something" with "ctrl+g to edit in Vim" in the footer: a model with Esc and arrows', () => {
    const model = view(FORM_FREE_TEXT, QUESTION);
    expect(model.keys).toEqual([LIVE_ESCAPE_KEY, ...LIVE_NAVIGATION_KEYS]);
    expect(model.why).toBe('free-text');
    expect(model.refuse).toBe('terminal-only');
    expect(model.cursorLabel).toBeNull();
  });

  it('the free-text row without the `ctrl+g` footer and in a one-question form: no Enter, `free-text`', () => {
    expect(view(moveCursor(MULTI, '4. [ ] Type something'), QUESTION).why).toBe('free-text');
    expect(view(moveCursor(LONG_QUESTION, '3. Type something.'), QUESTION).why).toBe('free-text');
  });

  it('the `Ask` look (Claude Code 2.1.339+): the cursor on "Type something else" has no Enter, `free-text`', () => {
    const multi = screen('measured/multiselect-2.1.341.txt');
    const single = screen('measured/pytanie-jednokrotne-2.1.341.txt');
    expect(view(moveCursor(multi, '4. [ ] Type something else'), QUESTION).why).toBe('free-text');
    expect(view(moveCursor(single, '4. Type something else'), QUESTION).why).toBe('free-text');
    expect(hasEnter(view(multi, QUESTION))).toBe(true);
  });

  it('the `Ask` look, real screen: the free-text row footer `enter to confirm · ctrl+g …` gives no Enter', () => {
    const freeText = screen('measured/multiselect-wolny-tekst-2.1.341.txt');
    const model = view(freeText, QUESTION);
    expect(model.why).toBe('free-text');
    expect(hasEnter(model)).toBe(false);
    const noBar = freeText.replace('  Ask · Toppings', '');
    expect(view(noBar, QUESTION).why).not.toBe('free-text');
  });

  it('an option of the author that reads "Type something" above other numbered options: Enter stays', () => {
    const authored = LONG_QUESTION.replace('❯ 1. Refresh on open (recommended)', '❯ 1. Type something');
    expect(authored).not.toBe(LONG_QUESTION);
    expect(hasEnter(view(authored, QUESTION))).toBe(true);
  });

  it('the last option of a preview form that reads "Type something": Enter stays (that variant has no free-text row)', () => {
    const authored = moveCursor(PREVIEW, '3. Wersjonowany RPC').replace('3. Wersjonowany RPC', '3. Type something. ');
    expect(authored).toContain('❯ 3. Type something.');
    expect(hasEnter(view(authored, QUESTION))).toBe(true);
  });

  it('the cursor on Submit with `ctrl+g` in the footer: a model with Enter that submits the form', () => {
    const model = view(FORM_SUBMIT, QUESTION);
    expect(hasEnter(model)).toBe(true);
    expect(model.cursorLabel).toBe('Submit');
    expect(model.enter).toBe('submit');
  });

  it('the cursor on an option of the measured form: Enter toggles it', () => {
    const model = view(FORM, QUESTION);
    expect(model.cursorLabel).toBe('[ ] Header');
    expect(model.enter).toBe('toggle');
  });

  it('`ctrl+g` next to a notes field: no model, by the footer marker or by the preview frame alone', () => {
    expect(liveDialogView(NOTES, input({ cls: 'input' }))).toBeNull();
    const frameOnly = dropLines(NOTES.replace(' · n to add notes', ''), 'Notes:');
    expect(frameOnly).not.toContain('n to add notes');
    expect(liveDialogView(frameOnly, input({ cls: 'input' }))).toBeNull();
  });
});

describe('live dialog verify read after a key on a question form', () => {
  /** What the read after the key saw: the view of `text` judged as a question. */
  const sight = (text: string): LiveSight => ({
    view: view(text, QUESTION), bind: 'session', shape: 'degraded', cliDialog: 'input',
  });
  const before = (): LiveDialogView => view(FORM, QUESTION);

  it('Enter checks the first box and the tab glyph turns from ☐ to ☒: `changed`', () => {
    expect(liveVerifyOutcome(before(), FORM_CHECKED, sight(FORM_CHECKED))).toBe('changed');
  });

  it('a form with another tab label after the key: `other-dialog`', () => {
    const other = replaceLine(FORM_CHECKED, '←  ☒ Parts  ✔ Submit  →', '←  ☒ Sides  ✔ Submit  →');
    expect(liveVerifyOutcome(before(), other, sight(other))).toBe('other-dialog');
  });

  it('the `Ask` look: the next tab with the tab before it marked answered (` ✔`) is the same form, `changed`', () => {
    const after = FORM_TABS_NEXT.replace('Ask  Flavor   Cup', 'Ask  Flavor ✔   Cup');
    expect(after).not.toBe(FORM_TABS_NEXT);
    expect(liveVerifyOutcome(view(FORM_TABS, QUESTION), after, sight(after))).toBe('changed');
  });

  it('the `Ask` look: the same words split into other tabs after the key: `other-dialog`', () => {
    const before = FORM_TABS.replace('Ask  Flavor   Cup', 'Ask  Red   Blue Cup');
    const after = FORM_TABS_NEXT.replace('Ask  Flavor   Cup', 'Ask  Red Blue   Cup');
    expect(before).not.toBe(FORM_TABS);
    expect(after).not.toBe(FORM_TABS_NEXT);
    expect(liveVerifyOutcome(view(before, QUESTION), after, sight(after))).toBe('other-dialog');
  });

  it('the `Ask` look: a tab bar with another tab name after the key: `other-dialog`', () => {
    const after = FORM_TABS_NEXT.replace('Ask  Flavor   Cup', 'Ask  Color ✔   Cup');
    expect(after).not.toBe(FORM_TABS_NEXT);
    expect(liveVerifyOutcome(view(FORM_TABS, QUESTION), after, sight(after))).toBe('other-dialog');
  });

  it('a consent dialog after the form: `other-dialog`', () => {
    const consent: LiveSight = { view: view(EDIT, { cls: 'permission' }), bind: 'session', shape: 'no-card',
      cliDialog: 'permission' };
    expect(liveVerifyOutcome(before(), EDIT, consent)).toBe('other-dialog');
    expect(liveVerifyOutcome(before(), EDIT, 'channel')).toBe('other-dialog');
  });
});

describe('live dialog model: dialogs with their own card and start dialogs', () => {
  /** The trust card with its button: the recogniser of today's card decision. */
  const trustCard = (text: string): boolean => {
    const resolution = resolveOptions(text, null);
    return resolution.status === 'no-jsonl' && resolution.knownDialog === 'trust';
  };
  /** The pause card with buttons: layer 2 with the keys of the measured pause. */
  const pauseCard = (text: string): boolean => layer2Verdict(readBlock(text), 'dialog').kind === 'choices';

  it('a recognised trust dialog and a recognised pause have their own card: no model', () => {
    expect(trustCard(TRUST)).toBe(true);
    expect(liveDialogView(TRUST, input({ cls: 'dialog', ownCard: trustCard(TRUST) }))).toBeNull();
    expect(pauseCard(PAUSE)).toBe(true);
    expect(liveDialogView(PAUSE, input({ cls: 'dialog', ownCard: pauseCard(PAUSE) }))).toBeNull();
  });

  it('a trust variant the parser does not recognise: a model with Esc and Enter', () => {
    // The parser knows the trust dialog by its question sentence, so the variant rewords that sentence.
    const variant = TRUST.replace('Is this a project you created or one you trust?', 'Is this a project you know?');
    expect(trustCard(variant)).toBe(false);
    const model = view(variant, { cls: 'dialog', level: 1, ownCard: trustCard(variant) });
    expect(model.cursorLabel).toBe('No, exit');
    expect(hasEnter(model)).toBe(true);
    expect(model.lasting).toBeUndefined();
    const yes = view(moveCursor(variant, 'Yes, I trust this folder'), { cls: 'dialog', level: 1 });
    expect(yes.lasting).toBe(true);
  });

  it('a numbered row next to a cursor row without a digit is not an option without digits: no Enter', () => {
    const variant = TRUST.replace('Is this a project you created or one you trust?', 'Is this a project you know?')
      .replace('   Yes, I trust this folder', '   2. Yes, I trust this folder');
    const model = view(variant, { cls: 'dialog', level: 1 });
    expect(hasEnter(model)).toBe(false);
    expect(model.refuse).toBe('unreadable');
  });

  it('a pause the parser does not recognise: a model with Esc, no proof of the option set, no Enter', () => {
    const variant = PAUSE.replace('    2. Edit prompt and retry with Opus 5.5', '    2. Try again later');
    expect(pauseCard(variant)).toBe(false);
    const model = view(variant, { cls: 'dialog', level: 1, ownCard: pauseCard(variant) });
    expect(model.keys).toContain(LIVE_ESCAPE_KEY);
    expect(hasEnter(model)).toBe(false);
    expect(model.refuse).toBe('unreadable');
  });

  it('the recognised pause without a card with buttons: a model, Enter proven by the closed option set', () => {
    const model = view(PAUSE, { cls: 'dialog', level: 1, ownCard: false });
    expect(model.cursorLabel).toBe('Switch to Opus 4.8');
    expect(hasEnter(model)).toBe(true);
  });

  it('the external imports start dialog: a model bound to the pane, Enter at level 1', () => {
    const model = view(IMPORTS, { start: 'external-imports', level: 1 });
    expect(model.bind).toBe('pane');
    expect(model.cursorLabel).toBe('No, disable external imports');
    expect(hasEnter(model)).toBe(true);
    expect(model.lasting).toBeUndefined();
    const yes = view(screen('kontrolny/importy-zewnetrzne-po-down-2.1.332.txt'), { start: 'external-imports' });
    expect(yes.cursorLabel).toBe('Yes, allow external imports');
    expect(yes.lasting).toBe(true);
  });

  it('the external imports start dialog of CLI 2.1.341 (lower-case footer): the same model, Enter at level 1', () => {
    const model = view(IMPORTS_341, { start: 'external-imports', level: 1 });
    expect(model.bind).toBe('pane');
    expect(model.cursorLabel).toBe('No, disable external imports');
    expect(hasEnter(model)).toBe(true);
    expect(model.lasting).toBeUndefined();
  });

  it('an unknown start dialog: a model bound to the pane, with the consent guards', () => {
    const one = view(BYPASS, { start: null, level: 1 });
    expect(one.bind).toBe('pane');
    expect(hasEnter(one)).toBe(false);
    expect(hasEnter(view(BYPASS, { start: null, level: 2, consent: OFF }))).toBe(true);
    expect(hasEnter(view(BYPASS, { start: null, level: 2, consent: CLEAR }))).toBe(true);
    expect(view(EDIT, { cls: 'permission' }).bind).toBe('session');
  });

  it('"Teach auto mode": a model, lasting', () => {
    const model = view(screen('dialog-automode-teach-2.1.258.txt'), { cls: 'dialog', level: 1 });
    expect(model.cursorLabel).toBe('Also scan shell history    [✔]');
    expect(hasEnter(model)).toBe(true);
    expect(model.lasting).toBe(true);
  });

  it('"Background work is running": a model, Enter, nothing lasting', () => {
    const model = view(screen('kontrolny/wyjscie-tlo-2.1.322.txt'), { cls: 'dialog', level: 1 });
    expect(model.cursorLabel).toBe('Exit and stop tasks');
    expect(hasEnter(model)).toBe(true);
    expect(model.lasting).toBeUndefined();
  });

  it('the `/model` picker: Enter sets the default model, so `lasting`', () => {
    const model = view(screen('kontrolny/picker-model-klucz-api-2.1.322.txt'), { cls: 'dialog', level: 1 });
    expect(model.cursorLabel).toMatch(/^Sonnet ✔ +Sonnet 5\.5 · Efficient for routine tasks/u);
    expect(hasEnter(model)).toBe(true);
    expect(model.lasting).toBe(true);
  });

  it('level 0 and a card with buttons: no model', () => {
    expect(liveDialogView(EDIT, input({ level: 0, cls: 'permission' }))).toBeNull();
    expect(liveDialogView(EDIT, input({ cls: 'permission', ownCard: true }))).toBeNull();
  });

  it('a screen without a dialog: no model', () => {
    expect(liveDialogView(screen('composer-empty-2.1.258.ansi.txt'), input())).toBeNull();
    expect(liveDialogView('', input())).toBeNull();
  });
});

describe('live dialog model: fingerprint and wire', () => {
  it('the auto-deny countdown ticks in the text but not in the fingerprint', () => {
    const later = COUNTDOWN.replace('request in 1:38,', 'request in 1:37,');
    expect(later).not.toBe(COUNTDOWN);
    const before = view(COUNTDOWN, { cls: 'permission' });
    const after = view(later, { cls: 'permission' });
    expect(after.print).toBe(before.print);
    expect(after.text).not.toBe(before.text);
  });

  it('the region starts under the top rule and ends on the last footer line', () => {
    const model = view(EDIT, { cls: 'permission' });
    const text = model.text.split('\n');
    expect(text[0]).toBe(' Edit file');
    expect(text.at(-1)).toBe(' Esc to cancel · Tab to amend');
    expect(model.text).not.toContain('⏺');
  });

  it('a rule of the same width with a response above the top rule: scrollback, the region stays the dialog', () => {
    /** The screen with the first rule repeated above itself and a response line under the copy. */
    const withResponse = (text: string, response: string): string => {
      const rows = lines(text);
      const rule = rows.findIndex((line) => line.trim().startsWith('────'));
      return [...rows.slice(0, rule), rows[rule] ?? '', response, '', ...rows.slice(rule)].join('\n');
    };
    const plain = view(EDIT, { cls: 'permission' });
    const a = view(withResponse(EDIT, '⏺ Old response A'), { cls: 'permission' });
    const b = view(withResponse(EDIT, '⏺ Old response B'), { cls: 'permission' });
    expect(a.text).toBe(plain.text);
    expect(a.print).toBe(plain.print);
    expect(b.print).toBe(a.print);
    // The plan dialog keeps its own top: the rule with the plan title under it, not the copy above.
    const plan = view(withResponse(PLAN, '⏺ Old response A'), { cls: 'permission' });
    expect(plan.text.trimStart()).toMatch(/^Ready to code\?/u);
    expect(plan.print).toBe(view(PLAN, { cls: 'permission' }).print);
  });

  it('every model of the table passes the contract schema', () => {
    const models: (LiveDialogView | null)[] = [
      liveDialogView(EDIT, input({ cls: 'permission' })),
      liveDialogView(EDIT, input({ cls: 'permission', level: 1 })),
      liveDialogView(CUT_EDIT, input({ cls: 'permission' })),
      liveDialogView(TALL_BASH, input({ cls: 'permission' })),
      liveDialogView(LONG_QUESTION, input({ cls: 'input', level: 1 })),
      liveDialogView(MULTI, input({ cls: 'input' })),
      liveDialogView(IMPORTS, input({ start: 'external-imports' })),
    ];
    for (const model of models) {
      expect(model).not.toBeNull();
      if (model === null) continue;
      const wire = liveDialogWire(model, 'lv:0123456789ab', 4);
      expect(herdrDialogLiveSchema.parse(wire)).toEqual(wire);
      const keys: readonly DialogLiveKey[] = wire.keys;
      expect(wire.cursorLabel === null).toBe(!keys.includes(LIVE_ENTER_KEY));
    }
  });
});

describe('live dialog model: a numbered draft in the prompt field', () => {
  /** The registry classes and levels under which a numbered dialog gets Enter today. */
  const CLASSES = [['permission', 2], ['dialog', 1], ['input', 1]] as const;
  /** A reply above the prompt field whose top rule carries `header`, and the field rows under it. */
  const headedField = (header: string, ...field: string[]): string => (
    ['⏺ Done.', '', header, ...field, '─'.repeat(60)].join('\n')
  );
  /**
   * A measured prompt field (CLI 2.1.328) with its entry replaced by `entry`: the rows between the field header (a
   * history entry, or lines hidden above) and the closing rule. A field whose first row is its `❯` keeps the `❯` and
   * the character after it (a no-break space in the wide capture), so only the entry text changes.
   */
  const fieldWith = (name: string, ...entry: string[]): string => {
    const rows = lines(screen(join('queue', 'measured', name)));
    const header = rows.findLastIndex((row) => /History \d+\/\d+|↑ \d+ more/u.test(row));
    const end = rows.findLastIndex((row) => row.startsWith('────'));
    if (header === -1 || end <= header) throw new Error(`no prompt field with a header in ${name}`);
    const first = rows[header + 1] ?? '';
    const [head = '', ...rest] = entry;
    const kept = first.startsWith('❯') ? first.slice(0, 2) : '';
    return [...rows.slice(0, header + 1), `${kept}${head}`, ...rest, ...rows.slice(end)].join('\n');
  };
  /**
   * A measured prompt field with `entry` typed into it and nothing on screen from the field's second row down (no
   * bottom rule): the `❯` keeps the character after it, a no-break space on CLI 2.1.283 and 2.1.328.
   */
  const openField = (name: string, ...entry: string[]): string => {
    const rows = lines(screen(name));
    const prompt = rows.findLastIndex((row) => row.startsWith('❯'));
    if (prompt === -1) throw new Error(`no prompt field in ${name}`);
    const [head = '', ...rest] = entry;
    return [...rows.slice(0, prompt), `${(rows[prompt] ?? '').slice(0, 2)}${head}`, ...rest].join('\n');
  };
  const DRAFTS = [
    ['nothing under the field', DRAFT],
    ['a line under the field that starts with a key', `${DRAFT}\n  esc to interrupt`],
    ['the status line under the field', `${DRAFT}\n  ⏵⏵ auto mode on (shift+tab to cycle)`],
    ['a question above the options', promptWith('❯ Do you want to proceed?', '  1. Yes', '  2. No')],
    ['the draft ends on a declining option', promptWith('❯ 1. Yes, proceed', '  2. No')],
    ['a history entry in the field', headedField(`─── History 3/3 ${'─'.repeat(44)}`, '❯ 1. Yes', '  2. No')],
    ['the field cut at the top', headedField(`─── ↑ 3 more ${'─'.repeat(47)}`, '  ❯ 1. Yes', '    2. No')],
    ['a measured field cut at the top', fieldWith('zabranie-dlugie-po-up-2.1.328.txt', '  ❯ 1. Yes', '    2. No')],
    [
      'a measured field cut at the top, the draft without `❯`',
      fieldWith('zabranie-dlugie-po-up-2.1.328.txt', '  1. Yes', '  2. No'),
    ],
    [
      'a measured history entry cut at the top (26 columns)',
      fieldWith('zabranie-historia-po-up-2.1.328.txt', '  ❯ 1. Yes', '    2. No'),
    ],
    [
      'a measured history entry under a sent prompt that starts with `❯`',
      fieldWith('zabranie-historia-szeroki-po-up-2.1.328.txt', '1. Yes', '  2. No'),
    ],
    ['the bottom rule off screen', DRAFT.slice(0, DRAFT.lastIndexOf('\n'))],
    ['the bottom rule off screen, a name on the top rule', `⏺ Done.\n\n──── atlas ${'─'.repeat(49)}\n❯ 1. Yes\n  2. No`],
    [
      'a measured field with a no-break space after `❯`, the bottom rule off screen',
      openField(join('queue', 'measured', 'zabranie-szeroki-po-up-2.1.328.txt'), '1. Yes', '  2. No'),
    ],
    [
      'a measured field read with attributes, the bottom rule off screen',
      openField('composer-region-one-line-2.1.283.ansi.txt', '1. Yes', '  2. No'),
    ],
  ] as const;

  it.each(DRAFTS)('%s: no live card under any class, `prompt-field`, a key goes to the field', (_name, text) => {
    for (const [cls, level] of CLASSES) {
      expect(liveDialogView(text, input({ cls, level })), cls).toBeNull();
      expect(liveDialogWhy(text, { level, place: { kind: 'session', cliDialog: cls }, consent: OFF }), cls)
        .toBe('prompt-field');
    }
    expect(promptFieldTakesKeys(text)).toBe(true);
  });

  // Dialogs that draw their cursor in column 0, with the key footer off screen as under an open prompt field.
  const COLUMN_ZERO = [
    ['the plan dialog on its first option', dropLines(screen('dialog-exitplanmode.txt'), 'ctrl+g to edit')],
    [
      'a question form on its first option',
      dropLines(screen('measured/pytanie-jednokrotne-2.1.328.txt'), 'Enter to select'),
    ],
    [
      'a question form on the option right under its inner rule',
      dropLines(screen('queue/measured/zabranie-formularz-po-down-2.1.328.txt'), 'Enter to select', 'navigate ·', 'in Nvim'),
    ],
  ] as const;

  it.each(COLUMN_ZERO)('%s, its footer off screen: the card stands under any class, a key goes to it',
    (_name, text) => {
      for (const [cls, level] of CLASSES) expect(liveDialogView(text, input({ cls, level })), cls).not.toBeNull();
      expect(promptFieldTakesKeys(text)).toBe(false);
    });
});

describe('live dialog model: why a screen gives no live card', () => {
  const ON_SCREEN = { level: 2, place: { kind: 'session', cliDialog: 'input' }, consent: OFF } as const;
  const cases = SCREEN_WHY_CASES;

  it.each(cases)('%s', (why, text) => {
    expect(liveDialogWhy(text, ON_SCREEN)).toBe(why);
  });

  it('every reason of the closed list has its case', () => {
    expect(cases.map(([why]) => why).sort()).toEqual([...LIVE_SCREEN_WHYS].sort());
  });
});

describe('live dialog model: the adapter passes its input on as it is', () => {
  // An input whose fields come from a class prototype: a copy by spread would drop `place` and `consent`.
  class Input {
    readonly level = 2 as const;
    readonly ownCard = false;
    get place(): LiveDialogInput['place'] { return { kind: 'session', cliDialog: 'input' }; }
    get consent(): LiveConsentFacts { return OFF; }
  }

  it('reads the getters of a class instance like the fields of a plain object', () => {
    const text = ' Do you want to proceed?\n ❯ 1. Yes\n   2. No\n\n Esc to cancel';
    const plain: LiveDialogInput = { level: 2, ownCard: false, place: { kind: 'session', cliDialog: 'input' }, consent: OFF };
    const view = liveDialogView(text, plain);
    expect(view).not.toBeNull();
    expect(liveDialogView(text, new Input())).toEqual(view);
  });
});

describe('live card standing: the driver facts are read in order', () => {
  it('reads the shown card after the active card, so a hold made while reading it counts', () => {
    const active = {} as ActiveReq;
    let shown: Shown | null = null;
    const standing = standingOf({
      channel: () => ({ read: false, holds: false }),
      activeReq: () => {
        shown = { active, kind: 'held', toolUse: false, at: 0 };
        return null;
      },
      shown: () => shown,
      now: () => 1,
    });
    expect(standing).toEqual({ kind: 'held' });
  });
});

describe('live card standing: a card the phone cannot operate is a card without buttons', () => {
  const terminal = (label: string): QuestionOption => ({ label, terminalOnly: true, role: 'answer' });
  const TEXT_ROW: QuestionOption = { label: 'Type something else', role: 'custom' };
  const EXIT: QuestionOption = { label: 'Chat about this', role: 'exit' };
  const question = (...options: QuestionOption[]) => (
    { question: 'Which one?', header: 'Pick', multiSelect: false, options }
  );
  const asked = (channel: 'keys' | 'hook', ...questions: ReturnType<typeof question>[]): DriverEvent => (
    { type: 'question-request', reqId: 'q', questions, channel }
  );
  const plan = (alwaysLabel?: string): DriverEvent => ({
    type: 'permission-request', reqId: 'p', toolName: 'ExitPlanMode', input: {}, displayText: 'Exit plan mode?',
    ...(alwaysLabel === undefined ? {} : { alwaysLabel }),
  });

  const CASES: readonly [string, Shown['kind'], DriverEvent][] = [
    ['an option of the author without a role', 'own', asked('keys', question({ label: 'First' }))],
    ['answers in the terminal only and the free-text row, answered by a key', 'terminal',
      asked('keys', question(terminal('A'), TEXT_ROW))],
    ['answers in the terminal only, answered through the hook, which takes free text', 'own',
      asked('hook', question(terminal('A'), terminal('B')))],
    ['answers in the terminal only and the exit of a one-question card', 'own',
      asked('keys', question(terminal('A'), EXIT))],
    ['the exit in the terminal only', 'terminal', asked('keys', question(terminal('A'), { ...EXIT, terminalOnly: true }))],
    ['the exit on a card of two questions', 'terminal',
      asked('keys', question(terminal('A'), EXIT), question(terminal('B')))],
    ['a plan card with its auto option', 'own', plan('Yes, and use auto mode')],
    ['a plan card whose auto option is blank', 'degraded', plan('  ')],
    ['a plan card without it', 'degraded', plan()],
    ['a permission card of another tool without an "always" option', 'own',
      { type: 'permission-request', reqId: 'b', toolName: 'Bash', input: { command: 'ls' }, displayText: 'ls' }],
  ];

  it.each(CASES)('%s: %s', (_name, kind, event) => {
    expect(kindOf({} as ActiveReq, event)).toBe(kind);
  });
});
