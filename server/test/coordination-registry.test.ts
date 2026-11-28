/**
 * Coordinator registry (`server/src/coordination/registry.ts`): which session is a project's coordinator.
 *
 * The cases follow the life of a coordinator as the session manager reports it: a Launch with the coordinator switch
 * (reservation while it starts, then confirm or release), a resume from the list, a fork, a new conversation in the
 * same pane, a close, a process without the plugin and a server restart (a second registry on the same data
 * directory).
 */
import { mkdirSync, mkdtempSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { beforeEach, describe, expect, it } from 'vitest';
import {
  COORDINATOR_REGISTRY_FILENAME, COORDINATOR_REGISTRY_MAX_ENTRIES, openCoordinatorRegistry,
} from '../src/coordination/registry.ts';
import type { CoordinatorCandidate, CoordinatorRegistry } from '../src/coordination/registry.ts';

const PROJECT = '/Users/u/Projects/atlas';
const OTHER_PROJECT = '/Users/u/Projects/demo';
/** Conversations (engine session ids). */
const X = '11111111-1111-4111-8111-111111111111';
const Y = '22222222-2222-4222-8222-222222222222';
const Z = '33333333-3333-4333-8333-333333333333';
const W = '44444444-4444-4444-8444-444444444444';

let dataDir: string;
let lines: string[];
let clock: number;

beforeEach(() => {
  dataDir = mkdtempSync(join(tmpdir(), 'creg-'));
  lines = [];
  clock = Date.parse('2026-01-05T10:00:00.000Z');
});

function open(): CoordinatorRegistry {
  return openCoordinatorRegistry({ dataDir, log: (line) => { lines.push(line); }, now: () => clock });
}

const file = (): string => join(dataDir, COORDINATOR_REGISTRY_FILENAME);
const stored = (): unknown => JSON.parse(readFileSync(file(), 'utf8')) as unknown;

function candidate(sessionId: string, conversation: string | undefined, plugin = true, project = PROJECT):
CoordinatorCandidate {
  return { sessionId, project, conversation, plugin };
}

/** A Launch with the coordinator switch that started: session `sessionId` runs `conversation`. */
async function launch(registry: CoordinatorRegistry, sessionId: string, conversation: string): Promise<void> {
  const reserved = registry.reserveLaunch(PROJECT);
  if (!reserved.ok) throw new Error(`launch refused: ${reserved.reason}`);
  expect(registry.confirm(reserved.reservation, sessionId, conversation)).toBe(true);
  await registry.idle();
}

describe('coordinator registry: Launch with the coordinator switch', () => {
  it('the started session is the coordinator of its project, and the file keeps its conversation', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    expect(registry.holds('s1')).toBe(true);
    expect(registry.coordinatorOf(PROJECT)).toBe('s1');
    expect(registry.observe(candidate('s1', X))).toBe(true);
    expect(stored()).toEqual({
      format: 1, coordinators: [{ project: PROJECT, conversation: X, since: '2026-01-05T10:00:00.000Z' }],
    });
    expect(statSync(file()).mode & 0o777).toBe(0o600);
    expect(lines).toEqual([]);
  });

  it('a second Launch while the first is starting is refused; another project is not affected', () => {
    const registry = open();
    const first = registry.reserveLaunch(PROJECT);
    expect(first.ok).toBe(true);
    expect(registry.reserveLaunch(PROJECT)).toEqual({ ok: false, reason: 'starting' });
    expect(registry.reserveLaunch(OTHER_PROJECT).ok).toBe(true);
    expect(registry.coordinatorOf(PROJECT)).toBeUndefined();
  });

  it('a second Launch while the coordinator lives is refused', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    expect(registry.reserveLaunch(PROJECT)).toEqual({ ok: false, reason: 'live' });
  });

  it('a failed start releases the reservation and keeps the stored conversation', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    registry.ended('s1');
    const reserved = registry.reserveLaunch(PROJECT);
    if (!reserved.ok) throw new Error('refused');
    registry.release(reserved.reservation);
    // The failed start confirms nothing, even if a late confirm arrives.
    expect(registry.confirm(reserved.reservation, 's2', Y)).toBe(false);
    await registry.idle();
    expect(registry.reserveLaunch(PROJECT).ok).toBe(true);
    expect(stored()).toMatchObject({ coordinators: [{ project: PROJECT, conversation: X }] });
  });

  it('a new Launch after the coordinator closed replaces the stored conversation', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    registry.ended('s1');
    clock += 60_000;
    await launch(registry, 's2', Y);
    expect(stored()).toEqual({
      format: 1, coordinators: [{ project: PROJECT, conversation: Y, since: '2026-01-05T10:01:00.000Z' }],
    });
    // The older conversation is no longer the project's coordinator.
    registry.ended('s2');
    expect(registry.reserveResume(PROJECT, X, 's3')).toBeNull();
    expect(registry.observe(candidate('s3', X))).toBe(false);
  });

  it('a project path that is not absolute is refused', () => {
    const registry = open();
    expect(registry.reserveLaunch('Projects/atlas')).toEqual({ ok: false, reason: 'invalid' });
    expect(registry.reserveLaunch('')).toEqual({ ok: false, reason: 'invalid' });
  });

  it('a confirm with a malformed conversation id gives no role and stores nothing', async () => {
    const registry = open();
    const reserved = registry.reserveLaunch(PROJECT);
    if (!reserved.ok) throw new Error('refused');
    expect(registry.confirm(reserved.reservation, 's1', '../../etc/passwd')).toBe(false);
    await registry.idle();
    expect(registry.coordinatorOf(PROJECT)).toBeUndefined();
    expect(registry.reserveLaunch(PROJECT).ok).toBe(true);
    expect(() => statSync(file())).toThrow();
  });
});

describe('coordinator registry: fork, resume and close', () => {
  it('a fork is an ordinary session, while the original lives and after it closed', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    expect(registry.observe(candidate('s2', Z, false))).toBe(false);
    expect(registry.observe(candidate('s2', Z, true))).toBe(false);
    expect(registry.coordinatorOf(PROJECT)).toBe('s1');
    registry.ended('s1');
    expect(registry.observe(candidate('s2', Z, true))).toBe(false);
    expect(registry.coordinatorOf(PROJECT)).toBeUndefined();
  });

  it('a close leaves the project without a coordinator', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    registry.ended('s1');
    expect(registry.holds('s1')).toBe(false);
    expect(registry.coordinatorOf(PROJECT)).toBeUndefined();
  });

  it('a resume without a live coordinator is the coordinator', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    registry.ended('s1');
    const reservation = registry.reserveResume(PROJECT, X, 's1');
    expect(reservation).not.toBeNull();
    if (reservation === null) return;
    expect(registry.confirm(reservation, 's1', X)).toBe(true);
    expect(registry.coordinatorOf(PROJECT)).toBe('s1');
  });

  it('a resume into a new card, whose id comes with its pane, is the coordinator only while nobody holds the role', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    expect(registry.reserveResume(PROJECT, X, undefined)).toBeNull();
    registry.ended('s1');
    const reservation = registry.reserveResume(PROJECT, X, undefined);
    expect(reservation).not.toBeNull();
    if (reservation === null) return;
    expect(registry.confirm(reservation, 'herdr-w0-new2', Y)).toBe(false);
    const again = registry.reserveResume(PROJECT, X, undefined);
    if (again === null) throw new Error('resume refused');
    expect(registry.confirm(again, 'herdr-w0-new2', X)).toBe(true);
    expect(registry.coordinatorOf(PROJECT)).toBe('herdr-w0-new2');
  });

  it('a resume of the stored conversation in another session while the coordinator lives is ordinary', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    expect(registry.reserveResume(PROJECT, X, 's2')).toBeNull();
    expect(registry.observe(candidate('s2', X))).toBe(false);
    expect(registry.coordinatorOf(PROJECT)).toBe('s1');
  });

  it('the coordinator resumed in its own session (a restart) keeps the role', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    const reservation = registry.reserveResume(PROJECT, X, 's1');
    expect(reservation).not.toBeNull();
    if (reservation === null) return;
    // The old process is still the holder until the new one starts.
    expect(registry.observe(candidate('s1', X))).toBe(true);
    expect(registry.confirm(reservation, 's1', X)).toBe(true);
    expect(registry.coordinatorOf(PROJECT)).toBe('s1');
  });

  it('a resume of a conversation the registry does not keep is ordinary', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    registry.ended('s1');
    expect(registry.reserveResume(PROJECT, W, 's2')).toBeNull();
    expect(registry.reserveResume(OTHER_PROJECT, X, 's2')).toBeNull();
  });

  it('a resume without the plugin in the process is ordinary', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    registry.ended('s1');
    expect(registry.observe(candidate('s2', X, false))).toBe(false);
    expect(registry.coordinatorOf(PROJECT)).toBeUndefined();
    // The coordinator's own process restarted without the plugin loses the role too.
    expect(registry.observe(candidate('s3', X, true))).toBe(true);
    expect(registry.observe(candidate('s3', X, false))).toBe(false);
    expect(registry.coordinatorOf(PROJECT)).toBeUndefined();
  });

  it('two concurrent resumes of the same conversation give one role', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    registry.ended('s1');
    const first = registry.reserveResume(PROJECT, X, 's2');
    const second = registry.reserveResume(PROJECT, X, 's3');
    expect(first).not.toBeNull();
    expect(second).toBeNull();
    // A pane of the same conversation seen meanwhile does not take the reserved role either.
    expect(registry.observe(candidate('s3', X))).toBe(false);
    if (first !== null) expect(registry.confirm(first, 's2', X)).toBe(true);
    expect(registry.observe(candidate('s3', X))).toBe(false);
    expect(registry.coordinatorOf(PROJECT)).toBe('s2');
  });

  it('two panes of the stored conversation found by a resync give one role, to the first one seen', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    registry.ended('s1');
    expect(registry.observe(candidate('s2', X))).toBe(true);
    expect(registry.observe(candidate('s3', X))).toBe(false);
    expect(registry.observe(candidate('s2', X))).toBe(true);
    expect(registry.coordinatorOf(PROJECT)).toBe('s2');
  });

  it('a resume reservation blocks a Launch, and a released one frees the project', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    registry.ended('s1');
    const reservation = registry.reserveResume(PROJECT, X, 's1');
    expect(reservation).not.toBeNull();
    expect(registry.reserveLaunch(PROJECT)).toEqual({ ok: false, reason: 'starting' });
    if (reservation !== null) registry.release(reservation);
    expect(registry.reserveLaunch(PROJECT).ok).toBe(true);
  });
});

describe('coordinator registry: a new conversation in the coordinator pane', () => {
  it('`/resume` of another conversation does not inherit the role', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    expect(registry.observe(candidate('s1', W))).toBe(false);
    expect(registry.holds('s1')).toBe(false);
    expect(registry.coordinatorOf(PROJECT)).toBeUndefined();
  });

  it('`/clear` ends the role, so threads have no live coordinator; `/resume` of the stored one brings it back',
    async () => {
      const registry = open();
      await launch(registry, 's1', X);
      // `/clear`: the same pane, a new conversation id.
      expect(registry.observe(candidate('s1', Y))).toBe(false);
      expect(registry.coordinatorOf(PROJECT)).toBeUndefined();
      // The stored conversation stays: `/resume` of it in the same pane is the coordinator again.
      expect(registry.observe(candidate('s1', X))).toBe(true);
      expect(registry.coordinatorOf(PROJECT)).toBe('s1');
    });

  it('an unknown conversation (not reported yet) keeps the holder and gives no one else the role', async () => {
    const registry = open();
    await launch(registry, 's1', X);
    expect(registry.observe(candidate('s1', undefined))).toBe(true);
    registry.ended('s1');
    expect(registry.observe(candidate('s2', undefined))).toBe(false);
  });
});

describe('coordinator registry: a session that took the role on its own', () => {
  it('`/rarog:coordinator` typed without a Launch is an ordinary session', async () => {
    const registry = open();
    expect(registry.observe(candidate('s1', X, true))).toBe(false);
    expect(registry.coordinatorOf(PROJECT)).toBeUndefined();
    await launch(registry, 's2', Y);
    registry.ended('s2');
    expect(registry.observe(candidate('s1', X, true))).toBe(false);
  });
});

describe('coordinator registry: the file', () => {
  it('survives a server restart: a new registry on the same data directory grants the role', async () => {
    const first = open();
    await launch(first, 's1', X);
    const second = open();
    expect(second.coordinatorOf(PROJECT)).toBeUndefined();
    expect(second.observe(candidate('s9', X))).toBe(true);
    expect(second.coordinatorOf(PROJECT)).toBe('s9');
    expect(second.observe(candidate('s10', X, true, OTHER_PROJECT))).toBe(false);
  });

  it('keeps one entry per project, the newest projects up to the cap', async () => {
    const registry = open();
    for (let i = 0; i <= COORDINATOR_REGISTRY_MAX_ENTRIES; i += 1) {
      clock += 1000;
      const reserved = registry.reserveLaunch(`/p/${String(i)}`);
      if (!reserved.ok) throw new Error('refused');
      registry.confirm(reserved.reservation, `s${String(i)}`, X);
    }
    await registry.idle();
    const entries = (stored() as { coordinators: { project: string }[] }).coordinators;
    expect(entries).toHaveLength(COORDINATOR_REGISTRY_MAX_ENTRIES);
    expect(entries.map((entry) => entry.project)).not.toContain('/p/0');
    expect(entries.map((entry) => entry.project)).toContain(`/p/${String(COORDINATOR_REGISTRY_MAX_ENTRIES)}`);
  });

  it('a file of long multi-byte project paths stays under the read cap and reads back', async () => {
    const registry = open();
    const long = (i: number): string => `/${'ż'.repeat(4000)}/${String(i)}`;
    for (let i = 0; i < COORDINATOR_REGISTRY_MAX_ENTRIES; i += 1) {
      clock += 1000;
      const reserved = registry.reserveLaunch(long(i));
      if (!reserved.ok) throw new Error('refused');
      registry.confirm(reserved.reservation, `s${String(i)}`, X);
    }
    await registry.idle();
    expect(statSync(file()).size).toBeLessThanOrEqual(1024 * 1024);
    const newest = long(COORDINATOR_REGISTRY_MAX_ENTRIES - 1);
    // The newest Launch is still the coordinator in memory, and after a restart.
    expect(registry.coordinatorOf(newest)).toBe(`s${String(COORDINATOR_REGISTRY_MAX_ENTRIES - 1)}`);
    expect(registry.coordinatorOf(long(0))).toBeUndefined();
    const restarted = open();
    expect(restarted.observe(candidate('s-new', X, true, newest))).toBe(true);
    expect(lines).toEqual([]);
  });

  const since = '2026-01-05T10:00:00.000Z';
  const fileOf = (coordinators: unknown[]): string => JSON.stringify({ format: 1, coordinators });
  it.each([
    ['not JSON', '{'],
    ['another format', JSON.stringify({ format: 2, coordinators: [] })],
    ['a relative project', fileOf([{ project: 'p', conversation: X, since }])],
    ['a malformed conversation', fileOf([{ project: PROJECT, conversation: '../x', since }])],
    ['a bad instant', fileOf([{ project: PROJECT, conversation: X, since: 'yesterday' }])],
    ['a duplicate project', fileOf([
      { project: PROJECT, conversation: X, since }, { project: PROJECT, conversation: Y, since },
    ])],
  ])('a file with %s reads as an empty registry with one log line, and the next write replaces it',
    async (_name, text) => {
      writeFileSync(file(), text, { mode: 0o600 });
      const registry = open();
      expect(registry.observe(candidate('s1', X))).toBe(false);
      expect(lines).toHaveLength(1);
      expect(lines[0]).toContain(COORDINATOR_REGISTRY_FILENAME);
      await launch(registry, 's2', Z);
      expect(stored()).toMatchObject({ format: 1, coordinators: [{ project: PROJECT, conversation: Z }] });
    });

  it('a missing file is an empty registry without a log line', () => {
    const registry = open();
    expect(registry.observe(candidate('s1', X))).toBe(false);
    expect(lines).toEqual([]);
  });

  it('a failed write keeps the role in memory and logs one line', async () => {
    // A directory under the file name: the rename fails.
    const blocked = mkdtempSync(join(tmpdir(), 'creg-'));
    dataDir = blocked;
    mkdirSync(join(blocked, COORDINATOR_REGISTRY_FILENAME, 'x'), { recursive: true });
    const registry = open();
    expect(lines).toHaveLength(1);
    lines.length = 0;
    await launch(registry, 's1', X);
    expect(registry.coordinatorOf(PROJECT)).toBe('s1');
    expect(lines).toHaveLength(1);
    expect(lines[0]).toContain('not written');
  });
});
