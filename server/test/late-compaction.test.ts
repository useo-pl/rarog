/**
 * A compaction boundary after the turn end it belongs to (`server/src/sessions/late-compaction.ts`): which turn ends
 * wait for it and which boundaries still correct them. The wiring through the manager and the real scheduler is in
 * `manager-herdr-compaction.test.ts`.
 */
import { describe, expect, it } from 'vitest';
import { emptyTurnEnd, lateCompactionBoundary } from '../src/sessions/late-compaction.ts';
import type { SeenMarkStore } from '../src/sessions/seen-marks.ts';
import { Session } from '../src/sessions/session.ts';
import type { TurnTally } from '../src/sessions/session.ts';
import type { SmEvent } from '../src/sessions/state-machine.ts';
import { LATE_TOOL_CALL_MS } from '../src/sessions/state-sentences.ts';

const AT = '2026-01-01T00:00:00.000Z';
const ZERO: TurnTally = { standbyNotices: 0, artifactWatch: 0, other: 0, toolCalls: 0, compactions: 0 };
const IDLE: SmEvent = { type: 'agent-idle' };
const END_MS = 50_000;

function session(): Session {
  const one = new Session({
    id: 's1', cwd: '/w/atlas', title: 'atlas', state: 'waiting-input', stateSince: AT, createdAt: AT,
    lastActivityAt: AT, herdrKey: 'k1', engineSessionId: 'e1', herdrSeq: 13,
  });
  one.emptyTurnEnd = emptyTurnEnd(ZERO, IDLE, false, { by: undefined }, END_MS);
  return one;
}

interface Deps {
  marks: { seq: number; by: string | undefined }[];
  retracted: string[];
  frames: number;
  logs: string[];
}

function deps(out: Deps): Parameters<typeof lateCompactionBoundary>[2] {
  const store: SeenMarkStore = {
    seq: () => undefined, seenBy: () => undefined, unseenSeq: () => undefined, markUnseen: () => undefined,
    dropMarkAhead: () => undefined, verdict: () => undefined, keepVerdict: () => undefined,
    mark: (_key, _engine, seq, by) => { out.marks.push({ seq, by }); },
  };
  return {
    store,
    notifier: {
      note: () => undefined, seen: () => undefined, forget: () => undefined, quiet: () => undefined,
      retractTurnEnd: (id) => { out.retracted.push(id); },
    },
    logger: (line) => { out.logs.push(line); },
    emitSessionChanged: () => { out.frames += 1; },
  };
}

const fresh = (): Deps => ({ marks: [], retracted: [], frames: 0, logs: [] });

describe('turn ends that wait for a late compaction boundary', () => {
  it('a "done" end of a real turn with a complete empty tally waits, with the unrestored receipt', () => {
    expect(emptyTurnEnd(ZERO, IDLE, false, { by: 'voice-agent' }, 7)).toEqual({
      event: IDLE, turn: ZERO, atMs: 7, carriedBy: { by: 'voice-agent' },
    });
    expect(emptyTurnEnd(ZERO, { type: 'result', subtype: 'success' }, false, undefined, 7)?.carriedBy).toBeUndefined();
  });

  it.each<[string, TurnTally | undefined, SmEvent, boolean]>([
    ['an incomplete tally', undefined, IDLE, false],
    ['a tally with input', { ...ZERO, compactions: 1 }, IDLE, false],
    ['a tally with a subagent wake', { ...ZERO, subagentWakes: 1 }, IDLE, false],
    ['a card standing up', ZERO, IDLE, true],
    ['an end that is not "done"', ZERO, { type: 'result', subtype: 'error' }, false],
  ])('%s does not wait', (_name, turn, event, started) => {
    expect(emptyTurnEnd(turn, event, started, { by: undefined }, 7)).toBeUndefined();
  });
});

describe('a late compaction boundary', () => {
  it('within the window: the receipt comes back with the durable mark, the scheduler retracts the turn end', () => {
    const one = session();
    const out = fresh();
    const corrected = lateCompactionBoundary(one, END_MS + LATE_TOOL_CALL_MS, deps(out));
    expect(corrected).toEqual({ event: IDLE, turn: { ...ZERO, compactions: 1 }, atMs: END_MS });
    expect(one.seen).toBe(true);
    expect(one.seenCarry).toBe('restored');
    expect(out).toMatchObject({ marks: [{ seq: 13, by: undefined }], retracted: ['s1'], frames: 1 });
    // The turn end is corrected once.
    expect(lateCompactionBoundary(one, END_MS + 1, deps(fresh()))).toBeUndefined();
  });

  it('after the window or inside a new turn it is not late', () => {
    const late = session();
    expect(lateCompactionBoundary(late, END_MS + LATE_TOOL_CALL_MS + 1, deps(fresh()))).toBeUndefined();
    expect(late.seen).toBeUndefined();
    const working = session();
    working.state = 'running';
    expect(lateCompactionBoundary(working, END_MS + 1, deps(fresh()))).toBeUndefined();
  });

  it.each<[string, (one: Session) => void]>([
    ['a receipt in between', (one) => { one.seen = true; }],
    ['a manual "unread" in between', (one) => { one.unseenByHuman = true; }],
  ])('%s wins over the carried receipt; the scheduler is still corrected', (_name, between) => {
    const one = session();
    between(one);
    const out = fresh();
    expect(lateCompactionBoundary(one, END_MS + 1, deps(out))).toBeDefined();
    expect(out).toMatchObject({ marks: [], retracted: ['s1'], frames: 0 });
    expect(one.seenCarry).toBeUndefined();
  });
});
