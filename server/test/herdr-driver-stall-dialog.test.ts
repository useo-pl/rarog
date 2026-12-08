/**
 * The stall retry of an idle pane's prompt against a dialog that stands after the Enter while herdr keeps the pane
 * `idle`: a dialog Rarog holds through the CLI registry fallback (the manager gets `blocked`) or a CLI consent dialog
 * recognized from the screen. The message row stays in the history above the dialog and the dialog's own `❯` cursor
 * row is indented, so the screen alone looks like a stalled prompt with the text in the field. A dialog that stands
 * means the CLI took the message: the retry ends with the message sent, presses no Esc into the dialog (on the account
 * dialog Esc exits Claude Code, on a consent dialog it denies) and sends no second `prompt`, wherever the dialog comes
 * in: during herdr's wait, during the screen read that confirms the stall, between a field read and its Esc pair, or
 * after the last Esc pair. With nothing standing the retry still clears the field and sends once more (the stall guard
 * block of `herdr-driver.test.ts`). The driver runs on the fake client and a real follower
 * (`helpers/herdr-driver-atrapy.ts`).
 */
import { describe, expect, it } from 'vitest';
import { foreign } from '@rarog/shared/sentences';
import type { CliWaitingSignal } from '../src/cli-version.ts';
import { HerdrStalledError } from '../src/herdr/types.ts';
import type { HerdrClient } from '../src/herdr/types.ts';
import {
  EMPTY_FIELD, fieldScreen, makeDriver, systemCodes, useDriverSandbox, waitFor,
} from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import { screenOf } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

const TEXT = 'run the tests';
/** The account dialog under the history row of the message: the screen after the Enter. */
const DIALOG_AFTER_ENTER = `❯ ${TEXT}\n\n${screenOf('dialog-session-account-2.1.337.txt')}`;
/** A CLI consent dialog under the history row of the message. */
const CONSENT_AFTER_ENTER = `❯ ${TEXT}\n\n${screenOf('dialog-automode-teach-2.1.258.txt')}`;
const WAITING_DIALOG: CliWaitingSignal = { kind: 'waiting', dialog: 'dialog' };
/** The wait of `agent.prompt` timed out: the error the client recognizes by its message. */
const timedOut = (): HerdrStalledError => new HerdrStalledError(foreign('timed out waiting for agent status'), 'message');

const prompts = (fx: Fixture): (string | undefined)[] => fx.client.calls
  .filter((call) => call.method === 'prompt').map((call) => call.text);
const escapes = (fx: Fixture): number => fx.client.calls
  .filter((call) => call.method === 'send_keys' && call.keys?.[0] === 'escape').length;
const blockedSent = (fx: Fixture): boolean => fx.events
  .some((event) => event.type === 'agent-state' && event.state === 'blocked');
/** The retry runs on short settle times (5 ms each); this covers it several times over. */
const settled = (): Promise<void> => new Promise((resolve) => { setTimeout(resolve, 250); });

/** The account dialog comes in: the screen shows it, the registry says `waiting`, Rarog holds the pane. */
async function registryHold(fx: Fixture): Promise<void> {
  fx.client.screenText = DIALOG_AFTER_ENTER;
  fx.driver.noteCliWaiting?.(WAITING_DIALOG);
  await waitFor(() => blockedSent(fx), 'registry hold');
}

/**
 * The first screen read that `when` picks returns the screen from before the dialog, and the registry hold begins
 * before that read returns: the dialog came in right after the driver's read. Later reads (the hold's own evaluation
 * among them) pass through.
 */
function holdAfterRead(fx: Fixture, when: (source: Parameters<HerdrClient['readScreen']>[1]) => boolean): void {
  const read = fx.client.readScreen.bind(fx.client);
  let armed = true;
  fx.client.readScreen = async (paneId, source, format) => {
    if (!armed || prompts(fx).length !== 1 || !when(source)) return read(paneId, source, format);
    armed = false;
    const before = await read(paneId, source, format);
    await registryHold(fx);
    return before;
  };
}

/** The first `prompt` stalls on herdr's wait; `during` runs inside that wait. */
function stallFirstPrompt(fx: Fixture, during: () => Promise<void> = () => Promise.resolve()): void {
  const prompt = fx.client.prompt.bind(fx.client);
  let first = true;
  fx.client.prompt = async (paneId, text, wait) => {
    if (!first) return prompt(paneId, text, wait);
    first = false;
    await during();
    fx.client.promptErrors.push(timedOut());
    return prompt(paneId, text, wait);
  };
}

describe('herdr driver: the stall retry and a dialog that stands after the Enter', () => {
  it('a dialog held through the registry while herdr stays idle, the message row above it: no Esc pair, no second '
    + 'prompt', async () => {
    const fx = await makeDriver({ deps: { stallSettleMs: 5, screenCacheMs: 0 } });
    fx.client.screenText = EMPTY_FIELD;
    stallFirstPrompt(fx, () => registryHold(fx));
    fx.driver.send(TEXT, undefined, undefined, { echo: 'e1', source: 'voice-agent' });
    await waitFor(() => prompts(fx).length > 0 && blockedSent(fx), 'first prompt under the hold');
    await settled();
    expect(blockedSent(fx)).toBe(true);
    expect(escapes(fx)).toBe(0);
    expect(prompts(fx)).toEqual([TEXT]);
  });

  it('a CLI consent dialog recognized from the screen while herdr stays idle: no key, no second prompt, the message '
    + 'counts as sent', async () => {
    const marked: string[] = [];
    const fx = await makeDriver({ deps: { stallSettleMs: 5, screenCacheMs: 0, markSent: (key) => marked.push(key) } });
    fx.client.screenText = EMPTY_FIELD;
    stallFirstPrompt(fx, () => {
      fx.client.screenText = CONSENT_AFTER_ENTER;
      fx.emit({ type: 'consent-dialog', dialog: 'auto-mode-teach' });
      return Promise.resolve();
    });
    fx.driver.send(TEXT, undefined, undefined, { echo: 'e1', source: 'voice-agent' });
    await waitFor(() => marked.length > 0, 'the message counts as sent');
    await settled();
    expect(escapes(fx)).toBe(0);
    expect(prompts(fx)).toEqual([TEXT]);
  });

  it('a CLI consent dialog that stands past the turn watchdog: no stalled-prompt note, the echo is not refused',
    async () => {
      const marked: string[] = [];
      const fx = await makeDriver({
        deps: { stallSettleMs: 5, screenCacheMs: 0, turnWatchdogMs: 40, markSent: (key) => marked.push(key) },
      });
      fx.client.screenText = EMPTY_FIELD;
      stallFirstPrompt(fx, () => {
        fx.client.screenText = CONSENT_AFTER_ENTER;
        fx.emit({ type: 'consent-dialog', dialog: 'auto-mode-teach' });
        return Promise.resolve();
      });
      fx.driver.send(TEXT, undefined, undefined, { echo: 'e1', source: 'voice-agent' });
      await waitFor(() => marked.length > 0, 'the message counts as sent');
      await settled();
      expect(systemCodes(fx.events)).not.toContain('commands.send-stalled');
      expect(fx.events.some((event) => event.type === 'echo-refused')).toBe(false);
      expect(escapes(fx)).toBe(0);
    });

  it('the registry hold begins during the screen read that confirms the stall: no Esc pair, no second prompt',
    async () => {
      const fx = await makeDriver({ deps: { stallSettleMs: 5, screenCacheMs: 0 } });
      fx.client.screenText = fieldScreen(TEXT);
      holdAfterRead(fx, (source) => source === 'detection');
      stallFirstPrompt(fx);
      fx.driver.send(TEXT, undefined, undefined, { echo: 'e1', source: 'voice-agent' });
      await waitFor(() => blockedSent(fx), 'registry hold');
      await settled();
      expect(escapes(fx)).toBe(0);
      expect(prompts(fx)).toEqual([TEXT]);
    });

  it('a consent dialog seen during the screen read that confirms the stall and gone by the field read: no Esc pair, '
    + 'no second prompt', async () => {
    const fx = await makeDriver({ deps: { stallSettleMs: 5, screenCacheMs: 0 } });
    fx.client.screenText = fieldScreen(TEXT);
    const read = fx.client.readScreen.bind(fx.client);
    let step: 'before' | 'seen' | 'gone' = 'before';
    fx.client.readScreen = (paneId, source, format) => {
      if (step === 'before' && prompts(fx).length === 1 && source === 'detection') {
        step = 'seen';
        fx.client.screenText = CONSENT_AFTER_ENTER;
        fx.emit({ type: 'consent-dialog', dialog: 'auto-mode-teach' });
      } else if (step === 'seen' && source === 'visible' && format === 'ansi') {
        // The field read of the clearing: the dialog closed at the desk, the field shows the text.
        step = 'gone';
        fx.client.screenText = fieldScreen(TEXT);
        fx.emit({ type: 'consent-dialog', dialog: null });
      }
      return read(paneId, source, format);
    };
    stallFirstPrompt(fx);
    fx.driver.send(TEXT, undefined, undefined, { echo: 'e1', source: 'voice-agent' });
    await waitFor(() => step !== 'before', 'consent dialog seen');
    await settled();
    expect(escapes(fx)).toBe(0);
    expect(prompts(fx)).toEqual([TEXT]);
  });

  it('the registry hold begins between the field read and its Esc pair: no Esc pair, no second prompt', async () => {
    const fx = await makeDriver({ deps: { stallSettleMs: 5, screenCacheMs: 0 } });
    fx.client.screenText = fieldScreen(TEXT);
    // The stall is confirmed on the `detection` read; the field is read `visible` right before each pair.
    holdAfterRead(fx, (source) => source === 'visible');
    stallFirstPrompt(fx);
    fx.driver.send(TEXT, undefined, undefined, { echo: 'e1', source: 'voice-agent' });
    await waitFor(() => blockedSent(fx), 'registry hold');
    await settled();
    expect(escapes(fx)).toBe(0);
    expect(prompts(fx)).toEqual([TEXT]);
  });

  it('the registry hold begins during the last Esc pair, the field still full: no second prompt', async () => {
    const fx = await makeDriver({ deps: { stallSettleMs: 5, screenCacheMs: 0 } });
    fx.client.screenText = fieldScreen(TEXT);
    const keys = fx.client.sendKeys.bind(fx.client);
    fx.client.sendKeys = async (paneId, sent) => {
      await keys(paneId, sent);
      // Every pair leaves the field full; the clearing reads no field after its last pair.
      if (escapes(fx) === 3) await registryHold(fx);
    };
    stallFirstPrompt(fx);
    fx.driver.send(TEXT, undefined, undefined, { echo: 'e1', source: 'voice-agent' });
    await waitFor(() => blockedSent(fx), 'registry hold');
    await settled();
    expect(escapes(fx)).toBe(3);
    expect(prompts(fx)).toEqual([TEXT]);
  });

  it('the registry hold begins during the second prompt\'s wait: the message counts as sent, no stalled-prompt '
    + 'notice', async () => {
    const marked: string[] = [];
    const fx = await makeDriver({ deps: { stallSettleMs: 5, screenCacheMs: 0, markSent: (key) => marked.push(key) } });
    fx.client.screenText = fieldScreen(TEXT);
    const keys = fx.client.sendKeys.bind(fx.client);
    fx.client.sendKeys = async (paneId, sent) => {
      await keys(paneId, sent);
      fx.client.screenText = EMPTY_FIELD;
    };
    const prompt = fx.client.prompt.bind(fx.client);
    fx.client.prompt = async (paneId, text, wait) => {
      // The call is recorded inside `prompt`: one recorded call means this is the second one.
      if (prompts(fx).length === 1) await registryHold(fx);
      fx.client.promptErrors.push(timedOut());
      return prompt(paneId, text, wait);
    };
    fx.driver.send(TEXT, undefined, undefined, { echo: 'e1', source: 'voice-agent' });
    await waitFor(() => marked.length > 0, 'the message counts as sent');
    await settled();
    expect(escapes(fx)).toBe(1);
    expect(prompts(fx)).toEqual([TEXT, TEXT]);
    expect(systemCodes(fx.events)).not.toContain('commands.send-stalled');
    expect(fx.events).not.toContainEqual({ type: 'echo-refused', token: 'e1' });
  });
});
