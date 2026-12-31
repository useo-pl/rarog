/**
 * Whether Claude Code of this user already runs through Google Vertex everywhere ({@link findGlobalVertex}): a switch
 * for one session has nothing to switch then, and `rarog vertex set` refuses.
 *
 * Each place that can turn Vertex on for every session is read on its own: the environment of the command, the
 * environment new processes of the Rarog service get, the user settings and the managed settings. The module only
 * reads. What it returns names places (a path, an environment, the command that failed), never the value of a variable
 * or the content of a file.
 */
import { spawnSync } from 'node:child_process';
import { existsSync, statSync } from 'node:fs';
import { readdir } from 'node:fs/promises';
import { userInfo } from 'node:os';
import path from 'node:path';
import {
  MANAGED_DIR_DARWIN, MANAGED_PLIST, MANAGED_PREFS_DARWIN,
} from '../herdr/dialogs/layer1/hook-list/hook-list.ts';
import { userSettingsPath } from '../herdr/hook-config.ts';
import { readRegularFile } from '../safe-read.ts';
import { homeOf, platformOf } from './io.ts';
import type { CliIo } from './io.ts';
import { launchdDomain, parseDomainEnvironment, readServicePlist, servicePlistPath } from './restart.ts';
import { managerEnvironment } from './systemd-unit.ts';

export interface GlobalVertex {
  /** The place that turns Vertex on for every session, named for the owner (e.g. a file path); `null` = none. */
  readonly source: string | null;
  /** What could not be read without being a refusal: the environment of the service manager only. */
  readonly warnings: readonly string[];
  /** A settings file that exists but cannot be read or parsed: the command refuses, because nothing is proved. */
  readonly unreadable: string | null;
}

/** The call of a command; a test puts the directories of the system and the user name somewhere else. */
export interface GlobalVertexIo extends CliIo {
  /** Directory of the managed settings; by default the one of the platform. */
  readonly managedDir?: string;
  /** Directory of the MDM preferences (macOS). */
  readonly managedPrefsDir?: string;
  /** Login name, which is the folder of the user's MDM preferences; by default the user of this process. */
  readonly user?: string;
}

const USE_VERTEX = 'CLAUDE_CODE_USE_VERTEX';
/** Values Claude Code takes as on, in any case; everything else is off. */
const ON: ReadonlySet<string> = new Set(['1', 'true', 'yes', 'on']);

const MANAGED_DIR_LINUX = '/etc/claude-code';
/** Settings of an organization delivered by the server, kept in the directory of Claude Code. */
const REMOTE_SETTINGS = 'remote-settings.json';

/** Read limit of a settings file. */
const SETTINGS_MAX_BYTES = 4 * 1024 * 1024;
const COMMAND_TIMEOUT_MS = 10_000;

const isRecord = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value);

/** Whether a set of variables turns Vertex on; a number or `true` without quotes in a settings file counts, too. */
function turnsOn(env: unknown): boolean {
  if (!isRecord(env)) return false;
  const value = env[USE_VERTEX];
  return typeof value !== 'object' && ON.has(String(value).toLowerCase());
}

interface ServiceEnvironment {
  /** Names of the places that turn Vertex on. */
  readonly sources: readonly string[];
  readonly warnings: readonly string[];
}

/** The `environment` block of the launchd domain, which every new process of the service inherits. */
function launchdEnvironment(io: CliIo): ServiceEnvironment {
  const domain = launchdDomain() ?? 'gui/<uid>';
  const result = spawnSync('launchctl', ['print', domain], {
    env: io.env, stdio: ['ignore', 'pipe', 'ignore'], encoding: 'utf8', timeout: COMMAND_TIMEOUT_MS,
  });
  const unchecked = (why: string): string =>
    `${USE_VERTEX} was not checked in the launchd domain ${domain} (launchctl print: ${why}).`;
  if (result.error !== undefined || result.status !== 0) {
    const why = (result.error as NodeJS.ErrnoException | undefined)?.code
      ?? (result.status === null ? `signal ${String(result.signal)}` : `exit status ${String(result.status)}`);
    return { sources: [], warnings: [unchecked(why)] };
  }
  const { entries, issue } = parseDomainEnvironment(result.stdout);
  return {
    sources: entries.some(([name, value]) => turnsOn({ [name]: value }))
      ? [`the launchd domain ${domain} (launchctl setenv)`] : [],
    warnings: issue === null ? [] : [unchecked(issue)],
  };
}

/** `EnvironmentVariables` of the service plist; no plist = the service is not installed. */
function plistEnvironment(io: CliIo): ServiceEnvironment {
  const file = servicePlistPath(homeOf(io.env));
  if (!existsSync(file)) return { sources: [], warnings: [] };
  const read = readServicePlist(io);
  if ('issue' in read) {
    return { sources: [], warnings: [`${USE_VERTEX} was not checked in the service: ${read.issue}`] };
  }
  return { sources: turnsOn(read.plist['EnvironmentVariables']) ? [file] : [], warnings: [] };
}

/** The environment of the `systemd --user` manager, which the unit of the service inherits. */
function systemdEnvironment(io: CliIo): ServiceEnvironment {
  const read = managerEnvironment(io);
  if ('failure' in read) {
    return { sources: [], warnings: [`${USE_VERTEX} was not checked in the systemd user manager (${read.failure}).`] };
  }
  return { sources: turnsOn(read.env) ? ['the environment of the systemd user manager'] : [], warnings: [] };
}

/** A settings file: its content, no such file, or a file that is there but proves nothing. */
type SettingsRead = { readonly settings: Readonly<Record<string, unknown>> } | 'missing' | 'unreadable';

const failedRead = (error: unknown): SettingsRead => {
  const code = (error as NodeJS.ErrnoException).code;
  return code === 'ENOENT' || code === 'ENOTDIR' ? 'missing' : 'unreadable';
};

function parsedSettings(text: string): SettingsRead {
  try {
    const parsed: unknown = JSON.parse(text);
    return isRecord(parsed) ? { settings: parsed } : 'unreadable';
  } catch {
    // Without the parser's message, which quotes the text around the error.
    return 'unreadable';
  }
}

async function readSettingsFile(file: string): Promise<SettingsRead> {
  try {
    const read = await readRegularFile(file, { maxBytes: SETTINGS_MAX_BYTES, followSymlink: true });
    return read === null || read.truncated ? 'unreadable' : parsedSettings(read.bytes.toString('utf8'));
  } catch (error) {
    return failedRead(error);
  }
}

/** An MDM preferences file; it is usually a binary plist, so `plutil` turns it into JSON. */
function readPreferences(io: CliIo, file: string): SettingsRead {
  try {
    statSync(file);
  } catch (error) {
    return failedRead(error);
  }
  const converted = spawnSync('plutil', ['-convert', 'json', '-o', '-', file], {
    env: io.env, stdio: ['ignore', 'pipe', 'ignore'], encoding: 'utf8', timeout: COMMAND_TIMEOUT_MS,
  });
  return converted.error !== undefined || converted.status !== 0 ? 'unreadable' : parsedSettings(converted.stdout);
}

/** Directories of Claude Code: the one in the home directory, which sessions of the service use, and this shell's. */
function claudeDirs(io: CliIo): readonly string[] {
  const home = path.dirname(userSettingsPath(homeOf(io.env)));
  const configured = io.env['CLAUDE_CONFIG_DIR'] ?? '';
  return configured === '' ? [home] : [...new Set([home, path.resolve(io.cwd, configured)])];
}

/** `managed-settings.json` and the files of `managed-settings.d`; a directory that cannot be listed stands for them. */
async function managedFiles(dir: string): Promise<readonly string[]> {
  const dropIns = path.join(dir, 'managed-settings.d');
  let files: string[];
  try {
    files = (await readdir(dropIns)).filter((name) => name.endsWith('.json') && !name.startsWith('.')).sort()
      .map((name) => path.join(dropIns, name));
  } catch (error) {
    files = failedRead(error) === 'missing' ? [] : [dropIns];
  }
  return [path.join(dir, 'managed-settings.json'), ...files];
}

/** Every settings file that applies to all sessions of the user, read in turn. */
async function readAllSettings(
  io: GlobalVertexIo, linux: boolean,
): Promise<readonly (readonly [string, SettingsRead])[]> {
  const files = [
    ...claudeDirs(io).flatMap((dir) => [path.join(dir, 'settings.json'), path.join(dir, REMOTE_SETTINGS)]),
    ...await managedFiles(io.managedDir ?? (linux ? MANAGED_DIR_LINUX : MANAGED_DIR_DARWIN)),
  ];
  const reads: (readonly [string, SettingsRead])[] = [];
  for (const file of files) reads.push([file, await readSettingsFile(file)]);
  if (linux) return reads;
  const prefs = io.managedPrefsDir ?? MANAGED_PREFS_DARWIN;
  for (const dir of [prefs, path.join(prefs, io.user ?? userInfo().username)]) {
    const file = path.join(dir, MANAGED_PLIST);
    reads.push([file, readPreferences(io, file)]);
  }
  return reads;
}

/** Looks through every place; the first one that turns Vertex on and the first unreadable file are named. */
export async function findGlobalVertex(io: GlobalVertexIo): Promise<GlobalVertex> {
  const linux = platformOf(io) === 'linux';
  const service = linux ? [systemdEnvironment(io)] : [plistEnvironment(io), launchdEnvironment(io)];
  const settings = await readAllSettings(io, linux);
  const sources = [
    ...(turnsOn(io.env) ? ['the environment of this command'] : []),
    ...service.flatMap((one) => one.sources),
    ...settings.flatMap(([file, read]) => typeof read === 'object' && turnsOn(read.settings['env']) ? [file] : []),
  ];
  return {
    source: sources[0] ?? null,
    warnings: service.flatMap((one) => one.warnings),
    unreadable: settings.find(([, read]) => read === 'unreadable')?.[0] ?? null,
  };
}
