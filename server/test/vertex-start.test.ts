/**
 * Vertex conversations from the start of the server (`server/src/bootstrap/vertex.ts`) through the session manager:
 * a server whose owner turned the protection on knows and marks them, any other server reads and writes nothing.
 */
import { existsSync, mkdirSync, mkdtempSync, readdirSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { vertexConfig } from '../src/bootstrap/vertex.ts';
import { writeCheckedSettings } from '../src/sessions/vertex-store.ts';
import { flush } from './helpers/manager-herdr-atrapy.ts';
import { promptLine, subscriptionAnswer, vertexAnswer } from './helpers/vertex-lines.ts';
import { CONVERSATION, prepareVertexRoot, startVertexServer, writeConversation } from './helpers/vertex-server.ts';
import type { VertexServer } from './helpers/vertex-server.ts';
import { vertexSettings } from './helpers/vertex-settings-file.ts';

let root = '';
let dataDir = '';
let settings = '';
const stops: (() => Promise<void>)[] = [];

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-vertex-start-')));
  dataDir = path.join(root, 'data');
  settings = path.join(root, 'vertex.json');
  prepareVertexRoot(root);
  mkdirSync(dataDir);
  writeFileSync(settings, JSON.stringify(vertexSettings()));
});
afterEach(async () => {
  for (const stop of stops.splice(0)) await stop();
  rmSync(root, { recursive: true, force: true });
});

const conversation = (...lines: string[]): void => { writeConversation(root, ...lines); };
const turnOn = (): void => { writeCheckedSettings(dataDir, { file: settings, sha256: 'a'.repeat(64) }).commit(); };
const markers = (): string[] => {
  const dir = path.join(dataDir, 'vertex', 'conversations');
  return existsSync(dir) ? readdirSync(dir) : [];
};

/** A server that finds the conversation running in a pane. */
async function serverWith(
  argv: string[], configured: { readonly vertexSettingsFile?: string } = {},
): Promise<VertexServer> {
  const server = await startVertexServer({ root, dataDir, argv, ...configured });
  stops.push(server.stop);
  return server;
}

const settled = { timeout: 5_000, interval: 10 };

describe('a server with the Vertex protection on', () => {
  it('knows a found session started with the settings file and marks its conversation', async () => {
    turnOn();
    const { manager, id } = await serverWith(['claude', '--settings', settings, '--resume', CONVERSATION]);
    await vi.waitFor(() => { expect(manager.vertexOf(id)).toEqual({ vertex: true, vertexProcess: true }); }, settled);
    expect(markers()).toEqual([CONVERSATION]);
  });

  it('knows a found session started with the configured settings file when another file passed the trial', async () => {
    turnOn();
    const configured = path.join(root, 'moved.json');
    writeFileSync(configured, JSON.stringify(vertexSettings()));
    const { manager, id } = await serverWith(
      ['claude', '--settings', configured, '--resume', CONVERSATION], { vertexSettingsFile: configured },
    );
    await vi.waitFor(() => { expect(manager.vertexOf(id)).toEqual({ vertex: true, vertexProcess: true }); }, settled);
    expect(markers()).toEqual([CONVERSATION]);
  });

  it('protects a session started with a settings file that is not good, and does not count it as running there',
    async () => {
      turnOn();
      writeFileSync(settings, '{}');
      const { manager, id } = await serverWith(['claude', '--settings', settings, '--resume', CONVERSATION]);
      await vi.waitFor(() => { expect(manager.vertexOf(id)).toEqual({ vertex: true, vertexProcess: false }); }, settled);
      expect(markers()).toEqual([CONVERSATION]);
    });

  it('knows a Vertex conversation by its file while its process runs on the subscription', async () => {
    turnOn();
    conversation(promptLine(), vertexAnswer(), promptLine());
    const { manager, id } = await serverWith(['claude', '--resume', CONVERSATION]);
    await vi.waitFor(() => { expect(manager.vertexOf(id)).toEqual({ vertex: true, vertexProcess: false }); }, settled);
    expect(markers()).toEqual([CONVERSATION]);
  });

  it('says of an ordinary session that it is none, and marks nothing', async () => {
    turnOn();
    conversation(promptLine(), subscriptionAnswer());
    const { manager, id } = await serverWith(['claude', '--resume', CONVERSATION]);
    await vi.waitFor(() => { expect(manager.vertexOf(id)).toEqual({ vertex: false, vertexProcess: false }); }, settled);
    expect(markers()).toEqual([]);
  });

  it('answers nothing about a session it does not have', async () => {
    turnOn();
    const { manager } = await serverWith(['claude', '--resume', CONVERSATION]);
    expect(manager.vertexOf('no-such-session')).toBeNull();
  });

  it('keeps recognizing conversations when the state file is damaged', async () => {
    turnOn();
    writeFileSync(path.join(dataDir, 'vertex', 'checked.json'), '{');
    conversation(vertexAnswer());
    const { manager, id } = await serverWith(['claude', '--resume', CONVERSATION]);
    await vi.waitFor(() => { expect(manager.vertexOf(id)?.vertex).toBe(true); }, settled);
  });
});

describe('a server without it', () => {
  it('asks herdr for no argv, writes nothing and has no answer, also for a Vertex conversation', async () => {
    conversation(promptLine(), vertexAnswer());
    const { manager, id, asked } = await serverWith(['claude', '--settings', settings, '--resume', CONVERSATION]);
    await new Promise((resolve) => { setTimeout(resolve, 100); });
    await flush(8);
    expect(manager.vertexOf(id)).toBeNull();
    expect(asked).toEqual([]);
    expect(existsSync(path.join(dataDir, 'vertex'))).toBe(false);
  });

  it('a configured settings file alone does not turn the protection on', async () => {
    conversation(promptLine(), vertexAnswer());
    const { manager, id, asked } = await serverWith(
      ['claude', '--settings', settings, '--resume', CONVERSATION], { vertexSettingsFile: settings },
    );
    await new Promise((resolve) => { setTimeout(resolve, 100); });
    await flush(8);
    expect(manager.vertexOf(id)).toBeNull();
    expect(asked).toEqual([]);
    expect(existsSync(path.join(dataDir, 'vertex'))).toBe(false);
  });

  it('the demo never has it', () => {
    turnOn();
    expect(vertexConfig({ demo: true, dataDir }, { readProcesses: () => Promise.resolve([]), log: () => undefined }))
      .toBeNull();
  });
});
