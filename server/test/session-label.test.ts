import { describe, expect, it } from 'vitest';

import { labelFromPrompt } from '../src/session-label.ts';

// The card label from a prompt or a Claude Code title: whole words up to the word and length limits, a single word
// longer than the limit cut with an ellipsis. The app's rename field mirrors these limits.
describe('labelFromPrompt', () => {
  it('keeps a one-word prompt of 48 characters whole', () => {
    expect(labelFromPrompt('a'.repeat(48))).toBe('a'.repeat(48));
  });

  it('cuts a one-word prompt of 49 characters to 47 and an ellipsis', () => {
    expect(labelFromPrompt('a'.repeat(49))).toBe(`${'a'.repeat(47)}…`);
  });

  it('keeps eight words that fit and drops the ninth', () => {
    expect(labelFromPrompt('one two three four five six seven eight')).toBe('one two three four five six seven eight');
    expect(labelFromPrompt('one two three four five six seven eight nine'))
      .toBe('one two three four five six seven eight');
  });

  it('drops whole words that would pass the length limit, never cutting one in the middle', () => {
    // Words of 9 characters: five need 49 characters, one past the limit, so four stay (39).
    expect(labelFromPrompt('aaaaaaaaa bbbbbbbbb ccccccccc ddddddddd eeeeeeeee fffffffff'))
      .toBe('aaaaaaaaa bbbbbbbbb ccccccccc ddddddddd');
  });

  it('folds whitespace and gives null for a prompt without a word', () => {
    expect(labelFromPrompt('a\n\nb   c')).toBe('a b c');
    expect(labelFromPrompt('   ')).toBeNull();
  });
});
