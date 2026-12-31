/**
 * The reader of a conversation file for Vertex (`server/src/herdr/vertex-transcript.ts`): the evidence it finds, and
 * when it may say that the file holds none.
 */
import { readFileSync } from 'node:fs';
import { appendFile, chmod, mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { projectSlug } from '../src/cli-store.ts';
import { VertexTranscript } from '../src/herdr/vertex-transcript.ts';
import type { VertexTranscriptLimits } from '../src/herdr/vertex-transcript.ts';
import { promptLine, subscriptionAnswer, syntheticAnswer, vertexAnswer } from './helpers/vertex-lines.ts';

const CWD = '/Users/demo/Projects/atlas';
const CONVERSATION = '5b1f0c2e-8d3a-4e71-9a62-1c4d7e0f2b93';
const PARENT = 'c7e2a914-3f60-4b8d-a1d5-6e9f0b2c4a17';

let root = '';
beforeEach(async () => {
  root = await mkdtemp(join(tmpdir(), 'rarog-vertex-transcript-'));
  await mkdir(join(root, projectSlug(CWD)));
});
afterEach(async () => { await rm(root, { recursive: true, force: true }); });

const file = (): string => join(root, projectSlug(CWD), `${CONVERSATION}.jsonl`);

/** The file with `text`, read once. */
async function read(text: string, limits: Partial<VertexTranscriptLimits> = {}): Promise<VertexTranscript> {
  await writeFile(file(), text);
  const transcript = new VertexTranscript({ root, cwd: CWD, conversation: CONVERSATION, limits });
  await transcript.read();
  return transcript;
}

describe('VertexTranscript: evidence', () => {
  it('finds one Vertex answer in the middle of a long file read in small pieces', async () => {
    const around = Array.from({ length: 400 }, (_, i) => promptLine(`msg_vrtx_ ${String(i)} "id":"msg_vrtx_" zażółć`));
    const transcript = await read([...around, vertexAnswer(), ...around].join(''), { chunkBytes: 97 });
    expect(transcript).toMatchObject({ vertex: true, complete: true });
  });

  it('a whole file without a Vertex answer holds none', async () => {
    const transcript = await read(promptLine('msg_vrtx_01Ab') + subscriptionAnswer() + syntheticAnswer());
    expect(transcript).toMatchObject({ vertex: false, complete: true });
  });

  it('sees an answer appended after a read, without reading the file again', async () => {
    const transcript = await read(promptLine() + subscriptionAnswer());
    await appendFile(file(), vertexAnswer());
    expect(transcript.vertex).toBe(false);
    await transcript.read();
    expect(transcript).toMatchObject({ vertex: true, complete: true });
  });

  it('knows the time of the newest answer that did not come from Vertex; a line of Claude Code itself is none',
    async () => {
      const transcript = await read(vertexAnswer({ at: '2026-12-01T10:00:00.000Z' })
        + subscriptionAnswer({ at: '2026-12-01T10:05:00.000Z' }) + subscriptionAnswer({ at: '2026-12-01T10:03:00.000Z' })
        + syntheticAnswer({ at: '2026-12-01T10:09:00.000Z' }));
      expect(transcript.otherAnswerAt).toBe(Date.UTC(2026, 11, 1, 10, 5));
      expect((await read(vertexAnswer() + syntheticAnswer())).otherAnswerAt).toBeUndefined();
      expect((await read(subscriptionAnswer())).otherAnswerAt).toBe(Infinity);
    });

  it('names the conversation the file was forked from', async () => {
    const transcript = await read(promptLine('copied', { forkedFrom: PARENT }) + promptLine());
    expect([...transcript.forkedFrom]).toEqual([PARENT]);
    expect([...(await read(promptLine(`{"forkedFrom":{"sessionId":"${PARENT}"}}`))).forkedFrom]).toEqual([]);
  });

  it('names the conversation `--fork-session` started the file from, also next to an older copy', async () => {
    const head = readFileSync(new URL('./fixtures/session-follow/fork-session-head.jsonl', import.meta.url), 'utf8');
    const forkedBySession = '5b0c1e2d-3f4a-4b5c-8d6e-7f8091a2b3c4';
    expect([...(await read(head)).forkedFrom]).toEqual([forkedBySession]);
    const both = await read(head + promptLine('copied', { forkedFrom: PARENT }));
    expect([...both.forkedFrom]).toEqual([forkedBySession, PARENT]);
  });

  it.each(['branch', 'compact', 'resume', 'a way of a later version'])('names the conversation it goes on from by `%s`', async (via) => {
    const line = `${JSON.stringify({ type: 'derived-from', v: 1, sessions: [{ type: 'claude_code_session', id: PARENT, via }] })}\n`;
    expect([...(await read(line)).forkedFrom]).toEqual([PARENT]);
  });

  it('a conversation the file took no content from is no parent', async () => {
    const line = (sessions: unknown): string => `${JSON.stringify({ type: 'derived-from', v: 1, sessions })}\n`;
    const transcript = await read(line([{ type: 'claude_code_session', id: PARENT, via: 'clear' }])
      + line([{ type: 'claude_code_session', id: PARENT, via: 'subprocess' }])
      + line([{ type: 'other', id: PARENT, via: 'fork' }]) + line([null, { type: 'claude_code_session', via: 'fork' }])
      + line({ id: PARENT }));
    expect([...transcript.forkedFrom]).toEqual([]);
    expect(transcript.complete).toBe(true);
  });
});

describe('VertexTranscript: a file not read to its end says nothing', () => {
  it('before the first read, and while a part is left', async () => {
    await writeFile(file(), promptLine() + subscriptionAnswer() + vertexAnswer());
    const transcript = new VertexTranscript({
      root, cwd: CWD, conversation: CONVERSATION, limits: { chunkBytes: 16, budgetBytes: 64 },
    });
    expect(transcript).toMatchObject({ vertex: false, complete: false });
    await transcript.read();
    expect(transcript).toMatchObject({ vertex: false, complete: false });
    await transcript.readToEnd();
    expect(transcript).toMatchObject({ vertex: true, complete: true });
  });

  it('an unfinished last line keeps the answer open until it is finished', async () => {
    const line = subscriptionAnswer();
    const transcript = await read(promptLine() + line.slice(0, 40));
    expect(transcript).toMatchObject({ vertex: false, complete: false });
    await appendFile(file(), line.slice(40));
    await transcript.read();
    expect(transcript).toMatchObject({ vertex: false, complete: true });
  });

  it('an unfinished last line with a Vertex id is evidence already', async () => {
    const line = vertexAnswer();
    const cut = line.slice(0, line.indexOf('msg_vrtx_') + 12);
    expect((await read(promptLine() + cut)).vertex).toBe(true);
    // The process died there, and the next one appended its own line to the broken one.
    expect((await read(promptLine() + cut + promptLine())).vertex).toBe(true);
  });

  it('a line over the size limit may hold anything', async () => {
    const transcript = await read(promptLine('x'.repeat(500)) + subscriptionAnswer(), { lineMaxBytes: 300 });
    expect(transcript).toMatchObject({ vertex: false, complete: false });
  });

  it('a file that is missing, then found', async () => {
    const transcript = new VertexTranscript({ root, cwd: CWD, conversation: CONVERSATION });
    await transcript.read();
    expect(transcript).toMatchObject({ vertex: false, complete: false, missing: true });
    await writeFile(file(), subscriptionAnswer());
    await transcript.read();
    expect(transcript).toMatchObject({ vertex: false, complete: true, missing: false });
  });

  it('a file or a store that cannot be read is not a missing file', async () => {
    const transcript = await read(subscriptionAnswer());
    await chmod(file(), 0o000);
    await transcript.read();
    expect(transcript).toMatchObject({ complete: false, missing: false });
    const noStore = new VertexTranscript({ root: file(), cwd: CWD, conversation: CONVERSATION });
    await noStore.read();
    expect(noStore).toMatchObject({ complete: false, missing: false });
  });

  it.each([['of the session', CWD], ['of another project', '/Users/demo/Projects/other']])(
    'a directory %s in the store that cannot be searched may hold the file', async (_name, cwd) => {
      const dir = join(root, projectSlug(CWD));
      await writeFile(file(), subscriptionAnswer());
      const transcript = new VertexTranscript({ root, cwd, conversation: CONVERSATION });
      await chmod(dir, 0o000);
      try {
        await transcript.read();
      } finally {
        await chmod(dir, 0o700);
      }
      expect(transcript).toMatchObject({ complete: false, missing: false });
      await transcript.read();
      expect(transcript).toMatchObject({ complete: true, missing: false });
    },
  );

  it('a file replaced by a shorter one is read again from its start', async () => {
    const transcript = await read(promptLine() + promptLine() + vertexAnswer());
    await writeFile(file(), subscriptionAnswer());
    await transcript.read();
    expect(transcript).toMatchObject({ vertex: false, complete: true });
  });
});
