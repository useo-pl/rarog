/**
 * Which sessions belong to Google Vertex (`server/src/sessions/vertex.ts`): when a conversation is from Vertex, when
 * its process runs there, and when the answer is "not known yet" instead of "no". Conversation files, settings files
 * and markers are real files in a temporary directory; herdr and the CLI process registry are the fakes of
 * `helpers/vertex-machine.ts`. Evidence in the files of the conversations before: `vertex-origins.test.ts`.
 */
import {
  appendFileSync, chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, realpathSync, rmSync, symlinkSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import type { VertexSession } from '../src/sessions/vertex.ts';
import { promptLine, subscriptionAnswer, syntheticAnswer, vertexAnswer } from './helpers/vertex-lines.ts';
import {
  A, B, Machine, NOON, at, conversationFileIn, prepareMachineRoot, serverOn, settingsIn,
} from './helpers/vertex-machine.ts';
import type { MachineServer } from './helpers/vertex-machine.ts';
import { vertexSettings } from './helpers/vertex-settings-file.ts';

let root = '';
beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), 'rarog-vertex-')));
  prepareMachineRoot(root);
});
afterEach(() => { rmSync(root, { recursive: true, force: true }); });

const settings = (): string => settingsIn(root);
const conversationFile = (id: string): string => conversationFileIn(root, id);
const write = (id: string, ...lines: string[]): void => { appendFileSync(conversationFile(id), lines.join('')); };
const markersOnDisk = (): string[] => {
  const dir = path.join(root, 'data', 'vertex', 'conversations');
  return existsSync(dir) ? readdirSync(dir).sort() : [];
};

const onVertex = (id = A): string[] => ['claude', '--strict-mcp-config', '--settings', settings(), '--resume', id];
const onSubscription = (id = A): string[] => ['claude', '--resume', id];

const server = (machine: Machine, session: Partial<VertexSession> = {}): MachineServer =>
  serverOn(root, machine, session);

const YES = { vertex: true, vertexProcess: true };
const UNPROTECTED = { vertex: true, vertexProcess: false };
const NO = { vertex: false, vertexProcess: false };

describe('a conversation from Vertex', () => {
  it('a process started with the settings file: known and marked before the first answer', async () => {
    const machine = new Machine();
    machine.run(4, onVertex());
    const { vertex, session, reads } = server(machine);
    expect(vertex.factsOf(session)).toEqual({ vertex: undefined, vertexProcess: undefined });
    await reads();
    expect(vertex.factsOf(session)).toEqual(YES);
    expect(markersOnDisk()).toEqual([A]);
  });

  it('one Vertex answer in the middle of the file marks it, also when the process runs on the subscription', async () => {
    write(A, promptLine(), subscriptionAnswer(), vertexAnswer(), promptLine(), subscriptionAnswer());
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
    expect(markersOnDisk()).toEqual([A]);
  });

  it('the settings file through a symlink and a copy of the server count too; another file does not', async () => {
    const link = path.join(root, 'link.json');
    symlinkSync(settings(), link);
    const other = path.join(root, 'other.json');
    writeFileSync(other, JSON.stringify(vertexSettings()));
    const copy = path.join(root, 'data', 'vertex', 'settings', `${'a'.repeat(64)}.json`);
    const facts = async (file: string): Promise<unknown> => {
      const machine = new Machine();
      machine.run(4, ['claude', '--settings', file]);
      const { vertex, session, reads } = server(machine);
      await reads();
      return vertex.factsOf(session).vertexProcess;
    };
    expect([await facts(link), await facts(copy), await facts(other)]).toEqual([true, true, false]);
  });

  it.each<[string, string]>([
    ['broken JSON', '{'],
    ['a region outside the EU', JSON.stringify(vertexSettings({ env: { CLOUD_ML_REGION: 'us-east5' } }))],
  ])('a settings file with %s marks the conversation, and its process does not count as running on Vertex',
    async (_name, text) => {
      writeFileSync(settings(), text);
      const machine = new Machine();
      machine.run(4, onVertex());
      const { vertex, session, reads } = server(machine);
      await reads();
      expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
      expect(markersOnDisk()).toEqual([A]);
    });

  it('the mark outlives the server and the conversation file', async () => {
    write(A, vertexAnswer());
    const machine = new Machine();
    const first = server(machine, { state: 'resumable' });
    await first.reads();
    rmSync(conversationFile(A));
    const second = server(machine, { state: 'resumable' });
    expect(second.vertex.factsOf(second.session)).toEqual(UNPROTECTED);
  });

  it('turns from "no" to "yes" with the first Vertex answer', async () => {
    write(A, subscriptionAnswer());
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
    write(A, vertexAnswer());
    expect(await vertex.settle(session)).toEqual(UNPROTECTED);
  });

  it('a mark that cannot be written holds in memory, is logged once and is written when the disk lets it', async () => {
    write(A, vertexAnswer());
    mkdirSync(path.join(root, 'data', 'vertex'), { recursive: true });
    const blocked = path.join(root, 'data', 'vertex', 'conversations');
    mkdirSync(blocked, { mode: 0o500 });
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session).vertex).toBe(true);
    expect(machine.log).toEqual([expect.stringContaining('EACCES')]);
    chmodSync(blocked, 0o700);
    await reads();
    expect(markersOnDisk()).toEqual([A]);
  });
});

describe('a mark that cannot be written', () => {
  it('protects the conversation on every card and is written after the card that found it is gone', async () => {
    const blocked = path.join(root, 'data', 'vertex', 'conversations');
    mkdirSync(blocked, { recursive: true });
    chmodSync(blocked, 0o500);
    const machine = new Machine();
    machine.run(4, onVertex());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session).vertex).toBe(true);
    const otherCard: VertexSession = { ...session, state: 'resumable', paneId: undefined };
    expect(vertex.factsOf(otherCard)).toEqual(UNPROTECTED);
    expect(markersOnDisk()).toEqual([]);
    chmodSync(blocked, 0o700);
    vertex.sweep([]);
    expect(markersOnDisk()).toEqual([A]);
  });
});

describe('"not from Vertex" takes a proof', () => {
  it('no Vertex answer in the whole file and an argv without the settings file', async () => {
    write(A, promptLine('msg_vrtx_01'), subscriptionAnswer(), syntheticAnswer());
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    expect(vertex.factsOf(session).vertex).toBeUndefined();
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
    expect(markersOnDisk()).toEqual([]);
  });

  it('an unfinished last line leaves it open', async () => {
    write(A, promptLine(), subscriptionAnswer().slice(0, 30));
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session).vertex).toBeUndefined();
    write(A, subscriptionAnswer().slice(30));
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
  });

  it('a conversation without a file leaves it open', async () => {
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session)).toEqual({ vertex: undefined, vertexProcess: false });
  });

  it('an argv nobody could read leaves it open while the process lives, and does not matter after its end', async () => {
    write(A, subscriptionAnswer());
    const machine = new Machine();
    machine.run(4, onSubscription());
    machine.pane = () => Promise.reject(new Error('herdr does not answer'));
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session)).toEqual({ vertex: undefined, vertexProcess: undefined });
    session.state = 'resumable';
    machine.registry = new Map();
    expect(vertex.factsOf(session).vertex).toBeUndefined();
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
  });

  it('an answer written between the last read and the end of the process is still found, at every end', async () => {
    write(A, subscriptionAnswer());
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads, sweepsUntil } = server(machine);
    const end = (): void => {
      session.state = 'resumable';
      machine.registry = new Map();
    };
    await reads();
    end();
    await sweepsUntil(() => { expect(vertex.factsOf(session)).toEqual(NO); });
    session.state = 'waiting-input';
    machine.run(5, onSubscription());
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
    write(A, vertexAnswer());
    end();
    expect(vertex.factsOf(session).vertex).toBeUndefined();
    await sweepsUntil(() => { expect(vertex.factsOf(session)).toEqual(UNPROTECTED); });
    expect(markersOnDisk()).toEqual([A]);
  });

  it('a live session whose process the registry no longer lists is open again: its argv is of an earlier look',
    async () => {
      write(A, subscriptionAnswer());
      const machine = new Machine();
      machine.run(4, onSubscription());
      const { vertex, session, reads } = server(machine);
      await reads();
      expect(vertex.factsOf(session)).toEqual(NO);
      const listed = machine.registry;
      machine.registry = new Map();
      expect(vertex.factsOf(session)).toEqual({ vertex: undefined, vertexProcess: undefined });
      machine.registry = listed;
      expect(vertex.factsOf(session)).toEqual(NO);
    });

  it('markers nobody could read leave it open', async () => {
    write(A, subscriptionAnswer());
    write(B, vertexAnswer());
    const machine = new Machine();
    await server(machine, { engineSessionId: B, state: 'done' }).reads();
    const dir = path.join(root, 'data', 'vertex', 'conversations');
    chmodSync(dir, 0o000);
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    try {
      await reads();
      expect(vertex.factsOf(session).vertex).toBeUndefined();
    } finally {
      chmodSync(dir, 0o700);
    }
    expect(vertex.factsOf(session)).toEqual(NO);
  });

  it('a session of another engine is not from Vertex; one outside the work area is never answered', async () => {
    write(A, vertexAnswer());
    const machine = new Machine();
    machine.run(4, onVertex());
    const codex = server(machine, { engine: 'codex' });
    const outside = server(machine, { outOfScope: true });
    await codex.reads();
    await outside.reads();
    expect(codex.vertex.factsOf(codex.session)).toEqual(NO);
    expect(outside.vertex.factsOf(outside.session)).toEqual({ vertex: undefined, vertexProcess: undefined });
    expect(markersOnDisk()).toEqual([]);
  });
});

describe('the process that runs a Vertex conversation now', () => {
  it('a new process in the pane is not known until its argv is read, and runs where its argv says', async () => {
    write(A, vertexAnswer({ at: at(-5) }));
    const machine = new Machine();
    machine.run(4, onVertex());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session)).toEqual(YES);
    machine.run(5, onSubscription());
    expect(vertex.factsOf(session)).toEqual({ vertex: true, vertexProcess: undefined });
    await reads();
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
  });

  it('a new process that got the pid of the ended one is not known until its argv is read either', async () => {
    write(A, vertexAnswer({ at: at(-5) }));
    const machine = new Machine();
    machine.run(4, onVertex());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session)).toEqual(YES);
    machine.clock += 60_000;
    machine.run(4, onSubscription());
    expect(vertex.factsOf(session)).toEqual({ vertex: true, vertexProcess: undefined });
    await reads();
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
  });

  it('an answer from elsewhere ends it for that process; a process started later with the settings is on Vertex again',
    async () => {
      write(A, vertexAnswer({ at: at(-5) }));
      const machine = new Machine();
      machine.run(4, onVertex());
      const { vertex, session, reads } = server(machine);
      await reads();
      write(A, syntheticAnswer({ at: at(1) }));
      expect(await vertex.settle(session)).toEqual(YES);
      write(A, subscriptionAnswer({ at: at(2) }));
      expect(await vertex.settle(session)).toEqual(UNPROTECTED);
      machine.clock = NOON + 3 * 60_000;
      machine.run(5, onVertex());
      await reads();
      expect(vertex.factsOf(session)).toEqual(YES);
    });

  /** A process started with the settings that already answered from elsewhere, then moved to a new conversation. */
  async function strayedThenMoved(startedAt: number | null = NOON): Promise<MachineServer & {
    machine: Machine;
  }> {
    write(A, vertexAnswer({ at: at(-5) }));
    const machine = new Machine();
    machine.run(4, onVertex(), A, startedAt);
    const mine = server(machine);
    await mine.reads();
    write(A, subscriptionAnswer({ at: at(1) }));
    mine.session.engineSessionId = B;
    machine.moveTo(B);
    write(B, promptLine());
    return { ...mine, machine };
  }

  it('an answer from elsewhere also counts after the process moved to a new conversation', async () => {
    const { vertex, session, reads, sweepsUntil, machine } = await strayedThenMoved();
    const seen: unknown[] = [];
    await sweepsUntil(() => {
      seen.push(vertex.factsOf(session).vertexProcess);
      expect(seen.at(-1)).toBe(false);
    });
    expect(seen).not.toContain(true);
    await reads();
    write(B, vertexAnswer({ at: at(2) }));
    await reads();
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
    // The same pid with another start is another process.
    machine.clock = NOON + 3 * 60_000;
    machine.run(4, onVertex(B), B);
    await reads();
    expect(vertex.factsOf(session)).toEqual(YES);
  });

  it('a process without a start time stays open after it moved from a conversation with an answer from elsewhere',
    async () => {
      const { vertex, session, reads } = await strayedThenMoved(null);
      await reads();
      expect(vertex.factsOf(session)).toEqual({ vertex: true, vertexProcess: undefined });
    });

  it('a process that moved without an answer from elsewhere stays on Vertex', async () => {
    write(A, vertexAnswer({ at: at(-5) }));
    const machine = new Machine();
    machine.run(4, onVertex());
    const { vertex, session, reads } = server(machine);
    await reads();
    session.engineSessionId = B;
    machine.moveTo(B);
    await reads();
    expect(vertex.factsOf(session)).toEqual(YES);
  });

  it('an older answer from elsewhere and a process without a start time leave it open', async () => {
    write(A, vertexAnswer({ at: at(-9) }), subscriptionAnswer({ at: at(-8) }));
    const machine = new Machine();
    machine.run(4, onVertex(), A, null);
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session)).toEqual({ vertex: true, vertexProcess: undefined });
  });

  it('a file not read to its end leaves it open: the rest may hold an answer from elsewhere', async () => {
    write(A, vertexAnswer({ at: at(-5) }), promptLine().slice(0, 20));
    const machine = new Machine();
    machine.run(4, onVertex());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session)).toEqual({ vertex: true, vertexProcess: undefined });
  });

  it('a registry that lists no process leaves it open; an ended session has none', async () => {
    write(A, vertexAnswer({ at: at(-5) }));
    const machine = new Machine();
    machine.run(4, onVertex());
    const { vertex, session, reads } = server(machine);
    await reads();
    machine.registry = new Map();
    expect(vertex.factsOf(session)).toEqual({ vertex: true, vertexProcess: undefined });
    session.state = 'done';
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
  });
});

describe('the mark goes with the conversation', () => {
  /** A Vertex conversation whose process does not name the settings file, as one started with inline settings. */
  async function vertexInPane(): Promise<MachineServer & { machine: Machine }> {
    write(A, vertexAnswer({ at: at(-5) }));
    const machine = new Machine();
    machine.run(4, ['claude', '--settings', '{"env":{}}']);
    const mine = server(machine);
    await mine.reads();
    return { ...mine, machine };
  }

  it('to the new conversation the same process moved to, before its first answer', async () => {
    const { vertex, session, reads, machine } = await vertexInPane();
    session.engineSessionId = B;
    machine.moveTo(B);
    expect(vertex.factsOf(session).vertex).toBeUndefined();
    await reads();
    expect(vertex.factsOf(session).vertex).toBe(true);
    expect(markersOnDisk()).toEqual([A, B]);
  });

  it.each([['with another pid', 9], ['with the pid of the ended one', 4]])(
    'not to a conversation of another process in the same pane, %s', async (_name, pid) => {
      const { vertex, session, reads, machine } = await vertexInPane();
      session.engineSessionId = B;
      machine.run(pid, onSubscription(B), B);
      write(B, promptLine(), subscriptionAnswer({ at: at(1) }));
      await reads();
      expect(vertex.factsOf(session)).toEqual(NO);
      expect(markersOnDisk()).toEqual([A]);
    },
  );

  it('not to an older conversation the process opened', async () => {
    const { vertex, session, reads, machine } = await vertexInPane();
    write(B, promptLine(), subscriptionAnswer({ at: at(-60) }));
    session.engineSessionId = B;
    machine.moveTo(B);
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
    expect(markersOnDisk()).toEqual([A]);
  });

  it('is not decided while the registry does not say which process writes the new conversation', async () => {
    const { vertex, session, reads, machine } = await vertexInPane();
    session.engineSessionId = B;
    machine.registry = new Map();
    write(B, promptLine(), subscriptionAnswer({ at: at(1) }));
    await reads();
    expect(vertex.factsOf(session).vertex).toBeUndefined();
    machine.run(9, onSubscription(B), B);
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
  });

  it('is not decided while the conversation before is not read to its end', async () => {
    write(A, promptLine(), subscriptionAnswer().slice(0, 30));
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    await reads();
    session.engineSessionId = B;
    machine.moveTo(B);
    write(B, promptLine());
    await reads();
    expect(vertex.factsOf(session).vertex).toBeUndefined();
    write(A, subscriptionAnswer().slice(30));
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
  });

  it.each<[string, (mine: MachineServer, holds: () => void) => Promise<void>]>([
    ['the readings of the registry', (mine, holds) => mine.sweepsUntil(holds)],
    ['a decision that must not be older', async (mine, holds) => {
      await mine.vertex.settle(mine.session);
      holds();
    }],
  ])('from a conversation whose Vertex answer came right before the move, found by %s', async (_name, look) => {
    write(A, promptLine(), subscriptionAnswer({ at: at(-5) }));
    const machine = new Machine();
    machine.run(4, onSubscription());
    const mine = server(machine);
    await mine.reads();
    expect(mine.vertex.factsOf(mine.session)).toEqual(NO);
    write(A, vertexAnswer({ at: at(1) }));
    mine.session.engineSessionId = B;
    machine.moveTo(B);
    write(B, promptLine());
    await look(mine, () => { expect(mine.vertex.factsOf(mine.session).vertex).toBe(true); });
    expect(markersOnDisk()).toEqual([A, B]);
  });

  it('does not come from a conversation left before anything was written to it', async () => {
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    await reads();
    session.engineSessionId = B;
    machine.moveTo(B);
    write(B, promptLine(), subscriptionAnswer({ at: at(1) }));
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
  });

  it('through a conversation nobody had read yet', async () => {
    write(A, vertexAnswer({ at: at(-5) }));
    const machine = new Machine();
    machine.run(4, onSubscription());
    const { vertex, session, reads } = server(machine);
    vertex.factsOf(session);
    session.engineSessionId = B;
    machine.moveTo(B);
    write(B, promptLine());
    expect(vertex.factsOf(session).vertex).toBeUndefined();
    await reads();
    expect(vertex.factsOf(session).vertex).toBe(true);
  });

  it('to a fork before its first answer, from its argv and from its file', async () => {
    const parent = new Machine();
    parent.run(4, onVertex());
    await server(parent).reads();
    expect(markersOnDisk()).toEqual([A]);

    const fork = new Machine();
    fork.run(6, ['claude', '--resume', A, '--fork-session'], B);
    const started = server(fork, { engineSessionId: B });
    await started.reads();
    expect(started.vertex.factsOf(started.session)).toEqual(UNPROTECTED);

    const other = 'e4d1c2b3-3f60-4b8d-a1d5-6e9f0b2c4a17';
    write(other, promptLine('copied', { forkedFrom: A }));
    const copy = new Machine();
    copy.run(7, onSubscription(other), other);
    const found = server(copy, { engineSessionId: other });
    await found.reads();
    expect(found.vertex.factsOf(found.session).vertex).toBe(true);
    expect(markersOnDisk()).toEqual([A, B, other].sort());
  });

  it('not to a fork of an ordinary conversation', async () => {
    write(B, promptLine('copied', { forkedFrom: A }), subscriptionAnswer({ at: at(-60), forkedFrom: A }));
    const machine = new Machine();
    machine.run(6, ['claude', '--resume', A, '--fork-session'], B);
    const { vertex, session, reads } = server(machine, { engineSessionId: B });
    await reads();
    expect(vertex.factsOf(session)).toEqual(NO);
    expect(markersOnDisk()).toEqual([]);
  });
});

describe('a process the server started on Vertex, whose argv herdr does not tell', () => {
  it('stays off Vertex after `/clear` once the subscription answered it', async () => {
    write(A, promptLine(), vertexAnswer({ at: at(0) }));
    const machine = new Machine();
    machine.run(4, onVertex());
    machine.pane = () => Promise.resolve([{ pid: 4, argv: null }]);
    const { vertex, session, reads } = server(machine);
    vertex.started(session, NOON);
    await reads();
    expect(vertex.factsOf(session)).toEqual(YES);
    write(A, promptLine(), subscriptionAnswer({ at: at(1) }));
    await reads();
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);

    machine.moveTo(B);
    session.engineSessionId = B;
    write(B, promptLine());
    await reads();
    await reads();
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
  });
});

describe('a pane herdr shows again', () => {
  it('is not on Vertex on the argv read before, while the registry still lists the process of then', async () => {
    write(A, promptLine(), vertexAnswer());
    const machine = new Machine();
    machine.run(4, onVertex());
    const { vertex, session, reads } = server(machine);
    await reads();
    expect(vertex.factsOf(session)).toEqual(YES);

    machine.pane = () => Promise.resolve([{ pid: 5, argv: onSubscription() }]);
    vertex.reattached(session);
    await reads();
    expect(vertex.factsOf(session)).toEqual({ vertex: true, vertexProcess: undefined });
    machine.run(5, onSubscription());
    await reads();
    expect(vertex.factsOf(session)).toEqual(UNPROTECTED);
  });

  it('is on Vertex again at once when the same process runs in it', async () => {
    write(A, promptLine(), vertexAnswer());
    const machine = new Machine();
    machine.run(4, onVertex());
    const { vertex, session, reads } = server(machine);
    await reads();
    vertex.reattached(session);
    expect(vertex.factsOf(session)).toEqual({ vertex: true, vertexProcess: undefined });
    await reads();
    expect(vertex.factsOf(session)).toEqual(YES);
  });
});
