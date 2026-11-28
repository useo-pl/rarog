/**
 * The live dialog card on the manager side (`server/src/sessions/live-dialog.ts`, `docs/dialogs.md`, "Live dialog
 * card"): the driver's `dialog-live` event sets and clears `SessionSummary.herdrDialogLive`, a card swap leaves it,
 * leaving the blocked state clears it, and a late field does not bring it back. The driver side is
 * `dialog-live-driver.test.ts`. Runs on the supervisor and driver fakes of `helpers/manager-herdr-atrapy.ts`.
 */
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { HerdrDialogLive, ServerEvent } from '@rarog/shared';
import { createManager } from '../src/sessions/manager.ts';
import type { Manager, ManagerConfig } from '../src/sessions/manager.ts';
import type { NoteInput, NotifierLike } from '../src/notify/index.ts';
import { FakeSupervisor, PROJECT, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';
import type { FakeHerdrDriver } from './helpers/manager-herdr-atrapy.ts';

const LIVE: HerdrDialogLive = {
  id: 'lv:0123456789ab', rev: 0, text: '  New workspace setup\n\n  ❯ 1. Continue\n    2. Stop',
  cursorLabel: 'Continue', keys: ['escape', 'up', 'down', 'enter'],
};
const NEXT: HerdrDialogLive = { ...LIVE, rev: 1, cursorLabel: 'Stop' };
const OTHER: HerdrDialogLive = { ...LIVE, id: 'lv:ba9876543210' };

describe('live dialog card: the session field', () => {
  let dataDir: string;
  const managers: Manager[] = [];
  const supervisors: FakeSupervisor[] = [];

  beforeEach(async () => {
    dataDir = await mkdtemp(join(tmpdir(), 'rarog-live-'));
  });

  afterEach(async () => {
    for (const manager of managers.splice(0)) await manager.dispose();
    for (const supervisor of supervisors.splice(0)) supervisor.dispose();
    await rm(dataDir, { recursive: true, force: true });
  });

  interface Pane {
    readonly manager: Manager;
    readonly driver: FakeHerdrDriver;
    readonly id: string;
    readonly notes: NoteInput[];
  }

  /** A manager with one herdr session whose pane waits on a dialog without buttons. */
  async function blockedPane(overrides: Partial<ManagerConfig> = {}): Promise<Pane> {
    const notes: NoteInput[] = [];
    const notifier: NotifierLike = {
      note: (input) => { notes.push(input); }, seen: () => undefined, forget: () => undefined, quiet: () => undefined,
    };
    const supervisor = new FakeSupervisor();
    supervisors.push(supervisor);
    const manager = await createManager({
      demo: false, dataDir, projects: [{ path: PROJECT, name: 'atlas' }], projectRoots: [], gitStatus: null,
      maxPanes: 6, herdrSupervisor: supervisor, herdrDeps: makeDeps(), herdrRoots: [PROJECT], herdrSend: true,
      notifier, ...overrides,
    });
    managers.push(manager);
    await manager.ready;
    supervisor.appear(makeAgent());
    await flush();
    const id = manager.list().find((s) => s.paneId !== undefined)?.id ?? '';
    expect(id).not.toBe('');
    const driver = supervisor.driver('w9:p72');
    driver.queue.push({ type: 'screen-dialog', reason: 'unreadable' });
    await flush();
    expect(manager.list().find((s) => s.id === id)?.state).toBe('waiting-permission');
    return { manager, driver, id, notes };
  }

  function record(manager: Manager): ServerEvent[] {
    const out: ServerEvent[] = [];
    manager.onEvent((scope, _seq, event) => { if (scope === 'global') out.push(event); });
    return out;
  }

  const fieldOf = (pane: Pane): HerdrDialogLive | undefined =>
    pane.manager.list().find((s) => s.id === pane.id)?.herdrDialogLive;

  it('a new occurrence or revision: the field and one list frame, no pending, state or push; a repeat: nothing',
    async () => {
      const pane = await blockedPane();
      const notified = pane.notes.length;
      const frames = record(pane.manager);
      pane.driver.queue.push({ type: 'dialog-live', live: LIVE });
      await flush();
      expect(fieldOf(pane)).toEqual(LIVE);
      expect(frames.map((e) => e.type)).toEqual(['session-changed']);

      pane.driver.queue.push({ type: 'dialog-live', live: LIVE });
      await flush();
      expect(frames).toHaveLength(1);

      pane.driver.queue.push({ type: 'dialog-live', live: NEXT });
      await flush();
      expect(fieldOf(pane)).toEqual(NEXT);
      expect(frames).toHaveLength(2);

      pane.driver.queue.push({ type: 'dialog-live' });
      await flush();
      expect(fieldOf(pane)).toBeUndefined();
      expect(frames.map((e) => e.type)).toEqual(['session-changed', 'session-changed', 'session-changed']);
      expect(pane.manager.transcript(pane.id).pendingPermissions).toEqual([]);
      expect(pane.notes, 'the live card wakes no push').toHaveLength(notified);
    });

  it('a card swap leaves the field: the driver owns its lifetime', async () => {
    const pane = await blockedPane();
    pane.driver.queue.push({ type: 'dialog-live', live: LIVE });
    await flush();
    pane.driver.queue.push({ type: 'permission-cleared' });
    pane.driver.queue.push({ type: 'screen-dialog', reason: 'mismatch' });
    await flush();
    expect(fieldOf(pane)).toEqual(LIVE);
    pane.driver.queue.push({ type: 'dialog-live', live: OTHER });
    await flush();
    expect(fieldOf(pane)?.id).toBe(OTHER.id);
  });

  it('leaving the blocked state clears the field with a frame; a repeated `blocked` does not', async () => {
    const pane = await blockedPane();
    pane.driver.queue.push({ type: 'dialog-live', live: LIVE });
    await flush();
    const frames = record(pane.manager);
    pane.driver.queue.push({ type: 'agent-state', state: 'blocked' });
    await flush();
    expect(fieldOf(pane)).toEqual(LIVE);
    expect(frames).toEqual([]);
    pane.driver.queue.push({ type: 'agent-state', state: 'working' });
    await flush();
    expect(fieldOf(pane)).toBeUndefined();
    expect(frames.filter((e) => e.type === 'session-changed').length).toBeGreaterThan(0);
  });

  it('a late field after the session left the decision does not bring the card back', async () => {
    const pane = await blockedPane();
    pane.driver.queue.push({ type: 'agent-state', state: 'working' });
    await flush();
    const frames = record(pane.manager);
    pane.driver.queue.push({ type: 'dialog-live', live: LIVE });
    await flush();
    expect(fieldOf(pane)).toBeUndefined();
    expect(frames).toEqual([]);
  });
});
