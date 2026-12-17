/**
 * The terminal feature of the golden REST responses: the routes' facade over the registry the test picks now (one
 * router, the herdr kill switches changed by swapping the registry), with visits in memory stamped by a fixed clock.
 */
import type { TermFeature } from '../../src/term/index.ts';
import type { TermRegistry } from '../../src/term/registry.ts';
import { TerminalVisits } from '../../src/term/terminal-visits.ts';

export function termFixtureFeature(registry: () => TermRegistry, all: readonly TermRegistry[], now: number): TermFeature {
  const visits = new TerminalVisits({ now: () => now, log: () => {} });
  return {
    enabled: true,
    ready: Promise.resolve(),
    open: (cwd, slot, role) => registry().open(cwd, slot, role),
    list: () => registry().list().map((entry) => {
      const visitedAt = visits.at(entry.id);
      return visitedAt === undefined ? entry : { ...entry, visitedAt };
    }),
    rename: (id, name) => registry().rename(id, name),
    visit: (id) => (registry().has(id) ? visits.visit(id) : null),
    close: (id) => registry().close(id),
    closeAndWait: async (id, waitMs) => await registry().closeAndWait(id, waitMs),
    adoptedWithin: async () => true,
    history: async (id, lines) => await registry().history(id, lines),
    handleUpgrade: () => { /* the socket has its own producer: `term-fixtures-producenci.test.ts` */ },
    closeOwner: () => 0,
    dispose: () => { for (const each of all) each.dispose(); },
  };
}
