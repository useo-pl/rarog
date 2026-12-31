/**
 * Whether Claude Code of a user already runs through Google Vertex everywhere (`server/src/cli/vertex-global.ts`):
 * each place that can turn it on, alone. `HOME` and the managed directories are in a temporary directory, and
 * `launchctl`, `plutil` and `busctl` are fakes at the start of `PATH`, so no test reads the settings of the machine.
 */
import { chmodSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { findGlobalVertex } from '../src/cli/vertex-global.ts';
import type { GlobalVertexIo } from '../src/cli/vertex-global.ts';
import { IS_MAC, macOnly } from './platform.ts';

const NOTHING = { source: null, warnings: [], unreadable: null };
/** Value of another variable next to the switch; it must not come out anywhere. */
const SECRET = 'top-secret-value';

let bin = '';
beforeAll(() => {
  bin = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-vertex-global-bin-')));
  const fake = (name: string, script: string): void => {
    const file = path.join(bin, name);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(file, `#!/bin/sh\n${script}\n`);
    chmodSync(file, 0o755);
  };
  // `domain`: the print of the launchd domain, by default one without variables; `domain-error`: a failure instead.
  fake('commands/launchctl', 'if [ -f "$FAKES/domain-error" ]; then cat "$FAKES/domain-error" >&2; exit 5; fi\n'
    + 'if [ -f "$FAKES/domain" ]; then cat "$FAKES/domain"; else printf \'\\tenvironment = {\\n\\t}\\n\'; fi');
  // `manager`: the answer about the environment of the systemd user manager, by default an empty list.
  fake('commands/busctl', 'if [ -f "$FAKES/manager" ]; then cat "$FAKES/manager"; '
    + 'else echo \'{"type":"as","data":[]}\'; fi');
  // The "plists" of the tests are JSON already; anything else is a plist that does not convert.
  fake('plutil/plutil', 'case "$(cat "$5")" in [{[]*) cat "$5" ;; *) cat "$5" >&2; exit 1 ;; esac');
});
afterAll(() => { rmSync(bin, { recursive: true, force: true }); });

let root = '';
beforeEach(() => { root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-vertex-global-'))); });
afterEach(() => { rmSync(root, { recursive: true, force: true }); });

function write(file: string, content: unknown): string {
  const full = path.join(root, file);
  mkdirSync(path.dirname(full), { recursive: true });
  writeFileSync(full, typeof content === 'string' ? content : JSON.stringify(content));
  return full;
}

/** A command whose home, managed directories and system commands are all in the directory of the test. */
function io(platform: 'darwin' | 'linux', env: Record<string, string> = {}): GlobalVertexIo {
  return {
    stdout: () => undefined, stderr: () => undefined, cwd: root, platform,
    env: {
      HOME: path.join(root, 'home'), PATH: `${bin}/plutil:${bin}/commands:/usr/bin:/bin`, FAKES: root, ...env,
    },
    managedDir: path.join(root, 'managed'), managedPrefsDir: path.join(root, 'prefs'), user: 'owner',
  };
}

describe.each(['darwin', 'linux'] as const)('global Vertex on %s', (platform) => {
  it('is off when no file and no variable turns it on', async () => {
    expect(await findGlobalVertex(io(platform))).toEqual(NOTHING);
  });

  it.each(['1', 'true', 'yes', 'on', 'TRUE', 'Yes', 'ON'])(
    'is on with %s in the environment of the command', async (value) => {
      const found = await findGlobalVertex(io(platform, { CLAUDE_CODE_USE_VERTEX: value }));
      expect(found).toEqual({ ...NOTHING, source: 'the environment of this command' });
    },
  );

  it.each(['', '0', 'false', 'no', 'off', '2'])('is off with "%s" in the environment of the command', async (value) => {
    expect(await findGlobalVertex(io(platform, { CLAUDE_CODE_USE_VERTEX: value }))).toEqual(NOTHING);
  });
});

const DOMAIN = `gui/${String(process.getuid?.())}`;
const domainPrint = (...lines: string[]): string =>
  `gui/501 = {\n\ttype = login\n\tenvironment = {\n${lines.map((line) => `\t\t${line}\n`).join('')}\t}\n}\n`;
const SERVICE_PLIST = 'home/Library/LaunchAgents/ai.rarog.server.plist';

describe('global Vertex in the environment of the service on macOS', () => {
  it('is on with the variable in the service plist', async () => {
    const file = write(SERVICE_PLIST, { EnvironmentVariables: { CLAUDE_CODE_USE_VERTEX: '1' } });
    expect(await findGlobalVertex(io('darwin'))).toEqual({ ...NOTHING, source: file });
  });

  it('is off with a service plist without the variable or with "0"', async () => {
    write(SERVICE_PLIST, { Label: 'ai.rarog.server' });
    expect(await findGlobalVertex(io('darwin'))).toEqual(NOTHING);
    write(SERVICE_PLIST, { EnvironmentVariables: { CLAUDE_CODE_USE_VERTEX: '0' } });
    expect(await findGlobalVertex(io('darwin'))).toEqual(NOTHING);
  });

  it('warns about a service plist that cannot be read', async () => {
    const file = write(SERVICE_PLIST, `broken ${SECRET}`);
    const found = await findGlobalVertex(io('darwin'));
    expect(found).toMatchObject({ source: null, unreadable: null });
    expect(found.warnings).toEqual([expect.stringContaining(file)]);
    expect(JSON.stringify(found)).not.toContain(SECRET);
  });

  it('is on with the variable in the launchd domain', async () => {
    write('domain', domainPrint(`OTHER => ${SECRET}`, 'CLAUDE_CODE_USE_VERTEX => true'));
    expect(await findGlobalVertex(io('darwin'))).toEqual({
      ...NOTHING, source: `the launchd domain ${DOMAIN} (launchctl setenv)`,
    });
  });

  it('is off with "0" in the launchd domain', async () => {
    write('domain', domainPrint('CLAUDE_CODE_USE_VERTEX => 0'));
    expect(await findGlobalVertex(io('darwin'))).toEqual(NOTHING);
  });

  it.each([
    ['another print format', `environment: ${SECRET}\n`],
    ['a line of another shape', domainPrint(`OTHER = ${SECRET}`)],
  ])('warns about %s of the launchd domain', async (_name, print) => {
    write('domain', print);
    const found = await findGlobalVertex(io('darwin'));
    expect(found).toMatchObject({ source: null, unreadable: null });
    expect(found.warnings).toEqual([expect.stringContaining(`the launchd domain ${DOMAIN}`)]);
    expect(JSON.stringify(found)).not.toContain(SECRET);
  });

  it('warns when launchctl fails or is missing', async () => {
    write('domain-error', SECRET);
    const failed = await findGlobalVertex(io('darwin'));
    expect(failed).toMatchObject({ source: null, unreadable: null });
    expect(failed.warnings).toEqual([expect.stringContaining('exit status 5')]);
    expect(JSON.stringify(failed)).not.toContain(SECRET);
    const missing = await findGlobalVertex(io('darwin', { PATH: path.join(root, 'empty') }));
    expect(missing.warnings).toEqual([expect.stringContaining('ENOENT')]);
  });
});

describe('global Vertex in the environment of the systemd user manager', () => {
  const manager = (...data: string[]): string => write('manager', { type: 'as', data });

  it('is on with the variable', async () => {
    manager(`OTHER=${SECRET}`, 'CLAUDE_CODE_USE_VERTEX=yes');
    expect(await findGlobalVertex(io('linux'))).toEqual({
      ...NOTHING, source: 'the environment of the systemd user manager',
    });
  });

  it('is off with "0"', async () => {
    manager('CLAUDE_CODE_USE_VERTEX=0');
    expect(await findGlobalVertex(io('linux'))).toEqual(NOTHING);
  });

  it('warns when the manager gives no list', async () => {
    write('manager', `{"type":"s","data":"${SECRET}"}`);
    const found = await findGlobalVertex(io('linux'));
    expect(found).toMatchObject({ source: null, unreadable: null });
    expect(found.warnings).toEqual([expect.stringContaining('the systemd user manager')]);
    expect(JSON.stringify(found)).not.toContain(SECRET);
  });
});

const CLAUDE_FILES = ['home/.claude/settings.json', 'home/.claude/remote-settings.json'];
const MANAGED_FILES = ['managed/managed-settings.json', 'managed/managed-settings.d/20-vertex.json'];
const MDM_FILES = ['prefs/com.anthropic.claudecode.plist', 'prefs/owner/com.anthropic.claudecode.plist'];
const SETTINGS_FILES = [
  ...[...CLAUDE_FILES, ...MANAGED_FILES].flatMap((file) => [['darwin', file], ['linux', file]] as const),
  ...MDM_FILES.map((file) => ['darwin', file] as const),
];

describe.each(SETTINGS_FILES)('global Vertex on %s in %s', (platform, name) => {
  it.each(['1', true])('is on with %j in "env"', async (value) => {
    const file = write(name, { env: { OTHER: SECRET, CLAUDE_CODE_USE_VERTEX: value } });
    expect(await findGlobalVertex(io(platform))).toEqual({ ...NOTHING, source: file });
  });

  it.each([
    { env: { CLAUDE_CODE_USE_VERTEX: '0' } }, { env: { CLAUDE_CODE_USE_VERTEX: { toString: 1 } } }, { env: null },
    { CLAUDE_CODE_USE_VERTEX: '1' },
  ])(
    'is off with %j', async (settings) => {
      write(name, settings);
      expect(await findGlobalVertex(io(platform))).toEqual(NOTHING);
    },
  );

  it.each([`{"env":{"OTHER":"${SECRET}",}}`, `["${SECRET}"]`, ''])(
    'names the file as unreadable with the content %j', async (text) => {
      const file = write(name, text);
      expect(await findGlobalVertex(io(platform))).toEqual({ ...NOTHING, unreadable: file });
    },
  );

  it('names the file as unreadable when it is a directory', async () => {
    mkdirSync(path.join(root, name), { recursive: true });
    expect(await findGlobalVertex(io(platform))).toEqual({ ...NOTHING, unreadable: path.join(root, name) });
  });
});

describe('global Vertex with CLAUDE_CONFIG_DIR', () => {
  it.each(['settings.json', 'remote-settings.json'])('is on with the variable in its %s', async (name) => {
    const file = write(`other/${name}`, { env: { CLAUDE_CODE_USE_VERTEX: '1' } });
    expect(await findGlobalVertex(io('darwin'))).toEqual(NOTHING);
    const configured = io('darwin', { CLAUDE_CONFIG_DIR: path.join(root, 'other') });
    expect(await findGlobalVertex(configured)).toEqual({ ...NOTHING, source: file });
  });

  it('is still on with the variable in the home directory, which sessions of the service use', async () => {
    write('other/settings.json', {});
    const file = write('home/.claude/settings.json', { env: { CLAUDE_CODE_USE_VERTEX: '1' } });
    const configured = io('darwin', { CLAUDE_CONFIG_DIR: path.join(root, 'other') });
    expect(await findGlobalVertex(configured)).toEqual({ ...NOTHING, source: file });
  });
});

describe('managed settings of others', () => {
  it('does not count hidden and non-JSON files of the drop-in directory', async () => {
    write('managed/managed-settings.d/.draft.json', { env: { CLAUDE_CODE_USE_VERTEX: '1' } });
    write('managed/managed-settings.d/notes.txt', 'CLAUDE_CODE_USE_VERTEX=1');
    expect(await findGlobalVertex(io('darwin'))).toEqual(NOTHING);
  });

  it('does not count the MDM preferences of another user, nor any on Linux', async () => {
    write('prefs/someone/com.anthropic.claudecode.plist', { env: { CLAUDE_CODE_USE_VERTEX: '1' } });
    expect(await findGlobalVertex(io('darwin'))).toEqual(NOTHING);
    write('prefs/com.anthropic.claudecode.plist', { env: { CLAUDE_CODE_USE_VERTEX: '1' } });
    expect(await findGlobalVertex(io('linux'))).toEqual(NOTHING);
  });

  it('names both the place that is on and the file that cannot be read', async () => {
    const broken = write('home/.claude/settings.json', '{');
    const file = write('managed/managed-settings.json', { env: { CLAUDE_CODE_USE_VERTEX: '1' } });
    expect(await findGlobalVertex(io('darwin'))).toEqual({ source: file, warnings: [], unreadable: broken });
  });
});

describe.skipIf(!IS_MAC)(macOnly('global Vertex in plists', 'read by the plutil of the system'), () => {
  const plist = (key: string): string => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>${key}</key><dict>
<key>CLAUDE_CODE_USE_VERTEX</key><string>1</string>
</dict></dict></plist>
`;
  const system = (): GlobalVertexIo => io('darwin', { PATH: `${bin}/commands:/usr/bin:/bin` });

  it.each([[SERVICE_PLIST, 'EnvironmentVariables'], ...MDM_FILES.map((file) => [file, 'env'] as const)] as const)(
    'is on with the variable in %s', async (name, key) => {
      const file = write(name, plist(key));
      expect(await findGlobalVertex(system())).toEqual({ ...NOTHING, source: file });
    },
  );

  it('names a broken MDM plist as unreadable', async () => {
    const file = write('prefs/com.anthropic.claudecode.plist', `<plist>${SECRET}`);
    expect(await findGlobalVertex(system())).toEqual({ ...NOTHING, unreadable: file });
  });
});
