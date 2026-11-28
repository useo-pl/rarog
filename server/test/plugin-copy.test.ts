/**
 * The coordinator plugin copy in the data directory (`server/src/herdr/plugin-copy.ts`): one copy per package
 * version, a new copy when its content hash differs from the package, the copies of live coordinators kept until
 * they end, and refusals that write nothing. Each test builds a fake install root (`package.json` and
 * `plugin/rarog/`) and a data directory in the run's temporary directory; one test copies the repo's own plugin.
 */
import { execFileSync } from 'node:child_process';
import {
  chmodSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, statSync,
  symlinkSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { beforeEach, describe, expect, it } from 'vitest';
import { buildClaudeArgs, isPluginDirValue } from '../src/herdr/argv.ts';
import {
  PLUGIN_COPY_MAX_FILES, ensurePluginCopy, pluginCopyRoot, prunePluginCopies, readPluginTree,
} from '../src/herdr/plugin-copy.ts';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const SID = '11111111-2222-4333-8444-555555555555';

let base = '';
let data = '';

/** A fake install root: `package.json` with `version` and a small plugin with an executable `bin/` entry. */
function installRoot(version: string, skill = '---\nname: coordinator\n---\n# rules\n'): string {
  const root = mkdtempSync(path.join(base, 'install-'));
  writeFileSync(path.join(root, 'package.json'), `${JSON.stringify({ name: 'rarog', version })}\n`);
  const plugin = path.join(root, 'plugin', 'rarog');
  for (const dir of ['.claude-plugin', 'bin', 'hooks', 'skills/coordinator']) {
    mkdirSync(path.join(plugin, dir), { recursive: true });
  }
  writeFileSync(path.join(plugin, '.claude-plugin', 'plugin.json'), '{ "name": "rarog" }\n');
  writeFileSync(path.join(plugin, 'bin', 'rarog-coordinator'), '#!/usr/bin/env bash\necho ok\n');
  chmodSync(path.join(plugin, 'bin', 'rarog-coordinator'), 0o755);
  writeFileSync(path.join(plugin, 'hooks', 'hooks.json'), '{ "hooks": {} }\n');
  writeFileSync(path.join(plugin, 'skills', 'coordinator', 'SKILL.md'), skill);
  return root;
}

/** Relative path → content and execute bit of every regular file under `dir`. */
function snapshot(dir: string): Record<string, string> {
  const out: Record<string, string> = {};
  const walk = (rel: string): void => {
    for (const name of readdirSync(path.join(dir, rel)).sort()) {
      const child = path.join(rel, name);
      const info = lstatSync(path.join(dir, child));
      if (info.isDirectory()) walk(child);
      else out[child] = `${(info.mode & 0o100) === 0 ? '-' : 'x'} ${readFileSync(path.join(dir, child), 'utf8')}`;
    }
  };
  walk('');
  return out;
}

const pluginOf = (root: string): string => path.join(root, 'plugin', 'rarog');
const entries = (): string[] => readdirSync(pluginCopyRoot(data)).sort();

beforeEach(() => {
  base = mkdtempSync(path.join(tmpdir(), 'plugin-copy-'));
  data = path.join(base, 'data');
  mkdirSync(data, { mode: 0o700 });
});

describe('copy per version', () => {
  it('the first coordinator start copies the plugin to <data>/plugins/coordinator/<version>/', () => {
    const root = installRoot('1.2.0');
    const result = ensurePluginCopy({ dataDir: data, installRoot: root, inUse: new Set() });
    expect(result).toEqual({
      ok: true, dir: path.join(data, 'plugins', 'coordinator', '1.2.0'), version: '1.2.0', written: true,
    });
    if (!result.ok) return;
    expect(snapshot(result.dir)).toEqual(snapshot(pluginOf(root)));
    expect(statSync(path.join(result.dir, 'bin', 'rarog-coordinator')).mode & 0o111).not.toBe(0);
    expect(statSync(path.join(result.dir, 'hooks', 'hooks.json')).mode & 0o111).toBe(0);
    for (const dir of [path.join(data, 'plugins'), pluginCopyRoot(data), result.dir]) {
      expect(lstatSync(dir).mode & 0o077).toBe(0);
    }
    // The path goes straight into argv: it passes the `--plugin-dir` rule.
    expect(isPluginDirValue(result.dir)).toBe(true);
    expect(buildClaudeArgs({ cwd: base, pluginDir: result.dir }, SID)).toEqual([
      '--session-id', SID, '--plugin-dir', result.dir,
    ]);
  });

  it('the next start of the same version reuses the copy without writing', () => {
    const root = installRoot('1.2.0');
    const first = ensurePluginCopy({ dataDir: data, installRoot: root, inUse: new Set() });
    if (!first.ok) throw new Error(first.reason);
    const inode = statSync(path.join(first.dir, 'skills', 'coordinator', 'SKILL.md')).ino;
    const again = ensurePluginCopy({ dataDir: data, installRoot: root, inUse: new Set() });
    expect(again).toEqual({ ...first, written: false });
    expect(statSync(path.join(first.dir, 'skills', 'coordinator', 'SKILL.md')).ino).toBe(inode);
  });

  it('a copy whose content hash differs from the package is copied again', () => {
    const root = installRoot('1.2.0');
    const first = ensurePluginCopy({ dataDir: data, installRoot: root, inUse: new Set() });
    if (!first.ok) throw new Error(first.reason);
    // The package changed under the same version (a clone, a republished build).
    writeFileSync(path.join(pluginOf(root), 'skills', 'coordinator', 'SKILL.md'), '---\nname: coordinator\n---\n# v2\n');
    const again = ensurePluginCopy({ dataDir: data, installRoot: root, inUse: new Set([first.dir]) });
    expect(again).toEqual({ ...first, written: true });
    expect(snapshot(first.dir)).toEqual(snapshot(pluginOf(root)));
    expect(entries()).toEqual(['1.2.0']);
  });

  it('a copy that lost the execute bit of bin/, or got an extra file, is copied again', () => {
    const root = installRoot('1.2.0');
    const first = ensurePluginCopy({ dataDir: data, installRoot: root, inUse: new Set() });
    if (!first.ok) throw new Error(first.reason);
    chmodSync(path.join(first.dir, 'bin', 'rarog-coordinator'), 0o400);
    expect(ensurePluginCopy({ dataDir: data, installRoot: root, inUse: new Set() })).toMatchObject({ written: true });
    expect(statSync(path.join(first.dir, 'bin', 'rarog-coordinator')).mode & 0o100).not.toBe(0);
    chmodSync(path.join(first.dir, 'hooks'), 0o700);
    writeFileSync(path.join(first.dir, 'hooks', 'extra.mjs'), 'export {};\n');
    expect(ensurePluginCopy({ dataDir: data, installRoot: root, inUse: new Set() })).toMatchObject({ written: true });
    expect(snapshot(first.dir)).toEqual(snapshot(pluginOf(root)));
  });

  it('the hash covers path, execute bit and bytes', () => {
    const root = installRoot('1.2.0');
    const tree = readPluginTree(pluginOf(root));
    if (!tree.ok) throw new Error(tree.reason);
    chmodSync(path.join(pluginOf(root), 'hooks', 'hooks.json'), 0o755);
    const exec = readPluginTree(pluginOf(root));
    expect(exec.ok && exec.hash).not.toBe(tree.hash);
    chmodSync(path.join(pluginOf(root), 'hooks', 'hooks.json'), 0o644);
    renameSync(path.join(pluginOf(root), 'hooks'), path.join(pluginOf(root), 'hookz'));
    const moved = readPluginTree(pluginOf(root));
    expect(moved.ok && moved.hash).not.toBe(tree.hash);
  });
});

describe('old versions', () => {
  it('a second version next to a live coordinator of the old one keeps the old copy until it ends', () => {
    const old = ensurePluginCopy({ dataDir: data, installRoot: installRoot('1.2.0'), inUse: new Set() });
    if (!old.ok) throw new Error(old.reason);
    const next = installRoot('1.3.0', '---\nname: coordinator\n---\n# 1.3\n');
    const fresh = ensurePluginCopy({ dataDir: data, installRoot: next, inUse: new Set([old.dir]) });
    expect(fresh).toMatchObject({ ok: true, version: '1.3.0', written: true });
    expect(entries()).toEqual(['1.2.0', '1.3.0']);
    expect(snapshot(old.dir)['skills/coordinator/SKILL.md']).toContain('# rules');
    // The old coordinator ended: the next start removes its copy, never the current one.
    ensurePluginCopy({ dataDir: data, installRoot: next, inUse: new Set() });
    expect(entries()).toEqual(['1.3.0']);
  });

  it('unknown liveness keeps every copy', () => {
    ensurePluginCopy({ dataDir: data, installRoot: installRoot('1.2.0'), inUse: new Set() });
    ensurePluginCopy({ dataDir: data, installRoot: installRoot('1.3.0'), inUse: null });
    expect(entries()).toEqual(['1.2.0', '1.3.0']);
    expect(prunePluginCopies(data, { current: '1.3.0', inUse: null })).toEqual([]);
    expect(entries()).toEqual(['1.2.0', '1.3.0']);
  });

  it('pruning removes only version directories and leftovers of a broken copy', () => {
    ensurePluginCopy({ dataDir: data, installRoot: installRoot('1.2.0'), inUse: new Set() });
    const root = pluginCopyRoot(data);
    mkdirSync(path.join(root, '1.1.0'));
    mkdirSync(path.join(root, '.tmp-abc123'));
    mkdirSync(path.join(root, 'Notes dir'));
    writeFileSync(path.join(root, '1.0.0'), 'a file with a version name\n');
    const outside = path.join(base, 'outside');
    mkdirSync(outside);
    writeFileSync(path.join(outside, 'keep.txt'), 'keep\n');
    symlinkSync(outside, path.join(root, '0.9.0'));
    const removed = prunePluginCopies(data, { current: '1.2.0', inUse: new Set() });
    expect(removed.map((dir) => path.basename(dir)).sort()).toEqual(['.tmp-abc123', '1.1.0']);
    expect(entries()).toEqual(['0.9.0', '1.0.0', '1.2.0', 'Notes dir']);
    expect(readFileSync(path.join(outside, 'keep.txt'), 'utf8')).toBe('keep\n');
  });
});

describe('refusals write nothing', () => {
  it('no plugin in the package', () => {
    const root = installRoot('1.2.0');
    rmSync(pluginOf(root), { recursive: true });
    expect(ensurePluginCopy({ dataDir: data, installRoot: root, inUse: new Set() })).toMatchObject({
      ok: false, code: 'source',
    });
    expect(existsSync(path.join(data, 'plugins'))).toBe(false);
  });

  it('a symlink, a FIFO or too many files in the plugin source', () => {
    const linked = installRoot('1.2.0');
    symlinkSync('/etc/hosts', path.join(pluginOf(linked), 'hooks', 'hosts'));
    expect(ensurePluginCopy({ dataDir: data, installRoot: linked, inUse: new Set() })).toMatchObject({
      ok: false, code: 'source',
    });
    const fifo = installRoot('1.2.0');
    execFileSync('mkfifo', [path.join(pluginOf(fifo), 'hooks', 'pipe')]);
    expect(ensurePluginCopy({ dataDir: data, installRoot: fifo, inUse: new Set() })).toMatchObject({
      ok: false, code: 'source',
    });
    const many = installRoot('1.2.0');
    for (let i = 0; i < PLUGIN_COPY_MAX_FILES; i += 1) {
      writeFileSync(path.join(pluginOf(many), 'skills', 'coordinator', `extra-${String(i)}.md`), 'x\n');
    }
    expect(ensurePluginCopy({ dataDir: data, installRoot: many, inUse: new Set() })).toMatchObject({
      ok: false, code: 'source',
    });
    expect(existsSync(path.join(data, 'plugins'))).toBe(false);
  });

  it('a package version that cannot name a directory', () => {
    for (const version of ['..', '1.2.0/../x', '']) {
      expect(ensurePluginCopy({ dataDir: data, installRoot: installRoot(version), inUse: new Set() })).toMatchObject({
        ok: false, code: 'source',
      });
    }
    expect(existsSync(path.join(data, 'plugins'))).toBe(false);
  });

  it('a data directory whose copy path fails the --plugin-dir rule', () => {
    const spaced = path.join(base, 'My Data');
    mkdirSync(spaced, { mode: 0o700 });
    expect(ensurePluginCopy({ dataDir: spaced, installRoot: installRoot('1.2.0'), inUse: new Set() })).toMatchObject({
      ok: false, code: 'path',
    });
    expect(readdirSync(spaced)).toEqual([]);
  });

  it('plugins/ as a symlink, or writable by others, in the data directory', () => {
    const elsewhere = path.join(base, 'elsewhere');
    mkdirSync(elsewhere);
    symlinkSync(elsewhere, path.join(data, 'plugins'));
    expect(ensurePluginCopy({ dataDir: data, installRoot: installRoot('1.2.0'), inUse: new Set() })).toMatchObject({
      ok: false, code: 'data-dir',
    });
    expect(readdirSync(elsewhere)).toEqual([]);
    const other = path.join(base, 'other');
    mkdirSync(path.join(other, 'plugins'), { recursive: true, mode: 0o700 });
    chmodSync(path.join(other, 'plugins'), 0o777);
    expect(ensurePluginCopy({ dataDir: other, installRoot: installRoot('1.2.0'), inUse: new Set() })).toMatchObject({
      ok: false, code: 'data-dir',
    });
    expect(readdirSync(path.join(other, 'plugins'))).toEqual([]);
  });
});

describe('the repo plugin', () => {
  it('copies whole, with the execute bit of bin/rarog-coordinator', () => {
    const result = ensurePluginCopy({ dataDir: data, installRoot: REPO, inUse: new Set() });
    if (!result.ok) throw new Error(result.reason);
    expect(snapshot(result.dir)).toEqual(snapshot(path.join(REPO, 'plugin', 'rarog')));
    expect(statSync(path.join(result.dir, 'bin', 'rarog-coordinator')).mode & 0o100).not.toBe(0);
  });
});
