/**
 * Boundary of the authentication directory (`server/src/auth/`), checked on the code without comments
 * (`source-scan.ts`), like `pr-status-granice.test.ts`:
 *
 * - code under `server/src/` outside the directory imports only its entry, `auth/index.ts`: value imports, type
 *   imports and re-exports alike, so the entry stays the one list of what the rest of the server uses;
 * - the module map in the header of `index.ts` names exactly the modules of the directory: no file without an entry,
 *   no entry without a file. The map is the header, not the `export *` list, so a module may stay internal.
 */
import { readFileSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { relativeImports, scan, tsFiles } from './source-scan.ts';

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const SRC = join(REPO, 'server/src');
const DIR = join(SRC, 'auth');
const ENTRY = join(DIR, 'index.ts');

const repoPath = (file: string): string => relative(REPO, file);
const read = (file: string): string => readFileSync(file, 'utf8');

/** Relative imports of a file, read from its code without comments: the specifier as written and its target. */
const importsOf = (file: string): { spec: string; target: string }[] => relativeImports(scan(read(file)).code)
  .map((spec) => ({ spec, target: resolve(dirname(file), spec) }));

/** The specifier of the entry as seen from `file`, the one a caller should write. */
function entrySpec(file: string): string {
  const spec = relative(dirname(file), ENTRY);
  return spec.startsWith('.') ? spec : `./${spec}`;
}

const OUTSIDE = tsFiles(SRC).filter((file) => !file.startsWith(`${DIR}/`));

describe('auth: callers outside the directory import only its entry', () => {
  it('scanner sees the callers of the entry (otherwise the check below would be empty)', () => {
    const callers = OUTSIDE.filter((file) => importsOf(file).some(({ target }) => target === ENTRY));
    expect(callers.length).toBeGreaterThan(0);
  });

  it('scanner sees every way to name a module: static, type-only, re-export, dynamic and `require`', () => {
    const source = [
      "import { a } from '../auth/admin.ts';",
      "import type { B } from '../auth/device.ts';",
      "export { c } from '../auth/redact.ts';",
      "const d = await import('../auth/pairing.ts');",
      "import type E = require('../auth/origin.ts');",
    ].join('\n');
    expect(relativeImports(scan(source).code).sort()).toEqual([
      '../auth/admin.ts', '../auth/device.ts', '../auth/origin.ts', '../auth/pairing.ts', '../auth/redact.ts',
    ]);
  });

  it('no file outside `server/src/auth/` imports another module of the directory', () => {
    const offenders = OUTSIDE.flatMap((file) => importsOf(file)
      .filter(({ target }) => target.startsWith(`${DIR}/`) && target !== ENTRY)
      .map(({ spec }) => `${repoPath(file)}: imports '${spec}'; import from '${entrySpec(file)}' instead`));
    expect(offenders).toEqual([]);
  });
});

describe('auth: module map of the entry', () => {
  it('the header of `index.ts` lists exactly the modules of the directory', () => {
    const header = /^\s*\/\*\*([\s\S]*?)\*\//.exec(read(ENTRY))?.[1] ?? '';
    const named = [...header.matchAll(/^[ \t]*\*[ \t]+-[ \t]+`([^`]+)`:/gm)].map((hit) => hit[1] ?? '');
    const modules = tsFiles(DIR).map((file) => relative(DIR, file)).filter((file) => file !== 'index.ts');
    expect(named.length, 'index.ts: no module map; list each module as a bullet "* - `name.ts`: …"')
      .toBeGreaterThan(0);
    expect([
      ...modules.filter((file) => !named.includes(file))
        .map((file) => `${file}: module without an entry in the header of index.ts; add "* - \`${file}\`: …"`),
      ...named.filter((name) => !modules.includes(name))
        .map((name) => `index.ts names \`${name}\`, which is not a module of the directory; fix or remove the bullet`),
    ]).toEqual([]);
  });
});
