/*
 * The Live Activity and Vertex conversations. The names and phases of a workflow are text of the conversation, and the
 * state of the tile goes through Apple in the clear, so with the protection on only a session known not to be from
 * Vertex shows its runs. The counters and the tap target carry no such text and do not change.
 */
import { generateKeyPairSync } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import type { SessionSummary } from '@rarog/shared';
import type { DeviceStore } from '../src/auth/index.ts';
import { createPush } from '../src/bootstrap/push.ts';
import type { RarogConfig } from '../src/config.ts';
import { aggregateState } from '../src/notify/live-activity-state.ts';
import { LIVE_ACTIVITY_COALESCE_MS, LIVE_ACTIVITY_HEARTBEAT_MS } from '../src/notify/live-activity.ts';
import type { ManagerApi } from '../src/sessions/manager-api.ts';
import { makeSummary } from './fake-manager.ts';
import {
  DEVICE, aps, registered, setup, stateOf, useLiveActivityHarness,
} from './helpers/live-activity-harness.ts';

useLiveActivityHarness();

const NOW = Date.parse('2026-12-23T12:00:00.000Z');

const running = (id: string, vertex: boolean | undefined): SessionSummary => makeSummary({
  id, state: 'running', ...(vertex === undefined ? {} : { vertex }),
  backgroundTasks: [{
    id: `task-${id}`, kind: 'workflow', description: `run-${id}`, runId: `wf_${id}`,
    run: { phases: ['Contracts'], agents: [{ id: `agent-${id}`, done: false, phase: 'Contracts' }] },
  }],
});
const SESSIONS = [running('from-vertex', true), running('unknown', undefined), running('plain', false)];

describe('Live Activity: workflow runs of a Vertex session', () => {
  it('with the protection on, only a session known not to be from Vertex shows its run', () => {
    const state = aggregateState(SESSIONS, NOW, { vertexProtection: true });
    expect(state.workflows?.map((run) => run.sessionId)).toEqual(['plain']);
    expect(state.moreWorkflows).toBeUndefined();
  });

  it('the counters and the tap target are the same as without the protection', () => {
    const { workflows: _on, moreWorkflows: _moreOn, ...on } = aggregateState(SESSIONS, NOW, { vertexProtection: true });
    const { workflows: _off, moreWorkflows: _moreOff, ...off } = aggregateState(SESSIONS, NOW);
    expect(on).toEqual(off);
    expect(on.working).toBe(3);
  });

  it('with the protection off every run shows, whatever the fields say', () => {
    const state = aggregateState(SESSIONS, NOW, { vertexProtection: false });
    expect((state.workflows?.length ?? 0) + (state.moreWorkflows ?? 0)).toBe(3);
  });

  it('a session that turns out to be from Vertex after the last recomputation is out of the next update', async () => {
    const h = setup([running('a', false)]);
    h.vertexProtection = true;
    await registered(h);
    await h.set([running('a', false)]);
    expect(stateOf(h.sent.at(-1) as never).workflows).toHaveLength(1);
    // No event of the manager in between: the heartbeat finds the fact on its own.
    h.sessions = [running('a', true)];
    const before = h.sent.length;
    await h.clock.advance(LIVE_ACTIVITY_HEARTBEAT_MS);
    expect(h.sent.length).toBeGreaterThan(before);
    for (const sent of h.sent.slice(before)) expect(stateOf(sent).workflows).toBeUndefined();
  });

  it('and out of the end of the activity', async () => {
    const h = setup([running('a', false)]);
    h.vertexProtection = true;
    await registered(h);
    await h.set([running('a', false)]);
    h.sessions = [running('a', true)];
    expect(h.controller.end(DEVICE, 'akt-1')).toBe(true);
    await h.clock.advance(0);
    const ends = h.sent.filter((sent) => aps(sent)['event'] === 'end');
    expect(ends).toHaveLength(1);
    for (const end of ends) expect(stateOf(end).workflows).toBeUndefined();
  });

  it('the server start hands the protection of the manager to the tile', async () => {
    const dataDir = await mkdtemp(join(tmpdir(), 'rarog-vertex-tile-'));
    const privateKey = generateKeyPairSync('ec', { namedCurve: 'prime256v1' }).privateKey
      .export({ type: 'pkcs8', format: 'pem' }).toString();
    let asked = 0;
    const manager = {
      list: () => SESSIONS, vertexProtection: () => { asked += 1; return true; },
    } as unknown as ManagerApi;
    const push = createPush({
      pushEnabled: true, pushE2e: true, dataDir,
      apns: { privateKey, keyId: 'ABC123DEFG', teamId: 'TEAM123456', topic: 'com.example.rarog' },
    } as unknown as RarogConfig, {
      managerRef: () => manager, devices: { active: () => [] } as unknown as DeviceStore,
      macStats: { current: () => undefined } as never,
      log: { info: () => {}, warn: () => {}, error: () => {} } as never,
    });
    try {
      push.apns?.liveActivity.poke();
      await new Promise((resolve) => setTimeout(resolve, LIVE_ACTIVITY_COALESCE_MS + 200));
      expect(asked).toBe(1);
    } finally {
      await push.close();
      await rm(dataDir, { recursive: true, force: true });
    }
  });
});
