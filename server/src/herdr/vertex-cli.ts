/**
 * What Rarog knows about Claude Code on Google Vertex: the flag that sends one process there and how an answer shows
 * who gave it. Words and pure functions only; the settings file itself is checked in `vertex-settings.ts`. Measured on
 * CLI 2.1.357:
 * - `--settings <file>` with an `env` block routes the process to Vertex and wins over the variables of the shell. The
 *   route lives in the argv of that one process: `claude --resume` without the flag runs on the subscription.
 * - An answer from Vertex has a `message.id` starting with `msg_vrtx_`, one from the subscription starts with `msg_`
 *   alone. A line the CLI writes itself (an API error, an interruption) has the model `<synthetic>` and an id of
 *   another shape, so it says nothing about the provider.
 */
import path from 'node:path';
import { ENGINE_SESSION_ID_PATTERN } from '../cli-store.ts';

/** The flag that takes the settings file. */
const SETTINGS_FLAG = '--settings';

/** Flags without a value that may stand right before `--settings`. */
const BARE_FLAGS: ReadonlySet<string> = new Set([
  '--strict-mcp-config', '--fork-session', '--continue', '-c', '--dangerously-skip-permissions',
]);

const MESSAGE_ID_PREFIX = 'msg_vrtx_';
const SYNTHETIC_MODEL = '<synthetic>';

/**
 * The settings file a Claude Code process was started with: the absolute path after the one `--settings` of its argv.
 * `null` when there is none, and for everything the arguments do not prove: settings as inline JSON, a relative path,
 * the flag twice, after `--`, or right after a flag that may take it as its value.
 */
export function vertexSettingsArgument(argv: readonly string[]): string | null {
  const end = argv.indexOf('--');
  const args = argv.slice(1, end === -1 ? undefined : end);
  const at = args.flatMap((arg, i) => (arg === SETTINGS_FLAG || arg.startsWith(`${SETTINGS_FLAG}=`) ? [i] : []));
  const [index] = at;
  if (index === undefined || at.length !== 1) return null;
  const before = args[index - 1];
  if (before?.startsWith('-') === true && !before.includes('=') && !BARE_FLAGS.has(before)) return null;
  const arg = args[index] ?? '';
  const value = arg === SETTINGS_FLAG ? args[index + 1] : arg.slice(SETTINGS_FLAG.length + 1);
  return value !== undefined && path.isAbsolute(value) ? value : null;
}

/**
 * The conversation a Claude Code process was started to fork: the id after its one `--resume` when `--fork-session`
 * stands in the argv too; `null` without a fork. The fork has an id of its own and no file before its first prompt.
 */
export function forkedConversation(argv: readonly string[]): string | null {
  const end = argv.indexOf('--');
  const args = argv.slice(1, end === -1 ? undefined : end);
  const at = args.flatMap((arg, i) => (arg === '--resume' || arg === '-r' ? [i] : []));
  const [index] = at;
  if (index === undefined || at.length !== 1 || !args.includes('--fork-session')) return null;
  const id = args[index + 1];
  return id !== undefined && ENGINE_SESSION_ID_PATTERN.test(id) ? id : null;
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value);

/**
 * Who gave the answer in one entry of a transcript: `vertex`, `other` for an
 * answer without the Vertex id, `null` for an entry that is no answer of a model.
 */
export function answeredBy(entry: unknown): 'vertex' | 'other' | null {
  if (!isRecord(entry) || entry['type'] !== 'assistant' || !isRecord(entry['message'])) return null;
  const { id, model } = entry['message'];
  if (model === SYNTHETIC_MODEL) return null;
  return typeof id === 'string' && id.startsWith(MESSAGE_ID_PREFIX) ? 'vertex' : 'other';
}

/**
 * Whether a line that is no whole JSON entry (cut by a crash, or still being written) carries a Vertex answer. Inside
 * a JSON string the quotes would be escaped, so the bare text is the field itself and never a quotation of it.
 */
export function tornVertexAnswer(line: string | Buffer): boolean {
  return line.includes(`"id":"${MESSAGE_ID_PREFIX}`);
}
