/**
 * A conversation that goes on from another one (`server/src/sessions/vertex-origins.ts`): after a compaction its file
 * may hold only a summary, and a fork has no file before its first prompt, so a Vertex answer stands only in the files
 * of the conversations before. How often those files are read stands here too.
 */
import { appendFileSync, existsSync, mkdtempSync, readdirSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { VertexSession } from '../src/sessions/vertex.ts';
import { derivedFrom, promptLine, subscriptionAnswer, vertexAnswer } from './helpers/vertex-lines.ts';
import { A, B, Machine, at, conversationFileIn, prepareMachineRoot, serverOn } from './helpers/vertex-machine.ts';
import type { MachineServer } from './helpers/vertex-machine.ts';

/** The files opened and the directories listed, in order. */
const disk = vi.hoisted((): { opened: string[]; listed: string[] } => ({ opened: [], listed: [] }));
vi.mock('node:fs/promises', async (importOriginal) => {
  const real = await importOriginal<typeof import('node:fs/promises')>();
  return {
    ...real,
    open: (...args: Parameters<typeof real.open>) => {
      disk.opened.push(path.basename(String(args[0]), '.jsonl'));
      return real.open(...args);
    },
    readdir: (dir: string, options: { withFileTypes: true }) => {
      disk.listed.push(dir);
      return real.readdir(dir, options);
    },
  };
});

const NO = { vertex: false, vertexProcess: false };
const UNPROTECTED = { vertex: true, vertexProcess: false };

let root = '';
beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-origins-')));
  prepareMachineRoot(root);
  disk.opened.length = 0;
  disk.listed.length = 0;
});
afterEach(() => { rmSync(root, { recursive: true, force: true }); });

const write = (id: string, ...lines: string[]): void => {
  writeFileSync(conversationFileIn(root, id), lines.join(''));
};
const append = (id: string, ...lines: string[]): void => {
  appendFileSync(conversationFileIn(root, id), lines.join(''));
};
const marked = (): string[] => {
  const dir = path.join(root, 'data', 'vertex', 'conversations');
  return existsSync(dir) ? readdirSync(dir).sort() : [];
};

/** A session on `A` whose process runs on the subscription, started with `argv`. */
function live(argv = ['claude', '--resume', A], session: Partial<VertexSession> = {}): MachineServer & {
  machine: Machine;
} {
  const machine = new Machine();
  machine.run(4, argv);
  return { machine, ...serverOn(root, machine, session) };
}

/** Both ways the server reads: the readings of the registry, and a decision that must not be older. */
const WAYS: readonly [string, (mine: MachineServer, holds: () => void) => Promise<void>][] = [
  ['the readings of the registry', (mine, holds) => mine.sweepsUntil(holds)],
  ['a decision that must not be older', async (mine, holds) => {
    await mine.vertex.settle(mine.session);
    holds();
  }],
];

describe.each(WAYS)('found by %s', (_name, look) => {
  it('a Vertex answer that only the conversation before holds', async () => {
    write(B, promptLine(), vertexAnswer());
    write(A, derivedFrom(B, 'compact'), promptLine('a summary'), subscriptionAnswer({ at: at(-1) }));
    const mine = live();
    const seen: unknown[] = [];
    await look(mine, () => {
      seen.push(mine.vertex.factsOf(mine.session).vertex);
      expect(seen.at(-1)).toBe(true);
    });
    expect(seen).not.toContain(false);
    expect(marked()).toEqual([A, B]);
  });
});

describe('the conversation before', () => {
  it('leaves the answer open until its file is read to the end', async () => {
    write(B, promptLine(), subscriptionAnswer().slice(0, 40));
    write(A, derivedFrom(B, 'compact'), promptLine());
    const { vertex, session, reads } = live();
    await reads();
    expect(vertex.factsOf(session)).toEqual({ vertex: undefined, vertexProcess: false });
    append(B, subscriptionAnswer().slice(40));
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
    expect(marked()).toEqual([]);
  });

  it('holds nothing when it has no file, and the store is not searched for it at every reading of the registry',
    async () => {
      write(A, derivedFrom(B, 'compact'), promptLine());
      const { vertex, session, sweepsUntil } = live();
      await sweepsUntil(() => { expect(vertex.factsOf(session)).toEqual(NO); });
      const { length } = disk.listed;
      let opened = disk.opened.length;
      for (let i = 0; i < 3; i += 1) {
        await sweepsUntil(() => { expect(disk.opened.length).toBeGreaterThan(opened); });
        opened = disk.opened.length;
      }
      expect(disk.listed).toHaveLength(length);
    });

  it('counts for an ended session too', async () => {
    write(B, promptLine(), vertexAnswer());
    write(A, derivedFrom(B, 'compact'), promptLine());
    const { vertex, session, machine, reads } = live(undefined, { state: 'resumable' });
    machine.registry = new Map();
    expect(vertex.factsOf(session).vertex).toBeUndefined();
    await reads();
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
  });

  it('counts through a conversation the process left with `/clear`', async () => {
    const cleared = 'e4d1c2b3-3f60-4b8d-a1d5-6e9f0b2c4a17';
    write(B, promptLine(), vertexAnswer());
    write(A, derivedFrom(B, 'compact'), promptLine());
    write(cleared, promptLine());
    const { vertex, session, machine, reads } = live();
    vertex.factsOf(session);
    session.engineSessionId = cleared;
    machine.moveTo(cleared);
    await reads();
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
    expect(marked()).toEqual([A, B, cleared].sort());
  });
});

describe('a long way back', () => {
  /** `count` conversations, each going on from the next one; the last one holds `last`. */
  function chain(count: number, last: string): string[] {
    const ids = Array.from({ length: count }, (_, i) => `d1a7c3b2-6e54-4f90-8b1c-${String(i).padStart(12, '0')}`);
    ids.forEach((id, i) => {
      const next = ids[i + 1];
      write(id, next === undefined ? last : derivedFrom(next, 'compact'), promptLine());
    });
    write(A, derivedFrom(ids[0] ?? '', 'compact'), promptLine());
    return ids;
  }

  it('is walked to its end, and every conversation on it is marked', async () => {
    const ids = chain(200, vertexAnswer());
    const { vertex, session } = live();
    expect(await vertex.settle(session)).toEqual(UNPROTECTED);
    expect(marked()).toEqual([A, ...ids].sort());
  });

  it.each<[string, (ids: readonly string[]) => string]>([
    ['the first conversation', () => A],
    ['one in the middle', (ids) => ids[1] ?? ''],
    ['itself', (ids) => ids[2] ?? ''],
  ])('ends when its last conversation names %s', async (_name, named) => {
    const ids = chain(3, subscriptionAnswer());
    append(ids[2] ?? '', derivedFrom(named(ids), 'compact'));
    const { vertex, session } = live();
    expect(await vertex.settle(session)).toEqual(NO);
    expect(disk.opened.sort()).toEqual([A, ...ids].sort());
  });
});

describe('the source of a fork, named by the argv of its process', () => {
  const fork = ['claude', '--resume', B, '--fork-session'];

  it('counts before the fork has a file, also when nobody has marked the source', async () => {
    write(B, promptLine(), vertexAnswer());
    const { vertex, session } = live(fork);
    expect(await vertex.settle(session)).toEqual(UNPROTECTED);
    expect(marked()).toEqual([A, B]);
  });

  it('counts while the file of the fork does not name it yet', async () => {
    write(B, promptLine(), vertexAnswer());
    write(A, promptLine());
    const { vertex, session, sweepsUntil } = live(fork);
    const seen: unknown[] = [];
    await sweepsUntil(() => {
      seen.push(vertex.factsOf(session).vertex);
      expect(seen.at(-1)).toBe(true);
    });
    expect(seen).not.toContain(false);
  });

  it('of an ordinary conversation leaves the fork ordinary', async () => {
    write(B, promptLine(), subscriptionAnswer());
    write(A, derivedFrom(B, 'fork'), promptLine());
    const { vertex, session } = live(fork);
    expect(await vertex.settle(session)).toEqual(NO);
    expect(marked()).toEqual([]);
  });
});

describe('how often the files are read', () => {
  /** The files opened during `count` readings of the registry, each with a decision after it. */
  async function openedIn({ vertex, session, machine }: MachineServer & { machine: Machine }, count: number):
  Promise<string[]> {
    disk.opened.length = 0;
    for (let i = 0; i < count; i += 1) {
      machine.clock += 1_500;
      vertex.sweep([session]);
      await vertex.settle(session);
    }
    return [...disk.opened];
  }

  it('the conversation before is opened once, and again only after it grew', async () => {
    write(B, promptLine(), subscriptionAnswer());
    write(A, derivedFrom(B, 'compact'), promptLine());
    const mine = live();
    expect((await openedIn(mine, 5)).filter((id) => id === B)).toEqual([B]);
    expect(mine.vertex.factsOf(mine.session)).toEqual(NO);

    append(B, vertexAnswer());
    expect((await openedIn(mine, 5)).filter((id) => id === B)).toEqual([B]);
    expect(mine.vertex.factsOf(mine.session)).toEqual(UNPROTECTED);
  });

  it('two sessions that go on from one conversation open it once', async () => {
    const other = 'e4d1c2b3-3f60-4b8d-a1d5-6e9f0b2c4a17';
    write(B, promptLine(), subscriptionAnswer());
    for (const id of [A, other]) write(id, derivedFrom(B, 'fork'), promptLine());
    const { vertex, session } = live();
    await vertex.settle(session);
    await vertex.settle({ ...session, engineSessionId: other });
    expect(disk.opened.sort()).toEqual([A, B, other].sort());
  });

  it('a compaction inside one conversation, which names itself, costs an ordinary session nothing', async () => {
    write(A, promptLine(), subscriptionAnswer());
    // One look for each reading of the registry and one for each decision.
    const ordinary = Array.from({ length: 10 }, () => A);
    expect(await openedIn(live(), 5)).toEqual(ordinary);
    write(A, promptLine(), derivedFrom(A, 'compact'), subscriptionAnswer());
    const mine = live();
    expect(await openedIn(mine, 5)).toEqual(ordinary);
    expect(disk.listed).toEqual([]);
    expect(mine.vertex.factsOf(mine.session)).toEqual(NO);
  });
});
