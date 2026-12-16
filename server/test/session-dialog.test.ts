/**
 * A decision on a dialog card addressed by the session itself (`server/src/sessions/session-dialog.ts`): the approve
 * button of a recognized dialog (`SessionSummary.herdrDialog`) after the driver refused the decision. A real session
 * manager on the herdr supervisor and driver fakes (`helpers/manager-herdr-atrapy.ts`); the driver fake answers what
 * the test sets and sends the events the test queues.
 */
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { APPLIED, refused } from '../src/drivers/types.ts';
import type { RefuseReason } from '../src/drivers/types.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager } from '../src/sessions/manager.ts';
import { FakeSupervisor, PROJECT, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';
import type { FakeHerdrDriver } from './helpers/manager-herdr-atrapy.ts';

let base = '';
const closers: (() => Promise<void>)[] = [];

beforeEach(async () => {
  base = await mkdtemp(join(tmpdir(), 'rarog-sd-'));
});

afterEach(async () => {
  for (const close of closers.splice(0)) await close();
  await rm(base, { recursive: true, force: true });
});

interface Rig {
  readonly manager: Manager;
  readonly driver: FakeHerdrDriver;
  readonly id: string;
}

/** One herdr pane whose dialog the driver recognized as the trust dialog: a card with the approve button. */
async function onTrust(): Promise<Rig> {
  const supervisor = new FakeSupervisor();
  const manager = await createManager({
    demo: false, dataDir: join(base, 'manager'), projects: [{ path: PROJECT, name: 'atlas' }], projectRoots: [],
    gitStatus: null, gitWatcher: null, liveSessionsReader: () => Promise.resolve(null), herdrSupervisor: supervisor,
    herdrDeps: makeDeps(), herdrRoots: [PROJECT], herdrSend: true,
  });
  closers.push(async () => {
    await manager.dispose();
    supervisor.dispose();
  });
  await manager.ready;
  supervisor.appear(makeAgent());
  await flush();
  const id = manager.list().find((s) => s.paneId !== undefined)?.id ?? '';
  const driver = supervisor.driver(makeAgent().key);
  driver.queue.push({ type: 'screen-dialog', knownDialog: 'trust' });
  await flush();
  expect(button({ manager, driver, id })).toBe('trust');
  return { manager, driver, id };
}

const button = (rig: Rig): string | undefined => rig.manager.list().find((s) => s.id === rig.id)?.herdrDialog;
const allow = (rig: Rig): Promise<unknown> => rig.manager.resolvePermission(rig.id, rig.id, 'allow', 'iphone');
const allowsSent = (rig: Rig): number => rig.driver.dziennik.sterowanie()
  .filter((call) => call === 'respondPermission:allow').length;

describe('session-addressed dialog: the approve button after a refused decision', () => {
  it.each<RefuseReason>(['screen-changed', 'send-failed'])(
    'the driver refuses with `%s` and keeps its card: the button stays, and the next approve reaches the driver',
    async (reason) => {
      const rig = await onTrust();
      rig.driver.decisionOutcome = refused(reason);
      expect(await allow(rig)).toEqual({ outcome: 'refused', reason });
      expect(button(rig)).toBe('trust');
      rig.driver.decisionOutcome = APPLIED;
      expect(await allow(rig)).toEqual({ outcome: 'ok' });
      expect(allowsSent(rig)).toBe(2);
    },
  );

  it('the driver withdraws its card during the decision and refuses: the button does not come back', async () => {
    const rig = await onTrust();
    rig.driver.decisionOutcome = refused('screen-changed');
    rig.driver.holdDecision = true;
    const decision = allow(rig);
    await flush();
    rig.driver.queue.push({ type: 'permission-cleared', reason: 'screen changed' });
    await flush();
    rig.driver.settleDecision();
    expect(await decision).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(button(rig)).toBeUndefined();
  });

  it('a card of another dialog comes during the decision: the refusal keeps the new card', async () => {
    const rig = await onTrust();
    rig.driver.decisionOutcome = refused('screen-changed');
    rig.driver.holdDecision = true;
    const decision = allow(rig);
    await flush();
    rig.driver.queue.push({ type: 'screen-dialog', reason: 'unreadable' });
    await flush();
    rig.driver.settleDecision();
    expect(await decision).toEqual({ outcome: 'refused', reason: 'screen-changed' });
    expect(button(rig)).toBeUndefined();
  });
});
