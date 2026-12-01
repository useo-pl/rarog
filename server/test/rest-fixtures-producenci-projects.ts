/**
 * Golden REST responses, producers of the answer of `POST /api/projects/close`: `rest-fixtures-producenci.test.ts`
 * runs them next to its other producers and checks each body against `shared/fixtures/rest/`. The bodies come over
 * HTTP from the real router's route and the real project closer (`projects/close.ts`), over fakes of the sessions, the
 * supervisor and the terminals of one synthetic project. `projects.close.json` is a full close (three sessions, two
 * terminals), `projects.close.partial.json` a close that left a Codex pane a successor took and a terminal pane that
 * outlived its close.
 */
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import type { ZodType } from 'zod';
import type { SessionSummary } from '@rarog/shared';
import { projectCloseResponseSchema } from '@rarog/shared/rest';
import { foreign } from '@rarog/shared/sentences';
import { HerdrNotOwnedError } from '../src/herdr/types.ts';
import { createProjectCloser } from '../src/projects/close.ts';
import { openProjectStore } from '../src/projects/store.ts';
import { type RouterDeps, createRouter } from '../src/router.ts';
import { makeSummary } from './fake-manager.ts';

interface Captured {
  status: number;
  body: unknown;
}

/** Schema names of the answers in the manifest (the same names as in `shared/test/rest-fixtures.test.ts`). */
export const PROJECTS_REST_SCHEMAS: Record<string, ZodType> = {
  projectCloseResponse: projectCloseResponseSchema,
};

const PROJECT = '/Users/demo/Projects/atlas';

/** One synthetic project: its cards (a Codex one with a pane key), its terminals, and what refuses to close. */
interface Scene {
  cards: SessionSummary[];
  codexKeys: Record<string, string>;
  terminals: string[];
  /** A Codex pane another engine took over: its checked close refuses. */
  successor?: string;
  /** A terminal whose pane outlives its close. */
  survivor?: string;
}

async function closeOnce(deps: RouterDeps, headers: Record<string, string>, origin: string, scene: Scene):
Promise<Captured> {
  const cards = new Map(scene.cards.map((card) => [card.id, card]));
  const terminals = new Set(scene.terminals);
  const closer = createProjectCloser({
    store: openProjectStore({ log: () => undefined, seed: [{ identity: PROJECT, key: PROJECT }] }),
    observer: { settled: () => Promise.resolve() },
    resolver: { resolve: (cwd) => Promise.resolve({ kind: 'none', real: cwd }) },
    sessions: {
      list: () => [...cards.values()],
      close: (id) => { cards.delete(id); return Promise.resolve(); },
      isRestarting: () => false,
      herdrKeyOf: (id) => scene.codexKeys[id],
    },
    supervisor: {
      status: () => ({ available: true, readOnly: false, agentCount: cards.size, canLaunch: true }),
      closeForProject: (key) => {
        if (key === scene.successor) return Promise.reject(new HerdrNotOwnedError(foreign('another engine')));
        for (const [id, codexKey] of Object.entries(scene.codexKeys)) if (codexKey === key) cards.delete(id);
        return Promise.resolve();
      },
    },
    terminals: {
      list: () => [...terminals].map((id) => ({ id, cwd: PROJECT })),
      closeAndWait: (id) => { terminals.delete(id); return Promise.resolve(id !== scene.survivor); },
      adoptedWithin: () => Promise.resolve(true),
    },
    killswitches: { send: true, launch: true },
    inWorkArea: () => true,
    log: () => undefined,
    goneWaitMs: 0,
  });
  const server = http.createServer(createRouter({ ...deps, projectCloser: closer }));
  await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  try {
    const res = await fetch(`http://127.0.0.1:${String((server.address() as AddressInfo).port)}/api/projects/close`, {
      method: 'POST', headers: { ...headers, Origin: origin, 'Content-Type': 'application/json' },
      body: JSON.stringify({ key: PROJECT }),
    });
    return { status: res.status, body: await res.json() as unknown };
  } finally {
    await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
  }
}

/** `projects.close.json` and `projects.close.partial.json`. */
export async function produceProjectsRest(
  produced: Map<string, Captured>, deps: RouterDeps, headers: Record<string, string>, origin: string,
): Promise<void> {
  const card = (id: string, extra: Partial<SessionSummary> = {}): SessionSummary => makeSummary({
    id, cwd: PROJECT, state: 'waiting-input', ...extra,
  });
  produced.set('projects.close.json', await closeOnce(deps, headers, origin, {
    cards: [card('atlas-api'), card('atlas-web'), card('atlas-codex', { engine: 'codex', outOfScope: true })],
    codexKeys: { 'atlas-codex': 'w1:p3' },
    terminals: ['0000000000000001', '0000000000000002'],
  }));
  produced.set('projects.close.partial.json', await closeOnce(deps, headers, origin, {
    cards: [card('atlas-api'), card('atlas-codex', { engine: 'codex', outOfScope: true }), card('atlas-web')],
    codexKeys: { 'atlas-codex': 'w1:p3' },
    terminals: ['0000000000000001', '0000000000000002'],
    successor: 'w1:p3',
    survivor: '0000000000000002',
  }));
}
