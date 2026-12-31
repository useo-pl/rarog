/**
 * The start of a Claude Code process on Google Vertex (`server/src/sessions/vertex-copy.ts`): which settings file it
 * may take, the server's own copy it gets, and the copies that go. Files are synthetic and live in a temporary
 * directory; the trial question is only its result in the data directory, nothing asks Vertex.
 */
import { createHash } from 'node:crypto';
import {
  chmodSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, renameSync,
  rmSync, symlinkSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { vertexConfig } from '../src/bootstrap/vertex.ts';
import { buildClaudeArgs } from '../src/herdr/argv.ts';
import type { HerdrLaunchRequest } from '../src/herdr/types.ts';
import { pluginDirInArgv } from '../src/sessions/plugin-recovery.ts';
import { vertexProcessFact } from '../src/sessions/vertex.ts';
import { sessionHookVerdict } from '../src/herdr/dialogs/layer1/hook-list/hook-list.ts';
import { createVertexReady, prepareVertexStart, pruneVertexCopies } from '../src/sessions/vertex-copy.ts';
import type { VertexStart } from '../src/sessions/vertex-copy.ts';
import { writeCheckedSettings } from '../src/sessions/vertex-store.ts';
import { CLAUDE, PROCESS_START, fake, input, ioOf, put, rarogLayer } from './helpers/hook-list-io.ts';
import { vertexSettings } from './helpers/vertex-settings-file.ts';

let root = '';
let dataDir = '';
let settingsFile = '';
/** Time the preparation of a start waited, all calls together. */
let waited = 0;

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-vertex-copy-')));
  dataDir = path.join(root, 'data');
  mkdirSync(dataDir, { mode: 0o700 });
  settingsFile = path.join(root, 'vertex.json');
  waited = 0;
});
afterEach(() => { rmSync(root, { recursive: true, force: true }); });

const sum = (text: string): string => createHash('sha256').update(text).digest('hex');
const goodText = (model = 'claude-opus-5-5'): string =>
  `${JSON.stringify(vertexSettings({ env: { ANTHROPIC_MODEL: model } }), null, 2)}\n`;

/** Writes the owner's settings file; the mode is the one of a file only its owner writes. */
function writeSource(text: string): void {
  writeFileSync(settingsFile, text, { mode: 0o600 });
}

/** What `rarog vertex check` leaves after an answer from Vertex. */
function passTrial(text: string, file = settingsFile): void {
  writeCheckedSettings(dataDir, { file, sha256: sum(text) }).commit();
}

/** The owner's file with `text`, and a passed trial question with it. */
function checkedSource(text = goodText()): string {
  writeSource(text);
  passTrial(text);
  return text;
}

const prepare = (file: string | undefined = settingsFile, now = Date.now): Promise<VertexStart> => prepareVertexStart(
  { dataDir, settingsFile: file }, { now, sleep: (ms) => { waited += ms; return Promise.resolve(); } },
);

const SID = '11111111-2222-4333-8444-555555555555';
/** The argv of a process started with the copy, as herdr reads it back from the pane. */
const argvWith = (settings: string, start: Partial<HerdrLaunchRequest> = {}): string[] =>
  ['claude', ...buildClaudeArgs({ cwd: root, vertexSettings: settings, ...start }, SID)];

const copiesDir = (): string => path.join(dataDir, 'vertex', 'settings');
const copyOf = (text: string): string => path.join(copiesDir(), `${sum(text)}.json`);
const copies = (): string[] => (existsSync(copiesDir()) ? readdirSync(copiesDir()).sort() : []);
const modeOf = (file: string): number => lstatSync(file).mode & 0o7777;

describe('a start on Vertex gets a copy of the checked settings file', () => {
  it('the copy has the checked bytes, is read-only and stands under their sum, ready for argv', async () => {
    const text = checkedSource();
    expect(await prepare()).toEqual({ ok: true, settings: copyOf(text) });
    expect(readFileSync(copyOf(text), 'utf8')).toBe(text);
    expect(copies()).toEqual([`${sum(text)}.json`]);
    expect([modeOf(copiesDir()), modeOf(copyOf(text))]).toEqual([0o700, 0o400]);
    expect(argvWith(copyOf(text)))
      .toEqual(['claude', '--session-id', SID, '--strict-mcp-config', '--settings', copyOf(text)]);
  });

  it('the next start takes the same copy without writing it again', async () => {
    const text = checkedSource();
    await prepare();
    const { ino } = lstatSync(copyOf(text));
    expect(await prepare()).toEqual({ ok: true, settings: copyOf(text) });
    expect(lstatSync(copyOf(text)).ino).toBe(ino);
  });

  it('a file reached through a symlink is the file the trial question went through', async () => {
    const text = checkedSource();
    const link = path.join(root, 'link.json');
    symlinkSync(settingsFile, link);
    expect(await prepare(link)).toEqual({ ok: true, settings: copyOf(text) });
  });

  it('a file changed between two starts is refused until the next trial, and the first copy stays as it was', async () => {
    const before = checkedSource();
    await prepare();
    const after = goodText('claude-sonnet-5');
    writeSource(after);
    expect(await prepare()).toEqual({ ok: false, code: 'changed' });
    expect(copies()).toEqual([`${sum(before)}.json`]);
    passTrial(after);
    expect(await prepare()).toEqual({ ok: true, settings: copyOf(after) });
    expect([readFileSync(copyOf(before), 'utf8'), readFileSync(copyOf(after), 'utf8')]).toEqual([before, after]);
  });
});

describe('a start on Vertex is refused, with a code only, and nothing is written', () => {
  it.each<[string, string]>([
    ['broken JSON', goodText().slice(0, -3)],
    ['the region `global`', JSON.stringify(vertexSettings({ env: { CLOUD_ML_REGION: 'global' } }))],
    ['the region `us-east5`', JSON.stringify(vertexSettings({ env: { CLOUD_ML_REGION: 'us-east5' } }))],
  ])('%s, even when the last trial has the same sum', async (_name, text) => {
    checkedSource(text);
    expect(await prepare()).toEqual({ ok: false, code: 'settings' });
    expect(copies()).toEqual([]);
  });

  it('a file that is gone', async () => {
    checkedSource();
    rmSync(settingsFile);
    expect(await prepare()).toEqual({ ok: false, code: 'settings' });
  });

  it('no settings file in the configuration', async () => {
    checkedSource();
    expect(await prepareVertexStart({ dataDir, settingsFile: undefined })).toEqual({ ok: false, code: 'not-configured' });
    expect(copies()).toEqual([]);
  });

  it('no trial question passed: the protection is not turned on either', async () => {
    writeSource(goodText());
    expect(await prepare()).toEqual({ ok: false, code: 'never-checked' });
    expect(readdirSync(dataDir)).toEqual([]);
  });

  it('the same content under another path than the one of the last trial', async () => {
    const text = goodText();
    writeSource(text);
    passTrial(text, path.join(root, 'other.json'));
    expect(await prepare()).toEqual({ ok: false, code: 'changed' });
    expect(copies()).toEqual([]);
  });

  it('a data directory whose path cannot stand in argv', async () => {
    dataDir = path.join(root, 'my data');
    mkdirSync(dataDir, { mode: 0o700 });
    checkedSource();
    expect(await prepare()).toEqual({ ok: false, code: 'path' });
    expect(copies()).toEqual([]);
  });

  it.each<[string, () => void]>([
    ['`vertex/` others can write', () => { chmodSync(path.join(dataDir, 'vertex'), 0o770); }],
    ['`vertex/settings/` others can write', () => { mkdirSync(copiesDir()); chmodSync(copiesDir(), 0o777); }],
    ['`vertex/settings/` that is a symlink', () => {
      mkdirSync(path.join(root, 'elsewhere'), { mode: 0o700 });
      symlinkSync(path.join(root, 'elsewhere'), copiesDir());
    }],
  ])('%s', async (_name, spoil) => {
    checkedSource();
    spoil();
    expect(await prepare()).toEqual({ ok: false, code: 'data-dir' });
    expect(copies()).toEqual([]);
  });

  it('a copy that cannot be written', async () => {
    checkedSource();
    mkdirSync(copiesDir(), { mode: 0o500 });
    expect(await prepare()).toEqual({ ok: false, code: 'write' });
    expect(copies()).toEqual([]);
  });
});

describe('a copy that is not the one the server wrote is written again', () => {
  it.each<[string, (copy: string) => void]>([
    ['other content, also a good settings file', (copy) => {
      chmodSync(copy, 0o600);
      writeFileSync(copy, goodText('claude-sonnet-5'));
      chmodSync(copy, 0o400);
    }],
    ['one byte more', (copy) => {
      chmodSync(copy, 0o600);
      writeFileSync(copy, `${readFileSync(copy, 'utf8')} `);
      chmodSync(copy, 0o400);
    }],
    ['its owner can write it', (copy) => { chmodSync(copy, 0o600); }],
    ['others can read it', (copy) => { chmodSync(copy, 0o444); }],
  ])('%s', async (_name, spoil) => {
    const text = checkedSource();
    await prepare();
    spoil(copyOf(text));
    expect(await prepare()).toEqual({ ok: true, settings: copyOf(text) });
    expect(readFileSync(copyOf(text), 'utf8')).toBe(text);
    expect(modeOf(copyOf(text))).toBe(0o400);
    expect(copies()).toEqual([`${sum(text)}.json`]);
  });

  it('a symlink in its place is replaced, and the file it led to is not touched', async () => {
    const text = checkedSource();
    await prepare();
    const target = path.join(root, 'target.json');
    renameSync(copyOf(text), target);
    symlinkSync(target, copyOf(text));
    const before = lstatSync(target);
    expect(await prepare()).toEqual({ ok: true, settings: copyOf(text) });
    expect(lstatSync(copyOf(text)).isFile()).toBe(true);
    expect(lstatSync(target)).toEqual(before);
  });
});

describe('old copies', () => {
  const [OLD, LATER, NOW] = ['claude-opus-5-5', 'claude-sonnet-5', 'claude-haiku-4-5'].map(goodText) as
    [string, string, string];

  /** Copies of three settings files, each checked in its turn; the last trial went through `NOW`. */
  beforeEach(async () => {
    for (const text of [OLD, LATER, NOW]) {
      checkedSource(text);
      await prepare();
    }
    expect(copies()).toHaveLength(3);
  });

  it('go when no live process uses them; the one of the last trial stays for the next start', () => {
    expect(pruneVertexCopies(dataDir, new Set([copyOf(OLD)]))).toEqual([copyOf(LATER)]);
    expect(copies()).toEqual([`${sum(OLD)}.json`, `${sum(NOW)}.json`].sort());
  });

  it('stay when it is not known which ones are in use', () => {
    writeFileSync(path.join(copiesDir(), '.tmp-0a1b2c'), '');
    expect(pruneVertexCopies(dataDir, null)).toEqual([]);
    expect(copies()).toHaveLength(4);
  });

  it('stay for a process that names the data directory another way', () => {
    symlinkSync(dataDir, path.join(root, 'link'));
    const named = [OLD, LATER].map((text) => path.join(root, 'link', 'vertex', 'settings', `${sum(text)}.json`));
    expect(pruneVertexCopies(dataDir, new Set(named))).toEqual([]);
  });

  it('leave with the rest of an interrupted write; every other name stays', () => {
    const other = ['notes.json', `${'b'.repeat(63)}.json`];
    for (const name of ['.tmp-0a1b2c', ...other]) writeFileSync(path.join(copiesDir(), name), '');
    symlinkSync(settingsFile, path.join(copiesDir(), `${'c'.repeat(64)}.json`));
    mkdirSync(path.join(copiesDir(), `${'d'.repeat(64)}.json`));
    pruneVertexCopies(dataDir, new Set());
    expect(copies()).toEqual([...other, `${'c'.repeat(64)}.json`, `${'d'.repeat(64)}.json`, `${sum(NOW)}.json`].sort());
  });

  it('stay behind a symlink in the place of the directory above: it may lead to files of someone else', () => {
    const elsewhere = path.join(root, 'elsewhere');
    renameSync(path.join(dataDir, 'vertex'), elsewhere);
    symlinkSync(elsewhere, path.join(dataDir, 'vertex'));
    expect(pruneVertexCopies(dataDir, new Set())).toEqual([]);
    expect(copies()).toHaveLength(3);
  });

  it('nothing to remove without a copies directory', () => {
    rmSync(copiesDir(), { recursive: true });
    expect(pruneVertexCopies(dataDir, new Set())).toEqual([]);
  });
});

describe('whether a start on Vertex is possible', () => {
  const ready = (): Promise<boolean> => createVertexReady({ dataDir, settingsFile })();

  it('yes with the file of the last trial, and the question writes nothing', async () => {
    checkedSource();
    expect(await ready()).toBe(true);
    expect(copies()).toEqual([]);
  });

  it.each<[string, () => void]>([
    ['no trial passed', () => { writeSource(goodText()); }],
    ['a trial with other content', () => { writeSource(goodText()); passTrial(goodText('claude-sonnet-5')); }],
    ['a trial with another file', () => { writeSource(goodText()); passTrial(goodText(), path.join(root, 'x.json')); }],
    ['broken JSON with a trial of the same sum', () => { checkedSource('{'); }],
    ['no file', () => { checkedSource(); rmSync(settingsFile); }],
    ['a data directory whose path cannot stand in argv', () => {
      dataDir = path.join(root, 'my data');
      mkdirSync(dataDir);
      checkedSource();
    }],
  ])('no: %s', async (_name, arrange) => {
    arrange();
    expect(await ready()).toBe(false);
  });

  it('no without a settings file in the configuration', async () => {
    checkedSource();
    expect(await createVertexReady({ dataDir, settingsFile: undefined })()).toBe(false);
  });

  it('follows the file and the last trial while the server runs', async () => {
    const before = checkedSource();
    const isReady = createVertexReady({ dataDir, settingsFile });
    expect(await isReady()).toBe(true);
    chmodSync(settingsFile, 0o620);
    expect(await isReady(), 'others can write the file').toBe(false);
    chmodSync(settingsFile, 0o600);
    expect(await isReady()).toBe(true);
    const after = goodText('claude-opus-4-1');
    expect(after).toHaveLength(before.length);
    writeSource(after);
    expect(await isReady(), 'other content of the same length').toBe(false);
    passTrial(after);
    expect(await isReady(), 'a new trial').toBe(true);
    rmSync(settingsFile);
    expect(await isReady(), 'no file').toBe(false);
    writeSource(after);
    expect(await isReady(), 'the file is back').toBe(true);
  });
});

describe('a process started with the copy, found by its argv', () => {
  const PARENT = '99999999-8888-4777-8666-555555555555';

  it.each<[string, Partial<HerdrLaunchRequest>]>([
    ['a new conversation', { effort: 'high', permissionMode: 'acceptEdits' }],
    ['a resume', { resumeFrom: PARENT }],
    ['a resume into its worktree', { resumeFrom: PARENT, worktree: 'atlas' }],
    ['a fork', { resumeFrom: PARENT, fork: true }],
  ])('%s: runs on Vertex, also once the owner broke the file, and has no coordinator plugin', async (_name, start) => {
    const text = checkedSource();
    await prepare();
    writeSource('{');
    const config = vertexConfig({ demo: false, dataDir, vertexSettingsFile: settingsFile }, {
      readProcesses: () => Promise.resolve([]), log: () => {},
    });
    if (config === null) throw new Error('the protection is off');
    const argv = argvWith(copyOf(text), start);
    expect(await vertexProcessFact(argv, config)).toMatchObject({ namesSettings: true, onVertex: true });
    expect(pluginDirInArgv(argv, path.join(dataDir, 'plugins', 'coordinator'))).toBeNull();
  });
});

describe('the consent card of a session on Vertex', () => {
  /**
   * The proof that only Rarog answers the permission requests of a subagent, for a process started at the moment the
   * preparation of its start returned. It fails for a settings file changed after the start, within the precision of
   * the start time from `ps`.
   */
  const proofOf = (settings: string): Promise<unknown> => {
    const session = fake({ args: argvWith(settings).join(' ') });
    put(session, `${CLAUDE}/settings.json`, rarogLayer());
    put(session, settings, readFileSync(settings, 'utf8'));
    session.changed.set(settings, PROCESS_START - waited);
    return sessionHookVerdict(input(), ioOf(session));
  };

  it('works from the first start with a new copy', async () => {
    const text = checkedSource();
    await prepare();
    expect(await proofOf(copyOf(text))).toEqual({ ok: true });
  });

  it('works for a second start right after the first one', async () => {
    const text = checkedSource();
    await prepare();
    waited = 0;
    await prepare();
    expect(await proofOf(copyOf(text))).toEqual({ ok: true });
  });

  it('a start with an older copy does not wait', async () => {
    checkedSource();
    await prepare();
    waited = 0;
    await prepare(settingsFile, () => Date.now() + 60_000);
    expect(waited).toBe(0);
  });
});
