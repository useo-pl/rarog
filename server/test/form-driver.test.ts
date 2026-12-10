/**
 * The question form in the `Ask` look (Claude Code 2.1.339 and later) through the driver facade on the shared fakes
 * (`helpers/herdr-driver-atrapy.ts`): the digit card of a several-question form and the check before the digit.
 *
 * The plain text of the several-question bar (`Ask  Smak lodow   Kubek   Dodatek   Submit`) is the same whichever
 * tab is active; only the question under it tells the tab. A tab switched at the desk between the card and the answer
 * must end in `screen-changed` with no key, also when both tabs carry the same option labels.
 */
import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { appendFile } from 'node:fs/promises';
import { join } from 'node:path';
import {
  FIXTURES, makeDriver, questions, toolUseLine, useDriverSandbox, userLine, waitFor,
} from './helpers/herdr-driver-atrapy.ts';

useDriverSandbox();

const TAB1 = readFileSync(join(FIXTURES, 'measured', 'wielopytaniowy-jednokrotne-2.1.341.txt'), 'utf8');
/** Another tab of the same form with the same labels: only the question line differs. */
const OTHER_TAB = TAB1.replace('  Jaki smak lodow?\n', '  Jaki smak sorbetu?\n');

const option = (label: string): Record<string, string> => ({ label, description: label });
const INPUT = {
  questions: [
    { question: 'Jaki smak lodow?', header: 'Smak lodow', multiSelect: false,
      options: ['Wanilia', 'Czekolada', 'Truskawka'].map(option) },
    { question: 'Jaki smak sorbetu?', header: 'Kubek', multiSelect: false,
      options: ['Wanilia', 'Czekolada', 'Truskawka'].map(option) },
  ],
};

describe('several-question form in the `Ask` look on the digit channel', () => {
  async function standingTab1(): Promise<Awaited<ReturnType<typeof makeDriver>>> {
    const fx = await makeDriver({ transcript: userLine('zapytaj mnie'), deps: { screenCacheMs: 0 } });
    await waitFor(() => fx.events.some((e) => e.type === 'history'), 'history');
    await appendFile(fx.transcript, toolUseLine('toolu_ask', 'AskUserQuestion', INPUT));
    fx.client.screenText = TAB1;
    fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 8, title: '' });
    await waitFor(() => questions(fx.events).length > 0, 'question card');
    return fx;
  }

  it('the card carries tab 1 without the bar, and its digit goes out', async () => {
    const fx = await standingTab1();
    const card = questions(fx.events)[0]!;
    expect(card.questions[0]).toMatchObject({ question: 'Jaki smak lodow?', header: 'Smak lodow' });
    const outcome = await fx.driver.answerQuestion(card.reqId, [['Czekolada']]);
    expect(outcome.kind).toBe('applied');
    expect(fx.client.calls.filter((c) => c.method === 'send_keys').map((c) => c.keys)).toEqual([['2']]);
  });

  it('the tab switched at the desk before the answer, same labels → `screen-changed`, no digit', async () => {
    const fx = await standingTab1();
    const card = questions(fx.events)[0]!;
    fx.client.screenText = OTHER_TAB;
    const outcome = await fx.driver.answerQuestion(card.reqId, [['Czekolada']]);
    expect(outcome).toMatchObject({ kind: 'refused', reason: 'screen-changed' });
    expect(fx.client.mutations).toBe(0);
  });
});
