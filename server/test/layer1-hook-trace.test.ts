/**
 * The trace of Rarog's hook for one session (`consentHookTrace`, `layer1/hook-trace.ts`): the registration window
 * since the previous dialog episode, the channel cards and pool, and the per-call dumps and request markers on disk
 * with the records that settle them.
 */
import { mkdir, mkdtemp, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import type { ConsentLink } from '../src/bootstrap/consent.ts';
import { HOOK_MARKERS_DIRNAME, HOOK_PENDING_DIRNAME } from '../src/herdr/dialogs/hook/contract.ts';
import type { ConsentCycle } from '../src/herdr/dialogs/layer1/cycle.ts';
import { consentHookTrace } from '../src/herdr/dialogs/layer1/hook-trace.ts';
import { SESSION } from './helpers/herdr-driver-atrapy.ts';

describe('consentHookTrace', () => {
  const link = (acceptedAt: number): ConsentLink => ({
    cycle: null,
    registry: { entries: () => [{ sessionId: SESSION, agentId: undefined, key: 'k', acceptedAt }] },
  } as unknown as ConsentLink);

  it.each([
    ['a registration accepted after the previous episode ended', 2_000, true],
    ['a registration accepted at the end of the previous episode', 1_000, true],
    ['a registration of the previous episode', 999, false],
  ] as const)('%s', async (_name, acceptedAt, trace) => {
    const dataDir = await mkdtemp(join(tmpdir(), 'rarog-no-hook-'));
    expect(consentHookTrace(link(acceptedAt), dataDir, SESSION, 1_000)).toBe(trace);
  });

  it.each([
    ['a per-call dump on disk without a record', null, true],
    ['a per-call dump on disk whose record waits', 'sent', true],
    ['a per-call dump on disk whose record is settled', 'applied', false],
    ['a per-call dump on disk whose record is revoked', 'revoked', false],
  ] as const)('%s', async (_name, state, trace) => {
    const dataDir = await mkdtemp(join(tmpdir(), 'rarog-no-hook-'));
    const key = callKey(1);
    await writeDump(dataDir, key);
    const cycle = fakeCycle({ records: state === null ? {} : { [key]: state } });
    expect(consentHookTrace({ cycle, registry: null }, dataDir, SESSION, 1_000)).toBe(trace);
  });

  // Request markers the pool has not taken yet: a marker written after the last channel observation.
  it.each([
    ['a request marker on disk without a record', callKey(2), {}, [], true],
    ['a request marker on disk whose record waits', callKey(2), { [callKey(2)]: 'pending' }, [], true],
    ['a request marker on disk whose record is settled', callKey(2), { [callKey(2)]: 'released' }, [], false],
    ['a request marker without a call key', 'anon-4100-1000', {}, [], true],
    ['a request marker of a request that left the pool', callKey(2), {}, [callKey(2)], false],
  ] as const)('%s', async (_name, name, records, exited, trace) => {
    const dataDir = await mkdtemp(join(tmpdir(), 'rarog-no-hook-'));
    await writeMarker(dataDir, name);
    const cycle = fakeCycle({ records, exited });
    expect(consentHookTrace({ cycle, registry: null }, dataDir, SESSION, 1_000)).toBe(trace);
  });

  it('a request marker that cannot be read counts as a trace', async () => {
    const dataDir = await mkdtemp(join(tmpdir(), 'rarog-no-hook-'));
    const dir = join(dataDir, HOOK_MARKERS_DIRNAME, SESSION);
    await mkdir(dir, { recursive: true });
    await writeFile(join(dir, `${callKey(3)}.json`), '{');
    expect(consentHookTrace({ cycle: fakeCycle({}), registry: null }, dataDir, SESSION, 1_000)).toBe(true);
  });

  it.each([
    ['a pool candidate without a record', { candidates: [{ key: callKey(4), exitAt: null }] }, true],
    ['a pool candidate whose record waits', {
      candidates: [{ key: callKey(4), exitAt: null }], records: { [callKey(4)]: 'deciding' } }, true],
    ['a pool candidate whose record is settled', {
      candidates: [{ key: callKey(4), exitAt: null }], records: { [callKey(4)]: 'settled-at-desk' } }, false],
    ['a pool candidate that exited', { candidates: [{ key: callKey(4), exitAt: 1_200 }] }, false],
    ['a pool past its cap', { overflow: true }, true],
    ['a channel card holding the dialog', { cards: ['sent'] }, true],
    ['a channel card that no longer holds it', { cards: ['applied', 'unknown'] }, false],
    ['nothing at all', {}, false],
  ] as const)('%s', async (_name, cycle, trace) => {
    const dataDir = await mkdtemp(join(tmpdir(), 'rarog-no-hook-'));
    expect(consentHookTrace({ cycle: fakeCycle(cycle), registry: null }, dataDir, SESSION, 1_000)).toBe(trace);
  });

  it('a per-call dump that cannot be read leaves the scan incomplete, which counts as a trace', async () => {
    const dataDir = await mkdtemp(join(tmpdir(), 'rarog-no-hook-'));
    const dir = join(dataDir, HOOK_PENDING_DIRNAME, SESSION);
    await mkdir(dir, { recursive: true });
    await writeFile(join(dir, `${callKey(5)}.json`), JSON.stringify({ key: callKey(6), ...BASH_CALL }));
    const cycle = fakeCycle({ records: { [callKey(5)]: 'applied', [callKey(6)]: 'applied' } });
    expect(consentHookTrace({ cycle, registry: null }, dataDir, SESSION, 1_000)).toBe(true);
  });

  it('without the consent cycle every request on disk counts', async () => {
    const dataDir = await mkdtemp(join(tmpdir(), 'rarog-no-hook-'));
    await writeDump(dataDir, callKey(7));
    expect(consentHookTrace({ cycle: null, registry: null }, dataDir, SESSION, 1_000)).toBe(true);
  });
});

/** The hook's request marker `<name>.json`: under the call key with the prompt, or `anon-<pid>-<start>` without. */
async function writeMarker(dataDir: string, name: string): Promise<void> {
  const dir = join(dataDir, HOOK_MARKERS_DIRNAME, SESSION);
  await mkdir(dir, { recursive: true });
  const anon = name.startsWith('anon-');
  const marker = {
    ...BASH_CALL, key: anon ? null : name, promptId: anon ? null : 'p1', pid: 4100, startedAt: 1_000,
  };
  await writeFile(join(dir, `${name}.json`), JSON.stringify(marker));
}

/** A per-call key of the hook: a prompt prefix and 32 hex digits. */
const callKey = (n: number): string => `p1-${String(n).padStart(32, '0')}`;

const BASH_CALL = {
  sessionId: SESSION, promptId: 'p1', pid: 61_000, startedAt: 1_000, toolName: 'Bash',
  toolInput: { command: 'true' }, cwd: '/srv/project', at: 1_100, inputSha256: 'a'.repeat(64),
};

/** The hook's per-call dump `<key>.json` of a `Bash` call, as the hook writes it while it waits. */
async function writeDump(dataDir: string, key: string): Promise<void> {
  const dir = join(dataDir, HOOK_PENDING_DIRNAME, SESSION);
  await mkdir(dir, { recursive: true });
  await writeFile(join(dir, `${key}.json`), JSON.stringify({ key, ...BASH_CALL }));
}

/** The consent cycle as `consentHookTrace` reads it: cards, the session pool and record states by key. */
function fakeCycle(opts: {
  records?: Readonly<Record<string, string>>;
  cards?: readonly string[];
  candidates?: readonly { readonly key: string; readonly exitAt: number | null }[];
  exited?: readonly string[];
  overflow?: boolean;
}): ConsentCycle {
  const candidates = opts.candidates ?? [];
  return {
    cards: () => (opts.cards ?? []).map((state, n) => ({ permId: callKey(100 + n), state })),
    pool: () => ({
      candidates: candidates.map(({ key, exitAt }) => ({ dump: { key }, exitAt })),
      exited: (opts.exited ?? []).map((key) => ({ key, exitAt: 1_200 })), exitedAt: null, unlockedAt: null,
      overflow: opts.overflow === true,
    }),
    record: (_sessionId: string, key: string) => {
      const state = opts.records?.[key];
      return state === undefined ? null : { key, state };
    },
    poolKnows: (_sessionId: string, name: string) =>
      candidates.some((candidate) => candidate.key === name) || (opts.exited ?? []).includes(name),
  } as unknown as ConsentCycle;
}
