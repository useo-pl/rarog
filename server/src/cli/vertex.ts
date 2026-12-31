/**
 * `rarog vertex set <file>|check|off|status`: the owner's Claude Code settings file for Google Vertex
 * (`RAROG_VERTEX_SETTINGS`, `config.json`) and the proof that it works (`docs/server-config.md`, "`rarog vertex`: the
 * Google Vertex settings file"). Nobody has Vertex in Rarog until `set` passed.
 *
 * - `set` and `check` save only after a real answer from Vertex. First everything free: the file
 *   (`herdr/vertex-settings.ts`), no Vertex on for every session (`vertex-global.ts`), the data directory and, for
 *   `set`, a `config.json` it can rewrite. Then the question about the cost, which only a terminal can answer; there is
 *   no flag that skips it. Then the trial question (`vertex-trial.ts`), and the file checked again: another sum means
 *   that the trial proved something else.
 * - The writes run under the Rarog lock, taken only after the human and Google answered: the new check
 *   (`sessions/vertex-store.ts`), `config.json` (`config-rewrite.ts`, only for `set`), the check put in its place. A
 *   failure of any of them takes the earlier ones back, so a refusal leaves the disk as it was. A `config.json` that
 *   another program changed in between is left alone, and the refusal says so.
 * - `off` removes only the variable. The protection and the marks of recognized conversations stay.
 * - `status` prints the state on disk; it asks and writes nothing.
 *
 * None of them restarts the server. It reads the variable and whether the protection is on once, at start, and the
 * settings file with its check at every start of a session. No message quotes the settings file.
 */
import { statSync } from 'node:fs';
import path from 'node:path';
import { ConfigError, VERTEX_SETTINGS_ENV } from '../config-env.ts';
import { expandTilde } from '../config/roots.ts';
import { parseVertexSettingsFile } from '../config/vertex.ts';
import { checkVertexSettings } from '../herdr/vertex-settings.ts';
import type { VertexSettingsFile } from '../herdr/vertex-settings.ts';
import { settingsDataDir } from '../install/data-dir.ts';
import { REPAIR, rarogCli } from '../install/repair.ts';
import { startRefusalOf } from '../sessions/vertex-copy.ts';
import { vertexDir, vertexProtected, writeCheckedSettings } from '../sessions/vertex-store.ts';
import type { PendingCheck } from '../sessions/vertex-store.ts';
import { CONFIG_WRITES, NOTHING_CHANGED, readSetupConfig, replaceConfig } from './config-rewrite.ts';
import type { ConfigWrites, SetupConfig } from './config-rewrite.ts';
import { EXIT_OK, EXIT_REFUSED, Refusal, Usage, err, homeOf, isYes, out, platformOf } from './io.ts';
import type { CliIo } from './io.ts';
import { installedServiceDataDir } from './restart.ts';
import { withSecretsLock } from './secrets-file.ts';
import { usageFor } from './screen/prose.ts';
import { CONFIG_FILENAME, configFileText, rarogConfigDir, readRarogConfig } from './serve.ts';
import { errnoCode } from './setup-context.ts';
import { findGlobalVertex } from './vertex-global.ts';
import type { GlobalVertexIo } from './vertex-global.ts';
import { createVertexTrial } from './vertex-trial.ts';
import type { VertexTrial } from './vertex-trial.ts';

export const VERTEX_USAGE = `  rarog vertex set <file>
  rarog vertex check
  rarog vertex off
  rarog vertex status
      Claude Code sessions through Google Vertex, off until you turn it on. set takes a Claude Code settings
      file for Vertex in an EU region, checks it, asks Vertex one short paid question with it (only in a
      terminal, after a question to you) and, after an answer from Vertex, writes RAROG_VERTEX_SETTINGS in
      ~/.config/rarog/config.json; check does the same for the file that is set, after you changed it; off
      removes the setting and keeps the protection of Vertex conversations; status prints the state on disk
      and asks nothing. set and off count after a restart of the server.`;

export interface VertexDeps {
  /** The paid trial question; by default a real one. */
  readonly trial?: VertexTrial;
  readonly configWrites?: ConfigWrites;
}

const configFile = (io: CliIo): string => path.join(rarogConfigDir(io.env), CONFIG_FILENAME);

const restartLine = (): string => `The server reads this at start: restart it with ${REPAIR.restart}.`;

/** The file `config.json` names: `undefined` = none, an error = a value the server does not start with. */
function configuredFile(io: CliIo): string | undefined | ConfigError {
  try {
    return parseVertexSettingsFile(readRarogConfig(io.env)?.env[VERTEX_SETTINGS_ENV], homeOf(io.env));
  } catch (failure) {
    if (failure instanceof ConfigError) return failure;
    throw failure;
  }
}

/** {@link configuredFile} for a command that needs a valid value or none. */
function validConfiguredFile(io: CliIo): string | undefined {
  const file = configuredFile(io);
  if (!(file instanceof ConfigError)) return file;
  throw new Refusal(`${configFile(io)}: ${file.message} The server does not start with it. Name the file again with`
    + ` ${rarogCli('vertex set <file>')} or remove the setting with ${rarogCli('vertex off')}; ${NOTHING_CHANGED}.`);
}

/** `config.json` to rewrite, `null` when it names the file already; refused when the command cannot rewrite it. */
function configToChange(io: CliIo, file: string): SetupConfig | null {
  if (configuredFile(io) === file) return null;
  return readSetupConfig(configFile(io), io.env, `"${VERTEX_SETTINGS_ENV}": ${JSON.stringify(file)}`);
}

/** Data directory of the server: the installed service's, else the rule on this shell, which starts `rarog serve`. */
function dataDirOf(io: CliIo): string {
  const home = homeOf(io.env);
  const resolved = settingsDataDir({
    home, env: io.env, serviceDir: installedServiceDataDir(io, platformOf(io), home),
  });
  if (!resolved.ok) throw new Refusal(`${resolved.message} ${NOTHING_CHANGED}.`);
  return resolved.dir;
}

/** The data directory for a write; it is never created here, because then a refusal would leave it behind. */
function existingDataDir(io: CliIo): string {
  const dir = dataDirOf(io);
  let found: boolean;
  try {
    found = statSync(dir).isDirectory();
  } catch {
    found = false;
  }
  if (!found) {
    throw new Refusal(`the data directory ${dir} does not exist; start the server first, then run the command again;`
      + ` ${NOTHING_CHANGED}.`);
  }
  return dir;
}

async function goodSettings(file: string): Promise<VertexSettingsFile> {
  const checked = await checkVertexSettings(file);
  if (!checked.ok) throw new Refusal(`${file} ${checked.problem}; ${NOTHING_CHANGED}.`);
  return { file: checked.file, sha256: checked.sha256 };
}

async function refuseGlobalVertex(io: GlobalVertexIo): Promise<void> {
  const { source, warnings, unreadable } = await findGlobalVertex(io);
  for (const warning of warnings) err(io, `Warning: ${warning}`);
  if (source !== null) {
    throw new Refusal(`Claude Code already uses Google Vertex in every session (turned on in ${source}), so there is`
      + ` nothing to switch for one session; ${NOTHING_CHANGED}.`);
  }
  if (unreadable !== null) {
    throw new Refusal(`${unreadable} cannot be read, and it may turn Google Vertex on for every session of Claude Code;`
      + ` ${NOTHING_CHANGED}. Repair that file, then run the command again.`);
  }
}

/** The consent to the cost, the trial question and the second look at the file; returns the proved file. */
async function paidTrial(
  io: CliIo, file: string, before: VertexSettingsFile, trial: VertexTrial,
): Promise<VertexSettingsFile> {
  if (io.ask === undefined) {
    throw new Refusal(`the trial question is paid, so the command asks you first: run it in a terminal;`
      + ` ${NOTHING_CHANGED}.`);
  }
  out(io, `Rarog will ask Google Vertex one short question with ${file}. It is paid: a small charge on the Google Cloud`
    + ' bill of the project in that file.');
  if (!isYes(await io.ask('Ask the paid question? [y/N] '))) {
    throw new Refusal(`no question was asked; ${NOTHING_CHANGED}.`);
  }
  out(io, 'Asking Google Vertex; it may take a minute.');
  const answer = await trial(file);
  if (!answer.ok) throw new Refusal(`the trial question did not pass; ${NOTHING_CHANGED}. ${answer.problem}`);
  const after = await goodSettings(file);
  if (after.sha256 !== before.sha256) {
    throw new Refusal(`${file} changed during the trial question, so the answer proves nothing about it now;`
      + ` ${NOTHING_CHANGED}. Run the command again.`);
  }
  out(io, 'The answer came from Google Vertex.');
  return after;
}

/** Runs `undo`; when it fails too, the sentence about what stays. */
function leftBehind(undo: () => void, sentence: string): string[] {
  try {
    undo();
    return [];
  } catch {
    return [sentence];
  }
}

/** Puts the earlier content of `config.json` back; throws when the file is no longer the one this command wrote. */
function takeBack(io: CliIo, before: SetupConfig, written: string, writes: ConfigWrites): void {
  const { first } = readSetupConfig(configFile(io), io.env, `"${VERTEX_SETTINGS_ENV}": ""`);
  if (first.real !== before.first.real || first.link !== before.first.link
    || !first.bytes.equals(Buffer.from(written, 'utf8'))) {
    throw new Refusal(`${configFile(io)} changed meanwhile.`);
  }
  replaceConfig(first, before.parsed, writes, 'its earlier content');
}

/** Saves a passed trial, with `config.json` when `config` is given; a failure takes back what was written before it. */
function save(
  io: CliIo, dataDir: string, checked: VertexSettingsFile, writes: ConfigWrites,
  config: { readonly from: SetupConfig; readonly file: string } | null,
): void {
  const refusal = (failure: unknown, left: readonly string[] = []): Refusal => new Refusal([
    failure instanceof Refusal ? failure.message
      : `Cannot write in ${vertexDir(dataDir)} (${errnoCode(failure)})${left.length === 0 ? `; ${NOTHING_CHANGED}` : ''}.`,
    ...left,
  ].join(' '));
  let pending: PendingCheck;
  try {
    pending = writeCheckedSettings(dataDir, checked);
  } catch (failure) {
    throw refusal(failure);
  }
  let undo: (() => void) | null = null;
  try {
    if (config !== null) {
      const { first, parsed, env } = config.from;
      const next = { ...parsed, env: { ...env, [VERTEX_SETTINGS_ENV]: config.file } };
      replaceConfig(first, next, writes, 'the settings file');
      undo = () => { takeBack(io, config.from, configFileText(next), writes); };
    }
    pending.commit();
  } catch (failure) {
    throw refusal(failure, [
      ...(undo === null ? [] : leftBehind(undo,
        `${VERTEX_SETTINGS_ENV} in ${configFile(io)} could not be taken back; correct it by hand.`)),
      ...leftBehind(() => { pending.cancel(); }, `${vertexDir(dataDir)} could not be taken back.`),
    ]);
  }
}

async function set(io: GlobalVertexIo, given: string, deps: Required<VertexDeps>): Promise<number> {
  const file = path.resolve(io.cwd, expandTilde(given, homeOf(io.env)));
  const before = await goodSettings(file);
  await refuseGlobalVertex(io);
  const dataDir = existingDataDir(io);
  // Refuses before the paid question; the file is read again under the lock.
  configToChange(io, file);
  const checked = await paidTrial(io, file, before, deps.trial);
  withSecretsLock(io.env, 'cannot save the settings file now', () => {
    const from = configToChange(io, file);
    save(io, dataDir, checked, deps.configWrites, from === null ? null : { from, file });
  });
  out(io, `${VERTEX_SETTINGS_ENV} in ${configFile(io)}: ${file}.`);
  out(io, `The protection of Vertex conversations is on, and it stays on after ${rarogCli('vertex off')}.`);
  out(io, restartLine());
  return EXIT_OK;
}

async function check(io: GlobalVertexIo, deps: Required<VertexDeps>): Promise<number> {
  const file = validConfiguredFile(io);
  if (file === undefined) {
    throw new Refusal(`${VERTEX_SETTINGS_ENV} is not set in ${configFile(io)}; name the file with`
      + ` ${rarogCli('vertex set <file>')}; ${NOTHING_CHANGED}.`);
  }
  const before = await goodSettings(file);
  await refuseGlobalVertex(io);
  const dataDir = existingDataDir(io);
  const checked = await paidTrial(io, file, before, deps.trial);
  withSecretsLock(io.env, 'cannot save the check now', () => {
    if (configuredFile(io) !== file) {
      throw new Refusal(`${VERTEX_SETTINGS_ENV} in ${configFile(io)} changed during the trial question;`
        + ` ${NOTHING_CHANGED}. Run the command again.`);
    }
    save(io, dataDir, checked, deps.configWrites, null);
  });
  out(io, `Saved the check of ${file}.`);
  out(io, `A server that started with this file uses the check at once; any other needs ${REPAIR.restart}.`);
  return EXIT_OK;
}

function off(io: CliIo, writes: ConfigWrites): number {
  const file = configFile(io);
  if (readRarogConfig(io.env)?.env[VERTEX_SETTINGS_ENV] === undefined) {
    out(io, `${VERTEX_SETTINGS_ENV} is not set in ${file}; ${NOTHING_CHANGED}.`);
    return EXIT_OK;
  }
  withSecretsLock(io.env, 'cannot turn Vertex off now', () => {
    const { first, parsed, env } = readSetupConfig(file, io.env, `"${VERTEX_SETTINGS_ENV}": ""`);
    const { [VERTEX_SETTINGS_ENV]: _removed, ...rest } = env;
    replaceConfig(first, { ...parsed, env: rest }, writes, 'the change');
  });
  out(io, `Removed ${VERTEX_SETTINGS_ENV} from ${file}; your settings file is untouched.`);
  out(io, 'The protection stays: Rarog keeps the marks of the Vertex conversations it recognized and goes on'
    + ' recognizing them.');
  out(io, restartLine());
  return EXIT_OK;
}

async function status(io: CliIo): Promise<number> {
  const dataDir = dataDirOf(io);
  const file = validConfiguredFile(io);
  if (file === undefined) {
    out(io, `${VERTEX_SETTINGS_ENV}: not set in ${configFile(io)}; turn Vertex on with ${rarogCli('vertex set <file>')}`);
  } else {
    out(io, `${VERTEX_SETTINGS_ENV}: ${file}`);
    const now = await checkVertexSettings(file);
    // The rule of a start, so a file good here can start a session.
    const refusal = now.ok ? startRefusalOf(now, dataDir) : null;
    if (!now.ok) {
      out(io, `settings file: not usable, it ${now.problem}; repair it, then it needs ${rarogCli('vertex check')}`);
    } else if (refusal === null) {
      out(io, 'settings file: good, and the trial question passed with this content');
    } else if (refusal === 'path') {
      out(io, `settings file: good, but no session can start with it: the path of the data directory ${dataDir} is too`
        + ' long or has a character that cannot stand in the command line of a session, such as a space');
    } else {
      out(io, 'settings file: good, but the trial question did not pass with this file and this content: it needs'
        + ` ${rarogCli('vertex check')}`);
    }
  }
  out(io, `protection of Vertex conversations: ${vertexProtected(dataDir) ? 'on' : 'off'} (${vertexDir(dataDir)})`);
  out(io, `This is the configuration on disk, not the state of the running server. ${restartLine()}`);
  return EXIT_OK;
}

/** `rarog vertex …`; `argv` starts with `vertex`. A wrong call = {@link Usage}. */
export async function vertexCommand(
  argv: readonly string[], io: GlobalVertexIo, deps: VertexDeps = {},
): Promise<number> {
  const [, sub, ...rest] = argv;
  if (sub === '--help' || sub === '-h') {
    out(io, usageFor(io, `Usage:\n${VERTEX_USAGE}`));
    return EXIT_OK;
  }
  if (sub !== 'set' && sub !== 'check' && sub !== 'off' && sub !== 'status') {
    throw new Usage(`rarog vertex: ${sub === undefined ? 'missing' : 'unknown'} subcommand (set, check, off or status).`);
  }
  // Trimmed like the value in `config.json`, so both name the same file.
  const given = rest[0]?.trim() ?? '';
  if (sub === 'set' && (rest.length !== 1 || given === '')) {
    throw new Usage('rarog vertex set takes one argument: the path of the settings file.');
  }
  if (sub !== 'set' && rest.length > 0) throw new Usage(`rarog vertex ${sub} takes no arguments.`);
  const configWrites = deps.configWrites ?? CONFIG_WRITES;
  const trial: VertexTrial = deps.trial ?? ((file) => createVertexTrial({ env: io.env })(file));
  try {
    if (sub === 'status') return await status(io);
    if (sub === 'off') return off(io, configWrites);
    return sub === 'set' ? await set(io, given, { trial, configWrites }) : await check(io, { trial, configWrites });
  } catch (failure) {
    if (failure instanceof Refusal) {
      err(io, `rarog vertex ${sub}: ${failure.message}`);
      return EXIT_REFUSED;
    }
    throw failure;
  }
}
