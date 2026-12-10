/**
 * Consent and plan dialogs drawn by Claude Code 2.1.340 and 2.1.341 (`measured/*-2.1.340.txt`,
 * `measured/*-2.1.341.txt`) against their twins captured on Claude Code 2.1.328 (`measured/*-2.1.328.txt`, the
 * rule-line `Bash` twin `kontrolny/zgoda-bash-cytat-default-regula-user-2.1.328.txt`). The 2.1.340/2.1.341 look
 * adds the ` · unsandboxed` title suffix, lower-case and report-hint key footers, empty lines around the operation
 * frame, the right-aligned "ctrl+x r to report unwanted prompt" on the network and plan titles and the "Ready to
 * code?" plan look.
 *
 * - The hook dump of the call over the screen gives the card the 2.1.328 twin gives: the card from the dump with the
 *   approve button where the twin has it, the same screen card or refusal where the twin has that.
 * - The layer 1 top read gives the twin's identity or the twin's miss, and the twin's `matchTop` result.
 * - The sandbox network dialog keeps the measured digit mark; the plan dialog without a plan file keeps the question
 *   without the report hint.
 * - The new chrome out of its measured place (the report hint on another title; a "↑ N more lines" line or a dashed
 *   rule in the command frame or in the question zone under it) gives no card from the dump, no top identity and no
 *   digit mark. Text in the description line under the title stays free text, as on the 2.1.328 twin.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { decideCard } from '../src/herdr/dialogs/decide/decide.ts';
import { decideReqId, evaluationReqId, hookPendingFor } from '../src/herdr/dialogs/decide/sources.ts';
import type { DecideAction } from '../src/herdr/dialogs/decide/input.ts';
import { canonicalSha256 } from '../src/herdr/dialogs/hook/canon.ts';
import type { PendingHookTool } from '../src/herdr/dialogs/hook/dump.ts';
import { matchTop, topScreen } from '../src/herdr/dialogs/layer1/top.ts';
import type { TopMatch } from '../src/herdr/dialogs/layer1/top.ts';
import { liveDialogView } from '../src/herdr/dialogs/live/model.ts';
import type { LiveConsentFacts } from '../src/herdr/dialogs/live/policy.ts';
import { measuredConsentHolds, measuredConsentOf } from '../src/herdr/dialogs/policy/measured-consent.ts';
import { consentDigitBlocked } from '../src/herdr/dialogs/router.ts';
import { operationText } from '../src/herdr/dialogs/screen/operation.ts';
import { parseOptions } from '../src/herdr/dialogs/screen/parse.ts';
import { resolveOptions } from '../src/herdr/dialogs/screen/resolve.ts';
import type { PendingTool } from '../src/herdr/jsonl-pending.ts';

const FIXTURES = join(import.meta.dirname, 'fixtures', 'herdr');
const screen = (name: string): string => readFileSync(join(FIXTURES, name), 'utf8');
const measured = (name: string): string => screen(join('measured', name));

const CWD = '/Users/u/projekt';
const HOOK_AT = 1_700_000_000_000;

/** A main-thread `PermissionRequest` dump of the call, as the hook writes it. */
function dump(toolName: string, toolInput: unknown): PendingHookTool {
  return { toolName, toolInput, at: HOOK_AT, hookEventName: 'PermissionRequest', cwd: CWD };
}

/** The transcript entry of the same call, the source of the card when no dump came. */
function entryOf(raw: PendingHookTool): PendingTool {
  return { id: 'toolu_call', toolName: raw.toolName, input: raw.toolInput, at: '', cwd: CWD };
}

/** `decideCard` over the screen with the dump alone (no transcript entry), as the driver builds its input. */
function decideOver(text: string, raw: PendingHookTool | null, pending: PendingTool | null = null): DecideAction {
  const hookPending = hookPendingFor(pending, raw);
  return decideCard({
    pending,
    hookPending,
    text,
    reqId: raw === null ? decideReqId(pending, 7) : evaluationReqId(pending, hookPending, raw, 7),
    active: null,
    blockedSeq: 7,
    answeredSeq: -1,
    hookAnswersEnabled: true,
    deadAnswerKey: null,
    canRetry: false,
    answeredHookCall: null,
    decided: null,
    resolve: resolveOptions,
    excerpt: (shown: string) => shown.trim(),
    hookRaw: raw,
  });
}

/**
 * What the phone gets from a decision, without the identities that carry the dump's time: the action kind, for a card
 * its source, tool, whether its input is the dump's input, its options and the "always" label, for a refusal its
 * reason.
 */
function shapeOf(action: DecideAction, raw: PendingHookTool | null): Record<string, unknown> {
  if (action.kind !== 'card') {
    return { kind: action.kind, reason: 'reason' in action ? action.reason : null };
  }
  const { event, active } = action.card;
  if (event.type !== 'permission-request') return { kind: 'card', type: event.type };
  return {
    kind: 'card',
    origin: active.origin?.source ?? null,
    toolName: event.toolName,
    fromDump: raw !== null && JSON.stringify(event.input) === JSON.stringify(raw.toolInput),
    options: active.options.map((option) => `${option.digit}. ${option.label}`),
    always: event.alwaysLabel ?? null,
    audit: action.audit,
  };
}

/** The card is the dump's card with the approve button: source `hook`, the dump's input, option 1 a "Yes". */
function expectApproveFromDump(action: DecideAction, raw: PendingHookTool): void {
  const shape = shapeOf(action, raw);
  expect(shape).toMatchObject({ kind: 'card', origin: 'hook', fromDump: true, audit: null });
  expect((shape['options'] as string[])[0]).toMatch(/^1\. Yes\b/u);
}

/** The dump as the top match reads it: the tool, the input, its digest and the call directory. */
const topDump = (raw: PendingHookTool) => ({
  toolName: raw.toolName, toolInput: raw.toolInput, inputSha256: canonicalSha256(raw.toolInput), cwd: CWD,
});
const topOf = (text: string, raw: PendingHookTool): TopMatch => matchTop(text, topDump(raw));
/** The top identity, or the kind of the miss. */
const topKind = (text: string): string => {
  const top = topScreen(text);
  return top.identity ?? `miss:${top.miss.kind}`;
};

/** The screen with lines inserted after (or replacing) the last line equal to `anchor`; a missing anchor throws. */
function atLine(text: string, anchor: string, lines: readonly string[], replace = false): string {
  const rows = text.split('\n');
  const at = rows.lastIndexOf(anchor);
  if (at === -1) throw new Error(`no line ${anchor}`);
  rows.splice(replace ? at : at + 1, replace ? 1 : 0, ...lines);
  return rows.join('\n');
}

/** The right-aligned report hint as Claude Code 2.1.341 pads it on a title line (`measured/zgoda-siec-2.1.341.txt`). */
const REPORT_TAIL = `${' '.repeat(40)}ctrl+x r to report unwanted prompt`;
/** A dashed rule as wide as the frame rules of the 2.1.341 captures. */
const DASHED = '╌'.repeat(139);
const MORE_LINES = ' ↑ 61 more lines';

const BASH_328 = measured('zgoda-bash-2.1.328.txt');
const TOUCH = 'touch ~/Library/Caches/pomiar-dialogow.txt';
const BASH_TWINS = ['zgoda-bash-2.1.340.txt', 'zgoda-bash-2.1.341.txt'] as const;

/** The command the operation frame of the screen shows: the dump of that very call. */
function frameCommand(text: string): string {
  const operation = parseOptions(text)?.operation ?? null;
  return operation === null ? '' : operationText(operation);
}

const RULE_328 = screen('kontrolny/zgoda-bash-cytat-default-regula-user-2.1.328.txt');
const RULE_328_COMMAND = '[ "$(git branch --show-current)" = main ] && git branch -D rarog-proba-nieistniejaca 2>&1 '
  + '| tail -1';
const BRANCH = 'git branch -D e0-no-such-branch';
const RULE_SCREENS = [
  'zgoda-bash-regula-2.1.340.txt', 'zgoda-bash-regula-2.1.341.txt',
  'zgoda-bash-regula-bez-zgloszenia-2.1.340.txt', 'zgoda-bash-regula-bez-zgloszenia-2.1.341.txt',
] as const;

const EDIT_INPUT = { file_path: `${CWD}/pomiar-dialogow.txt`, old_string: 'stara wartosc', new_string: 'nowa wartosc' };
const WRITE_INPUT = { file_path: `${CWD}/pomiar-dialogow-nowy.txt`, content: 'pomiar' };
const PLAN_INPUT = { plan: '# Plan', planFilePath: '/Users/u/.claude/plans/<plan>.md' };
const TALL_COMMAND = (JSON.parse(readFileSync(join(FIXTURES, 'zgoda-bash-wysoka-2.1.295.command.json'), 'utf8')) as {
  command: string;
}).command;

describe('`Bash` of Claude Code 2.1.340 and 2.1.341: the card of the 2.1.328 twin', () => {
  const twinRaw = dump('Bash', { command: TOUCH });
  const twin = shapeOf(decideOver(BASH_328, twinRaw), twinRaw);

  it('the 2.1.328 twin gives the dump\'s card with the approve button; its frame shows the measured command', () => {
    expectApproveFromDump(decideOver(BASH_328, twinRaw), twinRaw);
    expect(frameCommand(BASH_328)).toBe(TOUCH);
    expect(frameCommand(measured('zgoda-bash-2.1.341.txt'))).toBe(TOUCH);
  });

  it.each(BASH_TWINS)('%s: title "Bash command · unsandboxed" names `Bash`, the dump gives the twin\'s card',
    (name) => {
      const text = measured(name);
      const raw = dump('Bash', { command: frameCommand(text) });
      expect(parseOptions(text)).toMatchObject({ kind: 'tool', toolName: 'Bash', identity: { kind: 'title' } });
      const action = decideOver(text, raw);
      expectApproveFromDump(action, raw);
      expect(shapeOf(action, raw)).toEqual(twin);
    });

  it.each(BASH_TWINS)('%s: the top read misses on the path sentence in the question zone, as the twin does',
    (name) => {
      const text = measured(name);
      expect(topKind(BASH_328)).toBe('miss:bash-zone');
      expect(topKind(text)).toBe('miss:bash-zone');
      expect(topOf(text, dump('Bash', { command: frameCommand(text) }))).toBe(topOf(BASH_328, twinRaw));
    });

  it.each(RULE_SCREENS)('%s: a listed rule line under the frame gives the twin\'s card and the top `match`', (name) => {
    const twinRuleRaw = dump('Bash', { command: RULE_328_COMMAND });
    const text = measured(name);
    const raw = dump('Bash', { command: BRANCH });
    expectApproveFromDump(decideOver(text, raw), raw);
    expect(shapeOf(decideOver(text, raw), raw)).toEqual(shapeOf(decideOver(RULE_328, twinRuleRaw), twinRuleRaw));
    expect(topOf(RULE_328, twinRuleRaw)).toBe('match');
    expect(topKind(text)).toBe('bash');
    expect(topOf(text, raw)).toBe('match');
    expect(topOf(text, dump('Bash', { command: 'git branch -D other' }))).toBe('no');
  });

  it('tall `Bash` with "↑ 61 more lines" above the footer: no tool name and the twin\'s refusal, the live card '
    + 'reads the marker', () => {
    const old = measured('zgoda-bash-wysoka-2.1.328.txt');
    const text = measured('zgoda-bash-wysoka-2.1.341.txt');
    const raw = dump('Bash', { command: TALL_COMMAND });
    for (const shown of [old, text]) {
      expect(parseOptions(shown)).toMatchObject({ kind: 'tool', toolName: null, identity: { kind: 'form' } });
    }
    expect(shapeOf(decideOver(text, raw), raw)).toEqual(shapeOf(decideOver(old, raw), raw));
    expect(topKind(text)).toBe(topKind(old));
    const off: LiveConsentFacts = {
      mode: 'off', judged: false, trace: null, hookWaits: false, hookRunning: false, foreignHook: false,
      restarting: false, toolUse: false,
    };
    const live = (shown: string) => liveDialogView(shown, {
      level: 2, place: { kind: 'session', cliDialog: 'permission' }, ownCard: false, consent: off,
    });
    expect(live(old)).toMatchObject({ hiddenAbove: 54, cursorLabel: 'Yes' });
    expect(live(text)).toMatchObject({ hiddenAbove: 61, cursorLabel: 'Yes', keys: live(old)?.keys });
  });
});

describe('`Edit` and `Write` of Claude Code 2.1.341: the card and the top of the 2.1.328 twin', () => {
  it('`Edit`: the dump\'s card with the approve button and the top `match`, as the twin', () => {
    const raw = dump('Edit', EDIT_INPUT);
    const old = measured('zgoda-edit-2.1.328.txt');
    const text = measured('zgoda-edit-2.1.341.txt');
    expectApproveFromDump(decideOver(text, raw), raw);
    expect(shapeOf(decideOver(text, raw), raw)).toEqual(shapeOf(decideOver(old, raw), raw));
    expect(topKind(old)).toBe('edit');
    expect(topKind(text)).toBe('edit');
    expect(topOf(old, raw)).toBe('match');
    expect(topOf(text, raw)).toBe('match');
  });

  it('`Write`: the same screen card and the same top miss as the twin (a `Write` top has no identity)', () => {
    const raw = dump('Write', WRITE_INPUT);
    const old = measured('zgoda-write-2.1.328.txt');
    const text = measured('zgoda-write-2.1.341.txt');
    expect(parseOptions(text)).toMatchObject({ kind: 'tool', toolName: 'Write', identity: { kind: 'title' } });
    expect(shapeOf(decideOver(text, raw), raw)).toEqual(shapeOf(decideOver(old, raw), raw));
    expect(topKind(text)).toBe(topKind(old));
    expect(topOf(text, raw)).toBe(topOf(old, raw));
  });
});

describe('sandbox network dialog of Claude Code 2.1.341: `SandboxNetwork`, host and the measured digit mark', () => {
  const old = measured('zgoda-siec-2.1.328.txt');
  const text = measured('zgoda-siec-2.1.341.txt');
  const mark = { kind: 'network', cliDialog: 'sandbox', identity: 'example.org', host: 'example.org', allow: '1' };

  it('the title with the report hint names the dialog; the question text is the twin\'s, without the hint', () => {
    expect(parseOptions(text)).toMatchObject({ kind: 'tool', toolName: 'SandboxNetwork' });
    expect(parseOptions(text)?.question).toEqual(parseOptions(old)?.question);
    expect(parseOptions(text)?.question?.question).toBe(
      'Network request outside of sandbox\nHost: example.org\nDo you want to allow this connection?',
    );
  });

  it.each(['main', 'all'] as const)('mode %s: the mark lets option "Yes" through, as the twin\'s mark', (mode) => {
    expect(measuredConsentOf(old)).toEqual(mark);
    expect(measuredConsentOf(text)).toEqual(mark);
    const measuredMark = measuredConsentOf(text) ?? undefined;
    expect(consentDigitBlocked({ mode, cliDialog: 'sandbox', toolName: 'SandboxNetwork', consent: true,
      measured: measuredMark })).toBe(false);
    expect(measuredConsentHolds(measuredMark, text, '1')).toBe(true);
    expect(measuredConsentHolds(measuredMark, text, '2')).toBe(false);
  });

  it('a waiting `Bash` entry gives the twin\'s card without the "always" button; option 3 lost its `(esc)`', () => {
    const curl: PendingTool = {
      id: 'toolu_curl', toolName: 'Bash', input: { command: 'curl -sI https://example.org' }, at: '',
    };
    const card = { kind: 'card', origin: 'screen', toolName: 'SandboxNetwork', always: null, audit: null };
    const twin = shapeOf(decideOver(old, null, curl), null);
    const shape = shapeOf(decideOver(text, null, curl), null);
    expect(twin).toMatchObject(card);
    expect(shape).toMatchObject(card);
    expect(shape['options']).toEqual([
      '1. Yes', "2. Yes, and don't ask again for example.org", '3. No, and tell Claude what to do differently',
    ]);
    expect((twin['options'] as string[]).slice(0, 2)).toEqual((shape['options'] as string[]).slice(0, 2));
  });
});

describe('plan dialogs of Claude Code 2.1.341: the twin\'s card', () => {
  it('without a plan file: "Exit plan mode?" with the report hint, the question without the hint', () => {
    const old = measured('exitplanmode-bez-planu-2.1.328.txt');
    const text = measured('exitplanmode-bez-planu-2.1.341.txt');
    expect(parseOptions(text)).toMatchObject({ kind: 'tool', toolName: 'ExitPlanMode', planFile: null });
    expect(parseOptions(text)?.question)
      .toEqual({ header: '', question: 'Exit plan mode?\nClaude wants to exit plan mode' });
    expect(parseOptions(text)?.options).toEqual(parseOptions(old)?.options);
    const raw = dump('ExitPlanMode', {});
    expect(shapeOf(decideOver(text, raw), raw)).toEqual(shapeOf(decideOver(old, raw), raw));
  });

  it('with a plan: "Ready to code?" gives the plan file, the dump\'s card and the top `match`, as the twin', () => {
    const old = measured('exitplanmode-2.1.328.txt');
    const text = measured('exitplanmode-2.1.341.txt');
    const raw = dump('ExitPlanMode', PLAN_INPUT);
    expect(parseOptions(text)).toMatchObject({ kind: 'tool', toolName: 'ExitPlanMode', planFile: '<plan>.md' });
    expect(parseOptions(text)?.options).toEqual(parseOptions(old)?.options);
    expectApproveFromDump(decideOver(text, raw), raw);
    expect(shapeOf(decideOver(text, raw), raw)).toEqual(shapeOf(decideOver(old, raw), raw));
    expect(topOf(text, raw)).toBe('match');
    expect(topOf(old, raw)).toBe('match');
  });
});

describe('the new chrome out of its measured place: no card from the dump, no top identity, no digit', () => {
  const rule = measured('zgoda-bash-regula-2.1.341.txt');
  const ruleRaw = dump('Bash', { command: BRANCH });
  const frameLine = ` ${BRANCH}`;
  const question = ' Do you want to proceed?';

  /**
   * No card from the dump and no top proof; with the transcript entry of the same call instead of the dump, a card
   * without options (no digit to send); no measured mark, so the digit gate keeps "Yes" closed in channel mode.
   */
  function expectNoButtonNoDigit(text: string, raw: PendingHookTool): void {
    const action = decideOver(text, raw);
    expect(shapeOf(action, raw)).not.toMatchObject({ origin: 'hook' });
    expect(shapeOf(action, raw)).not.toMatchObject({ fromDump: true });
    expect(topOf(text, raw)).not.toBe('match');
    expect(shapeOf(decideOver(text, null, entryOf(raw)), null)).toMatchObject({ kind: 'card', options: [] });
    expect(measuredConsentOf(text)).toBeNull();
  }

  /** The control screen gives the dump's card, and the transcript entry of the call a card with options. */
  function expectControl(text: string, raw: PendingHookTool): void {
    expectApproveFromDump(decideOver(text, raw), raw);
    expect(shapeOf(decideOver(text, null, entryOf(raw)), null)).toMatchObject({ kind: 'card', origin: 'jsonl' });
    expect(shapeOf(decideOver(text, null, entryOf(raw)), null)['options']).not.toEqual([]);
  }

  it('control: the unchanged rule-line dialog gives the dump\'s card and the top `match`', () => {
    expectControl(rule, ruleRaw);
    expect(topOf(rule, ruleRaw)).toBe('match');
  });

  it('the report hint on a `Bash` title: no tool name', () => {
    const plain = measured('zgoda-bash-2.1.341.txt');
    const raw = dump('Bash', { command: TOUCH });
    expectControl(plain, raw);
    const text = atLine(plain, ' Bash command · unsandboxed', [` Bash command · unsandboxed${REPORT_TAIL}`], true);
    expect(parseOptions(text)?.toolName).toBeNull();
    expectNoButtonNoDigit(text, raw);
  });

  it('the report hint on an `Edit` title: no tool name', () => {
    const edit = measured('zgoda-edit-2.1.341.txt');
    const raw = dump('Edit', EDIT_INPUT);
    expectControl(edit, raw);
    const text = atLine(edit, ' Edit file', [` Edit file${REPORT_TAIL}`], true);
    expect(parseOptions(text)?.toolName).toBeNull();
    expectNoButtonNoDigit(text, raw);
  });

  it('"↑ 61 more lines" inside the command frame', () => {
    expectNoButtonNoDigit(atLine(rule, frameLine, [MORE_LINES]), ruleRaw);
  });

  it('a dashed rule inside the command frame (the dump\'s command holds that line)', () => {
    const raw = dump('Bash', { command: `${BRANCH}\n${DASHED}\necho done` });
    expectNoButtonNoDigit(atLine(rule, frameLine, [DASHED, ' echo done']), raw);
  });

  it('a dashed rule in the question zone under the frame', () => {
    expectNoButtonNoDigit(atLine(rule, question, [DASHED, question], true), ruleRaw);
  });

  it('network: the hint off the title, a mixed look or a line more gives no digit mark', () => {
    const network = measured('zgoda-siec-2.1.341.txt');
    const title = network.split('\n').find((line) => line.startsWith(' Network request outside of sandbox')) ?? '';
    const bare = atLine(network, title, [' Network request outside of sandbox'], true);
    for (const text of [
      bare,
      atLine(bare, ' Do you want to allow this connection?', [` Do you want to allow this connection?${REPORT_TAIL}`],
        true),
      atLine(network, '   3. No, and tell Claude what to do differently',
        ['   3. No, and tell Claude what to do differently (esc)'], true),
      atLine(network, ' enter to confirm · esc to cancel', [' Esc to cancel · Tab to amend'], true),
      atLine(network, ' enter to confirm · esc to cancel', [MORE_LINES, ' enter to confirm · esc to cancel'], true),
    ]) {
      expect(measuredConsentOf(text)).toBeNull();
      expect(consentDigitBlocked({ mode: 'all', cliDialog: 'sandbox', toolName: 'SandboxNetwork', consent: true,
        measured: measuredConsentOf(text) ?? undefined })).toBe(true);
    }
  });
});

describe('the new chrome where the card from the dump does not look: the card of the 2.1.328 twin', () => {
  const rule = measured('zgoda-bash-regula-2.1.341.txt');
  const ruleRaw = dump('Bash', { command: BRANCH });
  const twinRaw = dump('Bash', { command: RULE_328_COMMAND });
  const question = ' Do you want to proceed?';

  it('the report hint on a `Bash` title over a rule line: no top identity; the `Rule Bash(…)` line names the tool '
    + 'on both looks', () => {
    const text = atLine(rule, ' Bash command', [` Bash command${REPORT_TAIL}`], true);
    expect(topKind(text)).toBe('miss:title-pair');
    expect(topOf(text, ruleRaw)).toBe('unknown');
    const twin = atLine(RULE_328, ' Bash command', [` Bash command${REPORT_TAIL}`], true);
    expect(shapeOf(decideOver(text, ruleRaw), ruleRaw)).toEqual(shapeOf(decideOver(twin, twinRaw), twinRaw));
  });

  it('"↑ 61 more lines" in the question zone: no top identity and no digit mark; the card from the dump does not '
    + 'read the zone on either look', () => {
    const text = atLine(rule, question, [MORE_LINES, '', question], true);
    expect(topKind(text)).toBe('miss:bash-zone');
    expect(topOf(text, ruleRaw)).toBe('unknown');
    expect(measuredConsentOf(text)).toBeNull();
    const twin = atLine(RULE_328, question, [MORE_LINES, '', question], true);
    expect(shapeOf(decideOver(text, ruleRaw), ruleRaw)).toEqual(shapeOf(decideOver(twin, twinRaw), twinRaw));
  });

  it('the description line under the title stays free text', () => {
    const touchRaw = dump('Bash', { command: TOUCH });
    const text = measured('zgoda-bash-2.1.341.txt');
    for (const line of [MORE_LINES, DASHED]) {
      const changed = atLine(text, ' Create empty file in Caches directory', [line], true);
      const old = atLine(BASH_328, ' Create test file in Caches directory', [line], true);
      expect(shapeOf(decideOver(changed, touchRaw), touchRaw), line)
        .toEqual(shapeOf(decideOver(old, touchRaw), touchRaw));
    }
  });
});
