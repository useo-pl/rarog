/**
 * The engine registry of herdr agents (`server/src/herdr/engines.ts`): which agent kind becomes which engine,
 * which engines are state-only, and the card title of a state-only engine.
 *
 * Titles come from the recorded `agent.list` records of Codex (`fixtures/herdr/agent-records-codex-0.171.0.json`)
 * and Antigravity CLI (`fixtures/herdr/agent-records-agy-1.5.18.json`), so a change in the normalization shows up
 * against what herdr really sends.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  engineOfAgent, isStateOnlyEngine, normalizeEngineTitle,
} from '../src/herdr/engines.ts';

interface Moment {
  moment: string;
  record: { agent?: string; cwd: string; terminal_title_stripped: string };
}

function recorded(file: string): { moments: Moment[] } {
  return JSON.parse(readFileSync(join(import.meta.dirname, 'fixtures', 'herdr', file), 'utf8')) as {
    moments: Moment[];
  };
}

const CODEX_RECORDS = recorded('agent-records-codex-0.171.0.json');
const AGY_RECORDS = recorded('agent-records-agy-1.5.18.json');

describe('engineOfAgent', () => {
  it.each([
    ['claude', false, false, 'claude'],
    ['claude', true, true, 'claude'],
    ['codex', true, false, 'codex'],
    ['codex', false, true, null],
    ['agy', false, true, 'agy'],
    ['agy', true, false, null],
    ['gemini', true, true, null],
    ['future-agent', true, true, null],
    ['', true, true, null],
    [null, true, true, null],
    [undefined, true, true, null],
  ] as const)('agent %j with the Codex flag %j and the agy flag %j is %j', (agent, codexStatus, agyStatus, engine) => {
    expect(engineOfAgent(agent, { codexStatus, agyStatus })).toBe(engine);
  });
});

describe('isStateOnlyEngine', () => {
  it.each([
    ['claude', false],
    ['codex', true],
    ['agy', true],
    [undefined, false],
  ] as const)('%j is state-only: %j', (engine, stateOnly) => {
    expect(isStateOnlyEngine(engine)).toBe(stateOnly);
  });
});

describe('normalizeEngineTitle on recorded Codex titles', () => {
  /** Title per recorded moment; the cwd of every record is `/Users/u/project`. */
  const EXPECTED: Record<string, string> = {
    'started': 'codex -a on-request -s read-only',
    'trust-dialog': 'codex -a on-request -s read-only',
    'startup-working': '',
    'before-prompt': '',
    'working': '',
    'blocked': 'Create empty file note.txt',
    'blocked-blink': 'Create empty file note.txt',
    'after-turn': 'Create empty file note.txt',
    'moved-new-tab': 'Create empty file note.txt',
    'moved-new-workspace': 'Create empty file note.txt',
    'exited': 'u@mac:/Users/u/project',
    'resumed': 'Create empty file note.txt',
    'resumed-after-turn': 'Create empty file note.txt',
    'resumed-last': 'Create empty file note.txt',
  };

  it('the table covers every recorded moment', () => {
    expect(CODEX_RECORDS.moments.map(({ moment }) => moment).sort()).toEqual(Object.keys(EXPECTED).sort());
  });

  it.each(CODEX_RECORDS.moments.map(({ moment, record }) => [moment, record] as const))(
    '%s', (moment, record) => {
      expect(record.agent).toBe('codex');
      expect(normalizeEngineTitle('codex', record.terminal_title_stripped, record.cwd)).toBe(EXPECTED[moment]);
    },
  );
});

describe('normalizeEngineTitle on agy titles', () => {
  it('every recorded agy moment while agy runs has the command line as its title, which gives no card title', () => {
    const running = AGY_RECORDS.moments.filter(({ record }) => record.agent === 'agy');
    expect(running.map(({ moment }) => moment))
      .toEqual(['launching', 'trust-dialog', 'before-prompt', 'working', 'blocked', 'after-turn']);
    for (const { moment, record } of running) {
      expect(normalizeEngineTitle('agy', record.terminal_title_stripped, record.cwd), moment).toBe('');
    }
  });

  it.each([
    ['agy', ''],
    ['agy --mode accept-edits', ''],
    ['  agy  ', ''],
    ['Fix the login form', 'Fix the login form'],
    ['agyle board', 'agyle board'],
    ['u@mac:/Users/u/project', 'u@mac:/Users/u/project'],
    ['', ''],
  ] as const)('%j gives %j', (title, expected) => {
    expect(normalizeEngineTitle('agy', title, '/Users/u/project')).toBe(expected);
  });
});
