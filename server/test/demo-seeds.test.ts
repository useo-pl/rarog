/**
 * Demo sessions from the seeds (`sessions/demo-seeds.ts`): the fixed `projectRoot` and `coordination` of a seed reach
 * the summary, so a coordinator scene in the demo content shows its roles without reading a disk; and every seed the app
 * lets the user write to takes a message, because the server refuses a send to a session without a driver.
 */
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import type { SessionCoordination } from '@rarog/shared';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { demoContentEn } from '../src/demo/content/en.ts';
import { demoContentPl } from '../src/demo/content/pl.ts';
import type { DemoContent } from '../src/demo/content/types.ts';
import { demoSeeds } from '../src/demo/seeds.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { SENDABLE_STATES } from '../src/sessions/state-sentences.ts';

const ROLE: SessionCoordination = {
  role: 'thread', name: 'Fix checkout', coordinatorId: 'demo-coordinator',
  merge: { state: 'ready', commits: 3, files: 6, since: '2026-11-27T08:00:00.000Z' },
};

describe('demo seeds: coordination fields', () => {
  let dataDir = '';
  const managers: Manager[] = [];
  beforeEach(async () => { dataDir = await mkdtemp(path.join(tmpdir(), 'rarog-demo-seeds-')); });
  afterEach(async () => {
    for (const manager of managers.splice(0)) await manager.dispose();
    await rm(dataDir, { force: true, recursive: true });
  });

  it('a seed with projectRoot and coordination carries both in its summary; a seed without them, neither', async () => {
    const first = demoContentEn.seeds;
    let target = '';
    const content: DemoContent = {
      ...demoContentEn,
      seeds: (kit) => first(kit).map((seed, index) => {
        if (index !== 0) return seed;
        target = seed.id;
        return { ...seed, projectRoot: '/Users/demo/Projects/atlas', coordination: ROLE };
      }),
    };
    const manager = await createManager({ demo: true, demoContent: content, dataDir });
    managers.push(manager);
    await manager.ready;
    const summary = manager.get(target);
    expect(summary?.projectRoot).toBe('/Users/demo/Projects/atlas');
    expect(summary?.coordination).toEqual(ROLE);
    // The coordinator scene of the set carries its own roles; the sessions of the roles carry none.
    const others = manager.list().filter((session) => session.id !== target && !session.id.startsWith('demo-atlas-'));
    expect(others.length).toBeGreaterThan(0);
    expect(others.filter((session) => session.coordination !== undefined || session.projectRoot !== undefined))
      .toEqual([]);
  });
});

describe('demo seeds: every seed in a sendable state takes a message', () => {
  let dataDir = '';
  const managers: Manager[] = [];
  beforeEach(async () => { dataDir = await mkdtemp(path.join(tmpdir(), 'rarog-demo-sendable-')); });
  afterEach(async () => {
    for (const manager of managers.splice(0)) await manager.dispose();
    await rm(dataDir, { force: true, recursive: true });
  });

  it.each([['en', demoContentEn], ['pl', demoContentPl]] as const)('%s', async (_lang, content) => {
    const sendable = demoSeeds(content).filter((seed) => SENDABLE_STATES.includes(seed.state)).map((seed) => seed.id);
    expect(sendable.length).toBeGreaterThan(0);
    const manager = await createManager({ demo: true, demoContent: content, dataDir });
    managers.push(manager);
    await manager.ready;
    const refused: string[] = [];
    for (const id of sendable) {
      try {
        await manager.sendMessage(id, 'hello');
      } catch {
        refused.push(id);
      }
    }
    expect(refused).toEqual([]);
  });
});
