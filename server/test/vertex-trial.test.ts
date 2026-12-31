/**
 * The paid trial question of `rarog vertex` (`server/src/cli/vertex-trial.ts`) on a FAKE `claude`: no test starts the
 * real program or reaches Google. The fake is a Node script in a temporary directory; it reads its scenario from the
 * file next to it, because no variable to steer it with gets through, and records what it was given.
 *
 * Shapes of the output: message ids and the `<synthetic>` model as in `vertex-cli.test.ts`; error texts and codes
 * from the error reference of Claude Code (https://code.claude.com/docs/en/errors).
 */
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { interruptOrExit } from '../src/cli/child-output.ts';
import { createVertexTrial, type VertexTrialResult } from '../src/cli/vertex-trial.ts';

const dirs: string[] = [];
afterEach(() => {
  vi.unstubAllEnvs();
  for (const dir of dirs.splice(0)) rmSync(dir, { recursive: true, force: true });
});

interface Scenario {
  /** Lines of stdout: events, or text as it is. */
  readonly lines?: readonly unknown[];
  /** Bytes of noise on stdout and on stderr after the lines. */
  readonly flood?: number;
  readonly floodErr?: number;
  /** The process never ends by itself. */
  readonly hang?: boolean;
  /** Starts a process that keeps stdout open for ten seconds. */
  readonly leaveChild?: boolean;
  readonly exitCode?: number;
}

interface Recorded {
  readonly argv: readonly string[];
  readonly env: Readonly<Record<string, string>>;
  readonly cwd: string;
  readonly cwdEntries: readonly string[];
  readonly stdin: string;
}

const FAKE = `
const fs = require('node:fs');
const path = require('node:path');
const scenario = JSON.parse(fs.readFileSync(path.join(__dirname, 'scenario.json'), 'utf8'));
const stdin = fs.readFileSync(0, 'utf8');
fs.writeFileSync(path.join(__dirname, 'record.tmp'), JSON.stringify({
  argv: process.argv.slice(2), env: process.env, cwd: process.cwd(), cwdEntries: fs.readdirSync(process.cwd()), stdin,
}));
fs.renameSync(path.join(__dirname, 'record.tmp'), path.join(__dirname, 'record.json'));
for (const line of scenario.lines ?? []) {
  process.stdout.write((typeof line === 'string' ? line : JSON.stringify(line)) + '\\n');
}
if (scenario.flood) process.stdout.write('x'.repeat(scenario.flood));
if (scenario.floodErr) process.stderr.write('e'.repeat(scenario.floodErr));
if (scenario.leaveChild) {
  require('node:child_process').spawn(process.execPath, ['-e', 'setTimeout(() => {}, 10000)'], { stdio: 'inherit' });
}
if (scenario.hang) setInterval(() => {}, 1000);
else process.exitCode = scenario.exitCode ?? 0;
`;

/** Values of the settings file and of the environment; no `problem` may carry any of them. */
const PROJECT = 'synthetic-project';
const MODEL_ID = 'claude-synthetic-1';
const CREDENTIALS = '/synthetic/account.json';
const SECRET = 'synthetic-secret';
const ANSWER = 'synthetic answer';

interface Fake {
  readonly bin: string;
  readonly dir: string;
  readonly file: string;
  readonly recorded: () => Recorded;
}

function fake(scenario: Scenario): Fake {
  const dir = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-vertex-trial-test-')));
  dirs.push(dir);
  const bin = path.join(dir, 'claude');
  writeFileSync(bin, `#!${process.execPath}\n${FAKE}`);
  chmodSync(bin, 0o755);
  writeFileSync(path.join(dir, 'scenario.json'), JSON.stringify(scenario));
  const file = path.join(dir, 'vertex.json');
  writeFileSync(file, JSON.stringify({
    env: {
      CLAUDE_CODE_USE_VERTEX: '1', ANTHROPIC_VERTEX_PROJECT_ID: PROJECT, ANTHROPIC_MODEL: MODEL_ID,
      GOOGLE_APPLICATION_CREDENTIALS: CREDENTIALS,
    },
  }));
  return {
    bin, dir, file,
    recorded: () => JSON.parse(readFileSync(path.join(dir, 'record.json'), 'utf8')) as Recorded,
  };
}

const ENV: NodeJS.ProcessEnv = { HOME: '/synthetic/home', PATH: '/usr/bin:/bin', ANTHROPIC_API_KEY: SECRET };

/** One trial on the fake. */
async function trial(f: Fake, timeoutMs = 20_000): Promise<VertexTrialResult> {
  return await createVertexTrial({ bin: f.bin, env: ENV, timeoutMs })(f.file);
}

/** The sentence of a failed trial, checked for what it must not carry. */
function problemOf(result: VertexTrialResult): string {
  if (result.ok) throw new Error('the trial passed');
  for (const value of [PROJECT, MODEL_ID, CREDENTIALS, SECRET, ANSWER, '/synthetic']) {
    expect(result.problem).not.toContain(value);
  }
  expect(result.problem).toMatch(/^[A-Z][^\n]*\.$/u);
  return result.problem;
}

const INIT = { type: 'system', subtype: 'init', model: MODEL_ID };
const answer = (id: string): unknown => ({
  type: 'assistant', message: { id, model: MODEL_ID, content: [{ type: 'text', text: ANSWER }] },
});
const VERTEX = answer('msg_vrtx_01Synthetic');
const SUBSCRIPTION = answer('msg_01Synthetic');
const synthetic = (text: string, error?: string): unknown => ({
  type: 'assistant', error,
  message: { id: '7f3c0a52-0000-4000-8000-000000000001', model: '<synthetic>', content: [{ type: 'text', text }] },
});
const DONE = { type: 'result', subtype: 'success', is_error: false, result: ANSWER };
const failed = (text: string, status: number | null = null): unknown => ({
  type: 'result', subtype: 'success', is_error: true, api_error_status: status, result: text,
});

/** Claude Code ends a run with an API error: a line of its own and a result with the same text. */
const apiError = (text: string, code: string, status: number | null = null): Scenario => ({
  lines: [INIT, synthetic(text, code), failed(text, status)], exitCode: 1,
});

describe('the trial question passes', () => {
  it('when Vertex answered and the run ended well', async () => {
    expect(await trial(fake({ lines: [INIT, VERTEX, DONE] }))).toEqual({ ok: true });
  });

  it('when a line of Claude Code itself stands next to the answer from Vertex', async () => {
    expect(await trial(fake({ lines: [INIT, synthetic('a notice'), VERTEX, 'not JSON', DONE] }))).toEqual({ ok: true });
  });
});

describe('what Claude Code is started with', () => {
  it('has the settings file, no tools, no MCP servers, no saved conversation; the question on stdin', async () => {
    const f = fake({ lines: [VERTEX, DONE] });
    await trial(f);
    const { argv, stdin } = f.recorded();
    expect(argv).toEqual([
      '-p', '--strict-mcp-config', '--settings', f.file, '--tools', '', '--no-session-persistence',
      '--output-format', 'stream-json', '--verbose',
    ]);
    expect(stdin.trim()).not.toBe('');
  });

  it('gets only the closed list of variables, cut from the environment of this process by default', async () => {
    const f = fake({ lines: [VERTEX, DONE] });
    const temporary = path.join(f.dir, 'tmp');
    mkdirSync(temporary);
    const passed = {
      HOME: '/synthetic/home', USER: 'test', PATH: '/usr/bin:/bin', LANG: 'en_US.UTF-8', TMPDIR: temporary,
    };
    const kept = {
      ANTHROPIC_API_KEY: SECRET, CLAUDE_CODE_USE_VERTEX: '1', SONIOX_API_KEY: SECRET, HERDR_PANE_ID: 'p1',
    };
    for (const [name, value] of Object.entries({ ...passed, ...kept })) vi.stubEnv(name, value);
    expect(await createVertexTrial({ bin: f.bin })(f.file)).toEqual({ ok: true });
    // macOS gives every process a text encoding variable of its own.
    const { __CF_USER_TEXT_ENCODING: _own, ...env } = f.recorded().env;
    expect(env).toEqual(passed);
  });

  it('runs in an empty directory that is gone afterwards', async () => {
    const f = fake({ lines: [VERTEX, DONE] });
    await trial(f);
    const { cwd, cwdEntries } = f.recorded();
    expect(cwdEntries).toEqual([]);
    expect(cwd).not.toBe(process.cwd());
    expect(existsSync(cwd)).toBe(false);
  });
});

describe('the trial question fails with a sentence of its own', () => {
  it('when time runs out: the process is killed and its directory removed', async () => {
    const f = fake({ lines: [INIT, VERTEX], hang: true });
    expect(problemOf(await trial(f, 2_000))).toBe('The trial question got no full answer within 2 seconds.');
    expect(existsSync(f.recorded().cwd)).toBe(false);
  });

  it('when time runs out while a process Claude Code started keeps its output open', async () => {
    const f = fake({ lines: [INIT], hang: true, leaveChild: true });
    const started = Date.now();
    expect(problemOf(await trial(f, 2_000))).toBe('The trial question got no full answer within 2 seconds.');
    expect(Date.now() - started).toBeLessThan(8_000);
  });

  it.each<[string, Scenario]>([
    ['alone', { lines: [INIT, SUBSCRIPTION, DONE] }],
    ['next to an answer from Vertex', { lines: [INIT, VERTEX, SUBSCRIPTION, DONE] }],
    ['before the run failed', { lines: [INIT, SUBSCRIPTION, failed('API Error: 500', 500)], exitCode: 1 }],
  ])('when an answer came from the subscription: %s', async (_name, scenario) => {
    expect(problemOf(await trial(fake(scenario)))).toBe(
      'An answer came from outside Google Vertex, for example from the Claude subscription, so this settings file does'
      + ' not keep a conversation on Vertex.',
    );
  });

  it('when an answer came from the subscription before time ran out', async () => {
    expect(problemOf(await trial(fake({ lines: [INIT, SUBSCRIPTION], hang: true }), 2_000)))
      .toMatch(/^An answer came from outside Google Vertex/u);
  });

  it.each<[string, Scenario]>([
    ['the credentials do not load', apiError(
      `API Error: Could not load Google Cloud credentials · invalid_grant ${CREDENTIALS}`, 'cloud_credential_error')],
    ['there are no default credentials', apiError('API Error: Could not load the default credentials.', 'unknown')],
    ['the credentials expired', apiError(
      'Google Cloud credentials expired or invalid · refresh them · API Error: 401', 'authentication_failed', 401)],
    ['the account has no permission', apiError(
      `Google Cloud authentication failed · check GCP IAM permissions and Vertex AI model access · API Error: 403`
      + ` projects/${PROJECT}/models/${MODEL_ID} (or it may not exist)`, 'authentication_failed', 403)],
  ])('when Google refused the login: %s', async (_name, scenario) => {
    expect(problemOf(await trial(fake(scenario)))).toBe(
      'Google refused the login: check the credentials file or run `gcloud auth application-default login`, and check'
      + ' that the account has the role Vertex AI User in the project.',
    );
  });

  it.each<[string, Scenario]>([
    ['by code', apiError(`API Error: 404 projects/${PROJECT}`, 'model_not_found', 404)],
    ['by the text about the selected model', apiError(
      `There's an issue with the selected model (${MODEL_ID}). It may not exist or you may not have access to it.`,
      'invalid_request', 404)],
    ['by the text about the deployment', apiError(
      `The model ${MODEL_ID} is not available on your vertex deployment.`, 'invalid_request', 404)],
    ['by a refusal without data sharing', apiError(
      'Access to this model requires data sharing to be enabled', 'authentication_failed', 403)],
  ])('when the project or the region does not have the model: %s', async (_name, scenario) => {
    expect(problemOf(await trial(fake(scenario)))).toBe(
      'The model is not available in this Google Cloud project or region: enable it in Model Garden, or name another'
      + ' model or region in the settings file.',
    );
  });

  it('when there is no program to start', async () => {
    const f = fake({});
    const result = await createVertexTrial({ bin: path.join(f.dir, 'missing'), env: ENV })(f.file);
    expect(problemOf(result)).toBe('Claude Code was not found: there is no `claude` in ~/.local/bin or in PATH.');
  });

  it.each<[string, Scenario, string]>([
    ['another API error', apiError(`API Error: 429 quota of ${PROJECT}`, 'rate_limit', 429), 'HTTP status 429'],
    ['an exit code after a good answer', { lines: [VERTEX, DONE], exitCode: 3 }, 'it exited with 3'],
    ['an error in the result alone', { lines: [VERTEX, failed(ANSWER)] }, 'an error in the result'],
    ['an error in an earlier result', { lines: [VERTEX, failed(ANSWER), DONE] }, 'an error in the result'],
    ['a result that does not say whether it is an error', { lines: [VERTEX, { type: 'result', subtype: 'success' }] },
      'an error in the result'],
    ['a result of another kind', { lines: [VERTEX, { type: 'result', subtype: 'error_max_turns', is_error: false }] },
      'an error in the result'],
    ['a result without a kind', { lines: [VERTEX, { type: 'result', is_error: false }] }, 'an error in the result'],
    ['no result', { lines: [INIT, VERTEX] }, 'no result'],
    ['only a line Claude Code wrote itself', { lines: [INIT, synthetic(ANSWER), DONE] }, 'no answer from a model'],
    ['a flood on stdout', { lines: [VERTEX, DONE], flood: 300 * 1024, hang: true }, 'too much output'],
    ['a flood on stderr', { lines: [VERTEX, DONE], floodErr: 300 * 1024, hang: true }, 'too much output'],
  ])('when Claude Code failed another way: %s', async (_name, scenario, reason) => {
    expect(problemOf(await trial(fake(scenario)))).toBe(`Claude Code failed on the trial question: ${reason}.`);
  });

  it('when the program cannot be started', async () => {
    const f = fake({});
    chmodSync(f.bin, 0o644);
    expect(problemOf(await trial(f))).toBe('Claude Code failed on the trial question: it did not start.');
  });

  it('when Ctrl-C interrupts it: the command goes on to clean up and does not exit', async () => {
    const f = fake({ lines: [INIT], hang: true });
    const running = trial(f);
    await vi.waitFor(() => { expect(existsSync(path.join(f.dir, 'record.json'))).toBe(true); }, 10_000);
    const exit = vi.fn();
    interruptOrExit(exit);
    expect(problemOf(await running)).toBe('The trial question was interrupted.');
    expect(exit).not.toHaveBeenCalled();
    expect(existsSync(f.recorded().cwd)).toBe(false);
  });
});
