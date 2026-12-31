/**
 * The process of a session's pane read from its argv (`server/src/sessions/pane-process.ts`): one read serves every
 * consumer, and an answer that could not be worked out is asked again. When a reading holds, is dropped and is asked
 * again stands in `plugin-recovery.test.ts`, through the first consumer of the reader.
 */
import { describe, expect, it } from 'vitest';
import { PANE_PROCESS_RETRY_MS, PaneProcesses } from '../src/sessions/pane-process.ts';
import type { PaneProcessSession } from '../src/sessions/pane-process.ts';
import { flush } from './helpers/manager-herdr-atrapy.ts';

const SESSION: PaneProcessSession = { engineSessionId: 'f49530a2-0000-4000-8000-000000000001', paneId: 'w9:p72' };

describe('PaneProcesses', () => {
  it('two consumers of one process take their facts from one read of the pane', async () => {
    let reads = 0;
    const processes = new PaneProcesses<PaneProcessSession, { resumed: boolean; words: number }>({
      readProcesses: () => {
        reads += 1;
        return Promise.resolve([{ pid: 4, argv: ['claude', '--resume', 'X'] }]);
      },
      factsOf: (argv) => ({ resumed: argv.includes('--resume'), words: argv.length }),
    }, { cliProcesses: () => [{ pid: 4 }] });
    const told: string[] = [];
    processes.onTaken((session) => { told.push(`first ${String(processes.readingOf(session)?.facts.resumed)}`); });
    processes.onTaken((session) => { told.push(`second ${String(processes.readingOf(session)?.facts.words)}`); });

    expect(processes.readingOf(SESSION)).toBeUndefined();
    expect(processes.readingOf(SESSION)).toBeUndefined();
    await flush();
    expect(processes.readingOf(SESSION)).toEqual({ pid: 4, facts: { resumed: true, words: 3 } });
    expect(told).toEqual(['first true', 'second 3']);
    expect(reads).toBe(1);
  });

  it('facts that could not be worked out stay unknown and are asked again after the delay', async () => {
    let clock = 0;
    let works = false;
    const processes = new PaneProcesses<PaneProcessSession, string>({
      readProcesses: () => Promise.resolve([{ pid: 4, argv: ['claude'] }]),
      factsOf: () => (works ? Promise.resolve('known') : Promise.reject(new Error('the disk does not answer'))),
      now: () => clock,
    }, { cliProcesses: () => [{ pid: 4 }] });
    processes.readingOf(SESSION);
    await flush();
    works = true;
    clock = PANE_PROCESS_RETRY_MS - 1;
    processes.readingOf(SESSION);
    await flush();
    expect(processes.readingOf(SESSION)).toBeUndefined();
    clock = PANE_PROCESS_RETRY_MS;
    processes.readingOf(SESSION);
    await flush();
    expect(processes.readingOf(SESSION)).toEqual({ pid: 4, facts: 'known' });
  });
});
