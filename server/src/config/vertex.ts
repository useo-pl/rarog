/**
 * The owner's Claude Code settings file for Google Vertex (`RAROG_VERTEX_SETTINGS`): only the shape of its path. The
 * file itself is checked by `herdr/vertex-settings.ts` when it is used, so a missing or a broken one never stops the
 * server, which must go on recognizing Vertex conversations.
 */
import os from 'node:os';
import path from 'node:path';
import { ConfigError, VERTEX_SETTINGS_ENV } from '../config-env.ts';
import { expandTilde } from './roots.ts';

/** Absolute path without `..`, with a leading `~` as the home directory; unset or empty = `undefined`. */
export function parseVertexSettingsFile(raw: string | undefined, home: string = os.homedir()): string | undefined {
  const trimmed = raw?.trim() ?? '';
  if (trimmed === '') return undefined;
  // Before the expansion: joining the home directory would resolve a `..` right after it.
  if (trimmed.split(path.sep).includes('..')) {
    throw new ConfigError(`${VERTEX_SETTINGS_ENV} must not contain a ".." segment.`);
  }
  const expanded = expandTilde(trimmed, home);
  if (!path.isAbsolute(expanded)) {
    throw new ConfigError(`${VERTEX_SETTINGS_ENV} must be an absolute path (got: ${trimmed}).`);
  }
  return path.resolve(expanded);
}
