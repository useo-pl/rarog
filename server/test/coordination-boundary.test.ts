/**
 * Boundaries of the coordination directory (`server/src/coordination/`), checked on the code without comments
 * (`source-scan.ts`), like `herdr-background-boundary.test.ts`:
 *
 * - no coordination module imports a facade (manager, herdr driver, router, server entry, config): the facades call
 *   the directory, and an import the other way would close a cycle;
 * - the coordinator registry file is named in the code of `registry.ts` only, so the role of a session has one
 *   source and the file one writer.
 */
import { readFileSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { COORDINATOR_REGISTRY_FILENAME } from '../src/coordination/registry.ts';
import { relativeImports, scan, tsFiles } from './source-scan.ts';

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const SRC = join(REPO, 'server/src');
const DIR = join(SRC, 'coordination');
const REGISTRY = 'server/src/coordination/registry.ts';

const repoPath = (file: string): string => relative(REPO, file);
const read = (file: string): string => readFileSync(file, 'utf8');
const importsOf = (file: string): string[] => relativeImports(read(file))
  .map((spec) => repoPath(resolve(dirname(file), spec)));

const MODULES = tsFiles(DIR);
const FACADES = [
  'server/src/sessions/manager.ts', 'server/src/drivers/herdr-driver.ts', 'server/src/router.ts',
  'server/src/index.ts', 'server/src/config.ts',
];

describe('coordination: the directory', () => {
  it('has modules, the registry among them (without them no rule below guards anything)', () => {
    expect(MODULES.map(repoPath)).toContain(REGISTRY);
  });
});

describe('coordination: module boundaries', () => {
  it('the import pattern sees the imports of the directory (otherwise the ban below would be empty)', () => {
    expect(MODULES.flatMap(importsOf).length).toBeGreaterThan(0);
  });

  it('no coordination module imports a facade', () => {
    const hits = MODULES.flatMap((file) => importsOf(file)
      .filter((target) => FACADES.includes(target))
      .map((target) => `${repoPath(file)} -> ${target}`));
    expect(hits, 'a facade calls the coordination modules; give the module a port instead').toEqual([]);
  });
});

describe('coordination: the registry file has one place', () => {
  const needles = [`'${COORDINATOR_REGISTRY_FILENAME}'`, `"${COORDINATOR_REGISTRY_FILENAME}"`,
    `\`${COORDINATOR_REGISTRY_FILENAME}\``];
  const named = (file: string): boolean => {
    const code = scan(read(file)).code;
    return needles.some((needle) => code.includes(needle));
  };

  it('the pattern finds the name where it must stand (otherwise the ban below would be empty)', () => {
    expect(named(join(REPO, REGISTRY))).toBe(true);
  });

  it('no other file of `server/src` names the registry file in its code', () => {
    const hits = tsFiles(SRC).filter((file) => repoPath(file) !== REGISTRY && named(file)).map(repoPath);
    expect(hits, 'the role of a session comes from `coordination/registry.ts`; ask it instead').toEqual([]);
  });
});
