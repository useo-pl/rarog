// CliRegistryState.cliPidsOf: once the fast tick has given a reading, a failed reading is unknown, never the older
// slow snapshot, so a send-back is not recognised from a process list that may be stale.
import { describe, expect, it } from 'vitest';
import type { CliVersionSnapshot } from '../src/cli-version.ts';
import { CliRegistryState } from '../src/sessions/cli-registry.ts';

const CONVERSATION = '3f2a9c1e-7b4d-4e8f-9a0b-1c2d3e4f5a6b';
const slow: CliVersionSnapshot = {
  installed: '2.1.328',
  registry: new Map([[CONVERSATION, [{ pid: 41001, version: '2.1.328', status: 'idle' }]]]),
};

function state(cliWaiting: boolean): CliRegistryState {
  return new CliRegistryState({ cliVersionReader: async () => slow, cliWaiting }, {
    sessions: new Map(), disposed: () => false, now: () => 0, emitSessionChanged: () => {},
  });
}

describe('cliPidsOf', () => {
  it('a failed fast reading after a good one -> unknown', async () => {
    const registry = state(true);
    await registry.cliTick();
    expect(registry.cliPidsOf(CONVERSATION)).toEqual([41001]);
    expect(registry.acceptCliRegistry({ installed: null, registry: null, generation: 99 })).toBe(true);
    expect(registry.cliPidsOf(CONVERSATION)).toBeNull();
  });

  it('without the fast tick -> the slow snapshot', async () => {
    const registry = state(false);
    await registry.cliTick();
    expect(registry.cliPidsOf(CONVERSATION)).toEqual([41001]);
  });
});
