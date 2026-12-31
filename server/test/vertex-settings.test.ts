/**
 * The Vertex settings file (`server/src/herdr/vertex-settings.ts`): what the check accepts, what it refuses, and that
 * a refusal names the setting and never its value. Every file is synthetic and lives in a temporary directory.
 */
import { createHash } from 'node:crypto';
import { chmodSync, mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { checkVertexSettings } from '../src/herdr/vertex-settings.ts';
import { vertexSettings } from './helpers/vertex-settings-file.ts';

let dir = '';
beforeEach(() => { dir = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-vertex-settings-'))); });
afterEach(() => { rmSync(dir, { recursive: true, force: true }); });

function write(text: string, mode = 0o600): string {
  const file = path.join(dir, 'vertex.json');
  writeFileSync(file, text);
  chmodSync(file, mode);
  return file;
}

/** The sentence of a refusal; a file that passes fails the test. */
async function problemOf(text: string, mode?: number): Promise<string> {
  const result = await checkVertexSettings(write(text, mode));
  if (result.ok) throw new Error('the file passed the check');
  return result.problem;
}

const withEnv = (env: Record<string, unknown>): string => JSON.stringify(vertexSettings({ env }));

describe('a Vertex settings file that passes', () => {
  it('gives its real path and the sha256 of its bytes', async () => {
    const text = `${JSON.stringify(vertexSettings(), null, 2)}\n`;
    const file = write(text);
    const link = path.join(dir, 'link.json');
    symlinkSync(file, link);
    expect(await checkVertexSettings(link)).toEqual({
      ok: true, file, sha256: createHash('sha256').update(text).digest('hex'),
    });
  });

  it.each(['eu', 'europe-west1', 'europe-west3', 'europe-central2', 'europe-southwest1'])(
    'takes the region %s', async (region) => {
      expect((await checkVertexSettings(write(withEnv({ CLOUD_ML_REGION: region })))).ok).toBe(true);
    },
  );

  it('takes a credentials path, further Claude Code names and the emptied endpoint overrides', async () => {
    const text = withEnv({
      GOOGLE_APPLICATION_CREDENTIALS: '/nowhere/account.json', CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: '1',
      VERTEX_REGION_CLAUDE_5_5_OPUS: '', ANTHROPIC_VERTEX_BASE_URL: '',
    });
    expect((await checkVertexSettings(write(text))).ok).toBe(true);
  });
});

describe('a Vertex settings file Claude Code would ignore is an error', () => {
  it.each([
    ['a comment', '{ // comment\n "env": {} }'],
    ['a trailing comma', '{ "env": {}, }'],
    ['an empty file', ''],
    ['a cut file', JSON.stringify(vertexSettings()).slice(0, -1)],
  ])('%s is not valid JSON', async (_name, text) => {
    expect(await problemOf(text)).toMatch(/not valid JSON/);
  });

  it.each([['a list', '[]'], ['null', 'null'], ['a string', '"env"']])('%s is not an object', async (_name, text) => {
    expect(await problemOf(text)).toMatch(/not a JSON object/);
  });
});

describe('a Vertex settings file outside the EU is refused', () => {
  it.each([
    'global', 'us-east5', 'us', 'EU', 'europe-', 'europe', 'europe-west1.example.com', 'asia-southeast1', '',
    // London and Zurich carry the prefix and lie outside the Union.
    'europe-west2', 'europe-west6',
  ])('region "%s"', async (region) => {
    expect(await problemOf(withEnv({ CLOUD_ML_REGION: region }))).toMatch(/CLOUD_ML_REGION/);
  });

  it.each(['VERTEX_REGION_CLAUDE_5_5_OPUS', 'ANTHROPIC_VERTEX_BASE_URL'])('a value of %s', async (name) => {
    const problem = await problemOf(withEnv({ [name]: 'us-east5' }));
    expect(problem).toContain(name);
    expect(problem).not.toContain('us-east5');
  });
});

describe('a Vertex settings file with missing or foreign settings is refused', () => {
  it.each([
    'CLAUDE_CODE_USE_VERTEX', 'CLOUD_ML_REGION', 'ANTHROPIC_VERTEX_PROJECT_ID', 'ANTHROPIC_MODEL',
    'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL', 'ANTHROPIC_DEFAULT_HAIKU_MODEL',
    'ANTHROPIC_DEFAULT_FABLE_MODEL',
  ])('without %s', async (name) => {
    expect(await problemOf(withEnv({ [name]: undefined }))).toContain(name);
    expect(await problemOf(withEnv({ [name]: ' ' }))).toContain(name);
  });

  it.each(['0', 'true'])('CLAUDE_CODE_USE_VERTEX=%s', async (value) => {
    expect(await problemOf(withEnv({ CLAUDE_CODE_USE_VERTEX: value }))).toContain('CLAUDE_CODE_USE_VERTEX');
  });

  it.each(['PATH', 'NODE_OPTIONS', 'HTTPS_PROXY', 'GOOGLE_CLOUD_PROJECT'])('the variable %s', async (name) => {
    const problem = await problemOf(withEnv({ [name]: 'private-value' }));
    expect(problem).toContain(name);
    expect(problem).not.toContain('private-value');
  });

  it('a value that is not a string', async () => {
    expect(await problemOf(withEnv({ CLAUDE_CODE_MAX_OUTPUT_TOKENS: 1 }))).toContain('CLAUDE_CODE_MAX_OUTPUT_TOKENS');
  });

  it.each(['model', 'hooks', 'apiKeyHelper'])('the key %s next to env and permissions', async (name) => {
    expect(await problemOf(JSON.stringify({ ...vertexSettings(), [name]: 'x' }))).toContain(`"${name}"`);
  });

  it('a permission key other than deny', async () => {
    const text = JSON.stringify(vertexSettings({ permissions: { allow: ['Bash'] } }));
    expect(await problemOf(text)).toContain('"permissions.allow"');
  });

  it.each(['WebSearch', 'WebFetch'])('permissions.deny without %s', async (tool) => {
    const deny = ['WebSearch', 'WebFetch', 'Artifact'].filter((name) => name !== tool);
    expect(await problemOf(JSON.stringify(vertexSettings({ permissions: { deny } })))).toContain(tool);
  });

  it('permissions.deny that is not a list of strings', async () => {
    const text = JSON.stringify(vertexSettings({ permissions: { deny: ['WebSearch', 'WebFetch', 1] } }));
    expect(await problemOf(text)).toContain('permissions.deny');
  });
});

describe('a Vertex settings file somebody else can change is refused', () => {
  it.each([0o620, 0o602, 0o666])('mode %o', async (mode) => {
    expect(await problemOf(JSON.stringify(vertexSettings()), mode)).toMatch(/other users can write/);
  });

  it('a file of another user', async () => {
    const file = write(JSON.stringify(vertexSettings()));
    const other = (process.getuid?.() ?? 0) + 1;
    expect(await checkVertexSettings(file, { uid: other })).toMatchObject({
      ok: false, problem: expect.stringMatching(/belongs to another user/) as string,
    });
  });
});

describe('a Vertex settings file that cannot be read whole is refused', () => {
  it('missing, a directory, a relative path and one byte over 64 KiB', async () => {
    const problem = async (file: string): Promise<string> => {
      const result = await checkVertexSettings(file);
      return result.ok ? 'passed' : result.problem;
    };
    expect(await problem(path.join(dir, 'nowhere.json'))).toMatch(/ENOENT/);
    expect(await problem(dir)).toMatch(/not a regular file/);
    expect(await problem('vertex.json')).toMatch(/absolute path/);
    const text = JSON.stringify(vertexSettings());
    expect((await checkVertexSettings(write(text.padEnd(64 * 1024)))).ok).toBe(true);
    expect(await problemOf(text.padEnd(64 * 1024 + 1))).toMatch(/64 KiB/);
  });
});
