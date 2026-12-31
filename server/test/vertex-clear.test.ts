/**
 * A server started after `/clear`: the process with the Vertex settings runs a new conversation, and an answer the
 * subscription gave it before stands only in the file of the conversation it left. The new file names that one, so
 * the process does not count as running on Vertex again. Moves the server sees itself: `vertex.test.ts`.
 *
 * Files that name each other this way end the look back, and it costs no more with every question.
 */
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { projectSlug } from '../src/cli-store.ts';
import { writeCheckedSettings } from '../src/sessions/vertex-store.ts';
import { derivedFrom, promptLine, subscriptionAnswer, vertexAnswer } from './helpers/vertex-lines.ts';
import {
  A, B, Machine, at, conversationFileIn, prepareMachineRoot, serverOn, settingsIn,
} from './helpers/vertex-machine.ts';
import { prepareVertexRoot, startVertexServer, writeConversation } from './helpers/vertex-server.ts';

const opened = vi.hoisted((): string[] => []);
vi.mock('node:fs/promises', async (importOriginal) => {
  const real = await importOriginal<typeof import('node:fs/promises')>();
  return {
    ...real,
    open: (...args: Parameters<typeof real.open>) => {
      opened.push(path.basename(String(args[0]), '.jsonl'));
      return real.open(...args);
    },
  };
});

const SHA = 'c'.repeat(64);
const BEFORE = 'c7e2a914-3f60-4b8d-a1d5-6e9f0b2c4a17';
const FIRST = 'd1a7c3b2-6e54-4f90-8b1c-2a3d4e5f6071';
/** The process of the pane started one millisecond after the epoch. */
const EARLIER = '1970-01-01T00:00:00.000Z';
const LATER = '2026-12-01T10:00:00.000Z';

let root = '';
let stop = (): Promise<void> => Promise.resolve();

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-clear-')));
  mkdirSync(path.join(root, 'data'));
  prepareVertexRoot(root);
});
afterEach(async () => {
  await stop();
  rmSync(root, { recursive: true, force: true });
});

const clearedFrom = (id: string): string => derivedFrom(id, 'clear');
const write = (id: string, ...lines: string[]): void => {
  writeFileSync(path.join(root, 'store', projectSlug(path.join(root, 'atlas')), `${id}.jsonl`), lines.join(''));
};

it.each<[string, boolean, () => void]>([
  ['an answer from the subscription in the conversation before', false, () => {
    write(BEFORE, promptLine(), vertexAnswer(), subscriptionAnswer({ at: LATER }));
  }],
  ['an answer from the subscription two conversations before', false, () => {
    write(BEFORE, clearedFrom(FIRST), promptLine(), vertexAnswer());
    write(FIRST, promptLine(), subscriptionAnswer({ at: LATER }));
  }],
  ['only Vertex answers in the conversation before', true, () => { write(BEFORE, promptLine(), vertexAnswer()); }],
  ['an answer from the subscription before the process started', true, () => {
    write(BEFORE, promptLine(), subscriptionAnswer({ at: EARLIER }), vertexAnswer());
  }],
  ['no file of the conversation before', true, () => undefined],
])('%s: on Vertex now is %s', async (_case, onVertex, before) => {
  const dataDir = path.join(root, 'data');
  writeCheckedSettings(dataDir, { file: path.join(root, 'vertex.json'), sha256: SHA }).commit();
  before();
  writeConversation(root, clearedFrom(BEFORE), promptLine(), vertexAnswer());
  const server = await startVertexServer({
    root, dataDir, argv: ['claude', '--settings', path.join(dataDir, 'vertex', 'settings', `${SHA}.json`)],
  });
  stop = server.stop;
  await vi.waitFor(() => { expect(server.manager.vertexOf(server.id)?.vertexProcess).toBeDefined(); }, { timeout: 5_000 });
  expect(server.manager.vertexOf(server.id)).toEqual({ vertex: true, vertexProcess: onVertex });
});

it.each<[string, readonly (readonly [string, string])[]]>([
  ['itself', [[A, A]]],
  ['a conversation that names it back', [[A, B], [B, A]]],
  ['one of two others that name each other', [[A, B], [B, FIRST], [FIRST, B]]],
])('cleared from %s: the look back ends and every later question reads the same', async (_case, names) => {
  prepareMachineRoot(root);
  for (const [id, before] of names) {
    const lines = [clearedFrom(before), promptLine(), vertexAnswer({ at: at(-5) })];
    writeFileSync(conversationFileIn(root, id), lines.join(''));
  }
  const machine = new Machine();
  machine.run(4, ['claude', '--settings', settingsIn(root), '--resume', A]);
  const { vertex, session } = serverOn(root, machine);
  for (let i = 0; i < 5; i += 1) await vertex.settle(session);
  expect(vertex.factsOf(session)).toEqual({ vertex: true, vertexProcess: true });

  const reads: number[] = [];
  for (let i = 0; i < 5; i += 1) {
    opened.length = 0;
    await vertex.settle(session);
    reads.push(opened.length);
  }
  expect(reads).toEqual([1, 1, 1, 1, 1]);
});
