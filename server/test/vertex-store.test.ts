/**
 * Vertex state in the data directory (`server/src/sessions/vertex-store.ts`): markers of conversations, the checked
 * settings file, and when the protection counts as turned on.
 */
import {
  chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, statSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import {
  VertexMarkers, readCheckedSettings, vertexProtected, writeCheckedSettings,
} from '../src/sessions/vertex-store.ts';

const A = '5b1f0c2e-8d3a-4e71-9a62-1c4d7e0f2b93';
const B = 'c7e2a914-3f60-4b8d-a1d5-6e9f0b2c4a17';
const SHA = 'a'.repeat(64);

let dataDir = '';
beforeEach(() => { dataDir = mkdtempSync(path.join(tmpdir(), 'rarog-vertex-store-')); });
afterEach(() => { rmSync(dataDir, { recursive: true, force: true }); });

const marker = (conversation: string): string => path.join(dataDir, 'vertex', 'conversations', conversation);
const mode = (file: string): number => statSync(file).mode & 0o777;

describe('markers of Vertex conversations', () => {
  it('a mark is an empty private file, and a server started later knows it', () => {
    const markers = new VertexMarkers(dataDir);
    expect(markers.has(A)).toBe(false);
    markers.mark(A);
    markers.mark(A);
    expect(markers.has(A)).toBe(true);
    expect(statSync(marker(A)).size).toBe(0);
    expect(mode(marker(A))).toBe(0o600);
    expect(mode(path.dirname(marker(A)))).toBe(0o700);
    const later = new VertexMarkers(dataDir);
    expect([later.has(A), later.has(B), later.count()]).toEqual([true, false, 1]);
  });

  it('an id written in other letter case is the same conversation: the disk of a Mac opens the same file', () => {
    const markers = new VertexMarkers(dataDir);
    markers.mark(A.toUpperCase());
    markers.mark(A);
    expect([markers.has(A), markers.has(A.toUpperCase()), markers.count()]).toEqual([true, true, 1]);
    expect(new VertexMarkers(dataDir).has(A.toUpperCase())).toBe(true);
  });

  it('an id that is no conversation id is refused and writes nothing', () => {
    const markers = new VertexMarkers(dataDir);
    expect(() => { markers.mark('../../escape'); }).toThrow();
    expect(readdirSync(dataDir)).toEqual([]);
  });

  it('a marker directory that cannot be read says nothing about any conversation, until it can', () => {
    new VertexMarkers(dataDir).mark(A);
    const dir = path.dirname(marker(A));
    chmodSync(dir, 0o000);
    const markers = new VertexMarkers(dataDir);
    try {
      expect([markers.has(A), markers.has(B), markers.count()]).toEqual([undefined, undefined, undefined]);
    } finally {
      chmodSync(dir, 0o700);
    }
    expect([markers.has(A), markers.has(B)]).toEqual([true, false]);
  });

  it('a mark that cannot be written throws, holds in this server and is written when the disk lets it', () => {
    const blocked = path.join(dataDir, 'vertex', 'conversations');
    mkdirSync(path.dirname(blocked));
    writeFileSync(blocked, '');
    const markers = new VertexMarkers(dataDir);
    expect(() => { markers.mark(A); }).toThrow();
    markers.writeAgain();
    expect(markers.has(A)).toBe(true);
    expect(markers.has(B)).not.toBe(true);
    rmSync(blocked);
    markers.writeAgain();
    expect([markers.has(A), markers.has(B), markers.count()]).toEqual([true, false, 1]);
    expect(readdirSync(blocked)).toEqual([A]);
  });

  it('counts a mark that waits for its file', () => {
    const markers = new VertexMarkers(dataDir);
    markers.mark(A);
    expect(markers.count()).toBe(1);
    chmodSync(path.dirname(marker(A)), 0o500);
    try {
      expect(() => { markers.mark(B); }).toThrow();
      expect(markers.count()).toBe(2);
    } finally {
      chmodSync(path.dirname(marker(A)), 0o700);
    }
  });
});

describe('the checked settings file and the protection', () => {
  it('nothing in the data directory: no protection and no checked file', () => {
    expect(vertexProtected(dataDir)).toBe(false);
    expect(readCheckedSettings(dataDir)).toBeNull();
    expect(existsSync(path.join(dataDir, 'vertex'))).toBe(false);
  });

  it('a written check turns the protection on and reads back; the next one replaces it', () => {
    writeCheckedSettings(dataDir, { file: '/etc/v.json', sha256: SHA }).commit();
    writeCheckedSettings(dataDir, { file: '/etc/w.json', sha256: SHA }).commit();
    expect(vertexProtected(dataDir)).toBe(true);
    expect(readCheckedSettings(dataDir)).toEqual({ file: '/etc/w.json', sha256: SHA });
    expect(mode(path.join(dataDir, 'vertex'))).toBe(0o700);
    expect(readdirSync(path.join(dataDir, 'vertex')).map((name) => mode(path.join(dataDir, 'vertex', name))))
      .toEqual([0o600]);
  });

  it('a check taken back leaves the data directory as it was', () => {
    writeCheckedSettings(dataDir, { file: '/etc/v.json', sha256: SHA }).cancel();
    expect(readdirSync(dataDir)).toEqual([]);
    writeCheckedSettings(dataDir, { file: '/etc/v.json', sha256: SHA }).commit();
    writeCheckedSettings(dataDir, { file: '/etc/w.json', sha256: SHA }).cancel();
    expect(readCheckedSettings(dataDir)).toEqual({ file: '/etc/v.json', sha256: SHA });
    expect(readdirSync(path.join(dataDir, 'vertex'))).toHaveLength(1);
  });

  it('a missing data directory is an error and is not created', () => {
    const missing = path.join(dataDir, 'missing');
    expect(() => writeCheckedSettings(missing, { file: '/etc/v.json', sha256: SHA })).toThrow('ENOENT');
    expect(readdirSync(dataDir)).toEqual([]);
  });

  it.each([
    ['not JSON', '{'], ['another version', JSON.stringify({ version: 2, file: '/etc/v.json', sha256: SHA })],
    ['no sum', JSON.stringify({ version: 1, file: '/etc/v.json' })],
    ['a sum that is none', JSON.stringify({ version: 1, file: '/etc/v.json', sha256: 'x' })],
  ])('a state file with %s counts as no check, and the protection stays', (_name, text) => {
    writeCheckedSettings(dataDir, { file: '/etc/v.json', sha256: SHA }).commit();
    const [name = ''] = readdirSync(path.join(dataDir, 'vertex'));
    writeFileSync(path.join(dataDir, 'vertex', name), text);
    expect(readCheckedSettings(dataDir)).toBeNull();
    expect(vertexProtected(dataDir)).toBe(true);
  });
});
