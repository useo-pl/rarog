/**
 * The waiting episode of the live dialog card (`server/src/drivers/herdr/live-episode.ts`, `docs/dialogs.md`, "Live
 * dialog card", "Log"): the key `liveEpisode` on the `live-card` line, and the `live-none` line at the end of an
 * episode in which no live card stood, with its last reason, its length, the shape of the last screen and, for a card
 * with buttons, what stood. Through the real driver where a pane gets there, else through the module on a fake port.
 */
import { appendFile } from 'node:fs/promises';
import { describe, expect, it } from 'vitest';
import {
  HERDR_BLOCKED_POLL_MS, HERDR_PENDING_DEBOUNCE_MS, HERDR_PENDING_RETRY_MS, HERDR_SCREEN_CACHE_MS,
} from '../src/config.ts';
import type { DriverEvent } from '../src/drivers/types.ts';
import { decisionCard } from '../src/herdr/dialogs/cards/build.ts';
import type { ActiveReq } from '../src/herdr/dialogs/cards/build.ts';
import { parseOptions } from '../src/herdr/dialogs/index.ts';
import { readBlock } from '../src/herdr/dialogs/layer2/read-block.ts';
import { liveDialogWhy } from '../src/herdr/dialogs/live/model.ts';
import { LIVE_NONE_WHYS, liveScreenShape } from '../src/herdr/dialogs/live/none.ts';
import type { LiveNoneWhy } from '../src/herdr/dialogs/live/none.ts';
import type { LiveConsentFacts } from '../src/herdr/dialogs/live/policy.ts';
import { parseTrustArrowDialog } from '../src/herdr/dialogs/screen/trust-arrow.ts';
import {
  drivenClock, makeDriver, permissions, questions, toolResultLine, toolUseLine, useDriverSandbox, userLine, waitFor,
} from './helpers/herdr-driver-atrapy.ts';
import type { Fixture } from './helpers/herdr-driver-atrapy.ts';
import {
  BASH, BASH_CALL, BASH_INPUT, DRAFT, FORM, FORM_INPUT, SCREEN_WHY_CASES, SETTLE_MS, UNKNOWN, cards, fieldOf,
  screenOf, waitingOn,
} from './helpers/live-dialog-atrapy.ts';
import type { ModuleRig, Pane } from './helpers/live-dialog-atrapy.ts';

useDriverSandbox();

const EPISODE = /^le:[0-9a-f]{12}$/u;
/** Consent channel off. */
const OFF: LiveConsentFacts = { mode: 'off' };
const noneLines = (fx: Fixture) => fx.audit.filter((entry) => entry.method === 'live-none');
const cardLines = (fx: Fixture) => fx.audit.filter((entry) => entry.method === 'live-card');

/** An `Edit` permission whose footer starts with a note, its keys after a middle dot (CLI 2.1.330). */
const ONE_TIME = screenOf('kontrolny/zgoda-edit-wrap-hunks-99-2.1.330.txt');
/** "Switch model?": two numbered options under the status rule, a layer 2 block. */
const MODEL = screenOf('kontrolny/potwierdzenie-model-haiku-2.1.319.txt');
/** The trust dialog without digits (CLI 2.1.319). */
const TRUST = screenOf('kontrolny/zaufanie-2.1.319.txt');

/** The pane leaves the block: the end of the episode. */
async function leave(fx: Fixture, advance: (ms: number) => Promise<void>): Promise<void> {
  fx.emit({ type: 'status', status: 'working', stateChangeSeq: 20, title: '' });
  await advance(SETTLE_MS);
}

describe('live card episode through the driver', () => {
  it('an episode with a live card: `live-card` names the episode, and its end writes no `live-none`', async () => {
    const { fx, advance } = await waitingOn(UNKNOWN);
    expect(fieldOf(fx)).toBeDefined();
    expect(cardLines(fx)).toEqual([expect.objectContaining({ liveEpisode: expect.stringMatching(EPISODE) })]);
    await leave(fx, advance);
    expect(noneLines(fx)).toEqual([]);
  });

  it('two blocks one after another without a registry class: two episodes, each with its own key', async () => {
    const { fx, advance } = await waitingOn(' Thinking about the next step\n Still thinking');
    await leave(fx, advance);
    fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 21, title: '' });
    await advance(SETTLE_MS);
    await leave(fx, advance);
    const lines = noneLines(fx);
    expect(lines.map((line) => [line.liveNoneWhy, line.cliDialog])).toEqual([
      ['no-options', undefined], ['no-options', undefined],
    ]);
    expect(lines[0]?.liveEpisode).toMatch(EPISODE);
    expect(lines[1]?.liveEpisode).toMatch(EPISODE);
    expect(lines[0]?.liveEpisode).not.toBe(lines[1]?.liveEpisode);
  });

  it('a footer whose keys follow a note after a middle dot: `key-segment` in the line, and no live card as before',
    async () => {
      const { fx, advance } = await waitingOn(ONE_TIME);
      expect(fieldOf(fx)).toBeUndefined();
      await leave(fx, advance);
      // Today's card for the dialog has buttons, and the screen proves its dialog.
      expect(noneLines(fx)).toEqual([expect.objectContaining({
        liveNoneWhy: 'own-card', ownKind: 'permission', ownProof: 'same',
        liveFooter: 'key-segment', liveCursor: true, liveNumbered: true, livePrompt: false,
        liveNoneMs: expect.any(Number) as number,
      })]);
      // Without that card the region still ends on the note line: no live card either.
      expect(liveDialogWhy(ONE_TIME, { level: 2, place: { kind: 'session', cliDialog: 'permission' }, consent: OFF }))
        .toBe('tail-not-option');
    });
});

/** A `Bash` permission card with buttons for the transcript entry of {@link BASH}. */
const OWN_BASH: ActiveReq = {
  reqId: 'toolu_live', toolName: 'Bash', options: [], callId: 'toolu_live',
  bodyPrint: parseOptions(BASH)?.bodyPrint ?? '',
};
const OWN_BASH_EVENT: DriverEvent = {
  type: 'permission-request', reqId: 'toolu_live', toolName: 'Bash', input: BASH_INPUT, displayText: BASH_CALL.command,
};

/** The module ends the episode at `now`: the manager hears a state other than `blocked`. */
function endAt(rig: ModuleRig, now: number): void {
  rig.world.now = now;
  rig.live.stateSent('working');
}

describe('live card episode: the last reason without a card', () => {
  /** What brings the module to each reason, at clock 1000 on a blocked pane that began at 0. */
  const SETUPS: Record<LiveNoneWhy, (rig: ModuleRig) => Promise<void>> = {
    ...Object.fromEntries(SCREEN_WHY_CASES.map(([why, text]) => [why, async (rig: ModuleRig) => {
      rig.world.screen = text;
      await rig.live.observe();
    }])) as Record<(typeof SCREEN_WHY_CASES)[number][0], (rig: ModuleRig) => Promise<void>>,
    'own-card': async ({ live, world }) => {
      world.screen = BASH;
      world.active = OWN_BASH;
      live.cardShown(OWN_BASH, OWN_BASH_EVENT);
      await live.observe();
    },
    'channel-card': async ({ live, world }) => {
      world.channel = true;
      await live.observe();
    },
    held: async ({ live }) => {
      live.cardHeld(OWN_BASH);
      await live.observe();
    },
    'block-grace': async ({ live, world }) => {
      world.blockedAt = 800;
      await live.observe();
    },
    'answer-shield': async ({ live, world }) => {
      world.shielded = true;
      await live.observe();
    },
    'channel-answered': async ({ live, world }) => {
      world.channelRead = { cards: [{ key: 'prompt-1-bash', state: 'claimed', approve: false, claimedAge: 0 }] };
      await live.observe();
    },
    'reissue-block': async ({ live, world }) => {
      // A live Esc answered the dialog in the block before; the next block shows the same screen at once.
      await live.observe();
      live.use(live.current()?.id ?? '');
      live.stateSent('working');
      live.stateSent('blocked');
      world.blockedAt = 900;
      await live.observe();
    },
    // The waiting ends during the first read, before any reason: the module is told only later.
    'scope-changed': async ({ live, world }) => {
      world.duringRead = () => { world.blocked = false; };
      await live.observe();
    },
    'read-failed': async ({ live, world }) => {
      world.screen = null;
      await live.observe();
    },
  };

  it('every reason of the closed list has its case', () => {
    expect(Object.keys(SETUPS).sort()).toEqual([...LIVE_NONE_WHYS].sort());
  });

  it.each(LIVE_NONE_WHYS)('%s: one `live-none` at the end of the episode, with the reason and its length',
    async (why) => {
      const rig = cards({ graceMs: why === 'block-grace' ? 500 : 0 });
      await SETUPS[why](rig);
      expect(rig.nones).toEqual([]);
      endAt(rig, 3_500);
      expect(rig.nones).toEqual([expect.objectContaining({
        liveEpisode: why === 'reissue-block' ? 'le:000000000002' : 'le:000000000001', liveNoneWhy: why,
        liveNoneMs: 2_500, engineSessionId: rig.world.session, cliDialog: 'dialog',
      })]);
      endAt(rig, 4_000);
      expect(rig.nones, 'once per episode').toHaveLength(1);
    });
});

type QuestionEvent = Extract<DriverEvent, { type: 'question-request' }>;

describe('live card episode: the card with buttons that stood instead', () => {
  const option = (label: string, terminalOnly: boolean) => ({ label, ...(terminalOnly ? { terminalOnly } : {}) });
  const question = (id: string, terminalOnly: readonly boolean[]): QuestionEvent => ({
    type: 'question-request', reqId: id, questions: [{
      question: 'Which one?', header: 'Pick', multiSelect: false,
      options: terminalOnly.map((only, i) => option(`Option ${String(i + 1)}`, only)),
    }],
  });
  const LAYER2_PRINT = readBlock(MODEL)?.print ?? '';
  const TRUST_PRINT = parseTrustArrowDialog(TRUST)?.bodyPrint ?? '';
  const MODEL_PRINT = parseOptions(MODEL)?.bodyPrint ?? '';
  const FORM_PRINT = parseOptions(FORM)?.bodyPrint ?? '';

  /** One case: the screen, the card the driver published (`null` = held for the pane, never seen published). */
  const CASES: readonly (readonly [string, string, ActiveReq, DriverEvent | null, Record<string, unknown>])[] = [
    ['a known dialog, its body print on screen', MODEL,
      { reqId: 'known', toolName: 'dialog:model', options: [], screen: true, bodyPrint: MODEL_PRINT },
      { type: 'screen-dialog', knownDialog: 'model' },
      { ownKind: 'known', ownProof: 'same' }],
    ['the trust dialog without digits, its own print on screen', TRUST,
      {
        reqId: 'trust', toolName: 'dialog:trust', options: [], screen: true, bodyPrint: TRUST_PRINT,
        trustArrow: { folder: '~/project', engineSessionId: 'session-test' },
      },
      { type: 'screen-dialog', knownDialog: 'trust' },
      { ownKind: 'trust', ownProof: 'same' }],
    ['a layer 2 card over another block on screen', MODEL,
      { reqId: 'l2:0123456789ab', toolName: 'dialog', options: [], layer2Card: { print: 'another block' } },
      question('l2:0123456789ab', [false, true]),
      { ownKind: 'layer2', ownProof: 'different' }],
    ['a layer 2 card over its own block on screen', MODEL,
      { reqId: 'l2:0123456789ac', toolName: 'dialog', options: [], layer2Card: { print: LAYER2_PRINT } },
      question('l2:0123456789ac', [false, false]),
      { ownKind: 'layer2', ownProof: 'same' }],
    ['a question from the transcript, its body print on screen', FORM,
      {
        reqId: 'toolu_form', toolName: 'AskUserQuestion', options: [], bodyPrint: FORM_PRINT,
        origin: { source: 'jsonl', toolUseId: 'toolu_form' },
      },
      question('toolu_form', [false, true]),
      { ownKind: 'question', ownProof: 'same' }],
    ['a question answered through the hook, from its dump alone: it stands for its whole call', FORM,
      {
        reqId: 'hook', toolName: 'AskUserQuestion', options: [], bodyPrint: FORM_PRINT,
        origin: { source: 'hook', toolUseId: 'toolu_form', callKey: 'prompt-1-a1b2' },
        hookAnswer: { key: 'answer-1', questions: ['Which flavour?'], blocked: [], notable: [null] },
      },
      { ...question('hook', [false, false]), channel: 'hook' },
      { ownKind: 'question', ownProof: 'unproven' }],
    ['a card the module did not see published', BASH,
      { reqId: 'toolu_live', toolName: 'Bash', options: [] }, null,
      { ownKind: 'unseen', ownProof: 'unproven' }],
  ];

  it.each(CASES)('%s', async (_name, screen, active, event, fields) => {
    expect([LAYER2_PRINT, TRUST_PRINT, MODEL_PRINT, FORM_PRINT]).not.toContain('');
    const rig = cards({ screen, active });
    if (event !== null) rig.live.cardShown(active, event);
    await rig.live.observe();
    expect(rig.sent).toEqual([]);
    endAt(rig, 2_000);
    expect(rig.nones).toEqual([expect.objectContaining({ liveNoneWhy: 'own-card', ...fields })]);
  });

  describe('a question answered through the hook, its transcript entry present: no tab of the form proves it', () => {
    const TAB1 = screenOf('dialog-askuserquestion-multiq-tab1-jednokrotne.txt');
    const TAB2 = screenOf('dialog-askuserquestion-multiq-tab2-multiselect-next.txt');
    /** The card stands for the whole call; it was published while the first tab stood. */
    const HOOK_QUESTION: ActiveReq = {
      reqId: 'toolu_form:h:0123456789ab', toolName: 'AskUserQuestion', options: [],
      bodyPrint: parseOptions(TAB1)?.bodyPrint ?? '',
      origin: { source: 'jsonl', toolUseId: 'toolu_form', callKey: 'prompt-1-a1b2' },
      hookAnswer: {
        key: 'answer-1', questions: ['Which spacing?', 'Which extras?'], blocked: [], notable: [null, null],
      },
    };
    const HOOK_EVENT: DriverEvent = { ...question('toolu_form:h:0123456789ab', [false, false]), channel: 'hook' };

    it.each([['the tab it was published on', TAB1], ['the next tab', TAB2]] as const)('%s: `unproven`',
      async (_name, screen) => {
        expect(HOOK_QUESTION.bodyPrint).not.toBe('');
        expect(parseOptions(TAB2)?.bodyPrint).not.toBe(HOOK_QUESTION.bodyPrint);
        const rig = cards({ screen: TAB1, active: HOOK_QUESTION });
        rig.live.cardShown(HOOK_QUESTION, HOOK_EVENT);
        rig.world.screen = screen;
        await rig.live.observe();
        endAt(rig, 2_000);
        expect(rig.nones).toEqual([expect.objectContaining({
          liveNoneWhy: 'own-card', ownKind: 'question', ownProof: 'unproven',
        })]);
      });
  });

  it('a question whose options are all answered in the terminal is no card with buttons: its episode logs the '
    + 'reason of the screen and its class', async () => {
    const built = decisionCard(
      'toolu_form', { id: 'toolu_form', toolName: 'AskUserQuestion', input: FORM_INPUT, at: '' }, 'question',
      parseOptions(FORM)?.options ?? [], null,
    );
    expect(built.event.type === 'question-request' ? built.event.questions[0]?.options.map((o) => o.terminalOnly) : [])
      .toEqual([true, true, true]);
    const rig = cards({ screen: FORM, active: built.active });
    rig.live.cardShown(built.active, built.event);
    // The dialog scrolled out of view: the screen shows no options.
    rig.world.screen = ' Thinking about the next step\n Still thinking';
    await rig.live.observe();
    endAt(rig, 2_000);
    expect(rig.nones).toEqual([expect.objectContaining({ liveNoneWhy: 'no-options', cliDialog: 'dialog' })]);
    expect(rig.nones[0]).not.toHaveProperty('ownKind');
  });

  it('a question card while the driver holds no fresh screen: `unproven`, and the module reads none', async () => {
    const active: ActiveReq = {
      reqId: 'toolu_form', toolName: 'AskUserQuestion', options: [], bodyPrint: FORM_PRINT,
      origin: { source: 'jsonl', toolUseId: 'toolu_form' },
    };
    const rig = cards({ screen: FORM, active });
    let reads = 0;
    rig.world.duringRead = () => { reads += 1; };
    rig.world.cacheFresh = false;
    rig.live.cardShown(active, question('toolu_form', [false, true]));
    await rig.live.observe();
    endAt(rig, 2_000);
    expect(reads).toBe(0);
    expect(rig.nones).toEqual([expect.objectContaining({
      liveNoneWhy: 'own-card', ownKind: 'question', ownProof: 'unproven',
    })]);
    expect(rig.nones[0]).not.toHaveProperty('liveFooter');
  });

  it('a permission card with buttons, the screen showing no fingerprint: `unproven`', async () => {
    const rig = cards({ screen: screenOf('dialog-permission-mcp.txt'), active: OWN_BASH });
    rig.live.cardShown(OWN_BASH, OWN_BASH_EVENT);
    await rig.live.observe();
    endAt(rig, 2_000);
    expect(rig.nones).toEqual([expect.objectContaining({
      liveNoneWhy: 'own-card', ownKind: 'permission', ownProof: 'unproven',
    })]);
  });
});

describe('live card episode: the shape of the last screen', () => {
  it.each([
    ['a footer that starts with a key', UNKNOWN, { cursor: true, footer: 'key-first', numbered: true, prompt: false }],
    ['keys after a note and a middle dot', ONE_TIME,
      { cursor: true, footer: 'key-segment', numbered: true, prompt: false }],
    ['the same note under a rule below the options', ONE_TIME.replace(
      '\n One-time Yes only', `\n${'─'.repeat(40)}\n One-time Yes only`,
    ), { cursor: true, footer: 'none', numbered: true, prompt: false }],
    ['a numbered draft in the prompt field', DRAFT, { cursor: true, footer: 'none', numbered: true, prompt: true }],
    ['no dialog', ' Thinking about the next step', { cursor: false, footer: 'none', numbered: false, prompt: false }],
    ['a cursor glyph inside a line above the keys, no option list', ' Example ❯ sample\n Note · Esc to cancel',
      { cursor: false, footer: 'none', numbered: false, prompt: false }],
    ['the keys indented past the options: a hint under an option',
      ' Do it?\n ❯ 1. Yes\n   2. No\n        Note · Esc to cancel',
      { cursor: true, footer: 'none', numbered: true, prompt: false }],
    ['options without digits right above the keys', ' Pick one\n ❯ Alpha\n   Beta\n Note · Esc to cancel',
      { cursor: true, footer: 'key-segment', numbered: false, prompt: false }],
  ] as const)('%s', (_name, screen, shape) => {
    expect(liveScreenShape(screen)).toEqual(shape);
  });
});

describe('live card episode: a pane the live card does not work for', () => {
  it('level 0: no episode key and no `live-none`', async () => {
    const { fx, advance } = await waitingOn(' Thinking about the next step\n Still thinking', { level: 0 });
    await leave(fx, advance);
    expect(noneLines(fx)).toEqual([]);
    expect(cardLines(fx)).toEqual([]);
  });
});

describe('live card episode: a card that stood', () => {
  it('the grace of the block, then a live card four seconds in: no `live-none`', async () => {
    const rig = cards({ graceMs: 4_000 });
    rig.world.blockedAt = 1_000;
    await rig.live.observe();
    expect(rig.sent).toEqual([]);
    rig.world.now = 5_000;
    await rig.live.observe();
    expect(rig.sent.at(-1)?.id).toBe('lv:0123456789ab');
    expect(rig.lines).toEqual([expect.objectContaining({ liveEpisode: 'le:000000000001' })]);
    endAt(rig, 6_000);
    expect(rig.nones).toEqual([]);
  });

  it('held, then a live card, then a failed read: the card stays and the episode writes no `live-none`', async () => {
    const rig = cards();
    rig.live.cardHeld(OWN_BASH);
    await rig.live.observe();
    expect(rig.sent).toEqual([]);
    // The held mark expires: nothing stands for the dialog any more.
    rig.world.now = 12_000;
    await rig.live.observe();
    const field = rig.sent.at(-1);
    expect(field?.id).toBe('lv:0123456789ab');
    rig.world.screen = null;
    await rig.live.observe();
    expect(rig.sent.at(-1)).toBe(field);
    endAt(rig, 13_000);
    expect(rig.nones).toEqual([]);
  });

  it('the read ends the waiting before any reason: one `scope-changed` line with the class and session the episode '
    + 'began with, and no screen', async () => {
    const rig = cards();
    rig.world.duringRead = () => {
      rig.world.blocked = false;
      rig.world.session = 'session-next';
    };
    await rig.live.observe();
    endAt(rig, 2_000);
    expect(rig.sent).toEqual([]);
    expect(rig.nones).toEqual([{
      method: 'live-none', liveEpisode: 'le:000000000001', liveNoneWhy: 'scope-changed', liveNoneMs: 1_000,
      engineSessionId: 'session-test', cliDialog: 'dialog',
    }]);
  });
});

describe('live card episode: the scope changes during a read', () => {
  it('the registry episode and its class change: the episode the read began in ends then with its own class and '
    + 'length, and the next one gets its own', async () => {
    const rig = cards({ cliWaiting: 'input' });
    rig.world.duringRead = () => {
      rig.world.now = 1_500;
      rig.reserve.cliWaiting = 'permission';
      rig.reserve.cliEpisode = 2;
    };
    await rig.live.observe();
    rig.world.duringRead = null;
    rig.world.now = 2_000;
    rig.world.screen = ' Thinking about the next step\n Still thinking';
    await rig.live.observe();
    endAt(rig, 3_500);
    expect(rig.nones).toEqual([
      expect.objectContaining({
        liveEpisode: 'le:000000000001', liveNoneWhy: 'scope-changed', cliDialog: 'input', liveNoneMs: 500,
      }),
      expect.objectContaining({
        liveEpisode: 'le:000000000002', liveNoneWhy: 'no-options', cliDialog: 'permission', liveNoneMs: 1_500,
      }),
    ]);
    // The screen of the read belongs to neither.
    expect(rig.nones[0]).not.toHaveProperty('liveFooter');
  });
});

describe('live card episode: the log reads no screen', () => {
  /** The question of `dialog-askuserquestion.txt` as its transcript entry carries it. */
  const QUESTION_INPUT = {
    questions: [{
      question: 'Który wariant zapisu wybrać?', header: 'Zapis pliku', multiSelect: false,
      options: [
        { label: 'Zapis atomowy (tmp + rename)', description: 'Bezpieczniejszy' },
        { label: 'Zapis w miejscu', description: 'Szybszy' },
      ],
    }],
  };
  const QUESTION = screenOf('dialog-askuserquestion.txt');

  /**
   * A question card with buttons from the transcript on a blocked pane, on the production timings: at the poll the
   * evaluation keeps that card without a read. 50 ms later the screen and the transcript move on to the next dialog,
   * and the evaluation the transcript orders runs.
   */
  async function nextDialogAfterPoll(screen: string, next: string): Promise<Pane> {
    const clock = drivenClock();
    const fx = await makeDriver({
      transcript: userLine('work'),
      deps: {
        dialogLive: 1, scheduler: clock.scheduler, screenCacheMs: HERDR_SCREEN_CACHE_MS,
        blockedPollMs: HERDR_BLOCKED_POLL_MS, pendingDebounceMs: HERDR_PENDING_DEBOUNCE_MS,
        pendingRetryMs: HERDR_PENDING_RETRY_MS,
      },
    });
    await waitFor(() => fx.events.some((e) => e.type === 'history'), 'history');
    await appendFile(fx.transcript, toolUseLine('toolu_question', 'AskUserQuestion', QUESTION_INPUT));
    await waitFor(() => fx.driver.agentSessionId !== '', 'transcript');
    await new Promise((resolve) => { setTimeout(resolve, 30); });
    fx.client.screenText = QUESTION;
    fx.emit({ type: 'status', status: 'blocked', stateChangeSeq: 8, title: '' });
    await clock.advance(HERDR_BLOCKED_POLL_MS);
    expect(questions(fx.events).map((card) => card.reqId)).toEqual(['toolu_question']);
    await clock.advance(50);
    fx.client.screenText = screen;
    await appendFile(fx.transcript, next);
    // The transcript follower runs on the real clock.
    await new Promise((resolve) => { setTimeout(resolve, 30); });
    await clock.advance(HERDR_PENDING_DEBOUNCE_MS);
    return { fx, advance: clock.advance };
  }

  it('a consent under the question card right after the poll gets its card with buttons and its call input',
    async () => {
      const { fx } = await nextDialogAfterPoll(
        BASH, toolResultLine('toolu_question') + toolUseLine('toolu_bash', 'Bash', BASH_INPUT),
      );
      expect(permissions(fx.events)).toEqual([expect.objectContaining({
        reqId: 'toolu_bash', toolName: 'Bash', input: BASH_INPUT,
      })]);
    });

  it('a dialog without a transcript entry right after the poll gets a live card, never the question again',
    async () => {
      const { fx, advance } = await nextDialogAfterPoll(UNKNOWN, toolResultLine('toolu_question'));
      await advance(HERDR_BLOCKED_POLL_MS);
      expect(questions(fx.events).map((card) => card.reqId)).toEqual(['toolu_question']);
      expect(fieldOf(fx)).toBeDefined();
    });
});

