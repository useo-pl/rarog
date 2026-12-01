/**
 * The open projects store (`projects/store.ts`): the list survives a restart on the same file, a second spelling of
 * an open project adds nothing (also after a restart), a second project under a key already open (a link whose target
 * changed) is not kept, a full store opens nothing and drops nothing, and an unreadable
 * file gives an empty list with one log line. The demo store keeps its seed in memory and writes no file.
 */
import { chmodSync, existsSync, mkdtempSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  OPEN_PROJECTS_FILENAME, OPEN_PROJECTS_MAX_ENTRIES, openProjectStore,
} from '../src/projects/store.ts';

const ROOT = '/Users/demo/Projects';
const project = (name: string, key = `${ROOT}/${name}`) => ({ identity: `${ROOT}/${name}`, key });

function dataDir(): string {
  return mkdtempSync(join(tmpdir(), 'oprj-'));
}

function store(dir: string | undefined, lines: string[] = []) {
  return openProjectStore({ ...(dir === undefined ? {} : { dataDir: dir }), log: (line) => { lines.push(line); } });
}

describe('open projects store: the file', () => {
  it('a restart on the same file gives the same list, sorted by key', async () => {
    const dir = dataDir();
    const first = store(dir);
    expect(first.open(project('quill'))).toBe(true);
    expect(first.open(project('atlas'))).toBe(true);
    await first.idle();

    const lines: string[] = [];
    const again = store(dir, lines);
    expect(again.list()).toEqual([{ key: `${ROOT}/atlas` }, { key: `${ROOT}/quill` }]);
    expect(lines).toEqual([]);
    expect(JSON.parse(readFileSync(join(dir, OPEN_PROJECTS_FILENAME), 'utf8'))).toEqual({
      format: 1, projects: [{ key: `${ROOT}/quill`, identity: `${ROOT}/quill` }, { key: `${ROOT}/atlas`, identity: `${ROOT}/atlas` }],
    });
  });

  it('a second spelling of an open project adds no entry, also after a restart; the first key stays', async () => {
    const dir = dataDir();
    const first = store(dir);
    expect(first.open(project('quill', `${ROOT}/link-to-quill`))).toBe(true);
    expect(first.open(project('quill'))).toBe(false);
    await first.idle();
    const again = store(dir);
    expect(again.open(project('quill'))).toBe(false);
    expect(again.list()).toEqual([{ key: `${ROOT}/link-to-quill` }]);
  });

  it('a link whose target changed keeps the first project under its key, also after a restart, and logs', async () => {
    const dir = dataDir();
    const lines: string[] = [];
    const first = store(dir, lines);
    expect(first.open(project('quill', `${ROOT}/current`))).toBe(true);
    expect(first.open(project('atlas', `${ROOT}/current`))).toBe(false);
    expect(first.list()).toEqual([{ key: `${ROOT}/current` }]);
    expect(lines).toHaveLength(1);
    expect(lines[0]).toMatch(/^open-projects: /);
    await first.idle();
    const again = store(dir);
    expect(again.open(project('atlas', `${ROOT}/current`))).toBe(false);
    expect(again.list()).toEqual([{ key: `${ROOT}/current` }]);
    expect(JSON.parse(readFileSync(join(dir, OPEN_PROJECTS_FILENAME), 'utf8')).projects)
      .toEqual([{ key: `${ROOT}/current`, identity: `${ROOT}/quill` }]);
  });

  it('a missing file is an empty list without a log line', () => {
    const lines: string[] = [];
    expect(store(dataDir(), lines).list()).toEqual([]);
    expect(lines).toEqual([]);
  });

  it.each([
    ['not JSON', '{"format":1,'],
    ['another format', JSON.stringify({ format: 2, projects: [] })],
    ['a relative path', JSON.stringify({ format: 1, projects: [{ key: 'quill', identity: 'quill' }] })],
    ['an identity twice', JSON.stringify({ format: 1, projects: [project('quill'), project('quill', `${ROOT}/q`)] })],
    ['a key twice', JSON.stringify({ format: 1, projects: [project('quill'), project('atlas', `${ROOT}/quill`)] })],
  ])('an unreadable file (%s) gives an empty list and one log line; the next project replaces it', async (_case, text) => {
    const dir = dataDir();
    writeFileSync(join(dir, OPEN_PROJECTS_FILENAME), text);
    const lines: string[] = [];
    const opened = store(dir, lines);
    expect(opened.list()).toEqual([]);
    expect(lines).toHaveLength(1);
    expect(lines[0]).toMatch(/^open-projects: open-projects\.json unreadable/);
    expect(opened.open(project('atlas'))).toBe(true);
    await opened.idle();
    expect(store(dir).list()).toEqual([{ key: `${ROOT}/atlas` }]);
  });
});

describe('open projects store: the cap', () => {
  it('a full store keeps a new project off the list and the disk, drops nothing and logs once', async () => {
    const dir = dataDir();
    const lines: string[] = [];
    const full = store(dir, lines);
    for (let i = 0; i < OPEN_PROJECTS_MAX_ENTRIES; i += 1) full.open(project(`p${String(i).padStart(3, '0')}`));
    await full.idle();
    expect(lines).toEqual([]);

    expect(full.open(project('one-more'))).toBe(false);
    expect(full.open(project('and-another'))).toBe(false);
    await full.idle();
    expect(lines).toHaveLength(1);
    expect(lines[0]).toMatch(/^open-projects: 500 projects open/);
    const listed = full.list().map((item) => item.key);
    expect(listed).toHaveLength(OPEN_PROJECTS_MAX_ENTRIES);
    expect(listed).toContain(`${ROOT}/p000`);
    expect(listed).not.toContain(`${ROOT}/one-more`);
    const reread = store(dir).list().map((item) => item.key);
    expect(reread).toEqual(listed);
  });

  it('the longest projects the store accepts still read back when the store is full', async () => {
    const dir = dataDir();
    // Three bytes a unit in the file: the widest text a path the store accepts can be.
    const long = (i: number): string => `/${String(i).padStart(4, '0')}${'€'.repeat(4091)}`;
    const full = store(dir);
    for (let i = 0; i < OPEN_PROJECTS_MAX_ENTRIES; i += 1) {
      expect(full.open({ identity: long(i), key: long(i) })).toBe(true);
    }
    await full.idle();
    const lines: string[] = [];
    expect(store(dir, lines).list()).toHaveLength(OPEN_PROJECTS_MAX_ENTRIES);
    expect(lines).toEqual([]);
  });

  it('a path the store cannot hold opens nothing', () => {
    const opened = store(dataDir());
    expect(opened.open({ identity: 'quill', key: 'quill' })).toBe(false);
    expect(opened.open({ identity: `${ROOT}/a\nb`, key: `${ROOT}/a\nb` })).toBe(false);
    expect(opened.open({ identity: `/${'a'.repeat(4096)}`, key: `/${'a'.repeat(4096)}` })).toBe(false);
    expect(opened.open({ identity: `${ROOT}/\ud800`, key: `${ROOT}/\ud800` })).toBe(false);
    expect(opened.list()).toEqual([]);
  });
});

describe('open projects store: memory and listeners', () => {
  it('the demo store starts from its seed, keeps new projects in memory and writes no file', async () => {
    const dir = dataDir();
    const demo = openProjectStore({ log: () => undefined, seed: [project('harbor')] });
    expect(demo.open(project('quill'))).toBe(true);
    await demo.idle();
    expect(demo.list()).toEqual([{ key: `${ROOT}/harbor` }, { key: `${ROOT}/quill` }]);
    expect(readdirSync(dir)).toEqual([]);
    expect(existsSync(join(process.cwd(), OPEN_PROJECTS_FILENAME))).toBe(false);
  });

  it('listeners hear an opened project and a closing mark, not an open that changed nothing', () => {
    const opened = store(undefined);
    let heard = 0;
    const detach = opened.onChange(() => { heard += 1; });
    opened.open(project('quill'));
    opened.open(project('quill'));
    expect(opened.setClosing(`${ROOT}/quill`, true)).toBe(true);
    expect(opened.setClosing(`${ROOT}/quill`, true)).toBe(false);
    expect(opened.list()).toEqual([{ key: `${ROOT}/quill`, closing: true }]);
    expect(heard).toBe(2);
    detach();
    opened.setClosing(`${ROOT}/quill`, false);
    expect(heard).toBe(2);
    expect(opened.list()).toEqual([{ key: `${ROOT}/quill` }]);
  });
});

describe('open projects store: a closed project', () => {
  it('the identity of an open key, nothing for a key off the list', () => {
    const opened = store(undefined);
    opened.open(project('quill', `${ROOT}/link-to-quill`));
    expect(opened.identityOf(`${ROOT}/link-to-quill`)).toBe(`${ROOT}/quill`);
    expect(opened.identityOf(`${ROOT}/quill`)).toBeUndefined();
  });

  it('a removed key is off the disk before the listeners hear it, and stays off after a restart', async () => {
    const dir = dataDir();
    const first = store(dir);
    first.open(project('quill'));
    first.open(project('atlas'));
    await first.idle();
    const onDisk: unknown[] = [];
    first.onChange(() => {
      onDisk.push(JSON.parse(readFileSync(join(dir, OPEN_PROJECTS_FILENAME), 'utf8')).projects);
    });
    expect(first.setClosing(`${ROOT}/quill`, true)).toBe(true);
    onDisk.length = 0;

    expect(await first.remove(`${ROOT}/quill`)).toBe('removed');
    expect(onDisk).toEqual([[{ key: `${ROOT}/atlas`, identity: `${ROOT}/atlas` }]]);
    expect(first.list()).toEqual([{ key: `${ROOT}/atlas` }]);
    expect(store(dir).list()).toEqual([{ key: `${ROOT}/atlas` }]);
  });

  // A root process writes through a read-only directory, so the refused write this test needs never happens.
  const asRoot = process.getuid?.() === 0;
  it.skipIf(asRoot)('a removal whose write fails keeps the project listed and on disk, tells nobody (requires a non-root user)',
    async () => {
    const dir = dataDir();
    const lines: string[] = [];
    const opened = store(dir, lines);
    opened.open(project('quill'));
    opened.open(project('atlas'));
    await opened.idle();
    let heard = 0;
    opened.onChange(() => { heard += 1; });
    chmodSync(dir, 0o500);
    let removal: unknown;
    try {
      removal = await opened.remove(`${ROOT}/quill`);
    } finally {
      chmodSync(dir, 0o700);
    }
    // Without this line the directory did not refuse the write, and the rest proves nothing.
    expect(lines.at(-1)).toMatch(/^open-projects: open-projects\.json not written/);
    expect(heard).toBe(0);
    expect(opened.list()).toEqual([{ key: `${ROOT}/atlas` }, { key: `${ROOT}/quill` }]);
    expect(store(dir).list()).toEqual([{ key: `${ROOT}/atlas` }, { key: `${ROOT}/quill` }]);
    // The next write still holds the project.
    opened.open(project('harbor'));
    await opened.idle();
    expect(store(dir).list()).toEqual([{ key: `${ROOT}/atlas` }, { key: `${ROOT}/harbor` }, { key: `${ROOT}/quill` }]);
    expect(removal).toBe('not-written');
  });

  it('removing a key off the list changes nothing and tells nobody', async () => {
    const opened = store(dataDir());
    opened.open(project('atlas'));
    let heard = 0;
    opened.onChange(() => { heard += 1; });
    expect(await opened.remove(`${ROOT}/quill`)).toBe('absent');
    expect(heard).toBe(0);
    expect(opened.list()).toEqual([{ key: `${ROOT}/atlas` }]);
  });

  it('a server that stops while a close runs keeps the key on disk, without the closing mark', async () => {
    const dir = dataDir();
    const first = store(dir);
    first.open(project('quill'));
    await first.idle();
    first.setClosing(`${ROOT}/quill`, true);
    expect(store(dir).list()).toEqual([{ key: `${ROOT}/quill` }]);
  });

  it('the demo store removes a key in memory and writes no file', async () => {
    const dir = dataDir();
    const demo = openProjectStore({ log: () => undefined, seed: [project('harbor')] });
    expect(await demo.remove(`${ROOT}/harbor`)).toBe('removed');
    expect(demo.list()).toEqual([]);
    expect(readdirSync(dir)).toEqual([]);
  });
});
