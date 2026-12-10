/**
 * The `AskUserQuestion` form in the look Claude Code draws from 2.1.339 (`screen/form.ts`, `screen/kinds.ts`,
 * `screen/review.ts`, `cards/roles.ts`): an `Ask · <name>` or `Ask  <tab>   <tab>   Submit` bar over the question,
 * a `Type something else` free-text row, no `Chat about this`, a two-column indent, footers in lower case on 2.1.341
 * and capitalized on 2.1.339 and 2.1.340, the multi-select footer `space to toggle` without `enter to select`, and a
 * review screen of `<tab>:  <answer>` lines over `Submit answers` / `Cancel`.
 *
 * The card from the new look has to equal the card from the old look of the same dialog: header, question text
 * without chrome, answer options without CLI rows, `multiSelect`. Every negative here keeps the fail-closed rule:
 * text the agent wrote is never taken for chrome, and a screen the parser cannot prove gives no digit.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { optionRole } from '../src/herdr/dialogs/cards/roles.ts';
import { askFormOnScreen } from '../src/herdr/dialogs/presence.ts';
import { dialogKind } from '../src/herdr/dialogs/screen/kinds.ts';
import { parseOptions } from '../src/herdr/dialogs/screen/parse.ts';
import type { ScreenDialog } from '../src/herdr/dialogs/screen/parse.ts';
import { isReviewDialog, reviewPairsFrom } from '../src/herdr/dialogs/screen/review.ts';

const DIR = join(import.meta.dirname, 'fixtures', 'herdr', 'measured');
const screen = (name: string): string => readFileSync(join(DIR, name), 'utf8');

function parsed(text: string): ScreenDialog {
  const dialog = parseOptions(text);
  if (dialog === null) throw new Error('no dialog on screen');
  return dialog;
}

/** The card-relevant part of a parse: answer options apart from the CLI rows, by role. */
function card(dialog: ScreenDialog): {
  kind: string; header: string | null; question: string | null; multiSelect: boolean;
  answers: string[]; cliRows: string[];
} {
  return {
    kind: dialog.kind,
    header: dialog.question?.header ?? null,
    question: dialog.question?.question ?? null,
    multiSelect: dialog.multiSelect,
    answers: dialog.options.filter((o) => optionRole(o.label) === 'answer').map((o) => o.label),
    cliRows: dialog.options.filter((o) => optionRole(o.label) !== 'answer').map((o) => optionRole(o.label)),
  };
}

describe('one-question form, new look', () => {
  it.each([
    ['pytanie-jednokrotne-2.1.341.txt', 'Smak lodow', 'Jaki smak lodow?', ['Wanilia', 'Czekolada', 'Truskawka']],
    ['pytanie-jednokrotne-2.1.340.txt', 'Flavor', 'Which ice cream flavor?', ['Vanilla', 'Chocolate', 'Strawberry']],
    ['pytanie-jednokrotne-2.1.339.txt', 'Flavor', 'Which ice cream flavor?', ['Vanilla', 'Chocolate', 'Strawberry']],
  ])('%s → question, the bar is the header, row 4 is the free-text role', (name, header, question, answers) => {
    const dialog = parsed(screen(name));
    expect(card(dialog)).toEqual({
      kind: 'question', header, question, multiSelect: false, answers, cliRows: ['custom'],
    });
    expect(dialog.options.find((o) => o.digit === '4')?.label).toBe('Type something else');
    // Measured on Claude Code 2.1.340: a bare digit answers the new one-question form at once.
    expect(dialog.submit).toBe('digit');
  });

  it('the same card as the old look of the same dialog, apart from the CLI rows', () => {
    const fresh = card(parsed(screen('pytanie-jednokrotne-2.1.341.txt')));
    const old = card(parsed(screen('pytanie-jednokrotne-2.1.328.txt')));
    expect(fresh.answers).toEqual(old.answers);
    expect(old.cliRows).toEqual(['custom', 'exit']);
    expect(fresh.cliRows).toEqual(['custom']);
    // Diacritics differ between the two model runs; the shape does not.
    expect(fresh.header?.normalize('NFD').replace(/\p{M}/gu, '')).toBe(old.header?.normalize('NFD')
      .replace(/\p{M}/gu, ''));
  });
});

describe('several-question form, new look', () => {
  it.each([
    ['wielopytaniowy-jednokrotne-2.1.341.txt', 'Jaki smak lodow?'],
    ['wielopytaniowy-jednokrotne-2.1.340.txt', 'Which ice cream flavor?'],
    ['wielopytaniowy-jednokrotne-2.1.339.txt', 'Which ice cream flavor?'],
    ['wielopytaniowy-multiselect-2.1.341.txt', 'Jaki smak lodow?'],
  ])('%s → header `\'\'` and the question without the bar', (name, question) => {
    expect(card(parsed(screen(name)))).toMatchObject({
      kind: 'question', header: '', question, multiSelect: false, cliRows: ['custom'],
    });
  });

  it('an answered tab in the bar (`Flavor ✔`) is still the bar', () => {
    const text = screen('wielopytaniowy-jednokrotne-2.1.341.txt')
      .replace('  Ask  Smak lodow   Kubek', '  Ask  Smak lodow ✔   Kubek');
    expect(card(parsed(text))).toMatchObject({ header: '', question: 'Jaki smak lodow?' });
  });
});

describe('multi-select form, new look', () => {
  it.each([
    'multiselect-2.1.341.txt', 'multiselect-2.1.340.txt', 'wielopytaniowy-multiselect-zakladka2-2.1.341.txt',
  ])('%s → question kind, multiSelect, plain parse `question: null`', (name) => {
    const dialog = parsed(screen(name));
    expect(dialog.kind).toBe('question');
    expect(dialog.multiSelect).toBe(true);
    expect(dialog.question).toBeNull();
    expect(card(dialog).answers).toEqual(name.includes('2.1.340') ? ['Sprinkles', 'Syrup', 'Nuts']
      : ['Posypka', 'Polewa', 'Orzechy']);
    expect(askFormOnScreen(screen(name))).toBe('form');
  });

  it('the footer `space to toggle` with the navigation footer is a question form, both cases', () => {
    expect(dialogKind('jaki smak?\n1. a\n↑/↓ to navigate · space to toggle · esc to cancel')).toBe('question');
    expect(dialogKind('↑/↓ to navigate · Space to toggle · Esc to cancel'.toLowerCase())).toBe('question');
    // Without the navigation footer the toggle phrase alone is not a form.
    expect(dialogKind('press space to toggle the light')).toBe('other');
  });

  it('a forced single-select read gets the question text the payload cross-check needs', () => {
    const forced = parseOptions(screen('multiselect-2.1.341.txt'), { multiSelect: false });
    expect(forced?.question).toEqual({ header: 'Dodatki', question: 'Ktore dodatki wlaczyc?' });
  });
});

describe('screens of the new form a digit must not answer', () => {
  it('cursor on the free-text row (`enter to confirm · ctrl+g …`) of a single-select form → no question, no confirm', () => {
    const text = screen('pytanie-jednokrotne-2.1.341.txt')
      .replace('  ❯ 1. Wanilia', '    1. Wanilia')
      .replace('    4. Type something else', '  ❯ 4. Type something else')
      .replace('enter to select · esc to cancel', 'enter to confirm · ctrl+g to edit in Nvim · esc to cancel');
    const dialog = parseOptions(text);
    expect(dialog?.kind).not.toBe('confirm');
    expect(dialog?.question ?? null).toBeNull();
  });

  it('cursor on `Submit` of a multi-select form (`enter to confirm`) → no question', () => {
    const text = screen('multiselect-2.1.341.txt')
      .replace('  ❯ 1. [ ] Posypka', '    1. [ ] Posypka')
      .replace('       Submit', '  ❯    Submit')
      .replace('space to toggle', 'enter to confirm');
    const dialog = parseOptions(text);
    expect(dialog?.kind ?? null).not.toBe('confirm');
    expect(dialog?.question ?? null).toBeNull();
  });
});

describe('chrome strings written by the agent stay text', () => {
  it('`Type something else`, `Ask · …` and a bar inside option descriptions stay descriptions', () => {
    const text = screen('pytanie-jednokrotne-2.1.341.txt')
      .replace('       Wanilia\n', '       Type something else\n')
      .replace('       Czekolada\n', '       Ask · Smak lodow\n')
      .replace('       Truskawka\n', '       Ask  Smak   Kubek   Submit\n');
    const dialog = parsed(text);
    expect(dialog.options.map((o) => [o.label, o.description ?? null])).toEqual([
      ['Wanilia', 'Type something else'],
      ['Czekolada', 'Ask · Smak lodow'],
      // Descriptions fold runs of spaces, the bar's included.
      ['Truskawka', 'Ask Smak Kubek Submit'],
      ['Type something else', null],
    ]);
    expect(dialog.question).toEqual({ header: 'Smak lodow', question: 'Jaki smak lodow?' });
    expect(dialog.options.map((o) => optionRole(o.label))).toEqual(['answer', 'answer', 'answer', 'custom']);
  });

  it('an `Ask · …` line in the question body below the bar stays in the question', () => {
    const text = screen('pytanie-jednokrotne-2.1.341.txt')
      .replace('  Jaki smak lodow?\n', '  Ask · Jaki smak lodow?\n');
    expect(parsed(text).question).toEqual({ header: 'Smak lodow', question: 'Ask · Jaki smak lodow?' });
  });

  it('an option labelled `Type something else now` or `Something else` is an answer', () => {
    expect(optionRole('Type something else now')).toBe('answer');
    expect(optionRole('Something else')).toBe('answer');
    expect(optionRole('Type something else')).toBe('custom');
  });
});

describe('review screen, new look', () => {
  it.each([
    'wielopytaniowy-przeglad-2.1.341.txt', 'wielopytaniowy-przeglad-2.1.340.txt',
  ])('%s → the review confirmation the old look gets, with tab → answer pairs', (name) => {
    const text = screen(name);
    const dialog = parsed(text);
    expect(dialog.kind).toBe('confirm');
    expect(dialog.question).toEqual({
      header: '', question: 'Flavor:   Chocolate\nCup:      Small\nTopping:  Coconut',
    });
    expect(dialog.options.map((o) => o.label)).toEqual(['Submit answers', 'Cancel']);
    expect(dialog.multiSelect).toBe(false);
    expect(isReviewDialog(dialog)).toBe(true);
    expect(askFormOnScreen(text)).toBe('form');
    expect(reviewPairsFrom(text)).toEqual([
      { question: 'Flavor', answers: ['Chocolate'] },
      { question: 'Cup', answers: ['Small'] },
      { question: 'Topping', answers: ['Coconut'] },
    ]);
  });

  it('`Submit answers` under a one-question bar or without a bar is not the review', () => {
    const review = screen('wielopytaniowy-przeglad-2.1.341.txt');
    const oneTab = review.replace('  Ask  Flavor ✔   Cup ✔   Topping ✔   Submit', '  Ask · Flavor');
    expect(isReviewDialog(parsed(oneTab))).toBe(false);
    const noBar = review.replace('  Ask  Flavor ✔   Cup ✔   Topping ✔   Submit', '');
    expect(parseOptions(noBar) === null || !isReviewDialog(parsed(noBar))).toBe(true);
  });

  it('an old-look review quoted in the scrollback above the current review: only the current answers', () => {
    const current = screen('wielopytaniowy-przeglad-2.1.341.txt');
    const bar = '  Ask  Flavor ✔   Cup ✔   Topping ✔   Submit';
    const quoted = current.replace(bar, `  Review your answers\n\n   ● Flavor\n     → Vanilla\n\n${bar}`);
    expect(quoted).not.toBe(current);
    expect(reviewPairsFrom(quoted)).toEqual(reviewPairsFrom(current));
  });

  it('a form tab with a colon in the question and author options "Submit answers" / "Cancel" stays a question', () => {
    const form = screen('wielopytaniowy-jednokrotne-2.1.341.txt')
      .replace('  Jaki smak lodow?', '  Action: Which operation should run?')
      .replace('1. Wanilia', '1. Submit answers').replace('       Wanilia', '       Send the form')
      .replace('2. Czekolada', '2. Cancel').replace('       Czekolada', '       Keep editing');
    expect(form).toContain('Action: Which operation should run?');
    const dialog = parsed(form);
    expect(dialog.kind).toBe('question');
    expect(isReviewDialog(dialog)).toBe(false);
  });

  it('a line the review cannot classify gives no pairs', () => {
    const text = screen('wielopytaniowy-przeglad-2.1.341.txt').replace('  Cup:      Small', '  Cup');
    expect(reviewPairsFrom(text)).toBeNull();
  });
});
