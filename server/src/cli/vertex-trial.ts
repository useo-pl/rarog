/**
 * The trial question of `rarog vertex set` and `rarog vertex check`: one short paid question through Google Vertex,
 * which proves that a settings file works ({@link createVertexTrial}). `herdr/vertex-settings.ts` says that the file
 * is right; only an answer shows that Google lets this machine in and that the project has the model.
 *
 * The trial passes only on proof: an answer with the Vertex id and none without it (`answeredBy`), a result that says
 * it is a success and no error, and exit code 0. Everything else is a refusal, and an answer from elsewhere comes
 * first, because then the question left Vertex.
 *
 * The process is started like the one of the voice agent (`companion/cli.ts`): the same closed list of variables, the
 * question on stdin, a fresh empty directory that is removed afterwards, `SIGKILL` over the time or the output
 * ceiling. Different on purpose: `--settings` is the point of the trial, and the user settings load as in a session.
 *
 * `problem` is made of the sentences below and numbers. It never quotes Claude Code: its errors name the project, the
 * model and paths. The error texts and codes it is recognized by are from https://code.claude.com/docs/en/errors.
 */
import { spawn } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { companionEnv } from '../companion/cli.ts';
import { answeredBy } from '../herdr/vertex-cli.ts';
import { claudeCommand } from '../live-sessions.ts';
import { trackChild } from './child-output.ts';
import { errnoCode } from './setup-context.ts';

export type VertexTrialResult = { readonly ok: true } | { readonly ok: false; readonly problem: string };

/** Asks the question with the settings file `file` (an absolute path). */
export type VertexTrial = (file: string) => Promise<VertexTrialResult>;

export interface VertexTrialOptions {
  /** Program to start, default `claudeCommand()`. */
  readonly bin?: string;
  /** Environment the closed list is cut from, default the one of this process. */
  readonly env?: NodeJS.ProcessEnv;
  readonly timeoutMs?: number;
}

const TIMEOUT_MS = 60_000;

/**
 * Ceiling of stdout and, separately, of stderr. Higher than the one of the voice agent, because the output of the
 * user's `SessionStart` hooks stands in the stream, too.
 */
const OUTPUT_CAP_BYTES = 256 * 1024;

const QUESTION = 'Reply with the single word OK.\n';

const trialArgv = (file: string): string[] => [
  '-p', '--strict-mcp-config', '--settings', file, '--tools', '', '--no-session-persistence',
  '--output-format', 'stream-json', '--verbose',
];

const OUTSIDE_VERTEX = 'An answer came from outside Google Vertex, for example from the Claude subscription, so this'
  + ' settings file does not keep a conversation on Vertex.';
const LOGIN_REFUSED = 'Google refused the login: check the credentials file or run `gcloud auth application-default'
  + ' login`, and check that the account has the role Vertex AI User in the project.';
const MODEL_UNAVAILABLE = 'The model is not available in this Google Cloud project or region: enable it in Model'
  + ' Garden, or name another model or region in the settings file.';
const NO_PROGRAM = 'Claude Code was not found: there is no `claude` in ~/.local/bin or in PATH.';
const INTERRUPTED = 'The trial question was interrupted.';
const timedOut = (ms: number): string =>
  `The trial question got no full answer within ${String(Math.ceil(ms / 1000))} seconds.`;
const otherFailure = (reason: string): string => `Claude Code failed on the trial question: ${reason}.`;

/** What the error lines of Claude Code say when the project or the region does not have the model. */
const MODEL_ERRORS = [
  'model_not_found', "There's an issue with the selected model", 'is not available on your', 'requires data sharing',
] as const;
/** The same for the login: credentials that do not load (no request left), a 401 and a 403 of Google. */
const LOGIN_ERRORS = [
  'cloud_credential_error', 'Could not load Google Cloud credentials', 'Could not load the default credentials',
  'Google Cloud credentials expired or invalid', 'Google Cloud authentication failed',
] as const;

const refuse = (problem: string): VertexTrialResult => ({ ok: false, problem });

interface Ended {
  readonly stdout: string;
  readonly code: number | null;
  /** Why the trial killed the process; `null` when it ended by itself. */
  readonly killedFor: string | null;
}

function verdict({ stdout, code, killedFor }: Ended): VertexTrialResult {
  let vertex = false;
  let finished = false;
  let failed = false;
  let status: unknown;
  let errors = '';
  for (const line of stdout.split('\n')) {
    let event: Record<string, unknown> | null;
    try {
      event = JSON.parse(line) as Record<string, unknown> | null;
    } catch {
      continue;
    }
    const provider = answeredBy(event);
    if (provider === 'other') return refuse(OUTSIDE_VERTEX);
    if (provider === 'vertex') vertex = true;
    else if (event?.['type'] === 'assistant') errors += line;
    if (event?.['type'] !== 'result') continue;
    finished = true;
    // Only the result of a good run says both; a run that broke off has another subtype.
    if (event['subtype'] === 'success' && event['is_error'] === false) continue;
    failed = true;
    status = event['api_error_status'];
    errors += line;
  }
  if (killedFor !== null) return refuse(killedFor);
  if (vertex && finished && !failed && code === 0) return { ok: true };
  if (MODEL_ERRORS.some((text) => errors.includes(text))) return refuse(MODEL_UNAVAILABLE);
  if (LOGIN_ERRORS.some((text) => errors.includes(text))) return refuse(LOGIN_REFUSED);
  if (typeof status === 'number') return refuse(otherFailure(`HTTP status ${String(status)}`));
  if (code !== 0) return refuse(otherFailure(code === null ? 'a signal ended it' : `it exited with ${String(code)}`));
  if (failed) return refuse(otherFailure('an error in the result'));
  return refuse(otherFailure(finished ? 'no answer from a model' : 'no result'));
}

function ask(bin: string, argv: readonly string[], opts: {
  readonly cwd: string; readonly env: NodeJS.ProcessEnv; readonly timeoutMs: number;
}): Promise<VertexTrialResult> {
  return new Promise((resolve) => {
    const child = spawn(bin, argv, {
      cwd: opts.cwd, env: opts.env, stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true,
    });
    let killedFor: string | null = null;
    const kill = (problem: string): void => {
      killedFor ??= problem;
      child.kill('SIGKILL');
      // A process Claude Code started may hold its output open; `close` must not wait for that one.
      child.stdout.destroy();
      child.stderr.destroy();
    };
    const timer = setTimeout(() => { kill(timedOut(opts.timeoutMs)); }, opts.timeoutMs);
    const untrack = trackChild(() => { kill(INTERRUPTED); });
    const settle = (result: VertexTrialResult): void => {
      clearTimeout(timer);
      untrack();
      resolve(result);
    };

    // A process that died before reading gives EPIPE here; its end says what happened.
    child.stdin.on('error', () => undefined);
    child.stdin.end(QUESTION);
    const stdout: Buffer[] = [];
    let outBytes = 0;
    child.stdout.on('data', (chunk: Buffer) => {
      stdout.push(chunk);
      outBytes += chunk.length;
      if (outBytes > OUTPUT_CAP_BYTES) kill(otherFailure('too much output'));
    });
    let errBytes = 0;
    child.stderr.on('data', (chunk: Buffer) => {
      errBytes += chunk.length;
      if (errBytes > OUTPUT_CAP_BYTES) kill(otherFailure('too much output'));
    });
    child.on('error', (failure) => {
      settle(refuse(errnoCode(failure) === 'ENOENT' ? NO_PROGRAM : otherFailure('it did not start')));
    });
    child.on('close', (code) => {
      settle(verdict({ stdout: Buffer.concat(stdout).toString('utf8'), code, killedFor }));
    });
  });
}

export function createVertexTrial(opts: VertexTrialOptions = {}): VertexTrial {
  const bin = opts.bin ?? claudeCommand();
  const env = companionEnv(opts.env ?? process.env);
  const timeoutMs = opts.timeoutMs ?? TIMEOUT_MS;
  return async (file) => {
    let cwd: string;
    try {
      cwd = await mkdtemp(path.join(os.tmpdir(), 'rarog-vertex-trial-'));
    } catch {
      return refuse('The trial question needs an empty working directory, and none could be created.');
    }
    try {
      return await ask(bin, trialArgv(file), { cwd, env, timeoutMs });
    } finally {
      await rm(cwd, { recursive: true, force: true }).catch(() => undefined);
    }
  };
}
