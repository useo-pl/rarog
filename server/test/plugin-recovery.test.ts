/**
 * The coordinator plugin of a pane the server found rather than started (`server/src/sessions/plugin-recovery.ts`):
 *
 * - the parser accepts only argv the server itself builds (its closed set of flags) and then the `--plugin-dir` value
 *   equal to `<copy root>/<version>`, so flag text inside a prompt argument, after `--` or as another flag's value,
 *   another root, extra segments, `..` and a flag without a value give none;
 * - a session reads its own pane once per pane, conversation and set of registry pids, takes the one foreground
 *   process whose pid the registry lists for its conversation, and stays unknown on no match, several matches, no
 *   argv or a herdr error, asking the same pids again only after the retry delay;
 * - an answer holds while the registry lists its process or cannot tell, and drops to unknown when the registry lists
 *   the conversation without it;
 * - every change between a copy and none, and between two copies, is reported, after `pluginDirOf` returns.
 */
import { describe, expect, it } from 'vitest';
import type { SessionState } from '@rarog/shared';
import { pluginCopiesInUse } from '../src/sessions/coordinator-start.ts';
import { PANE_PROCESS_RETRY_MS, type PaneProcess } from '../src/sessions/pane-process.ts';
import { PluginRecovery, pluginDirInArgv, type PluginRecoverySession } from '../src/sessions/plugin-recovery.ts';
import { flush } from './helpers/manager-herdr-atrapy.ts';

const ROOT = '/var/lib/rarog/plugins/coordinator';
const CONVERSATION = 'f49530a2-0000-4000-8000-000000000001';
const OTHER = 'b2b2b2b2-0000-4000-8000-000000000003';
const PANE = 'w9:p72';

describe('pluginDirInArgv', () => {
  it.each([
    ['the two-element form of an older version', ['claude', '--resume', 'X', '--plugin-dir', `${ROOT}/1.1.2-beta.4`],
      `${ROOT}/1.1.2-beta.4`],
    ['a flag in the middle', ['claude', '--plugin-dir', `${ROOT}/1.1.2`, '--effort', 'high'], `${ROOT}/1.1.2`],
    ['the `=` form, which the server never writes', ['claude', `--plugin-dir=${ROOT}/1.0.0`, '--resume', 'X'], null],
    ['flag text after `--`', ['claude', '--resume', 'X', '--', `--plugin-dir=${ROOT}/1.0.0`], null],
    ['flag text after `--` as two elements', ['claude', '--resume', 'X', '--', '--plugin-dir', `${ROOT}/1.0.0`], null],
    ['flag text as the value of another flag', ['claude', '--resume', 'X', '--append-system-prompt',
      `--plugin-dir=${ROOT}/1.0.0`], null],
    ['a flag the server never writes before it', ['claude', '--append-system-prompt', 'x', '--plugin-dir',
      `${ROOT}/1.0.0`], null],
    ['a prompt after it', ['claude', '--resume', 'X', '--plugin-dir', `${ROOT}/1.0.0`, 'hello'], null],
    ['flag text inside a prompt argument', ['claude', '--resume', 'X', `Explain --plugin-dir ${ROOT}/1.0.0`], null],
    ['`=` text inside a prompt argument', ['claude', `Explain --plugin-dir=${ROOT}/1.0.0`], null],
    ['a segment past the version', ['claude', '--plugin-dir', `${ROOT}/1.0.0/extra`], null],
    ['the parent directory', ['claude', '--plugin-dir', `${ROOT}/..`], null],
    ['the root itself', ['claude', '--plugin-dir', ROOT], null],
    ['a trailing slash', ['claude', '--plugin-dir', `${ROOT}/1.1.2/`], null],
    ['another root', ['claude', '--plugin-dir', '/other/plugins/coordinator/1.0.0'], null],
    ['the root as the tail of a longer path', ['claude', '--plugin-dir', `/x${ROOT}/1.0.0`], null],
    ['the flag as the last element', ['claude', '--resume', 'X', '--plugin-dir'], null],
    ['no flag', ['claude', '--resume', 'X', '--effort', 'high'], null],
    ['another flag with the path', ['claude', '--add-dir', `${ROOT}/1.0.0`], null],
    ['a repeated flag, which the server never writes', ['claude', '--plugin-dir', '/other/1.0.0', '--plugin-dir',
      `${ROOT}/1.0.0`], null],
  ])('%s', (_name, argv, expected) => {
    expect(pluginDirInArgv(argv, ROOT)).toBe(expected);
  });

  it('a root with a space gives none, since the server never starts a coordinator from such a copy', () => {
    const root = '/opt/Application Support/rarog/plugins/coordinator';
    expect(pluginDirInArgv(['claude', '--plugin-dir', `${root}/1.1.2-beta.4`, '--effort', 'high'], root)).toBeNull();
  });
});

/** A found session (its plugin directory not known) of `conversation` in pane {@link PANE}. */
function found(conversation: string = CONVERSATION, state: SessionState = 'waiting-input'): PluginRecoverySession {
  return { id: 's1', state, engineSessionId: conversation, paneId: PANE, pluginDir: undefined };
}

type Mutable<T> = { -readonly [K in keyof T]: T[K] };

function recovery(opts: {
  pids: (conversation: string) => readonly number[] | null;
  /** Start of every process the registry lists; missing = the registry gives none. */
  startedAt?: () => number;
  pane: (paneId: string) => Promise<readonly PaneProcess[]>;
  now?: () => number;
}): { recovery: PluginRecovery; reads: string[]; changed: string[] } {
  const reads: string[] = [];
  const changed: string[] = [];
  const subject = new PluginRecovery({
    copyRoot: ROOT,
    readProcesses: (paneId) => { reads.push(paneId); return opts.pane(paneId); },
    changed: (id) => { changed.push(id); },
    ...(opts.now === undefined ? {} : { now: opts.now }),
  }, { cliProcesses: (id) => opts.pids(id)?.map((pid) => ({ pid, startedAt: opts.startedAt?.() })) ?? null });
  return { recovery: subject, reads, changed };
}

/** A Claude Code process `pid` of the conversation, with `version` as its plugin copy or none. */
const cli = (pid: number, version?: string): PaneProcess => ({
  pid,
  argv: ['claude', '--resume', CONVERSATION, ...(version === undefined ? [] : ['--plugin-dir', `${ROOT}/${version}`])],
});

/** The pane's foreground processes: a child process without argv, then `processes`. */
const pane = (...processes: PaneProcess[]): Promise<readonly PaneProcess[]> =>
  Promise.resolve([{ pid: 9001, argv: null }, ...processes]);

describe('PluginRecovery', () => {
  it('the pane\'s process of the conversation: one read, unknown until it ends, then its copy and one report',
    async () => {
      const { recovery: subject, reads, changed } = recovery({ pids: () => [4], pane: () => pane(cli(4, '1.1.2')) });
      const session = found();
      expect(subject.pluginDirOf(session)).toBeUndefined();
      expect(subject.pluginDirOf(session)).toBeUndefined();
      await flush();
      expect(subject.pluginDirOf(session)).toBe(`${ROOT}/1.1.2`);
      await flush();
      expect(reads).toEqual([PANE]);
      expect(changed).toEqual(['s1']);
    });

  it('a process without the plugin is known to run no copy and reports nothing', async () => {
    const { recovery: subject, changed } = recovery({ pids: () => [4], pane: () => pane(cli(4)) });
    const session = found();
    subject.pluginDirOf(session);
    await flush();
    expect(subject.pluginDirOf(session)).toBeNull();
    await flush();
    expect(changed).toEqual([]);
  });

  it.each<[string, () => Promise<readonly PaneProcess[]>]>([
    ['no foreground process the registry lists', () => pane(cli(5, '1.0.0'))],
    ['two foreground processes the registry lists', () => pane(cli(4, '1.0.0'), cli(7, '2.0.0'))],
    ['the process without argv', () => pane({ pid: 4, argv: null })],
    ['a herdr error', () => Promise.reject(new Error('herdr does not answer'))],
    ['a reader that throws', () => { throw new Error('socket closed'); }],
  ])('%s is unknown, and the same pids are asked again only after the retry delay', async (_name, read) => {
    let clock = 1_000;
    const { recovery: subject, reads, changed } = recovery({ pids: () => [4, 7], pane: read, now: () => clock });
    const session = found();
    subject.pluginDirOf(session);
    await flush();
    expect(subject.pluginDirOf(session)).toBeUndefined();
    await flush();
    expect(reads).toEqual([PANE]);
    clock += PANE_PROCESS_RETRY_MS - 1;
    subject.pluginDirOf(session);
    await flush();
    expect(reads).toEqual([PANE]);
    clock += 1;
    subject.pluginDirOf(session);
    await flush();
    expect(reads).toEqual([PANE, PANE]);
    expect(changed).toEqual([]);
  });

  it('a herdr hiccup costs the copy only until the retry', async () => {
    let clock = 1_000;
    let answer: () => Promise<readonly PaneProcess[]> = () => Promise.reject(new Error('herdr does not answer'));
    const { recovery: subject, changed } = recovery({ pids: () => [4], pane: () => answer(), now: () => clock });
    const session = found();
    subject.pluginDirOf(session);
    await flush();
    expect(subject.pluginDirOf(session)).toBeUndefined();
    answer = () => pane(cli(4, '1.1.2'));
    clock += PANE_PROCESS_RETRY_MS;
    subject.pluginDirOf(session);
    await flush();
    expect(subject.pluginDirOf(session)).toBe(`${ROOT}/1.1.2`);
    await flush();
    expect(changed).toEqual(['s1']);
  });

  it('another process of the conversation never lends its copy, and the copy cleanup keeps every copy', async () => {
    // The pane runs pid 4 from 1.0.0, whose registry file is gone; pid 7 of the same conversation runs from 2.0.0.
    const { recovery: subject, changed } = recovery({ pids: () => [7], pane: () => pane(cli(4, '1.0.0')) });
    const session = found();
    subject.pluginDirOf(session);
    await flush();
    expect(subject.pluginDirOf(session)).toBeUndefined();
    expect(pluginCopiesInUse([{ state: session.state, pluginDir: subject.pluginDirOf(session) }])).toBeNull();
    await flush();
    expect(changed).toEqual([]);
  });

  it('a copy lost through several processes is reported, and the process that follows is read', async () => {
    let pids = [4];
    let processes = pane(cli(4, '1.0.0'));
    const { recovery: subject, reads, changed } = recovery({ pids: () => pids, pane: () => processes });
    const session = found();
    subject.pluginDirOf(session);
    await flush();
    expect(subject.pluginDirOf(session)).toBe(`${ROOT}/1.0.0`);
    pids = [5, 6];
    processes = pane(cli(5));
    expect(subject.pluginDirOf(session)).toBeUndefined();
    expect(changed).toEqual(['s1']);
    await flush();
    expect(changed).toEqual(['s1', 's1']);
    pids = [5];
    expect(subject.pluginDirOf(session)).toBeNull();
    await flush();
    expect(changed).toEqual(['s1', 's1']);
    expect(reads).toEqual([PANE, PANE]);
  });

  it('a copy replaced by another is reported', async () => {
    let pids = [4];
    let processes = pane(cli(4, '1.0.0'));
    const { recovery: subject, changed } = recovery({ pids: () => pids, pane: () => processes });
    const session = found();
    subject.pluginDirOf(session);
    await flush();
    pids = [8];
    processes = pane(cli(8, '2.0.0'));
    subject.sweep([session]);
    await flush();
    expect(subject.pluginDirOf(session)).toBe(`${ROOT}/2.0.0`);
    await flush();
    expect(changed).toEqual(['s1', 's1', 's1']);
  });

  it('a new process that got the pid of the ended one is read again, and its copy is reported', async () => {
    let startedAt = 1_000;
    let processes = pane(cli(4, '1.0.0'));
    const { recovery: subject, reads, changed } = recovery({
      pids: () => [4], startedAt: () => startedAt, pane: () => processes,
    });
    const session = found();
    subject.pluginDirOf(session);
    await flush();
    expect(subject.pluginDirOf(session)).toBe(`${ROOT}/1.0.0`);
    startedAt = 2_000;
    processes = pane(cli(4, '2.0.0'));
    expect(subject.pluginDirOf(session)).toBeUndefined();
    await flush();
    expect(subject.pluginDirOf(session)).toBe(`${ROOT}/2.0.0`);
    await flush();
    expect(reads).toEqual([PANE, PANE]);
    expect(changed).toEqual(['s1', 's1', 's1']);
  });

  it('the report comes after `pluginDirOf` returns, so it may ask again without a loop', async () => {
    let pids = [4];
    const changed: (string | null | undefined)[] = [];
    const subject: PluginRecovery = new PluginRecovery({
      copyRoot: ROOT,
      readProcesses: () => pane(cli(4, '1.0.0')),
      changed: () => { changed.push(subject.pluginDirOf(session)); },
    }, { cliProcesses: () => pids.map((pid) => ({ pid })) });
    const session = found();
    subject.pluginDirOf(session);
    await flush();
    pids = [5];
    subject.pluginDirOf(session);
    expect(changed).toEqual([`${ROOT}/1.0.0`]);
    await flush();
    expect(changed).toEqual([`${ROOT}/1.0.0`, undefined]);
  });

  it('an unknown reading of the CLI registry keeps the copy found; a new conversation is read again', async () => {
    let pids: readonly number[] | null = [4];
    const { recovery: subject, reads, changed } = recovery({ pids: () => pids, pane: () => pane(cli(4, '1.0.0')) });
    const session: Mutable<PluginRecoverySession> = found();
    subject.pluginDirOf(session);
    await flush();
    pids = null;
    expect(subject.pluginDirOf(session)).toBe(`${ROOT}/1.0.0`);
    session.engineSessionId = OTHER;
    expect(subject.pluginDirOf(session)).toBeUndefined();
    pids = [4];
    subject.pluginDirOf(session);
    await flush();
    expect(reads).toEqual([PANE, PANE]);
    expect(changed).toEqual(['s1', 's1', 's1']);
  });

  it('a second process of the conversation keeps the answer of the process read', async () => {
    let pids = [4];
    const { recovery: subject, reads } = recovery({ pids: () => pids, pane: () => pane(cli(4, '1.0.0')) });
    const session = found();
    subject.pluginDirOf(session);
    await flush();
    pids = [4, 7];
    expect(subject.pluginDirOf(session)).toBe(`${ROOT}/1.0.0`);
    await flush();
    expect(reads).toEqual([PANE]);
  });

  it('a session started here, one whose process is gone, one without a conversation or pane read nothing',
    async () => {
      const { recovery: subject, reads, changed } = recovery({ pids: () => [4], pane: () => pane(cli(4, '1.0.0')) });
      expect(subject.pluginDirOf({ ...found(), pluginDir: null })).toBeNull();
      expect(subject.pluginDirOf({ ...found(), pluginDir: `${ROOT}/9.9.9` })).toBe(`${ROOT}/9.9.9`);
      expect(subject.pluginDirOf(found(CONVERSATION, 'done'))).toBeUndefined();
      expect(subject.pluginDirOf(found(CONVERSATION, 'resumable'))).toBeUndefined();
      expect(subject.pluginDirOf({ ...found(), engineSessionId: undefined })).toBeUndefined();
      expect(subject.pluginDirOf({ ...found(), paneId: undefined })).toBeUndefined();
      await flush();
      expect(reads).toEqual([]);
      expect(changed).toEqual([]);
    });

  it('the sweep after a registry reading starts the reads of the sessions it is given', async () => {
    const { recovery: subject, reads, changed } = recovery({ pids: () => [4], pane: () => pane(cli(4, '1.0.0')) });
    subject.sweep([found(), { ...found(), id: 's2', pluginDir: null }]);
    await flush();
    expect(reads).toEqual([PANE]);
    expect(changed).toEqual(['s1']);
  });
});
