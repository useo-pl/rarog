/**
 * The Vertex settings file: a Claude Code `--settings` file that sends one session through Google Vertex in an EU
 * region. {@link checkVertexSettings} decides whether Rarog may rely on it.
 *
 * The check is stricter than Claude Code, because Claude Code fails the wrong way here: it skips a settings file with
 * broken JSON without a word and the session runs on the subscription, and a region it cannot read falls back to
 * `us-east5`. So everything that is not proved good is a refusal: any key other than `env` and `permissions.deny`, any
 * variable outside the list, a region outside the EU, a model alias left to a default, a web tool not denied.
 *
 * The file must belong to the user of the server and no one else may write it. It is read once, from one descriptor,
 * so the checked owner, mode and content are of the same file; the sum is of those bytes. A refusal names the
 * setting, never its value: the file may carry a credentials path and a project name.
 */
import { createHash } from 'node:crypto';
import type { BigIntStats } from 'node:fs';
import { realpath } from 'node:fs/promises';
import path from 'node:path';
import { openRegularFile } from '../safe-read.ts';

/** Size limit of the file. */
export const VERTEX_SETTINGS_MAX_BYTES = 64 * 1024;

/** A file that passed: its real path and the sha256 of its bytes. */
export interface VertexSettingsFile {
  readonly file: string;
  readonly sha256: string;
}

/** `problem`: the end of a sentence that starts with the path, e.g. `is not valid JSON`. */
type Refused = { readonly ok: false; readonly problem: string };

export type VertexSettingsCheck = ({ readonly ok: true } & VertexSettingsFile) | Refused;

/** The check with the bytes it was made on, for the server's own copy (`sessions/vertex-copy.ts`). */
export type VertexSettingsRead = ({ readonly ok: true; readonly bytes: Buffer } & VertexSettingsFile) | Refused;

export interface VertexSettingsOptions {
  /** User who must own the file; by default the user of this process. */
  readonly uid?: number;
}

const USE_VERTEX = 'CLAUDE_CODE_USE_VERTEX';
const REGION = 'CLOUD_ML_REGION';
const ENDPOINT = 'ANTHROPIC_VERTEX_BASE_URL';
const REGION_OVERRIDE = /^VERTEX_REGION_/;
const ALLOWED_NAME = /^(?:CLAUDE_CODE_\w+|ANTHROPIC_\w+|CLOUD_ML_REGION|VERTEX_REGION_\w+|GOOGLE_APPLICATION_CREDENTIALS)$/;

/**
 * Without a pinned alias the CLI picks its own default for it, which may be a model the project has no access to or
 * one that requires sharing data with Anthropic.
 */
const REQUIRED_NAMES = [
  'ANTHROPIC_VERTEX_PROJECT_ID', 'ANTHROPIC_MODEL', 'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL',
  'ANTHROPIC_DEFAULT_HAIKU_MODEL', 'ANTHROPIC_DEFAULT_FABLE_MODEL',
] as const;

/** Web tools send text of the conversation outside Vertex. */
const REQUIRED_DENY = ['WebSearch', 'WebFetch'] as const;

/** `eu` (the multi-region) or one European region. */
const EU_REGION = /^(?:eu|europe-[a-z]+[0-9]+)$/;
/** Regions with the `europe-` prefix outside the European Union: London and Zurich. */
const EUROPE_OUTSIDE_EU: ReadonlySet<string> = new Set(['europe-west2', 'europe-west6']);

const isRecord = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value);

const codeOf = (error: unknown): string =>
  isRecord(error) && typeof error['code'] === 'string' ? error['code'] : 'error';

/** The first problem of the variables, or `null`. */
function envProblem(env: Readonly<Record<string, unknown>>): string | null {
  for (const [name, value] of Object.entries(env)) {
    if (!ALLOWED_NAME.test(name)) return `sets "env.${name}", which is not a Claude Code or Vertex setting`;
    if (typeof value !== 'string') return `has a value of "env.${name}" that is not a string`;
    if ((REGION_OVERRIDE.test(name) || name === ENDPOINT) && value !== '') {
      return `sets "env.${name}", which overrides the region; leave it out or empty`;
    }
  }
  if (env[USE_VERTEX] !== '1') return `must set "env.${USE_VERTEX}" to "1"`;
  const region = env[REGION];
  if (typeof region !== 'string' || !EU_REGION.test(region) || EUROPE_OUTSIDE_EU.has(region)) {
    return `must set "env.${REGION}" to "eu" or to one European region in the EU, such as "europe-west1"`;
  }
  for (const name of REQUIRED_NAMES) {
    const value = env[name];
    if (typeof value !== 'string' || value.trim() === '') return `must set "env.${name}"`;
  }
  return null;
}

/** The first problem of the parsed file, or `null`. */
function contentProblem(parsed: unknown): string | null {
  if (!isRecord(parsed)) return 'is not a JSON object';
  for (const key of Object.keys(parsed)) {
    if (key !== 'env' && key !== 'permissions') {
      return `has the key "${key}"; only "env" and "permissions.deny" are allowed`;
    }
  }
  const { env, permissions } = parsed;
  if (!isRecord(env)) return 'has no "env" object';
  const problem = envProblem(env);
  if (problem !== null) return problem;
  if (!isRecord(permissions)) return 'has no "permissions" object';
  for (const key of Object.keys(permissions)) {
    if (key !== 'deny') return `has the key "permissions.${key}"; only "env" and "permissions.deny" are allowed`;
  }
  const { deny } = permissions;
  if (!Array.isArray(deny) || !deny.every((rule) => typeof rule === 'string')) {
    return 'must have "permissions.deny" as a list of strings';
  }
  const missing = REQUIRED_DENY.find((tool) => !deny.includes(tool));
  return missing === undefined ? null : `must deny ${missing} in "permissions.deny"`;
}

/** A settings file, whole: its bytes and the `fstat` of the same descriptor. */
export interface SettingsBytes {
  readonly bytes: Buffer;
  readonly stats: BigIntStats;
}

/**
 * Owner, mode, size and content of the file, all from one descriptor, or the problem; a symlink is not followed.
 * Rejects on an error of the open or the read.
 */
export async function readSettingsBytes(
  file: string, uid: number | undefined = process.getuid?.(),
): Promise<SettingsBytes | string> {
  const opened = await openRegularFile(file, { followSymlink: false });
  if (opened === null) return 'is not a regular file';
  const { handle, stats } = opened;
  try {
    if (uid !== undefined && stats.uid !== BigInt(uid)) return 'belongs to another user';
    if ((stats.mode & 0o022n) !== 0n) return 'is a file other users can write; run chmod go-w on it';
    if (stats.size > BigInt(VERTEX_SETTINGS_MAX_BYTES)) return 'is larger than 64 KiB';
    // One byte past the size: a file that grew since its fstat is not the file that was checked.
    const bytes = Buffer.alloc(Number(stats.size) + 1);
    let filled = 0;
    for (;;) {
      const { bytesRead } = await handle.read(bytes, filled, bytes.length - filled, filled);
      if (bytesRead === 0) break;
      filled += bytesRead;
    }
    if (filled !== Number(stats.size)) return 'changed while it was being read';
    return { bytes: bytes.subarray(0, filled), stats };
  } finally {
    await handle.close();
  }
}

/** Checks the settings file under an absolute path; symlinks are followed first and the target is what is checked. */
export async function checkVertexSettings(
  file: string, opts: VertexSettingsOptions = {},
): Promise<VertexSettingsCheck> {
  const read = await readVertexSettings(file, opts);
  return read.ok ? { ok: true, file: read.file, sha256: read.sha256 } : read;
}

/** {@link checkVertexSettings} with the checked bytes, so that a copy of the file needs no second read of it. */
export async function readVertexSettings(
  file: string, opts: VertexSettingsOptions = {},
): Promise<VertexSettingsRead> {
  if (!path.isAbsolute(file)) return { ok: false, problem: 'is not an absolute path' };
  let real: string;
  let read: SettingsBytes | string;
  try {
    real = await realpath(file);
    read = await readSettingsBytes(real, opts.uid);
  } catch (error) {
    return { ok: false, problem: `cannot be read (${codeOf(error)})` };
  }
  if (typeof read === 'string') return { ok: false, problem: read };
  const { bytes } = read;
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes));
  } catch {
    // The parser's message quotes the text around the error, which may be a value.
    return { ok: false, problem: 'is not valid JSON; Claude Code would skip it and run on the subscription' };
  }
  const problem = contentProblem(parsed);
  if (problem !== null) return { ok: false, problem };
  return { ok: true, file: real, sha256: createHash('sha256').update(bytes).digest('hex'), bytes };
}
