/**
 * The server's reader of thread files (`server/src/coordination/thread-file.ts`) on files in a temporary main
 * checkout: a file that matches the format exactly is a thread found by its session, every other file is no thread.
 * The last block runs the same samples through the plugin's own reader (`plugin/rarog/lib/threads.mjs`), so the two
 * sides cannot drift apart on keys and limits.
 */
import { mkdirSync, mkdtempSync, realpathSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { beforeEach, describe, expect, it } from 'vitest';
import {
  THREAD_FILE_MAX_BYTES, THREAD_KEYS, THREAD_NAME_MAX, THREAD_SESSION_PREFIX, readProjectThreads, readThreadFile,
  threadNamed, threadOfSession,
} from '../src/coordination/thread-file.ts';

const SESSION = '0f8c2d1e-3b4a-4c5d-8e6f-7a8b9c0d1e2f';
const OTHER_SESSION = '1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d';
const BASE = '3f2a9c41d8e07b65a1c2d3e4f5061728394a5b6c';
const CHECKED = '9e8d7c6b5a4f3e2d1c0b9a8f7e6d5c4b3a291807';

let main = '';

beforeEach(() => {
  main = realpathSync(mkdtempSync(path.join(tmpdir(), 'ctf-')));
  mkdirSync(path.join(main, '.rarog', 'threads'), { recursive: true });
});

const worktreeOf = (root: string, slug: string): string => path.join(root, '.claude', 'worktrees', slug);

/** A thread file as the plugin writes it, with keys replaced (`null` drops the key) and extra lines in the block. */
function threadText(
  root: string, slug: string, over: Readonly<Record<string, string | null>> = {}, extra: readonly string[] = [],
): string {
  const keys: Record<string, string | null> = {
    format: '1', name: 'Fix checkout', session: SESSION, branch: slug, worktree: worktreeOf(root, slug), base: BASE,
    checked: '', merged: '', ...over,
  };
  const lines = Object.entries(keys)
    .filter((entry): entry is [string, string] => entry[1] !== null)
    .map(([key, value]) => (value === '' ? `${key}:` : `${key}: ${value}`));
  return ['---', ...lines, ...extra, '---', 'Goal: fix the checkout button.', 'Next step: tests.', ''].join('\n');
}

function put(slug: string, text: string, file = `${slug}.md`): string {
  const target = path.join(main, '.rarog', 'threads', file);
  writeFileSync(target, text);
  return target;
}

async function rejection(slug: string, text: string, file?: string): Promise<string> {
  put(slug, text, file);
  const read = await readProjectThreads(main);
  expect(read.ok).toBe(true);
  if (!read.ok) return '';
  expect(read.threads).toEqual([]);
  expect(read.rejected).toHaveLength(1);
  return read.rejected[0]?.reason ?? '';
}

describe('thread file reader', () => {
  it('a valid file is a thread, found by its session and by its name', async () => {
    put('fix-checkout', threadText(main, 'fix-checkout', { checked: CHECKED }));
    const read = await readProjectThreads(main);
    expect(read.ok).toBe(true);
    if (!read.ok) return;
    expect(read.rejected).toEqual([]);
    const thread = threadOfSession(read.threads, SESSION);
    expect(thread).toEqual({
      slug: 'fix-checkout', name: 'Fix checkout', session: SESSION, branch: 'fix-checkout',
      worktree: worktreeOf(main, 'fix-checkout'), base: BASE, checked: CHECKED, merged: null,
    });
    expect(threadNamed(read.threads, 'Fix checkout')).toBe(thread);
    expect(threadNamed(read.threads, 'fix checkout')).toBeUndefined();
    expect(threadOfSession(read.threads, OTHER_SESSION)).toBeUndefined();
  });

  it('a removed worktree keeps the thread, found by its session', async () => {
    put('fix-checkout', threadText(main, 'fix-checkout', { merged: CHECKED }));
    const read = await readProjectThreads(main);
    expect(read.ok && threadOfSession(read.threads, SESSION)?.merged).toBe(CHECKED);
  });

  it('an unknown key is skipped', async () => {
    put('fix-checkout', threadText(main, 'fix-checkout', {}, ['color: blue']));
    const read = await readProjectThreads(main);
    expect(read.ok && read.threads.map((t) => t.name)).toEqual(['Fix checkout']);
  });

  it('a missing .rarog directory or threads directory means no threads', async () => {
    const bare = realpathSync(mkdtempSync(path.join(tmpdir(), 'ctf-bare-')));
    expect(await readProjectThreads(bare)).toEqual({ ok: true, threads: [], rejected: [] });
    mkdirSync(path.join(bare, '.rarog'));
    expect(await readProjectThreads(bare)).toEqual({ ok: true, threads: [], rejected: [] });
  });

  it('files that are not thread files, such as the writer\'s temporary file, are not read', async () => {
    put('x', 'not a thread', '.fix-checkout.md.0123abcd.tmp');
    put('x', 'checks', 'notes.txt');
    expect(await readProjectThreads(main)).toEqual({ ok: true, threads: [], rejected: [] });
  });

  describe('no thread', () => {
    it('a value with a new line in it', async () => {
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', { name: 'Fix\ncheckout' })))
        .toMatch(/not "key: value"/u);
    });

    it('a carriage return in the block', async () => {
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', { name: 'Fix checkout\r' })))
        .toMatch(/carriage return/u);
    });

    it('a file larger than 16 KiB', async () => {
      const text = threadText(main, 'fix-checkout');
      const padded = `${text}${'x'.repeat(THREAD_FILE_MAX_BYTES - Buffer.byteLength(text) + 1)}`;
      expect(await rejection('fix-checkout', padded)).toMatch(/16 KiB/u);
    });

    it('a file of exactly 16 KiB is still read', async () => {
      const text = threadText(main, 'fix-checkout');
      put('fix-checkout', `${text}${'x'.repeat(THREAD_FILE_MAX_BYTES - Buffer.byteLength(text))}`);
      const read = await readProjectThreads(main);
      expect(read.ok && read.threads).toHaveLength(1);
    });

    it.each([
      ['an upper-case letter', 'Fix-checkout'],
      ['a leading hyphen', '-fix-checkout'],
      ['an underscore', 'fix_checkout'],
      ['41 characters', 'a'.repeat(41)],
    ])('a slug with %s', async (_what, slug) => {
      expect(await rejection(slug, threadText(main, slug))).toMatch(/not a thread slug/u);
    });

    it.each([
      ['a character outside the alphabet', 'Fix checkout!'],
      ['two spaces', 'Fix  checkout'],
      ['five words', 'one two three four five'],
      [`${THREAD_NAME_MAX + 1} characters`, 'a'.repeat(THREAD_NAME_MAX + 1)],
      ['the session prefix', `${THREAD_SESSION_PREFIX}Fix checkout`],
    ])('a name with %s', async (_what, name) => {
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', { name }))).toMatch(/name/u);
    });

    it('a thread file that is a symbolic link', async () => {
      const elsewhere = path.join(main, 'elsewhere.md');
      writeFileSync(elsewhere, threadText(main, 'fix-checkout'));
      symlinkSync(elsewhere, path.join(main, '.rarog', 'threads', 'fix-checkout.md'));
      const read = await readProjectThreads(main);
      expect(read.ok && read.threads).toEqual([]);
      expect(read.ok && read.rejected.map((r) => r.file)).toEqual(['fix-checkout.md']);
    });

    it('a threads directory or a .rarog directory that is a symbolic link', async () => {
      const other = realpathSync(mkdtempSync(path.join(tmpdir(), 'ctf-link-')));
      mkdirSync(path.join(other, 'real', 'threads'), { recursive: true });
      writeFileSync(path.join(other, 'real', 'threads', 'fix-checkout.md'), threadText(other, 'fix-checkout'));
      symlinkSync(path.join(other, 'real'), path.join(other, '.rarog'));
      expect(await readProjectThreads(other)).toMatchObject({ ok: false });
      const nested = realpathSync(mkdtempSync(path.join(tmpdir(), 'ctf-link-')));
      mkdirSync(path.join(nested, '.rarog'));
      symlinkSync(path.join(other, 'real', 'threads'), path.join(nested, '.rarog', 'threads'));
      expect(await readProjectThreads(nested)).toMatchObject({ ok: false });
    });

    it.each([
      ['upper case', SESSION.toUpperCase()],
      ['no hyphens', SESSION.replaceAll('-', '')],
      ['empty', ''],
    ])('a session in %s', async (_what, session) => {
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', { session }))).toMatch(/session/u);
    });

    it.each([
      ['checked', 'abc1234'],
      ['checked', CHECKED.toUpperCase()],
      ['merged', `${CHECKED}0`],
      ['base', ''],
    ])('%s that is not a 40-character SHA (%s)', async (key, value) => {
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', { [key]: value }))).toMatch(/SHA/u);
    });

    it('a repeated key, also an unknown one', async () => {
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', {}, ['name: Other'])))
        .toMatch(/repeated key name/u);
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', {}, ['color: a', 'color: b'])))
        .toMatch(/repeated key color/u);
    });

    it('a missing required key, a format other than 1, a branch other than the slug', async () => {
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', { base: null })))
        .toMatch(/missing key base/u);
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', { format: '2' }))).toMatch(/format/u);
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', { branch: 'other' }))).toMatch(/branch/u);
    });

    it('a worktree outside the project, or in it under another name', async () => {
      const other = realpathSync(mkdtempSync(path.join(tmpdir(), 'ctf-other-')));
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', {
        worktree: worktreeOf(other, 'fix-checkout'),
      }))).toMatch(/worktree/u);
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', {
        worktree: path.join(main, 'fix-checkout'),
      }))).toMatch(/worktree/u);
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout', {
        worktree: worktreeOf(main, 'other'),
      }))).toMatch(/worktree/u);
    });

    it('a worktree path through a symbolic link', async () => {
      const other = realpathSync(mkdtempSync(path.join(tmpdir(), 'ctf-other-')));
      mkdirSync(path.join(main, '.claude'));
      symlinkSync(other, path.join(main, '.claude', 'worktrees'));
      expect(await rejection('fix-checkout', threadText(main, 'fix-checkout'))).toMatch(/symbolic link/u);
    });

    it('two files with the same name or the same session: neither is a thread', async () => {
      put('fix-checkout', threadText(main, 'fix-checkout'));
      put('fix-checkout-2', threadText(main, 'fix-checkout-2', { session: OTHER_SESSION }));
      const byName = await readProjectThreads(main);
      expect(byName.ok && byName.threads).toEqual([]);
      expect(byName.ok && byName.rejected.map((r) => r.file).sort()).toEqual(['fix-checkout-2.md', 'fix-checkout.md']);
      put('fix-checkout-2', threadText(main, 'fix-checkout-2', { name: 'Other' }));
      const bySession = await readProjectThreads(main);
      expect(bySession.ok && bySession.threads).toEqual([]);
    });
  });

  it('a main checkout written through a symbolic link in the file is the same project', async () => {
    const alias = path.join(realpathSync(mkdtempSync(path.join(tmpdir(), 'ctf-alias-'))), 'project');
    symlinkSync(main, alias);
    put('fix-checkout', threadText(alias, 'fix-checkout'));
    const read = await readProjectThreads(main);
    expect(read.ok && read.threads.map((t) => t.worktree)).toEqual([worktreeOf(alias, 'fix-checkout')]);
  });
});

/** The plugin's reader, loaded at run time: the plugin is plain JavaScript without type declarations. */
interface PluginThreads {
  readonly MAX_FILE_BYTES: number;
  readonly NAME_MAX: number;
  readonly THREAD_PREFIX: string;
  readonly UUID_RE: RegExp;
  readonly SHA_RE: RegExp;
  readonly SLUG_RE: RegExp;
  readThreadFile(file: string, slug: string, main: string): { thread?: Record<string, string>; error?: string };
  serializeThread(thread: Record<string, string>): string;
}

async function pluginThreads(): Promise<PluginThreads> {
  const url = pathToFileURL(path.resolve(import.meta.dirname, '../../plugin/rarog/lib/threads.mjs')).href;
  return (await import(url)) as PluginThreads;
}

describe('the plugin reader and the server reader agree', () => {
  it('on the limits and on the keys the plugin writes', async () => {
    const plugin = await pluginThreads();
    expect(THREAD_FILE_MAX_BYTES).toBe(plugin.MAX_FILE_BYTES);
    expect(THREAD_NAME_MAX).toBe(plugin.NAME_MAX);
    expect(THREAD_SESSION_PREFIX).toBe(plugin.THREAD_PREFIX);
    const written = plugin.serializeThread({
      name: 'Fix checkout', session: SESSION, branch: 'fix-checkout', worktree: worktreeOf(main, 'fix-checkout'),
      base: BASE, checked: CHECKED, merged: '', body: 'Goal: x',
    });
    const keys = written.split('\n').slice(1, written.split('\n').indexOf('---', 1)).map((line) => line.split(':')[0]);
    expect(keys).toEqual([...THREAD_KEYS]);
  });

  const samples: readonly (readonly [string, string, (root: string) => string])[] = [
    ['valid', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { checked: CHECKED })],
    ['merged', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { checked: CHECKED, merged: CHECKED })],
    ['unknown key', 'fix-checkout', (root) => threadText(root, 'fix-checkout', {}, ['color: blue'])],
    ['repeated unknown key', 'fix-checkout', (root) => threadText(root, 'fix-checkout', {}, ['c: a', 'c: b'])],
    ['repeated key', 'fix-checkout', (root) => threadText(root, 'fix-checkout', {}, ['name: Other'])],
    ['new line in value', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { name: 'Fix\ncheckout' })],
    ['carriage return', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { name: 'Fix checkout\r' })],
    ['NUL', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { name: 'Fix\0' })],
    ['over 16 KiB', 'fix-checkout', (root) => threadText(root, 'fix-checkout') + 'x'.repeat(THREAD_FILE_MAX_BYTES)],
    ['24-character name', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { name: 'a'.repeat(24) })],
    ['25-character name', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { name: 'a'.repeat(25) })],
    ['four words', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { name: 'Fix the checkout now' })],
    ['five words', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { name: 'a b c d e' })],
    ['hyphen name', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { name: 'Fix-2 checkout' })],
    ['upper-case session', 'fix-checkout',
      (root) => threadText(root, 'fix-checkout', { session: SESSION.toUpperCase() })],
    ['short checked', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { checked: 'abc' })],
    ['no base', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { base: null })],
    ['no checked key', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { checked: null, merged: null })],
    ['format 2', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { format: '2' })],
    ['other branch', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { branch: 'main' })],
    ['other worktree', 'fix-checkout', (root) => threadText(root, 'fix-checkout', { worktree: path.join(root, 'wt') })],
    ['no closing line', 'fix-checkout', (root) => threadText(root, 'fix-checkout').replace(/\n---\nGoal/u, '\nGoal')],
    ['upper-case key', 'fix-checkout', (root) => threadText(root, 'fix-checkout', {}, ['Name: x'])],
    ['key without space', 'fix-checkout', (root) => threadText(root, 'fix-checkout', {}, ['color:blue'])],
    ['40-character slug', 'a'.repeat(40), (root) => threadText(root, 'a'.repeat(40))],
  ];

  it.each(samples)('%s', async (_what, slug, text) => {
    const plugin = await pluginThreads();
    const file = put(slug, text(main));
    const theirs = plugin.readThreadFile(file, slug, main);
    const ours = await readThreadFile(main, slug);
    const why = `server: ${'reason' in ours ? ours.reason : 'thread'}; plugin: ${theirs.error ?? 'thread'}`;
    expect('thread' in ours, why)
      .toBe(theirs.thread !== undefined);
    if ('thread' in ours && theirs.thread !== undefined) {
      const t = theirs.thread;
      expect(ours.thread).toEqual({
        slug: t['slug'], name: t['name'], session: t['session'], branch: t['branch'], worktree: t['worktree'],
        base: t['base'], checked: t['checked'] || null, merged: t['merged'] || null,
      });
    }
  });
});
