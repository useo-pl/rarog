/**
 * A new process on an ended conversation from Google Vertex runs on Vertex or does not start: a resume from the card, a
 * start with `resumeFrom` and a fork. A real manager with real conversation files, markers and settings files in a
 * temporary directory; herdr is a fake, and the argv is what the launcher builds from the request it got. A new
 * session on Vertex: `vertex-new-session.test.ts`; a restart and a model change: `vertex-restart.test.ts`.
 */
import { chmodSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { projectSlug } from '../src/cli-store.ts';
import { buildClaudeArgs } from '../src/herdr/argv.ts';
import type { ResumeSettings } from '../src/herdr/jsonl-pending.ts';
import type { ManagerConfig } from '../src/sessions/manager.ts';
import { VertexMarkers } from '../src/sessions/vertex-store.ts';
import { makeDeps } from './helpers/manager-herdr-atrapy.ts';
import { derivedFrom, promptLine, subscriptionAnswer, vertexAnswer } from './helpers/vertex-lines.ts';
import {
  CONVERSATION, copyIn, markersIn, passTrial, prepareVertexRoot, requestTo, settingsFileIn, startVertexServer,
  writeSettings,
} from './helpers/vertex-server.ts';
import type { Reply, VertexServer } from './helpers/vertex-server.ts';

const PANE = 'w9:p72';
/** Conversations no card shows. */
const MARKED = 'c7e2a914-3f60-4b8d-a1d5-6e9f0b2c4a17';
const NOWHERE = 'd1a7c3b2-6e54-4f90-8b1c-2a3d4e5f6071';

let root = '';
let dataDir = '';
const stops: (() => Promise<void>)[] = [];

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-launch-')));
  dataDir = path.join(root, 'data');
  mkdirSync(dataDir);
  prepareVertexRoot(root);
});
afterEach(async () => {
  for (const stop of stops.splice(0)) await stop();
  rmSync(root, { recursive: true, force: true });
});

const project = (): string => path.join(root, 'atlas');
const conversationFile = (): string => path.join(root, 'store', projectSlug(project()), `${CONVERSATION}.jsonl`);
const write = (...lines: string[]): void => { writeFileSync(conversationFile(), lines.join('')); };
/** The protection is on, and the settings file passed its trial question; returns the copy a process gets. */
function turnOn(): string {
  const sha256 = writeSettings(root);
  passTrial(root, dataDir, sha256);
  return copyIn(dataDir, sha256);
}
const marked = (): string[] => markersIn(dataDir);

/**
 * A server whose card of the conversation has no pane any more, so the conversation can start again. `file`: whether
 * the directory check, a stand-in here, finds the conversation file.
 */
async function endedSession(
  { file = true, config = {}, settings = {} }: {
    file?: boolean; config?: Partial<ManagerConfig>;
    /** What the conversation ended on. */
    settings?: ResumeSettings;
  } = {},
): Promise<VertexServer> {
  const herdrDeps = makeDeps();
  if (file) herdrDeps.transcripts.set(CONVERSATION, conversationFile());
  herdrDeps.cwdByFile.set(conversationFile(), project());
  herdrDeps.settingsByFile.set(conversationFile(), settings);
  const server = await startVertexServer({
    root, dataDir, argv: ['claude', '--resume', CONVERSATION], herdrDeps, vertexSettingsFile: settingsFileIn(root),
    config: { liveSessionsReader: () => Promise.resolve(null), ...config },
  });
  stops.push(server.stop);
  server.supervisor.emit({ type: 'gone', key: PANE });
  await vi.waitFor(() => { expect(server.manager.get(server.id)?.state).toBe('done'); });
  return server;
}

/** The line of a conversation that goes on from `id`, as after a compaction into a new file. */
const goesOnFrom = (id: string): string => derivedFrom(id, 'compact');
const writeOther = (id: string, ...lines: string[]): void => {
  writeFileSync(path.join(path.dirname(conversationFile()), `${id}.jsonl`), lines.join(''));
};

/** The code of the sentence a refusal carries; an action that went through fails the test. */
async function refusal(action: Promise<unknown>): Promise<string> {
  const error = await action.then(() => null, (reason: unknown) => reason);
  expect(error).toMatchObject({ code: 'bad-state' });
  return (error as { sentence: { ref: { code: string } } }).sentence.ref.code;
}

/** Starts the conversation again; `head` = the argv before the options of the start, given the id of a new one. */
const WAYS: readonly [string, (server: VertexServer) => Promise<unknown>, (fork: string) => string[]][] = [
  ['Resume on the card', ({ manager, id }) => manager.resume(id), () => ['--resume', CONVERSATION]],
  [
    'a start with `resumeFrom`', ({ manager }) => manager.create({ cwd: project(), resumeFrom: CONVERSATION }),
    () => ['--resume', CONVERSATION],
  ],
  [
    'a fork', ({ manager }) => manager.create({ cwd: project(), resumeFrom: CONVERSATION, fork: true }),
    (fork) => ['--session-id', fork, '--resume', CONVERSATION, '--fork-session'],
  ],
];

/** The argv of the one process that started. */
function launchedArgv({ supervisor }: VertexServer): string[] {
  expect(supervisor.launches).toHaveLength(1);
  const [request] = supervisor.launches;
  if (request === undefined) throw new Error('nothing was launched');
  return buildClaudeArgs(request, request.sessionId ?? NOWHERE);
}
const vertexFlags = (copy: string): string[] => ['--strict-mcp-config', '--settings', copy];

describe.each(WAYS)('%s', (_name, start, head) => {
  it('runs a marked conversation on Vertex, also when its file does not show Vertex', async () => {
    const copy = turnOn();
    write(promptLine());
    new VertexMarkers(dataDir).mark(CONVERSATION);
    const server = await endedSession();
    let markedAtLaunch: string[] = [];
    server.supervisor.onLaunch = () => { markedAtLaunch = marked(); };

    await start(server);
    const fork = server.supervisor.launches[0]?.sessionId;
    expect(launchedArgv(server)).toEqual([...head(fork ?? ''), ...vertexFlags(copy)]);
    expect(markedAtLaunch).toEqual([CONVERSATION, ...(fork === undefined ? [] : [fork])].sort());
    const card = server.manager.list().find((one) => one.state === 'starting');
    expect(card).toMatchObject({ vertex: true, vertexProcess: true });
  });

  it('runs a conversation with a Vertex answer on Vertex, whoever answered last', async () => {
    const copy = turnOn();
    write(promptLine(), subscriptionAnswer(), vertexAnswer(), subscriptionAnswer());
    const server = await endedSession();

    await start(server);
    expect(launchedArgv(server).slice(-3)).toEqual(vertexFlags(copy));
    expect(marked()).toContain(CONVERSATION);
  });

  it('takes the mode and the effort of a Vertex conversation, but not its model', async () => {
    const copy = turnOn();
    write(promptLine(), vertexAnswer());
    const server = await endedSession({
      config: { accountDefaultModel: () => 'opus[1m]' },
      settings: { model: 'claude-opus-5-6', effort: 'high', permissionMode: 'plan' },
    });

    await start(server);
    const fork = server.supervisor.launches[0]?.sessionId ?? '';
    expect(launchedArgv(server)).toEqual(
      [...head(fork), '--effort', 'high', '--permission-mode', 'plan', ...vertexFlags(copy)],
    );
    expect(server.manager.list().find((one) => one.state === 'starting')?.model).toBeUndefined();
  });

  it('gives a coordinator from Vertex no role: the plugin is not asked for', async () => {
    turnOn();
    write(promptLine(), vertexAnswer());
    let asked = 0;
    const coordinatorStart = { admit: () => { asked += 1; throw new Error('the role was asked for'); } };
    const server = await endedSession({ config: { coordinatorStart: coordinatorStart as never } });

    await start(server);
    expect(asked).toBe(0);
    expect(server.supervisor.launches[0]?.pluginDir).toBeUndefined();
  });

  it.each<[string, string, () => void]>([
    ['is gone', 'session.vertex-not-ready', () => { rmSync(settingsFileIn(root)); }],
    ['is broken', 'session.vertex-not-ready', () => { writeFileSync(settingsFileIn(root), '{'); }],
    ['changed after the trial question', 'session.vertex-check-needed', () => {
      writeSettings(root, { env: { ANTHROPIC_MODEL: 'claude-opus-5-6' } });
    }],
  ])('is refused, never ordinary, for a Vertex conversation when the settings file %s', async (_case, code, spoil) => {
    turnOn();
    write(promptLine(), vertexAnswer());
    spoil();
    const server = await endedSession();

    expect(await refusal(start(server))).toBe(code);
    expect(server.supervisor.launches).toEqual([]);
    expect(server.manager.get(server.id)?.state).toBe('done');
    expect(marked()).toEqual([CONVERSATION]);
  });

  it.each<[string, () => void]>([
    ['the file cannot be opened', () => { chmodSync(conversationFile(), 0o000); }],
    ['the file ends in the middle of a line', () => { write(promptLine(), subscriptionAnswer().slice(0, 40)); }],
    ['the markers cannot be listed', () => {
      const markers = path.join(dataDir, 'vertex', 'conversations');
      mkdirSync(markers);
      chmodSync(markers, 0o000);
      stops.push(() => { chmodSync(markers, 0o700); return Promise.resolve(); });
    }],
  ])('is refused with another sentence when %s', async (_case, spoil) => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    spoil();
    const server = await endedSession();

    expect(await refusal(start(server))).toBe('session.vertex-start-unknown');
    expect(server.supervisor.launches).toEqual([]);
  });

  it('runs on Vertex when only a conversation two steps before holds a Vertex answer', async () => {
    const copy = turnOn();
    writeOther(NOWHERE, promptLine(), vertexAnswer());
    // The two name each other, so the walk back also has to end.
    writeOther(MARKED, goesOnFrom(CONVERSATION), goesOnFrom(NOWHERE), promptLine());
    write(goesOnFrom(MARKED), promptLine());
    const server = await endedSession();

    await start(server);
    expect(launchedArgv(server).slice(-3)).toEqual(vertexFlags(copy));
    expect(marked()).toEqual(expect.arrayContaining([CONVERSATION, MARKED, NOWHERE]));
  });

  it('is refused with another sentence when the conversation before cannot be read', async () => {
    turnOn();
    writeOther(MARKED, subscriptionAnswer().slice(0, 40));
    write(goesOnFrom(MARKED), promptLine());
    const server = await endedSession();

    expect(await refusal(start(server))).toBe('session.vertex-start-unknown');
    expect(server.supervisor.launches).toEqual([]);
  });

  it('goes on when the conversations before are ordinary or gone', async () => {
    turnOn();
    writeOther(MARKED, goesOnFrom(NOWHERE), promptLine(), subscriptionAnswer());
    write(goesOnFrom(MARKED), promptLine());
    const server = await endedSession();

    await start(server);
    expect(server.supervisor.launches).toMatchObject([{ cwd: project(), resumeFrom: CONVERSATION }]);
  });

  it('goes on as before for an ordinary conversation', async () => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    const server = await endedSession();

    await start(server);
    expect(launchedArgv(server)).toEqual(head(NOWHERE));
    expect(marked()).toEqual([]);
  });

  it('answers as before for a conversation without a file', async () => {
    turnOn();
    const server = await endedSession({ file: false });

    await expect(start(server)).rejects.toMatchObject({
      code: 'bad-request', sentence: { ref: { code: 'session.resume-not-found' } },
    });
  });

  it('goes on for a Vertex conversation without the protection', async () => {
    write(promptLine(), vertexAnswer());
    const server = await endedSession();

    await start(server);
    expect(server.supervisor.launches).toMatchObject([{ cwd: project(), resumeFrom: CONVERSATION }]);
  });
});

describe('a Vertex conversation with a model in the request', () => {
  it.each([{}, { fork: true }])('is a 400 of `POST /api/sessions`, and nothing starts: %o', async (extra) => {
    turnOn();
    write(promptLine(), vertexAnswer());
    const server = await endedSession();
    const body = { cwd: project(), resumeFrom: CONVERSATION, model: 'opus[1m]', ...extra };
    expect(await requestTo(server, { root, dataDir }, 'POST', '/api/sessions', body)).toMatchObject({
      status: 400, body: { error: 'bad-request', messageRef: { code: 'session.vertex-own-model' } },
    });
    expect(server.supervisor.launches).toEqual([]);
  });
});

describe('a resume of a Vertex conversation', () => {
  it('is refused when another process began to write the conversation while the settings got ready', async () => {
    turnOn();
    write(promptLine(), vertexAnswer());
    const server = await endedSession();
    const reads = [new Set<string>(), new Set([CONVERSATION])];
    server.supervisor.liveEngineSessions = () => Promise.resolve(reads.shift() ?? new Set());

    await expect(server.manager.resume(server.id)).rejects.toMatchObject({
      code: 'bad-state', sentence: { ref: { code: 'session.double-writer' } },
    });
    expect(server.supervisor.launches).toEqual([]);
  });
});

describe('a refused start', () => {
  it('takes no launch slot: an ordinary session starts right after it', async () => {
    turnOn();
    write(promptLine(), vertexAnswer());
    rmSync(settingsFileIn(root));
    const { manager, supervisor } = await endedSession();

    await refusal(manager.create({ cwd: project(), resumeFrom: CONVERSATION }));
    await manager.create({ cwd: project() });
    expect(supervisor.launches).toHaveLength(1);
  });
});

describe('POST /api/sessions/:id/resume', () => {
  const resume = (server: VertexServer): Promise<Reply> =>
    requestTo(server, { root, dataDir }, 'POST', `/api/sessions/${server.id}/resume`);

  it.each<[string, () => void]>([
    ['session.vertex-check-needed', () => {
      write(promptLine(), vertexAnswer());
      writeSettings(root, { env: { ANTHROPIC_MODEL: 'claude-opus-5-6' } });
    }],
    ['session.vertex-not-ready', () => {
      write(promptLine(), vertexAnswer());
      rmSync(settingsFileIn(root));
    }],
    ['session.vertex-start-unknown', () => { write(promptLine().slice(0, -1)); }],
  ])('names the Vertex refusal %s', async (code, conversation) => {
    turnOn();
    conversation();
    expect(await resume(await endedSession())).toMatchObject({
      status: 409, body: { error: 'bad-state', messageRef: { code } },
    });
  });

  it('keeps the general sentence of any other refusal', async () => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    const server = await endedSession();
    server.supervisor.liveEngines.add(CONVERSATION);
    expect(await resume(server)).toMatchObject({
      status: 409, body: { error: 'bad-state', messageRef: { code: 'rest.bad-state' } },
    });
  });

  it('resumes an ordinary conversation', async () => {
    turnOn();
    write(promptLine(), subscriptionAnswer());
    const server = await endedSession();
    expect(await resume(server)).toMatchObject({ status: 200, body: { sessionId: server.id } });
  });

  it('resumes a Vertex conversation and answers with a card that runs on Vertex', async () => {
    turnOn();
    write(promptLine(), vertexAnswer());
    const server = await endedSession();
    expect(await resume(server)).toMatchObject({
      status: 200, body: { sessionId: server.id, session: { vertex: true, vertexProcess: true } },
    });
  });
});

describe('whether a conversation is from Vertex, by its id alone', () => {
  it('is known for one no card has: from its marker, its file, or no file at all', async () => {
    turnOn();
    new VertexMarkers(dataDir).mark(MARKED);
    write(promptLine(), subscriptionAnswer());
    const { manager } = await endedSession();
    const answers = [MARKED, CONVERSATION, NOWHERE].map((id) => manager.vertexConversation(id, project()));
    expect(await Promise.all(answers)).toEqual([true, false, false]);
  });

  it('is known for a fork of a marked conversation, which is marked too', async () => {
    turnOn();
    new VertexMarkers(dataDir).mark(MARKED);
    write(promptLine('copied', { forkedFrom: MARKED }));
    const { manager } = await endedSession();
    expect(await manager.vertexConversation(CONVERSATION, project())).toBe(true);
    expect(marked().sort()).toEqual([CONVERSATION, MARKED]);
  });

  it('has no answer without the protection', async () => {
    write(promptLine(), vertexAnswer());
    const { manager } = await endedSession();
    expect(await manager.vertexConversation(CONVERSATION, project())).toBeNull();
  });
});
