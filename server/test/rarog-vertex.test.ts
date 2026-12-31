/**
 * `rarog vertex set|check|off|status` (`server/src/cli/vertex.ts`). Every test runs in a temporary `HOME` with a fake
 * `launchctl` and managed directories of its own, and the trial question is a function of the test: no test reads the
 * settings of the machine, starts Claude Code or asks Google anything.
 */
import {
  chmodSync, existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, readlinkSync, realpathSync, renameSync,
  rmSync, symlinkSync, writeFileSync,
} from 'node:fs';
import path from 'node:path';
import { afterAll, afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { CONFIG_WRITES } from '../src/cli/config-rewrite.ts';
import type { ConfigWrites } from '../src/cli/config-rewrite.ts';
import { EXIT_USAGE } from '../src/cli/io.ts';
import { USAGE, main } from '../src/cli/main.ts';
import { configFileText, readRarogConfig } from '../src/cli/serve.ts';
import { VERTEX_USAGE, vertexCommand } from '../src/cli/vertex.ts';
import type { GlobalVertexIo } from '../src/cli/vertex-global.ts';
import type { VertexTrialResult } from '../src/cli/vertex-trial.ts';
import { REPAIR } from '../src/install/repair.ts';
import { VertexMarkers, readCheckedSettings, vertexProtected } from '../src/sessions/vertex-store.ts';
import { vertexAnswer } from './helpers/vertex-lines.ts';
import { CONVERSATION, prepareVertexRoot, startVertexServer, writeConversation } from './helpers/vertex-server.ts';
import { vertexSettings } from './helpers/vertex-settings-file.ts';
import { realRarogDirsCreated, tempHome } from './rarog-home.ts';
import type { TempHome } from './rarog-home.ts';

let t: TempHome;
let home = '';
let bin = '';
beforeEach(() => {
  t = tempHome('rarog-vertex-command-');
  home = realpathSync(t.home);
  bin = path.join(home, 'bin');
  mkdirSync(bin);
  // A launchd domain without variables; with the file `launchctl-fails` in the home directory it cannot be read.
  const launchctl = path.join(bin, 'launchctl');
  writeFileSync(launchctl, '#!/bin/sh\n[ -f "$HOME/launchctl-fails" ] && exit 5\nprintf \'\\tenvironment = {\\n\\t}\\n\'\n');
  chmodSync(launchctl, 0o755);
  mkdirSync(dataDir(), { recursive: true });
  writeConfig(BASE);
  writeSettings();
});
afterEach(() => { t.cleanup(); });
afterAll(() => { expect(realRarogDirsCreated()).toEqual([]); });

const dataDir = (): string => path.join(home, 'xdg', 'rarog');
const configFile = (): string => path.join(home, '.config', 'rarog', 'config.json');
const lockFile = (): string => path.join(home, '.config', 'rarog', 'lock');
const settingsFile = (): string => path.join(home, 'vertex.json');

const BASE = { version: 1, env: { RAROG_ORIGINS: 'http://localhost:8930', RAROG_COMPANION: '1' } };
/** `BASE` with the settings file named. */
const named = (file = settingsFile()): object => ({ ...BASE, env: { ...BASE.env, RAROG_VERTEX_SETTINGS: file } });

function writeConfig(value: object, text = configFileText(value)): void {
  mkdirSync(path.dirname(configFile()), { recursive: true, mode: 0o700 });
  writeFileSync(configFile(), text);
}
const configText = (): string => readFileSync(configFile(), 'utf8');

function writeSettings(change: Parameters<typeof vertexSettings>[0] = {}, file = settingsFile()): void {
  writeFileSync(file, JSON.stringify(vertexSettings(change)), { mode: 0o600 });
}

/** Everything in the home directory: names, kinds, modes and contents. */
function disk(): Record<string, string> {
  const seen: Record<string, string> = {};
  for (const name of readdirSync(home, { recursive: true, encoding: 'utf8' }).sort()) {
    const file = path.join(home, name);
    const info = lstatSync(file);
    const kind = info.isSymbolicLink() ? `link to ${readlinkSync(file)}`
      : info.isDirectory() ? 'directory' : readFileSync(file, 'utf8');
    seen[name] = `${(info.mode & 0o777).toString(8)} ${kind}`;
  }
  return seen;
}

interface Run {
  readonly code: number;
  readonly stdout: string;
  readonly stderr: string;
  /** Questions to the human. */
  readonly asked: string[];
  /** Settings files the paid trial question was asked with. */
  readonly trials: string[];
}

interface RunOptions {
  /** Answer in the terminal, by default "y"; `no-terminal` = a call without one. */
  readonly answer?: string | null | 'no-terminal';
  readonly whileAsking?: () => void;
  /** Result of the trial question, by default an answer from Vertex. */
  readonly trial?: VertexTrialResult;
  readonly whileTrying?: () => void;
  readonly configWrites?: ConfigWrites;
  readonly env?: Record<string, string>;
  readonly cwd?: string;
}

async function run(argv: readonly string[], opts: RunOptions = {}): Promise<Run> {
  let stdout = '';
  let stderr = '';
  const asked: string[] = [];
  const trials: string[] = [];
  const { answer = 'y' } = opts;
  const io: GlobalVertexIo = {
    stdout: (text) => { stdout += text; },
    stderr: (text) => { stderr += text; },
    env: { HOME: home, PATH: `${bin}:/usr/bin:/bin`, XDG_DATA_HOME: path.join(home, 'xdg'), ...opts.env },
    cwd: opts.cwd ?? home, platform: 'darwin',
    managedDir: path.join(home, 'managed'), managedPrefsDir: path.join(home, 'prefs'), user: 'owner',
    ...(answer === 'no-terminal' ? {} : {
      ask: (prompt: string) => {
        asked.push(prompt);
        opts.whileAsking?.();
        return Promise.resolve(answer);
      },
    }),
  };
  const code = await vertexCommand(['vertex', ...argv], io, {
    trial: (file) => {
      trials.push(file);
      opts.whileTrying?.();
      return Promise.resolve(opts.trial ?? { ok: true });
    },
    ...(opts.configWrites === undefined ? {} : { configWrites: opts.configWrites }),
  });
  return { code, stdout, stderr, asked, trials };
}

const set = (opts?: RunOptions, file = settingsFile()): Promise<Run> => run(['set', file], opts);

describe('rarog vertex: usage', () => {
  it('the general help lists the command; its own help prints the same usage', async () => {
    expect(USAGE).toContain(VERTEX_USAGE);
    let stdout = '';
    const io = { stdout: (text: string) => { stdout += text; }, stderr: () => undefined, env: { HOME: home }, cwd: home };
    expect(await main(['vertex', '--help'], io)).toBe(0);
    expect(stdout).toContain(VERTEX_USAGE);
  });

  it.each([
    [[]], [['on']], [['set']], [['set', '']], [['set', 'a.json', 'b.json']], [['set', '--yes', 'a.json']],
    [['check', 'a.json']], [['off', 'now']], [['status', 'now']],
  ])('a wrong call (%j) is a usage error and asks nothing', async (argv) => {
    let stderr = '';
    const io = { stdout: () => undefined, stderr: (text: string) => { stderr += text; }, env: { HOME: home }, cwd: home };
    const before = disk();
    expect(await main(['vertex', ...argv], io)).toBe(EXIT_USAGE);
    expect(stderr).toContain('rarog vertex');
    expect(disk()).toEqual(before);
  });
});

describe('rarog vertex set', () => {
  it('after an answer from Vertex saves the variable, the sum and the protection', async () => {
    const result = await set();
    expect(result.stderr).toBe('');
    expect(result.code).toBe(0);
    expect(result.asked).toHaveLength(1);
    expect(result.trials).toEqual([settingsFile()]);
    expect(configText()).toBe(configFileText(named()));
    expect(readCheckedSettings(dataDir())?.file).toBe(settingsFile());
    expect(vertexProtected(dataDir())).toBe(true);
    expect(result.stdout).toContain(REPAIR.restart);
    expect(existsSync(lockFile())).toBe(false);
  });

  it('says before the question that it is paid on the Google Cloud bill', async () => {
    const result = await set({ answer: 'n' });
    expect(result.stdout + result.asked.join('')).toMatch(/paid[^]*Google Cloud/u);
  });

  it('saves the absolute path the owner gave, not the target of a link', async () => {
    symlinkSync(settingsFile(), path.join(home, 'link.json'));
    mkdirSync(path.join(home, 'work'));
    for (const [given, cwd] of [['~/link.json', home], ['../link.json', path.join(home, 'work')]] as const) {
      writeConfig(BASE);
      expect((await run(['set', given], { cwd })).stderr).toBe('');
      expect(configText()).toBe(configFileText(named(path.join(home, 'link.json'))));
    }
    expect(readCheckedSettings(dataDir())?.file).toBe(settingsFile());
  });

  it('holds no Rarog lock while the human thinks and while Google answers', async () => {
    const held: boolean[] = [];
    const look = (): void => { held.push(existsSync(lockFile())); };
    expect((await set({ whileAsking: look, whileTrying: look })).code).toBe(0);
    expect(held).toEqual([false, false]);
  });

  it('a second file replaces the first one, and a file that is named already leaves `config.json` alone', async () => {
    await set();
    const other = path.join(home, 'other.json');
    writeSettings({ env: { CLOUD_ML_REGION: 'europe-west1' } }, other);
    expect((await set({}, other)).code).toBe(0);
    expect(configText()).toBe(configFileText(named(other)));
    expect(readCheckedSettings(dataDir())?.file).toBe(other);
    const { ino } = lstatSync(configFile());
    expect((await set({}, other)).code).toBe(0);
    expect(lstatSync(configFile()).ino).toBe(ino);
  });

  it('what could not be checked in the service is a warning, not a refusal', async () => {
    writeFileSync(path.join(home, 'launchctl-fails'), '');
    const result = await set();
    expect(result.code).toBe(0);
    expect(result.stderr).toContain('was not checked in the launchd domain');
  });
});

/** Settings of Claude Code that turn Vertex on for every session, or a file that cannot be read. */
const claudeSettings = (text: string): void => {
  mkdirSync(path.join(home, '.claude'));
  writeFileSync(path.join(home, '.claude', 'settings.json'), text);
};
const EVERYWHERE = JSON.stringify({ env: { CLAUDE_CODE_USE_VERTEX: '1' } });

describe('rarog vertex set: refusals before the paid question change nothing', () => {
  it.each<[string, () => void, string]>([
    ['a settings file outside the EU', () => { writeSettings({ env: { CLOUD_ML_REGION: 'us-east5' } }); },
      'CLOUD_ML_REGION'],
    ['no settings file', () => { rmSync(settingsFile()); }, 'cannot be read'],
    ['Vertex on for every session', () => { claudeSettings(EVERYWHERE); }, '.claude/settings.json'],
    ['unreadable settings of Claude Code', () => { claudeSettings('{'); }, '.claude/settings.json'],
    ['no `config.json`', () => { rmSync(configFile()); }, 'does not exist'],
    ['a `config.json` in another layout', () => { writeConfig(BASE, JSON.stringify(BASE)); }, 'by hand'],
    ['no data directory', () => { rmSync(dataDir(), { recursive: true }); }, 'data directory'],
  ])('%s', async (_name, prepare, reason) => {
    prepare();
    const before = disk();
    const result = await set();
    expect(result.code).toBe(1);
    expect(result.stderr).toContain(reason);
    expect(result.stderr).toContain('nothing changed');
    expect([result.asked, result.trials]).toEqual([[], []]);
    expect(disk()).toEqual(before);
  });

  it.each([['n', 'n'], ['Enter', ''], ['Ctrl-D', null]])('the answer %s', async (_name, answer) => {
    const before = disk();
    const result = await set({ answer });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain('nothing changed');
    expect(result.asked).toHaveLength(1);
    expect(result.trials).toEqual([]);
    expect(disk()).toEqual(before);
  });

  it('no terminal', async () => {
    const before = disk();
    const result = await set({ answer: 'no-terminal' });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain('terminal');
    expect(result.trials).toEqual([]);
    expect(disk()).toEqual(before);
  });
});

describe('rarog vertex set: refusals after the paid question change nothing', () => {
  it('a trial that failed, with its reason', async () => {
    const before = disk();
    const result = await set({ trial: { ok: false, problem: 'Google refused the login.' } });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain('Google refused the login.');
    expect(disk()).toEqual(before);
  });

  it.each<[string, () => void]>([
    ['still good', () => { writeSettings({ env: { CLOUD_ML_REGION: 'europe-west1' } }); }],
    ['no longer good', () => { writeSettings({ env: { CLOUD_ML_REGION: 'us-east5' } }); }],
  ])('a settings file changed during the trial, %s', async (_name, whileTrying) => {
    const before = disk();
    const result = await set({ whileTrying });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain('changed');
    expect({ ...disk(), 'vertex.json': '' }).toEqual({ ...before, 'vertex.json': '' });
  });

  it('the Rarog lock held by another process', async () => {
    const hold = (): void => { writeFileSync(lockFile(), `${String(process.ppid)}\n`, { mode: 0o600 }); };
    const before = disk();
    const result = await set({ whileTrying: hold });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain(`PID ${String(process.ppid)}`);
    rmSync(lockFile());
    expect(disk()).toEqual(before);
  });

  const failingRename = (code: string): ConfigWrites => ({
    ...CONFIG_WRITES, rename: () => { throw Object.assign(new Error(code), { code }); },
  });
  /** Writes `config.json` and then loses the prepared check, so putting that one in its place fails. */
  const losingTheCheck = (then: ConfigWrites['rename'] = CONFIG_WRITES.rename): ConfigWrites => {
    let first = true;
    return {
      ...CONFIG_WRITES,
      rename: (from, to) => {
        if (!first) {
          then(from, to);
          return;
        }
        first = false;
        CONFIG_WRITES.rename(from, to);
        for (const name of readdirSync(path.join(dataDir(), 'vertex'))) {
          if (name.endsWith('.tmp')) rmSync(path.join(dataDir(), 'vertex', name));
        }
      },
    };
  };

  it('a failed write of the check (step 1)', async () => {
    chmodSync(dataDir(), 0o500);
    const before = disk();
    const result = await set();
    const after = disk();
    chmodSync(dataDir(), 0o700);
    expect(result.code).toBe(1);
    expect(result.stderr).toContain('EACCES');
    expect(after).toEqual(before);
  });

  it('a failed write of `config.json` (step 2)', async () => {
    const before = disk();
    const result = await set({ configWrites: failingRename('EBUSY') });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain('EBUSY');
    expect(disk()).toEqual(before);
  });

  it.each<[string, object]>([
    ['without the variable', BASE], ['with another file', named('/srv/other.json')], ['without `env`', { version: 1 }],
  ])('a check that cannot be put in its place (step 3), over a `config.json` %s', async (_name, config) => {
    writeConfig(config);
    const before = disk();
    const result = await set({ configWrites: losingTheCheck() });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain('ENOENT');
    expect(disk()).toEqual(before);
  });

  it('after an earlier `set` keeps the earlier check and the protection', async () => {
    await set();
    const before = disk();
    const other = path.join(home, 'other.json');
    writeSettings({ env: { CLOUD_ML_REGION: 'europe-west1' } }, other);
    for (const configWrites of [failingRename('EBUSY'), losingTheCheck()]) {
      expect((await set({ configWrites }, other)).code).toBe(1);
      const { 'other.json': _other, ...after } = disk();
      expect(after).toEqual(before);
    }
  });

  it('a `config.json` that cannot be put back is named, so the owner can remove the variable', async () => {
    const result = await set({ configWrites: losingTheCheck(failingRename('EBUSY').rename) });
    expect(result.code).toBe(1);
    expect(result.stderr).toMatch(/RAROG_VERTEX_SETTINGS[^]*could not be taken back/u);
    expect(result.stderr).not.toContain('nothing changed');
  });

  /** Loses the prepared check, and `change` happens before the command takes `config.json` back. */
  const changedMeanwhile = (change: () => void): ConfigWrites => {
    const { create, rename } = losingTheCheck();
    let first = true;
    return {
      create,
      rename: (from, to) => {
        rename(from, to);
        if (first) change();
        first = false;
      },
    };
  };

  it('a change another program made to `config.json` meanwhile stays, and the owner reads what was not taken back',
    async () => {
      const theirs = { ...BASE, env: { ...BASE.env, RAROG_COMPANION: '0', RAROG_VERTEX_SETTINGS: settingsFile() } };
      const result = await set({ configWrites: changedMeanwhile(() => { writeConfig(theirs); }) });
      expect(result.code).toBe(1);
      expect(configText()).toBe(configFileText(theirs));
      expect(result.stderr).toMatch(/RAROG_VERTEX_SETTINGS[^]*could not be taken back/u);
      expect(result.stderr).not.toContain('nothing changed');
      expect(vertexProtected(dataDir())).toBe(false);
    });

  it('a `config.json` that links to another file meanwhile is left alone, also with the same content', async () => {
    const [ours, theirs] = [path.join(home, 'ours.json'), path.join(home, 'theirs.json')];
    writeFileSync(ours, configText());
    rmSync(configFile());
    symlinkSync(ours, configFile());
    const result = await set({
      configWrites: changedMeanwhile(() => {
        writeFileSync(theirs, configText());
        rmSync(configFile());
        symlinkSync(theirs, configFile());
      }),
    });
    expect(result.code).toBe(1);
    expect(readFileSync(theirs, 'utf8')).toBe(configFileText(named()));
    expect(result.stderr).toMatch(/RAROG_VERTEX_SETTINGS[^]*could not be taken back/u);
  });
});

describe('rarog vertex check', () => {
  it('repairs the sum after the file changed, and `status` says so before and after', async () => {
    await set();
    expect((await run(['status'])).stdout).toContain('passed with this content');
    writeSettings({ env: { CLOUD_ML_REGION: 'europe-west1' } });
    expect((await run(['status'])).stdout).toMatch(/needs [^\n]*vertex check/u);
    const config = configText();
    const result = await run(['check']);
    expect(result.stderr).toBe('');
    expect(result.code).toBe(0);
    expect(result.asked).toHaveLength(1);
    expect(result.trials).toEqual([settingsFile()]);
    expect(result.stdout).toContain(REPAIR.restart);
    expect(configText()).toBe(config);
    const after = (await run(['status'])).stdout;
    expect(after).toContain('passed with this content');
    expect(after).not.toContain('vertex check');
  });

  it('turns the protection on for a variable the owner wrote by hand, in any layout and with `~`', async () => {
    writeConfig({}, JSON.stringify(named('~/vertex.json')));
    const result = await run(['check']);
    expect(result.stderr).toBe('');
    expect(result.code).toBe(0);
    expect(vertexProtected(dataDir())).toBe(true);
    expect(configText()).toBe(JSON.stringify(named('~/vertex.json')));
  });

  it.each<[string, () => void, string]>([
    ['no file set', () => { writeConfig(BASE); }, 'is not set'],
    ['a path the server does not start with', () => { writeConfig(named('vertex.json')); }, 'absolute path'],
    ['a file that is no longer good', () => { writeSettings({ permissions: { deny: [] } }); }, 'WebSearch'],
    ['Vertex on for every session', () => { claudeSettings(EVERYWHERE); }, '.claude/settings.json'],
    ['no data directory', () => { rmSync(dataDir(), { recursive: true }); }, 'data directory'],
  ])('%s: refused before the paid question, nothing changes', async (_name, prepare, reason) => {
    writeConfig(named());
    prepare();
    const before = disk();
    const result = await run(['check']);
    expect(result.code).toBe(1);
    expect(result.stderr).toContain(reason);
    expect(result.stderr).toContain('nothing changed');
    expect([result.asked, result.trials]).toEqual([[], []]);
    expect(disk()).toEqual(before);
  });

  it.each<[string, RunOptions]>([
    ['the answer "n"', { answer: 'n' }], ['no terminal', { answer: 'no-terminal' }],
    ['a trial that failed', { trial: { ok: false, problem: 'Google refused the login.' } }],
  ])('%s keeps the old sum', async (_name, opts) => {
    await set();
    writeSettings({ env: { CLOUD_ML_REGION: 'europe-west1' } });
    const before = disk();
    expect((await run(['check'], opts)).code).toBe(1);
    expect(disk()).toEqual(before);
  });

  it('a variable that changed during the trial is refused, and the other change stays', async () => {
    writeConfig(named());
    const result = await run(['check'], { whileTrying: () => { writeConfig(named('/srv/other.json')); } });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain('changed during the trial');
    expect(configText()).toBe(configFileText(named('/srv/other.json')));
    expect(vertexProtected(dataDir())).toBe(false);
  });
});

describe('rarog vertex off', () => {
  it('removes only the variable; the marks, the check and the protection stay', async () => {
    await set();
    new VertexMarkers(dataDir()).mark(CONVERSATION);
    const { '.config/rarog/config.json': _config, ...before } = disk();
    const result = await run(['off'], { answer: 'no-terminal' });
    expect(result.stderr).toBe('');
    expect(result.code).toBe(0);
    expect(configText()).toBe(configFileText(BASE));
    const { '.config/rarog/config.json': _changed, ...after } = disk();
    expect(after).toEqual(before);
    expect(result.stdout).toMatch(/protection stays/u);
    expect(result.stdout).toContain(REPAIR.restart);
    expect(result.trials).toEqual([]);
  });

  it('a server started afterwards still recognizes a Vertex conversation', async () => {
    await set();
    await run(['off']);
    prepareVertexRoot(home);
    writeConversation(home, vertexAnswer());
    const server = await startVertexServer({
      root: home, dataDir: dataDir(), argv: ['claude', '--resume', CONVERSATION],
      vertexSettingsFile: readRarogConfig({ HOME: home })?.env.RAROG_VERTEX_SETTINGS,
    });
    try {
      await vi.waitFor(() => { expect(server.manager.vertexOf(server.id)?.vertex).toBe(true); }, { timeout: 5_000 });
    } finally {
      await server.stop();
    }
    expect(new VertexMarkers(dataDir()).has(CONVERSATION)).toBe(true);
  });

  it('removes a value the server does not start with', async () => {
    writeConfig(named('vertex.json'));
    expect((await run(['off'])).code).toBe(0);
    expect(configText()).toBe(configFileText(BASE));
  });

  it('without the variable changes nothing', async () => {
    const before = disk();
    const result = await run(['off']);
    expect(result.code).toBe(0);
    expect(result.stdout).toContain('nothing changed');
    expect(disk()).toEqual(before);
  });

  it('a failed write is a refusal and changes nothing', async () => {
    await set();
    const before = disk();
    const rename = (): void => { throw Object.assign(new Error('busy'), { code: 'EBUSY' }); };
    const result = await run(['off'], { configWrites: { ...CONFIG_WRITES, rename } });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain('EBUSY');
    expect(disk()).toEqual(before);
  });
});

describe('rarog vertex status', () => {
  it.each<[string, () => void, readonly string[]]>([
    ['nothing set', () => undefined, ['not set', 'vertex set', 'conversations: off']],
    ['a file set by hand, never tried', () => { writeConfig(named()); }, [settingsFile(), 'vertex check', 'conversations: off']],
    ['a file that is not good', () => { writeConfig(named()); writeSettings({ env: { CLOUD_ML_REGION: 'us-east5' } }); },
      ['not usable', 'CLOUD_ML_REGION', 'vertex check']],
    ['no data directory', () => { rmSync(dataDir(), { recursive: true }); }, ['not set', 'conversations: off']],
  ])('%s: says so, asks and writes nothing', async (_name, prepare, texts) => {
    prepare();
    const before = disk();
    const result = await run(['status']);
    expect(result.stderr).toBe('');
    expect(result.code).toBe(0);
    for (const text of [...texts, 'configuration on disk', REPAIR.restart]) expect(result.stdout).toContain(text);
    expect([result.asked, result.trials]).toEqual([[], []]);
    expect(disk()).toEqual(before);
  });

  it('asks for a new check when another file with the same content is set, as a start would', async () => {
    await set();
    const moved = path.join(path.dirname(settingsFile()), 'moved.json');
    renameSync(settingsFile(), moved);
    writeConfig(named(moved));
    const { stdout } = await run(['status']);
    expect(stdout).toMatch(/needs [^\n]*vertex check/u);
    expect(stdout).not.toContain('passed with this content');
  });

  it('after `off` says that no file is set and the protection is on', async () => {
    await set();
    await run(['off']);
    const { stdout } = await run(['status']);
    expect(stdout).toContain('not set');
    expect(stdout).toContain('conversations: on');
  });
});
