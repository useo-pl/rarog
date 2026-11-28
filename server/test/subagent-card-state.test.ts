/**
 * Session state while a subagent's consent channel card stands in `pending`: the session stays in, or goes back to,
 * `waiting-permission`, even when herdr reports `working` or `idle`.
 *
 * A background subagent's request has no dialog on screen while the hook waits, so herdr says `working` ("When the
 * hook gets a request" in `docs/dialogs.md`) and never `blocked`. Without this rule herdr's `working` moved the
 * session to `running` within seconds, and the app showed a working agent while the phone card waited for an answer.
 * A main-thread card does not hold: its dialog stands on the pane, so herdr reports it.
 *
 * Real manager and notifier, fake herdr supervisor and driver, a consent channel whose cards the test sets.
 */
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { SessionState } from '@rarog/shared';
import type { DriverEvent } from '../src/drivers/types.ts';
import type { ConsentCardView } from '../src/herdr/dialogs/layer1/cards.ts';
import type { ConsentDecision, ConsentWireState } from '../src/herdr/dialogs/layer1/contract.ts';
import { Notifier, sessionLook } from '../src/notify/index.ts';
import type { PushContent } from '../src/notify/content.ts';
import { Presence } from '../src/notify/presence.ts';
import { createManager } from '../src/sessions/manager.ts';
import type { ConsentManagerChannel, Manager } from '../src/sessions/manager.ts';
import { ENGINE_SESSION, FakeSupervisor, PROJECT, flush, makeAgent, makeDeps } from './helpers/manager-herdr-atrapy.ts';

const PANE = 'w9:p72';
const PROMPT = '5c2d8e10-1f4a-4b7e-9c3d-6a8b0e2f4d17';
const KEY = `${PROMPT}-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa`;
const KEY_OTHER = `${PROMPT}-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb`;
const SUBAGENT = 'a0123456789abcdef';
const HOLD_LINE = (id: string, herdr: string): string =>
  `consent: session ${id} stays waiting-permission: subagent card pending (herdr: ${herdr})`;

function viewOf(permId: string, state: ConsentWireState, agentId: string | null): ConsentCardView {
  return {
    permId, sessionId: ENGINE_SESSION, promptId: PROMPT, toolName: 'Edit', agentId, presentation: null, state,
    canAllow: state === 'pending', canDeny: state === 'pending', canRelease: state === 'pending', unavailable: null,
    cause: null, late: false, createdAt: Date.now(),
  };
}

interface Built {
  readonly manager: Manager;
  readonly id: string;
  readonly lines: string[];
  /** Banners the notifier sent, by kind. */
  readonly pushed: string[];
  state(): SessionState | undefined;
  /** A card change from the channel cycle (`onCard` → `applyConsentCard`); the channel then reads this view. */
  card(permId: string, state: ConsentWireState, agentId: string | null, decision?: ConsentDecision | null): Promise<void>;
  push(event: DriverEvent): Promise<void>;
  /** Runs the notifier's armed checks. */
  fire(): Promise<void>;
}

describe('a subagent consent card in `pending` keeps the session `waiting-permission`', () => {
  let dataDir: string;
  const closers: (() => Promise<void>)[] = [];

  beforeEach(async () => {
    dataDir = await mkdtemp(join(tmpdir(), 'rarog-subagent-card-'));
  });

  afterEach(async () => {
    vi.useRealTimers();
    for (const close of closers.splice(0).reverse()) await close();
    await rm(dataDir, { recursive: true, force: true });
  });

  /** A session on a fake pane; the attach reports herdr `idle`, so it starts in `waiting-input`. */
  async function build(): Promise<Built> {
    const cards = new Map<string, ConsentCardView>();
    const consent: ConsentManagerChannel = {
      cards: () => [...cards.values()],
      decide: () => Promise.reject(new Error('unused')),
      release: () => Promise.reject(new Error('unused')),
      revoke: () => Promise.resolve([]),
      retire: () => Promise.resolve(),
      turnEnded: () => Promise.resolve(),
      reattached: () => Promise.resolve(),
    };
    const lines: string[] = [];
    const sent: PushContent[] = [];
    const timers = new Map<number, () => void>();
    let nextTimer = 1;
    let managerRef: Manager | undefined;
    const notifier = new Notifier({
      presence: new Presence(),
      sink: { send: (content) => { sent.push(content); return Promise.resolve({ channels: { apns: 'delivered' } }); } },
      look: (sessionId) => sessionLook(managerRef?.get(sessionId)),
      setTimeout: (cb) => {
        const handle = nextTimer++;
        timers.set(handle, cb);
        return handle;
      },
      clearTimeout: (handle) => { timers.delete(handle as number); },
    });
    const supervisor = new FakeSupervisor();
    const manager = await createManager({
      demo: false, dataDir, projects: [{ path: PROJECT, name: 'atlas' }], projectRoots: [], gitStatus: null,
      herdrSupervisor: supervisor, herdrDeps: makeDeps(), herdrRoots: [PROJECT], herdrSend: true, consent, notifier,
      logger: (line) => { lines.push(line); },
    });
    managerRef = manager;
    await manager.ready;
    supervisor.appear(makeAgent());
    await flush(8);
    closers.push(async () => {
      await manager.dispose();
      supervisor.dispose();
    });
    const driver = supervisor.driver(PANE);
    const id = manager.list().find((s) => s.paneId === PANE)?.id ?? '';
    expect(id).not.toBe('');
    expect(manager.get(id)?.state).toBe('waiting-input');
    const pushed: string[] = [];
    return {
      manager, id, lines, pushed,
      state: () => manager.get(id)?.state,
      card: async (permId, state, agentId, decision = null) => {
        const view = viewOf(permId, state, agentId);
        cards.set(permId, view);
        manager.applyConsentCard?.(view, decision);
        await flush(8);
      },
      push: async (event) => {
        driver.queue.push(event);
        await flush(8);
      },
      fire: async () => {
        const due = [...timers.values()];
        timers.clear();
        for (const cb of due) cb();
        await flush(8);
        pushed.splice(0, pushed.length, ...sent.map((content) => content.kind));
      },
    };
  }

  /** A running session. */
  async function running(): Promise<Built> {
    const b = await build();
    await b.push({ type: 'agent-state', state: 'working' });
    expect(b.state()).toBe('running');
    return b;
  }

  /** A running session, a subagent's card appears `pending`, then herdr keeps reporting `working` and `idle`. */
  async function held(): Promise<Built> {
    const b = await running();
    await b.card(KEY, 'pending', SUBAGENT);
    expect(b.state()).toBe('waiting-permission');
    await b.push({ type: 'agent-state', state: 'working' });
    expect(b.state()).toBe('waiting-permission');
    await b.push({ type: 'agent-state', state: 'idle' });
    expect(b.state()).toBe('waiting-permission');
    return b;
  }

  it('herdr `working` and `idle` leave the session `waiting-permission` while the card is `pending`', async () => {
    const b = await held();
    expect(b.lines.some((line) => line.includes('waiting-permission → running'))).toBe(false);
    expect(b.lines.some((line) => line.includes('→ waiting-input'))).toBe(false);
  });

  it('the phone answer (`claimed`) moves the session to `running`', async () => {
    const b = await held();
    await b.card(KEY, 'claimed', SUBAGENT, 'allow');
    expect(b.state()).toBe('running');
  });

  it.each([
    { name: 'revoked', state: 'revoked' as const },
    { name: 'released', state: 'released' as const },
  ])('the card ends without an answer ($name): the session leaves `waiting-permission`, then herdr `idle` moves it',
    async ({ state }) => {
      const b = await held();
      await b.card(KEY, state, SUBAGENT);
      expect(b.state()).toBe('running');
      await b.push({ type: 'agent-state', state: 'idle' });
      expect(b.state()).toBe('waiting-input');
    });

  it('a main-thread card (`agentId` null) does not hold: herdr `working` moves the session to `running`', async () => {
    const b = await running();
    await b.card(KEY, 'pending', null);
    expect(b.state()).toBe('waiting-permission');
    await b.push({ type: 'agent-state', state: 'working' });
    expect(b.state()).toBe('running');
  });

  it('a main-thread card first seen in `waiting-input` leaves the state alone', async () => {
    const b = await build();
    await b.card(KEY, 'pending', null);
    expect(b.state()).toBe('waiting-input');
  });

  it('one log line per stay in `waiting-permission`, not one per resync', async () => {
    const b = await held();
    await b.push({ type: 'agent-state', state: 'working' });
    await b.push({ type: 'agent-state', state: 'working' });
    expect(b.lines.filter((line) => line.startsWith('consent: session '))).toEqual([HOLD_LINE(b.id, 'working')]);
  });

  it('the next stay in `waiting-permission` logs again, also without a herdr status between the two cards',
    async () => {
      vi.useFakeTimers({ toFake: ['Date'] });
      const b = await held();
      await b.card(KEY, 'claimed', SUBAGENT, 'allow');
      expect(b.state()).toBe('running');
      vi.setSystemTime(Date.now() + 5_000);
      await b.card(KEY_OTHER, 'pending', SUBAGENT);
      expect(b.state()).toBe('waiting-permission');
      await b.push({ type: 'agent-state', state: 'idle' });
      expect(b.state()).toBe('waiting-permission');
      expect(b.lines.filter((line) => line.startsWith('consent: session '))).toEqual([
        HOLD_LINE(b.id, 'working'), HOLD_LINE(b.id, 'idle'),
      ]);
    });

  it('a stay that ends with herdr `blocked` after the claim window, without a non-holding herdr status, logs again',
    async () => {
      vi.useFakeTimers({ toFake: ['Date'] });
      const b = await held();
      await b.card(KEY, 'claimed', SUBAGENT, 'allow');
      expect(b.state()).toBe('running');
      vi.setSystemTime(Date.now() + 5_000);
      // A new registration ends the claim window, so the next `blocked` moves the state at once.
      b.manager.noteConsentRegistration?.(ENGINE_SESSION);
      await b.push({ type: 'agent-state', state: 'blocked' });
      expect(b.state()).toBe('waiting-permission');
      await b.card(KEY_OTHER, 'pending', SUBAGENT);
      vi.setSystemTime(Date.now() + 5_000);
      await b.push({ type: 'agent-state', state: 'working' });
      expect(b.state()).toBe('waiting-permission');
      expect(b.lines.filter((line) => line.startsWith('consent: session '))).toEqual([
        HOLD_LINE(b.id, 'working'), HOLD_LINE(b.id, 'working'),
      ]);
    });

  it('a subagent card first seen in `waiting-input` moves the session to `waiting-permission`, and herdr `working`'
    + ' keeps it there', async () => {
    const b = await build();
    await b.card(KEY, 'pending', SUBAGENT);
    expect(b.state()).toBe('waiting-permission');
    await b.push({ type: 'agent-state', state: 'working' });
    expect(b.state()).toBe('waiting-permission');
    await b.fire();
    expect(b.pushed).toEqual(['permission']);
  });

  it('the turn ends while the card is `pending`: the next herdr `working` brings `waiting-permission` back, the answer'
    + ' moves it to `running`', async () => {
    const b = await held();
    await b.push({ type: 'result', subtype: 'success' });
    expect(b.state()).toBe('waiting-input');
    await b.push({ type: 'agent-state', state: 'working' });
    expect(b.state()).toBe('waiting-permission');
    expect(b.lines).toContain(`herdr: stan ${b.id} waiting-input → waiting-permission (herdr: working)`);
    await b.card(KEY, 'claimed', SUBAGENT, 'allow');
    expect(b.state()).toBe('running');
  });

  it.each(['working', 'idle'] as const)(
    'herdr `%s` inside the grace after an interrupt does not bring `waiting-permission` back', async (herdr) => {
      const b = await held();
      await b.manager.interrupt(b.id);
      await flush(8);
      expect(b.state()).toBe('waiting-input');
      await b.push({ type: 'agent-state', state: herdr });
      expect(b.state()).toBe('waiting-input');
    });

  it('the turn ends before the card\'s banner went out: the way back rings it', async () => {
    const b = await running();
    await b.card(KEY, 'pending', SUBAGENT);
    expect(b.state()).toBe('waiting-permission');
    await b.push({ type: 'result', subtype: 'success' });
    expect(b.state()).toBe('waiting-input');
    await b.push({ type: 'agent-state', state: 'idle' });
    expect(b.state()).toBe('waiting-permission');
    await b.fire();
    expect(b.pushed).toEqual(['permission']);
  });

  it('one card rings one `permission` banner, also when a herdr status brings `waiting-permission` back', async () => {
    const b = await running();
    await b.card(KEY, 'pending', SUBAGENT);
    await b.fire();
    expect(b.pushed).toEqual(['permission']);
    // The banner already went out in this stay: the notifier's sent memory keeps the way back quiet.
    await b.push({ type: 'result', subtype: 'success' });
    await b.push({ type: 'agent-state', state: 'working' });
    expect(b.state()).toBe('waiting-permission');
    await b.fire();
    expect(b.pushed.filter((kind) => kind === 'permission')).toEqual(['permission']);
  });
});
