/**
 * The key step of the live dialog card through the real herdr driver over a fake herdr client
 * (`server/src/drivers/herdr/live-step.ts`, `docs/dialogs.md`, "Live dialog card"): one key per occurrence also
 * against Deny of today's card, the pause and the start dialog gates the live key passes, the client call that fails,
 * the audit lines, and a change during the read before the key. The step on fake ports is `dialog-live-key.test.ts`.
 * The driver runs on a driven clock; a key that went waits the settle time of the driver before its read.
 */
import { readFileSync } from 'node:fs';
import { appendFile } from 'node:fs/promises';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { foreign, say } from '@rarog/shared/sentences';
import type { DialogKeyBody } from '@rarog/shared';
import type { CliWaitingSignal } from '../src/cli-version.ts';
import { ESC_SETTLE_MS } from '../src/drivers/herdr/commands.ts';
import { NO_HOOK_GRACE_MS } from '../src/drivers/herdr/consent-no-hook.ts';
import type { DialogKeyOutcome } from '../src/drivers/types.ts';
import { canonicalSha256 } from '../src/herdr/dialogs/hook/canon.ts';
import type { SessionFacts } from '../src/herdr/dialogs/layer1/hook-list/session-facts.ts';
import type { ConsentScreenKey } from '../src/herdr/dialogs/layer1/screen-key.ts';
import { HerdrUnavailableError } from '../src/herdr/socket.ts';
import { HerdrReadOnlyError } from '../src/herdr/types.ts';
import type { HerdrStartPhase } from '../src/herdr/types.ts';
import {
  EMPTY_FIELD, FIXTURES, SESSION, drivenClock, makeDriver, permissions, states, systemCodes, toolUseLine,
  useDriverSandbox, userLine, waitFor,
} from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import {
  BASH, BASH_INPUT, ENTRY_ID, IMPORTS, IMPORTS_TITLE, PAUSE, PROMPT, SETTLE_MS, UNKNOWN, UNKNOWN_DOWN,
  WAITING_DIALOG, WAITING_PERMISSION, fieldOf, liveEvents, startPane, waitingOn,
} from './helpers/live-dialog-atrapy.ts';
import type { Pane, PaneOpts } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

function keyOf(fx: Fixture): (body: DialogKeyBody) => Promise<DialogKeyOutcome> {
  const key = fx.driver.dialogKey?.bind(fx.driver);
  if (key === undefined) throw new Error('the herdr driver takes keys of the live card');
  return key;
}

/** One key of the live card, with the driver clock moved past the settle before the read after it. */
async function press(pane: Pane, body: DialogKeyBody): Promise<DialogKeyOutcome> {
  const outcome = keyOf(pane.fx)(body);
  await pane.advance(pane.fx.deps.escSettleMs ?? ESC_SETTLE_MS);
  return outcome;
}

/** Keys that reached the pane: Esc goes as `send_keys`, the arrows and Enter as `dialog_key`. */
const keysTo = (fx: Fixture): (readonly string[] | undefined)[] => fx.client.calls
  .filter((call) => call.method === 'send_keys' || call.method === 'dialog_key').map((call) => call.keys);

/** The fake client shows `after[key]` once a key went: the next screen of the test. */
function paints(fx: Fixture, after: Readonly<Record<string, string>>): void {
  const paint = (key: string): void => {
    const next = after[key];
    if (next !== undefined) fx.client.screenText = next;
  };
  fx.client.sendDialogKey = (paneId, key) => {
    fx.client.calls.push({ method: 'dialog_key', paneId, keys: [key] });
    paint(key);
    return Promise.resolve();
  };
  fx.client.sendKeys = (paneId, keys) => {
    fx.client.calls.push({ method: 'send_keys', paneId, keys });
    for (const key of keys) paint(key);
    return Promise.resolve();
  };
}

/**
 * The dialog no signature knows, of registry class `dialog` (the manager signal and the fresh registry read a key
 * makes): the card takes all four keys at level 1.
 */
async function onUnknown(opts: PaneOpts = {}): Promise<Pane & { readonly id: string }> {
  const pane = await waitingOn(UNKNOWN, {
    registry: WAITING_DIALOG, ...opts,
    deps: { consentRegistryRead: () => Promise.resolve(WAITING_DIALOG), ...opts.deps },
  });
  const field = fieldOf(pane.fx);
  expect(field?.keys).toEqual(['escape', 'up', 'down', 'enter']);
  return { ...pane, id: field?.id ?? '' };
}

const REFUSED = (reason: string): DialogKeyOutcome => ({ kind: 'refused', reason } as DialogKeyOutcome);
/** The rejection of a herdr call past its response time, as the socket gives it. */
const timeout = (): Error => new HerdrUnavailableError(say('herdr.response-timeout', { method: 'pane.send_keys' }));
const lines = (fx: Fixture, method: string) => fx.audit.filter((entry) => entry.method === method);
/** Another engine session of the pane, after `session-changed`. */
const OTHER_SESSION = '0b9e6c1a-2d4f-4a8b-9c3e-5f7a1b2c3d4e';

/** Runs `change` inside the next screen read, before the read returns: the step's read before its key. */
function duringNextRead(fx: Fixture, change: () => void): void {
  let text = fx.client.screenText;
  let armed = true;
  Object.defineProperty(fx.client, 'screenText', {
    configurable: true,
    get: () => {
      if (armed) {
        armed = false;
        change();
      }
      return text;
    },
    set: (next: string) => { text = next; },
  });
}

describe('live card key through the driver: one key for the card on screen', () => {
  it('the id and rev of the card: one key and the card from a fresh read after it', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { down: UNKNOWN_DOWN });
    const out = await press(pane, { id: pane.id, rev: 0, key: 'down' });
    expect(out).toMatchObject({ kind: 'sent', live: { id: pane.id, rev: 1, cursorLabel: 'Stop' } });
    expect(keysTo(pane.fx)).toEqual([['down']]);
  });

  it('another rev, or a fresh fingerprint other than the one of the rev (an arrow too): no key', async () => {
    const pane = await onUnknown();
    expect(await press(pane, { id: pane.id, rev: 1, key: 'enter' })).toEqual(REFUSED('screen-changed'));
    // The cursor moved at the desk; the card the phone holds still shows rev 0.
    pane.fx.client.screenText = UNKNOWN_DOWN;
    expect(await press(pane, { id: pane.id, rev: 0, key: 'down' })).toEqual(REFUSED('screen-changed'));
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual(REFUSED('screen-changed'));
    expect(keysTo(pane.fx)).toEqual([]);
    // The phone gets the view the step read.
    expect(fieldOf(pane.fx)).toMatchObject({ id: pane.id, rev: 1, cursorLabel: 'Stop' });
  });

  it('Enter again with the same id: stale, one key', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { enter: PROMPT });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
    expect(keysTo(pane.fx)).toEqual([['enter']]);
  });
});

describe('live card key through the driver: Deny of today\'s card takes the same occurrence', () => {
  it('a live key, then Deny at once: one key, Deny in-flight', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { enter: PROMPT });
    const live = keyOf(pane.fx)({ id: pane.id, rev: 0, key: 'enter' });
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('in-flight'));
    await pane.advance(pane.fx.deps.escSettleMs ?? ESC_SETTLE_MS);
    expect(await live).toEqual({ kind: 'sent', live: null });
    expect(keysTo(pane.fx)).toEqual([['enter']]);
  });

  it('Deny, then a live key at once: one key, the live key in-flight', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { escape: PROMPT });
    const deny = pane.fx.driver.respondPermission('any', 'deny');
    expect(await keyOf(pane.fx)({ id: pane.id, rev: 0, key: 'enter' })).toEqual(REFUSED('in-flight'));
    expect((await deny).kind).toBe('applied');
    expect(keysTo(pane.fx)).toEqual([['escape']]);
    // Deny used the occurrence: its key is late now.
    expect(await press(pane, { id: pane.id, rev: 0, key: 'escape' })).toEqual({ kind: 'stale' });
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it('Deny bound to the card, another engine session during its screen read: stale, no Esc', async () => {
    const pane = await onUnknown();
    duringNextRead(pane.fx, () => { pane.fx.emit({ type: 'session-changed', agentSessionId: OTHER_SESSION }); });
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual({ kind: 'stale' });
    expect(pane.fx.driver.agentSessionId).toBe(OTHER_SESSION);
    expect(keysTo(pane.fx)).toEqual([]);
  });

  it('Deny with no live key before it sends Esc (the control of the next case)', async () => {
    const pane = await onUnknown();
    expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });

  it.each(['enter', 'escape'] as const)(
    'Deny within the re-issue block after a live `%s` on a screen the CLI has not repainted: stale, no key',
    async (key) => {
      const pane = await onUnknown();
      expect(await press(pane, { id: pane.id, rev: 0, key })).toEqual({ kind: 'sent', live: null });
      expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual({ kind: 'stale' });
      expect(keysTo(pane.fx)).toEqual([[key]]);
    },
  );

  it.each(['enter', 'escape'] as const)(
    'Deny within the re-issue block after a live `%s`, another dialog on screen now: its Esc goes', async (key) => {
      const pane = await onUnknown();
      paints(pane.fx, { [key]: BASH });
      expect(await press(pane, { id: pane.id, rev: 0, key })).toEqual({ kind: 'sent', live: null });
      expect((await pane.fx.driver.respondPermission('any', 'deny')).kind).toBe('applied');
      expect(keysTo(pane.fx)).toEqual([[key], ['escape']]);
    },
  );

  it('Deny within the re-issue block after a live key, no dialog on screen now: stale, no Esc', async () => {
    const pane = await onUnknown();
    paints(pane.fx, { enter: PROMPT });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual({ kind: 'stale' });
    expect(keysTo(pane.fx)).toEqual([['enter']]);
  });

  it.each([
    ['goes', (): Promise<void> => Promise.resolve(), { kind: 'applied' }],
    ['times out', (): Promise<void> => Promise.reject(timeout()), REFUSED('send-failed')],
  ] as const)('Deny over a standing live card whose Esc %s: the card ends as Deny settles, not at the next look',
    async (_name, result, outcome) => {
      const pane = await onUnknown();
      pane.fx.client.sendKeys = (paneId, keys) => {
        pane.fx.client.calls.push({ method: 'send_keys', paneId, keys });
        return result();
      };
      const sent = liveEvents(pane.fx).length;
      expect(await pane.fx.driver.respondPermission('any', 'deny')).toMatchObject(outcome);
      expect(keysTo(pane.fx)).toEqual([['escape']]);
      expect(liveEvents(pane.fx).slice(sent)).toEqual([{ type: 'dialog-live' }]);
      expect(fieldOf(pane.fx)).toBeUndefined();
    });
});

describe('live card key through the driver: the pause "Session paused"', () => {
  it('Deny of today\'s card: terminal-only, no key; Esc of the live card then goes', async () => {
    const pane = await waitingOn(PAUSE, { registry: WAITING_DIALOG });
    expect(fieldOf(pane.fx)?.keys).toContain('escape');
    expect(await pane.fx.driver.respondPermission('any', 'deny')).toEqual(REFUSED('terminal-only'));
    expect(keysTo(pane.fx)).toEqual([]);
    paints(pane.fx, { escape: PROMPT });
    const field = fieldOf(pane.fx);
    expect(await press(pane, { id: field?.id ?? '', rev: field?.rev ?? -1, key: 'escape' }))
      .toEqual({ kind: 'sent', live: null });
    expect(keysTo(pane.fx)).toEqual([['escape']]);
  });
});

describe('live card key through the driver: a start dialog', () => {
  const IMPORTS_DOWN = readFileSync(join(FIXTURES, 'kontrolny', 'importy-zewnetrzne-po-down-2.1.332.txt'), 'utf8');
  const IMPORTS_PHASE: HerdrStartPhase = { startDialog: { id: 'external-imports', title: IMPORTS_TITLE } };
  const prompts = (fx: Fixture): (string | undefined)[] => fx.client.calls
    .filter((call) => call.method === 'prompt' || call.method === 'paste').map((call) => call.text);
  /** Moves the driver clock until `done` holds, a few debounce steps at most. */
  async function until(pane: Pane, done: () => boolean, label: string): Promise<void> {
    for (let step = 0; step < 50 && !done(); step += 1) await pane.advance(10);
    if (!done()) throw new Error(`timeout: ${label}`);
  }

  it('its keys pass the start gate; a message stays refused while it stands and goes once it closed', async () => {
    const phase: { now: HerdrStartPhase | null } = { now: IMPORTS_PHASE };
    const pane = await startPane(IMPORTS, IMPORTS_PHASE, { startPhase: () => phase.now });
    const { fx } = pane;
    const id = fieldOf(fx)?.id ?? '';
    paints(fx, { down: IMPORTS_DOWN, enter: EMPTY_FIELD });

    expect(await press(pane, { id, rev: 0, key: 'down' })).toMatchObject({ kind: 'sent', live: { id, rev: 1 } });
    // The manager sends the start prompt at the driver's `idle`; the dialog still stands, so none comes.
    expect(states(fx.events).map((event) => event.state)).not.toContain('idle');
    fx.driver.send('hello');
    await until(pane, () => systemCodes(fx.events).includes('dialogs.start-dialog.refused'), 'the refusal');
    expect(prompts(fx)).toEqual([]);

    expect(await press(pane, { id, rev: 1, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(keysTo(fx)).toEqual([['down'], ['enter']]);
    // The answer took: herdr knows the engine session and reports the pane idle.
    phase.now = null;
    fx.emit({ type: 'status', status: 'idle', stateChangeSeq: 9, title: '' });
    await until(pane, () => states(fx.events).at(-1)?.state === 'idle', 'idle');
    fx.driver.send('do X');
    await until(pane, () => prompts(fx).length > 0, 'the prompt');
    expect(prompts(fx)).toEqual(['do X']);
    expect(keysTo(fx)).toEqual([['down'], ['enter']]);
  });
});

describe('live card key through the driver: the class of a start dialog in the key lines', () => {
  it('the imports dialog: `live-card`, `approve` and `live-key` carry `dialog`', async () => {
    const pane = await startPane(IMPORTS, { startDialog: { id: 'external-imports', title: IMPORTS_TITLE } });
    const id = fieldOf(pane.fx)?.id ?? '';
    paints(pane.fx, { enter: EMPTY_FIELD });
    expect(await press(pane, { id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
    expect(pane.fx.audit.filter((entry) => entry.reqId === id).map((entry) => [entry.method, entry.cliDialog]))
      .toEqual([['live-card', 'dialog'], ['approve', 'dialog'], ['live-key', 'dialog'], ['live-verify', undefined]]);
  });
});

describe('live card key through the driver: the client call', () => {
  it('herdr writes are off: send-off for an arrow, the card stays', async () => {
    const pane = await onUnknown();
    pane.fx.client.sendDialogKey = (paneId, key) => {
      pane.fx.client.calls.push({ method: 'dialog_key', paneId, keys: [key] });
      return Promise.reject(new HerdrReadOnlyError(foreign('herdr writes are off')));
    };
    expect(await press(pane, { id: pane.id, rev: 0, key: 'down' })).toEqual({ kind: 'send-off' });
    expect(keysTo(pane.fx)).toEqual([['down']]);
    expect(fieldOf(pane.fx)).toMatchObject({ id: pane.id, rev: 0 });
  });

  it.each([
    ['Enter, the call throws', 'enter', 'throws'],
    ['Enter, the call times out', 'enter', 'times out'],
    ['Esc, the call throws', 'escape', 'throws'],
    ['Esc, the call times out', 'escape', 'times out'],
  ] as const)('%s: send-failed, the occurrence used and its field gone, the key never goes again',
    async (_name, key, how) => {
      const pane = await onUnknown();
      const fail = (paneId: string, keys: readonly string[]): Promise<void> => {
        pane.fx.client.calls.push({ method: key === 'escape' ? 'send_keys' : 'dialog_key', paneId, keys });
        if (how === 'throws') throw new Error('socket closed');
        return Promise.reject(timeout());
      };
      if (key === 'escape') pane.fx.client.sendKeys = fail;
      else pane.fx.client.sendDialogKey = (paneId, k) => fail(paneId, [k]);
      expect(await press(pane, { id: pane.id, rev: 0, key })).toEqual(REFUSED('send-failed'));
      expect(fieldOf(pane.fx)).toBeUndefined();
      expect(await press(pane, { id: pane.id, rev: 0, key })).toEqual({ kind: 'stale' });
      expect(keysTo(pane.fx)).toEqual([[key]]);
      expect(lines(pane.fx, 'live-key').map((line) => [line.liveResult, line.reason])).toEqual([
        ['failed', 'send-failed'], ['refused', 'stale-card'],
      ]);
    });
});

describe('live card key through the driver: the audit lines', () => {
  it('Esc on a permission card of a transcript entry: the key line and `live-key` carry the call and the session',
    async () => {
      const pane = await waitingOn(BASH, {
        entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_PERMISSION,
        deps: { consentMode: () => 'main', consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION) },
      });
      const field = fieldOf(pane.fx);
      expect(field?.keys).toEqual(['escape']);
      const id = field?.id ?? '';
      paints(pane.fx, { escape: PROMPT });
      expect(await press(pane, { id, rev: 0, key: 'escape' })).toEqual({ kind: 'sent', live: null });
      const step = pane.fx.audit.filter((entry) => entry.reqId === id && entry.method !== 'live-card');
      expect(step.map((entry) => entry.method)).toEqual(['send_keys', 'live-key', 'live-verify']);
      expect(step[0]).toMatchObject({
        keys: ['escape'], toolUseId: ENTRY_ID, cliDialog: 'permission', sessionId: 'session-test',
      });
      expect(step[1]).toMatchObject({
        liveKey: 'escape', liveRev: 0, liveResult: 'sent', engineSessionId: SESSION, toolUseId: ENTRY_ID,
        cliDialog: 'permission',
      });
      expect(step[2]).toMatchObject({ liveKey: 'escape', liveOutcome: 'gone' });
    });

  it('another engine session during the call of a key that went: `live-key` keeps the session the key went to',
    async () => {
      const pane = await waitingOn(BASH, {
        entry: { name: 'Bash', input: BASH_INPUT }, registry: WAITING_PERMISSION,
        deps: { consentMode: () => 'main', consentRegistryRead: () => Promise.resolve(WAITING_PERMISSION) },
      });
      const id = fieldOf(pane.fx)?.id ?? '';
      pane.fx.client.sendKeys = (paneId, keys) => {
        pane.fx.client.calls.push({ method: 'send_keys', paneId, keys });
        pane.fx.emit({ type: 'session-changed', agentSessionId: OTHER_SESSION });
        return Promise.resolve();
      };
      expect(await press(pane, { id, rev: 0, key: 'escape' })).toMatchObject({ kind: 'sent' });
      expect(pane.fx.driver.agentSessionId).toBe(OTHER_SESSION);
      expect(lines(pane.fx, 'live-key').filter((line) => line.reqId === id)).toEqual([expect.objectContaining({
        liveResult: 'sent', engineSessionId: SESSION, toolUseId: ENTRY_ID,
      })]);
    });

  it('Enter on a dialog: `approve` with the label under the cursor, `live-key` with the session and the class',
    async () => {
      const pane = await onUnknown();
      paints(pane.fx, { enter: PROMPT });
      expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'sent', live: null });
      const step = pane.fx.audit.filter((entry) => entry.reqId === pane.id && entry.method !== 'live-card');
      expect(step.map((entry) => entry.method)).toEqual(['approve', 'live-key', 'live-verify']);
      expect(step[0]).toMatchObject({ keys: ['enter'], optionLabel: 'Continue', cliDialog: 'dialog' });
      expect(step[0]?.toolName).toBeUndefined();
      expect(step[1]).toMatchObject({
        liveKey: 'enter', liveResult: 'sent', engineSessionId: SESSION, cliDialog: 'dialog',
      });
      expect(step[1]?.toolUseId).toBeUndefined();
      expect(step[2]).toMatchObject({ liveOutcome: 'gone' });
    });

  /** The measured `Bash` dialog (CLI 2.1.293) of `command`, titled as a subagent's. */
  function subagentDialog(command: string): string {
    const rows = readFileSync(join(FIXTURES, 'measured', 'zgoda-bash-2.1.293.txt'), 'utf8').split('\n');
    const top = rows.findIndex((row) => row.startsWith('╌'));
    const bottom = rows.findIndex((row, index) => index > top && row.startsWith('╌'));
    return [...rows.slice(0, top + 1), ` ${command}`, ...rows.slice(bottom)]
      .map((row) => (row === ' Bash command (unsandboxed)' ? `${row} · from the Explore agent` : row)).join('\n');
  }

  it('Enter on a permission with its transcript entry: `approve` and `live-key` carry the call, the late hook noted',
    async () => {
      // Channel mode `main`, hooks disabled in the session: the no-hook episode is judged past its grace. A subagent's
      // dialog gets no emergency button in `main`, so the card stays without one and the live card takes Enter.
      const waiting: CliWaitingSignal = { kind: 'waiting', dialog: 'permission', version: '2.1.330' };
      const facts: SessionFacts = {
        episode: 'e', process: { pid: 4100 }, cwd: null, callCwd: undefined, verdict: { ok: true },
        current: { ok: true }, foreignHook: false,
        layers: { rarogEntry: true, disableAllHooks: true, allowManagedHooksOnly: false },
      };
      const noted: ConsentScreenKey[] = [];
      const clock = drivenClock();
      const fx = await makeDriver({
        transcript: userLine('build'), screen: '', agent: { status: 'idle', mode: 'manual' },
        deps: {
          dialogLive: 2, scheduler: clock.scheduler, now: () => Date.UTC(2026, 7, 22, 12) + clock.scheduler.now(),
          screenCacheMs: 0, sessionId: 'session-test', consentMode: () => 'main',
          consentRegistryRead: () => Promise.resolve(waiting),
          consentNoHook: {
            hookTrace: () => false, facts: () => Promise.resolve(facts), hookRunning: () => Promise.resolve(false),
            outsideWorkArea: () => false, statusline: () => Promise.resolve('fresh'),
            proofRules: () => ({ main: 'channel', subagents: 'screen' }), restarting: () => false,
            screenKey: (_session, key) => { noted.push(key); },
          },
        },
      });
      await waitFor(() => fx.events.some((e) => e.type === 'history'), 'history');
      const input = { command: 'echo step1', description: 'Prints step 1' };
      await appendFile(fx.transcript, toolUseLine('toolu_1', 'Bash', input));
      // The follower reads the transcript with real file I/O between the steps of the driven clock.
      for (let step = 0; step < 10; step += 1) {
        await clock.advance(10);
        await new Promise((resolve) => { setTimeout(resolve, 5); });
      }
      fx.client.screenText = subagentDialog(input.command);
      fx.driver.noteCliWaiting?.(waiting);
      fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 9, title: '' });
      await clock.advance(NO_HOOK_GRACE_MS * 2);
      expect(permissions(fx.events).map((card) => [card.reqId, card.canAllow])).toEqual([['toolu_1', false]]);
      const field = fieldOf(fx);
      expect(field).toMatchObject({ cursorLabel: 'Yes', keys: ['escape', 'up', 'down', 'enter'] });
      const id = field?.id ?? '';

      const pane = { fx, advance: clock.advance };
      paints(fx, { enter: PROMPT });
      expect(await press(pane, { id, rev: field?.rev ?? -1, key: 'enter' })).toEqual({ kind: 'sent', live: null });
      expect(keysTo(fx)).toEqual([['enter']]);
      expect(noted).toEqual([expect.objectContaining({ toolName: 'Bash', inputSha256: canonicalSha256(input) })]);
      const step = fx.audit.filter((entry) => entry.reqId === id && entry.method !== 'live-card');
      expect(step.map((entry) => entry.method)).toEqual(['approve', 'live-key', 'live-verify']);
      expect(step[0]).toMatchObject({
        keys: ['enter'], toolName: 'Bash', optionLabel: 'Yes', toolUseId: 'toolu_1', cliDialog: 'permission',
      });
      expect(step[1]).toMatchObject({
        liveKey: 'enter', liveResult: 'sent', engineSessionId: SESSION, toolUseId: 'toolu_1', cliDialog: 'permission',
        sessionId: 'session-test',
      });
      expect(step[2]).toMatchObject({ liveOutcome: 'gone' });
    });
});

describe('live card key through the driver: a change during the read before the key', () => {
  it('another engine session: stale, no key', async () => {
    const pane = await onUnknown();
    duringNextRead(pane.fx, () => { pane.fx.emit({ type: 'session-changed', agentSessionId: OTHER_SESSION }); });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual({ kind: 'stale' });
    expect(pane.fx.driver.agentSessionId).toBe(OTHER_SESSION);
    expect(keysTo(pane.fx)).toEqual([]);
  });

  it('a consent channel card comes up: consent-dialog, no key', async () => {
    const channel = { card: false };
    const pane = await onUnknown({ deps: { consentCardLive: () => channel.card } });
    duringNextRead(pane.fx, () => { channel.card = true; });
    expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual(REFUSED('consent-dialog'));
    expect(channel.card).toBe(true);
    expect(keysTo(pane.fx)).toEqual([]);
  });
});

describe('live card key through the driver: the registry class of the key', () => {
  it('a permission comes up under a card of class `dialog` before the driver hears the registry: no Enter goes',
    async () => {
      const registry = { now: WAITING_DIALOG, reads: 0 };
      const pane = await onUnknown({
        deps: {
          consentMode: () => 'main',
          consentRegistryRead: () => {
            registry.reads += 1;
            return Promise.resolve(registry.now);
          },
        },
      });
      // A fresh registry read already says `permission`; the driver still remembers `dialog`.
      pane.fx.client.screenText = BASH;
      registry.now = WAITING_PERMISSION;
      expect(await press(pane, { id: pane.id, rev: 0, key: 'enter' })).toEqual(REFUSED('screen-changed'));
      const field = fieldOf(pane.fx);
      const second = await press(pane, { id: field?.id ?? '', rev: field?.rev ?? -1, key: 'enter' });
      expect(keysTo(pane.fx), 'no Enter reaches the permission').toEqual([]);
      expect(second).toEqual(REFUSED('terminal-only'));
      expect(registry.reads).toBeGreaterThan(0);
      // The card follows the fresh class at level 1: Esc only, also after the next look.
      expect(field?.keys).toEqual(['escape']);
      await pane.advance(SETTLE_MS);
      expect(fieldOf(pane.fx)?.keys ?? []).not.toContain('enter');
    });
});
