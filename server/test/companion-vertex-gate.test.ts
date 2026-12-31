/**
 * The voice agent and Google Vertex conversations, through the real router: every route by which the voice agent
 * reaches a session (catalog, turns, question, pick-up of a result) and the short-lived OpenAI key. With the
 * protection on, only a session proved not to be from Vertex is open; "from Vertex" and "not known yet" are closed.
 * Without the protection every route answers as if Vertex did not exist. The Inbox card of a Vertex session stays: it
 * does not leave the server and the paired devices.
 *
 * The manager is a stand-in whose facts a test sets, also in the middle of a request; the model and OpenAI are
 * stand-ins that record what reached them. That the real manager announces a changed fact with `session-changed` is
 * in `vertex-summary.test.ts`.
 */
import { randomUUID } from 'node:crypto';
import { mkdtemp, realpath, rm, writeFile } from 'node:fs/promises';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { companionAskSchema, companionSessionsSchema, companionTokenSchema } from '@rarog/shared/rest';
import { startInbox } from '../src/bootstrap/inbox.ts';
import { createCompanionFeature } from '../src/companion/ask.ts';
import type { AskOutcome, AskRequest, CompanionCli } from '../src/companion/cli.ts';
import { createCompanionTokenMinter } from '../src/companion/openai-token.ts';
import type { CompanionTurnsReader } from '../src/companion/turns.ts';
import { loadConfig } from '../src/config.ts';
import { createRouter } from '../src/router.ts';
import type { RouterDeps } from '../src/router.ts';
import type { VertexFacts } from '../src/sessions/vertex.ts';
import { SseHub } from '../src/sse.ts';
import { FakeManager, makeSummary } from './fake-manager.ts';
import { agentLine, userLine } from './helpers/plik-rozmowy.ts';
import { type TestDevice, createTestDevice } from './helpers/urzadzenie.ts';

const ORIGIN = 'http://localhost:8930';
const CONVERSATION = '22222222-2222-4222-8222-222222222222';
/** What the session is about: no answer of a closed route may carry it. */
const CONTENT = 'the severance terms of the draft';
const ANSWER = `They agreed on ${CONTENT}.`;
const EPHEMERAL = 'ek_test_vertex_gate';

const facts = (vertex: boolean | undefined): VertexFacts => ({ vertex, vertexProcess: vertex });

/** A manager whose fresh read of the facts can find something else than the server knew. */
class VertexManager extends FakeManager {
  /** Runs inside every fresh read of the session's facts, before it answers. */
  onSettle: () => void = () => undefined;

  override async settleVertex(id: string): Promise<VertexFacts | null> {
    await new Promise<void>((resolve) => { setImmediate(resolve); });
    this.onSettle();
    return this.vertexOf(id);
  }

  /** The fact changed and the server tells the devices, as after a reading of the CLI registry. */
  tell(vertex: boolean | undefined): void {
    this.vertexFacts.set('s1', facts(vertex));
    const session = this.get('s1');
    if (session !== undefined) this.emit('global', null, { type: 'session-changed', session });
  }
}

/** The model: it holds every question until the test answers it or its process is killed. */
class HeldModel implements CompanionCli {
  readonly asked: AskRequest[] = [];
  /** Answers at once. */
  answersAtOnce = true;
  #answer: (() => void) | undefined;

  get running(): number { return 0; }

  answer(): void { this.#answer?.(); }

  ask(request: AskRequest): Promise<AskOutcome> {
    this.asked.push(request);
    const done = { limit: { utilization: null, exhausted: false }, ms: 1 };
    const answered: AskOutcome = {
      ...done, ok: true, text: `<answer>${ANSWER}</answer><found>yes</found><prompt></prompt>`,
    };
    if (this.answersAtOnce) return Promise.resolve(answered);
    return new Promise((resolve) => {
      this.#answer = () => { resolve(answered); };
      request.signal?.addEventListener('abort', () => {
        resolve({ ...done, ok: false, code: 'aborted', reason: 'aborted' });
      });
    });
  }
}

interface Harness {
  readonly base: string;
  readonly manager: VertexManager;
  readonly model: HeldModel;
  readonly device: TestDevice;
  /** Requests that reached OpenAI. */
  readonly minted: string[];
  close(): Promise<void>;
}

interface HarnessOptions {
  /** What the server knows of the session `s1` at first; `'off'` = the protection is off. */
  readonly vertex: boolean | undefined | 'off';
  /** Runs while a turns read is pending. */
  readonly duringRead?: (h: Harness) => void;
  /** Runs while the conversation file is condensed for the model. */
  readonly duringCondense?: (h: Harness) => void;
  /** Runs while OpenAI makes a key. */
  readonly duringMint?: () => void;
  /** How many conversations are marked as Vertex; `null` = the server passes no count. */
  readonly marked?: (() => number | undefined) | null;
}

const harnesses: Harness[] = [];
afterEach(async () => {
  for (const h of harnesses.splice(0)) await h.close();
});

async function start(opts: HarnessOptions): Promise<Harness> {
  const dir = await realpath(await mkdtemp(join(tmpdir(), 'rarog-vertex-gate-')));
  const config = loadConfig({
    RAROG_ORIGINS: ORIGIN, RAROG_PROJECT_ROOTS: dir, RAROG_DATA_DIR: join(dir, 'data'),
    RAROG_COMPANION: '1', RAROG_COMPANION_SESSIONS: '1',
    OPENAI_API_KEY: 'sk-test-vertex-gate', SONIOX_API_KEY: 'snx-test-vertex-gate',
  });
  const device = createTestDevice(config.dataDir, { epoch: config.epoch });
  const manager = new VertexManager([
    makeSummary({ id: 's1', cwd: join(dir, 'atlas'), state: 'waiting-input' }),
  ]);
  manager.conversations.set('s1', CONVERSATION);
  if (opts.vertex !== 'off') manager.vertexFacts.set('s1', facts(opts.vertex));
  const pause = (): Promise<void> => new Promise((resolve) => { setImmediate(resolve); });
  const companionTurns: CompanionTurnsReader = {
    read: async (target) => {
      await pause();
      opts.duringRead?.(h);
      return {
        messages: [{
          seq: 1, role: 'assistant', blocks: [{ type: 'text', text: CONTENT }], at: '2026-11-20T10:00:00.000Z',
        }],
        conversation: 'token', stateSince: target.stateSince, readMark: target.readMark, complete: true,
      };
    },
  };
  const model = new HeldModel();
  const companion = createCompanionFeature({
    cli: model, sessions: manager, log: () => undefined, locate: () => Promise.resolve('conversation.jsonl'),
    condense: async () => {
      await pause();
      opts.duringCondense?.(h);
      return { text: CONTENT, turns: 1, omittedTurns: 0, skippedBytes: 0, cutTurn: false };
    },
  });
  const minted: string[] = [];
  const companionToken = createCompanionTokenMinter({
    config, minIntervalMs: 0,
    fetchImpl: async (url) => {
      minted.push(url);
      await pause();
      opts.duringMint?.();
      return {
        status: 200, json: () => Promise.resolve({ value: EPHEMERAL, expires_at: Date.now() / 1000 + 60 }),
      };
    },
  });
  const hub = new SseHub({ manager, serverStartId: 'start', protocolVersion: 1, heartbeatMs: 0 });
  const deps: RouterDeps = {
    config, manager, hub, serverStartId: 'start', startedAtMs: Date.now(), devices: device.identity,
    logger: { info: () => undefined, error: () => undefined }, companion, companionTurns, companionToken,
    ...(opts.marked === null ? {} : { vertexConversations: opts.marked ?? (() => 0) }),
  };
  const server = http.createServer(createRouter(deps));
  await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  const h: Harness = {
    base: `http://127.0.0.1:${String((server.address() as AddressInfo).port)}`, manager, model, device, minted,
    close: async () => {
      server.closeAllConnections();
      await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
      hub.closeAll();
      await rm(dir, { recursive: true, force: true });
    },
  };
  harnesses.push(h);
  return h;
}

interface Reply {
  readonly status: number;
  readonly text: string;
  readonly body: unknown;
  /** Code of the sentence of a refusal. */
  readonly sentence: string | undefined;
}

async function send(h: Harness, path: string, body?: unknown): Promise<Reply> {
  const res = await fetch(`${h.base}${path}`, {
    method: body === undefined ? 'GET' : 'POST',
    headers: { Authorization: h.device.authorization, Origin: ORIGIN, 'Content-Type': 'application/json' },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
  const text = await res.text();
  const parsed = JSON.parse(text) as { messageRef?: { code: string } };
  return { status: res.status, text, body: parsed, sentence: parsed.messageRef?.code };
}

const catalog = (h: Harness): Promise<Reply> => send(h, '/api/companion/sessions');
const turns = (h: Harness): Promise<Reply> => send(h, '/api/sessions/s1/companion/turns?count=1');
const ask = (h: Harness): Promise<Reply> =>
  send(h, '/api/sessions/s1/companion/ask', { question: 'What did they agree on?', clientRequestId: randomUUID() });
const pickUp = (h: Harness): Promise<Reply> =>
  send(h, '/api/sessions/s1/seen', { by: 'voice-agent', conversation: 'token', readMark: 'memory.0' });
const key = (h: Harness, body: unknown): Promise<Reply> => send(h, '/api/companion/token', body);

const rowsOf = (reply: Reply): string[] => companionSessionsSchema.parse(reply.body).sessions.map((row) => row.id);
const received = (h: Harness): unknown[] => h.manager.calls.filter((call) => call.method === 'markSeen');

/** The refusal of a closed session, with nothing of the session in it. */
function expectClosed(reply: Reply): void {
  expect({ status: reply.status, sentence: reply.sentence })
    .toEqual({ status: 404, sentence: 'rest.companion-vertex' });
  expect(reply.text).not.toContain(CONTENT);
}

async function waitFor(check: () => boolean): Promise<void> {
  const until = Date.now() + 5_000;
  while (!check()) {
    if (Date.now() > until) throw new Error('timed out');
    await new Promise<void>((resolve) => { setTimeout(resolve, 5); });
  }
}

const CLOSED = [
  { name: 'from Vertex', vertex: true },
  { name: 'not known yet', vertex: undefined },
] as const;
const OPEN = [
  { name: 'proved not to be from Vertex', vertex: false },
  { name: 'on a server without the protection', vertex: 'off' },
] as const;

/** The server knew "no"; a fresh read finds a Vertex answer. */
const foundByFreshRead = (h: Harness): void => {
  h.manager.onSettle = () => { h.manager.vertexFacts.set('s1', facts(true)); };
};

/** The fact is unknown for a moment (half a line at the end of the file), then "no" again at the second look. */
const unknownForAMoment = (h: Harness): void => {
  h.manager.vertexFacts.set('s1', facts(undefined));
  let looks = 0;
  h.manager.onSettle = () => {
    looks += 1;
    if (looks === 2) h.manager.vertexFacts.set('s1', facts(false));
  };
};

describe('voice agent and Vertex: the session catalog', () => {
  it.each(CLOSED)('a session $name has no row', async ({ vertex }) => {
    const reply = await catalog(await start({ vertex }));
    expect(reply.status).toBe(200);
    expect(rowsOf(reply)).toEqual([]);
  });

  it.each(OPEN)('a session $name has its row', async ({ vertex }) => {
    expect(rowsOf(await catalog(await start({ vertex })))).toEqual(['s1']);
  });

  it('a Vertex answer that only a fresh read finds takes the row away', async () => {
    const h = await start({ vertex: false });
    foundByFreshRead(h);
    expect(rowsOf(await catalog(h))).toEqual([]);
  });

  it('a session unknown for a moment keeps its row', async () => {
    const h = await start({ vertex: false });
    unknownForAMoment(h);
    expect(rowsOf(await catalog(h))).toEqual(['s1']);
  });
});

describe('voice agent and Vertex: the last turns', () => {
  it.each(CLOSED)('of a session $name → 404 without the turns', async ({ vertex }) => {
    expectClosed(await turns(await start({ vertex })));
  });

  it.each(OPEN)('of a session $name → 200', async ({ vertex }) => {
    const reply = await turns(await start({ vertex }));
    expect(reply.status).toBe(200);
    expect(reply.text).toContain(CONTENT);
  });

  it('a Vertex answer that comes during the read → 404 without the turns', async () => {
    expectClosed(await turns(await start({ vertex: false, duringRead: foundByFreshRead })));
  });

  it('a session unknown for a moment during the read → 200', async () => {
    const reply = await turns(await start({ vertex: false, duringRead: unknownForAMoment }));
    expect(reply.status).toBe(200);
    expect(reply.text).toContain(CONTENT);
  });
});

describe('voice agent and Vertex: a question', () => {
  it.each(CLOSED)('about a session $name → 404, the model gets nothing', async ({ vertex }) => {
    const h = await start({ vertex });
    expectClosed(await ask(h));
    expect(h.model.asked).toEqual([]);
  });

  it.each(OPEN)('about a session $name → 200 with the answer', async ({ vertex }) => {
    const h = await start({ vertex });
    const reply = await ask(h);
    expect(reply.status).toBe(200);
    expect(companionAskSchema.parse(reply.body).answer).toBe(ANSWER);
  });

  it('a Vertex answer that comes while the conversation file is read → 404, the model gets nothing', async () => {
    const h = await start({ vertex: false, duringCondense: foundByFreshRead });
    expectClosed(await ask(h));
    expect(h.model.asked).toEqual([]);
  });

  it('a session that turns out to be from Vertex kills the question in flight', async () => {
    const h = await start({ vertex: false });
    h.model.answersAtOnce = false;
    const reply = ask(h);
    await waitFor(() => h.model.asked.length === 1);
    h.manager.tell(true);
    expect(h.model.asked[0]?.signal?.aborted).toBe(true);
    expectClosed(await reply);
  });

  it('a session that stays unknown kills the question in flight', async () => {
    const h = await start({ vertex: false });
    h.model.answersAtOnce = false;
    const reply = ask(h);
    await waitFor(() => h.model.asked.length === 1);
    h.manager.tell(undefined);
    await waitFor(() => h.model.asked[0]?.signal?.aborted === true);
    expectClosed(await reply);
  });

  it('a session unknown for a moment keeps the question and its answer', async () => {
    const h = await start({ vertex: false });
    h.model.answersAtOnce = false;
    const reply = ask(h);
    await waitFor(() => h.model.asked.length === 1);
    unknownForAMoment(h);
    h.manager.tell(undefined);
    await waitFor(() => h.manager.vertexOf('s1')?.vertex === false);
    h.model.answer();
    expect((await reply).status).toBe(200);
    expect(h.model.asked[0]?.signal?.aborted).toBe(false);
  });

  it('a Vertex answer that only the fresh read before the reply finds → 404 without the answer', async () => {
    const h = await start({ vertex: false });
    h.model.answersAtOnce = false;
    const reply = ask(h);
    await waitFor(() => h.model.asked.length === 1);
    foundByFreshRead(h);
    h.model.answer();
    expectClosed(await reply);
  });
});

describe('voice agent and Vertex: picking up a result', () => {
  it.each(CLOSED)('of a session $name → 404, the result stays unread', async ({ vertex }) => {
    const h = await start({ vertex });
    expectClosed(await pickUp(h));
    expect(received(h)).toEqual([]);
  });

  it.each(OPEN)('of a session $name → 200', async ({ vertex }) => {
    const h = await start({ vertex });
    expect((await pickUp(h)).status).toBe(200);
    expect(received(h)).toHaveLength(1);
  });

  it('a person opens a Vertex session as any other', async () => {
    const h = await start({ vertex: true });
    expect((await send(h, '/api/sessions/s1/seen', {})).status).toBe(200);
    expect(received(h)).toHaveLength(1);
  });
});

describe('the Inbox and Vertex', () => {
  it.each(CLOSED)('a session $name keeps its card, which the voice agent cannot see', async ({ vertex }) => {
    const h = await start({ vertex });
    const dir = await realpath(await mkdtemp(join(tmpdir(), 'rarog-vertex-inbox-')));
    const file = join(dir, `${CONVERSATION}.jsonl`);
    await writeFile(file, userLine('What did they agree on?') + agentLine(ANSWER, 1));
    const inbox = startInbox({
      manager: h.manager, ready: Promise.resolve(), dataDir: dir, promptBlock: false, log: () => undefined,
      locate: () => Promise.resolve(file), debounceMs: 1,
    });
    try {
      await waitFor(() => inbox.card('s1') !== null);
      expect(inbox.card('s1')?.text).toBe(ANSWER);
      expect(rowsOf(await catalog(h))).toEqual([]);
    } finally {
      inbox.dispose();
      await rm(dir, { recursive: true, force: true });
    }
  });
});

describe('voice agent and Vertex: the short-lived OpenAI key', () => {
  const REFUSED = { status: 409, sentence: 'rest.companion-app-outdated' };
  const outcome = ({ status, sentence }: Reply) => ({ status, sentence });

  it.each([
    { name: 'one marked conversation', marked: () => 1 },
    { name: 'markers that cannot be read', marked: () => undefined },
    { name: 'no count at all', marked: null },
  ])('an app that does not know Vertex, with $name → 409 and nothing reaches OpenAI', async ({ marked }) => {
    const h = await start({ vertex: true, marked });
    const reply = await key(h, {});
    expect(outcome(reply)).toEqual(REFUSED);
    expect((reply.body as { error: string }).error).toBe('companion-app-outdated');
    expect(h.minted).toEqual([]);
  });

  it('an app that knows Vertex gets the key', async () => {
    const reply = await key(await start({ vertex: true, marked: () => 1 }), { vertexAware: true });
    expect(reply.status).toBe(200);
    expect(companionTokenSchema.parse(reply.body).value).toBe(EPHEMERAL);
  });

  it('while no conversation is marked, an app that does not know Vertex gets the key', async () => {
    expect((await key(await start({ vertex: false, marked: () => 0 }), {})).status).toBe(200);
  });

  it('without the protection an app that does not know Vertex gets the key, whatever is marked', async () => {
    expect((await key(await start({ vertex: 'off', marked: () => 1 }), {})).status).toBe(200);
  });

  it('the first marked conversation while OpenAI makes the key → 409 without the key', async () => {
    let count = 0;
    const h = await start({ vertex: false, marked: () => count, duringMint: () => { count = 1; } });
    const reply = await key(h, {});
    expect(outcome(reply)).toEqual(REFUSED);
    expect(reply.text).not.toContain(EPHEMERAL);
  });

  it.each([{ vertexAware: false }, { vertexAware: 'yes' }, { model: 'gpt-realtime-mini' }])(
    'a body %j is outside the contract → 400', async (body) => {
      const h = await start({ vertex: 'off' });
      expect((await key(h, body)).status).toBe(400);
      expect(h.minted).toEqual([]);
    });
});
