/**
 * Session follow (`server/src/herdr/session-follow.ts`): a pane whose Claude Code process moved to a conversation X
 * that herdr does not know (herdr still holds R) gets X reported to herdr only on proof: the pane's one foreground
 * process names X in the CLI process registry, and the head of X's transcript file holds a record forked from R.
 *
 * The heads in `fixtures/session-follow/` are synthetic, in the record shape measured on Claude Code 2.1.337:
 * `branch-head.jsonl` after `/branch` (the first copied record, line 2, ends with `forkedFrom`), `account-copy-head`
 * after the copy of a session onto another account (the same `forkedFrom` from line 2), `fork-session-head` after
 * `--resume <id> --fork-session` (no `forkedFrom`, a `derived-from` record with `via: "fork"`; herdr learns that id
 * from its own hook, so no report is due). herdr, the registry and the pane processes are stand-ins; the report goes
 * through the real `reportAgentSession` into a recording requester.
 */
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { foreign } from '@rarog/shared/sentences';
import type { CliRegistry, CliRegistryEntry } from '../src/cli-version.ts';
import { projectSlug } from '../src/cli-store.ts';
import type { HerdrAuditEvent } from '../src/herdr/audit.ts';
import { reportAgentSession } from '../src/herdr/client.ts';
import type { HerdrRequester } from '../src/herdr/client.ts';
import { SESSION_FOLLOW_MAX_ATTEMPTS, SessionFollow } from '../src/herdr/session-follow.ts';
import { HerdrReadOnlyError } from '../src/herdr/types.ts';
import type { HerdrAgent, HerdrAgentInfo } from '../src/herdr/types.ts';

const FIXTURES = join(import.meta.dirname, 'fixtures', 'session-follow');
const R = '5b0c1e2d-3f4a-4b5c-8d6e-7f8091a2b3c4';
const X = '9e8d7c6b-5a49-4382-a716-0f1e2d3c4b5a';
const OTHER = '0f1e2d3c-4b5a-4697-8877-665544332211';
const PANE = 'w1:p1';
const CWD = '/Users/u/project';
const OUTSIDE = '/Volumes/scratch/project';
const PID = 4242;
const NOW_MS = 1_765_000_000_000;

/** The body herdr's own SessionStart hook sends, without `resume_argv`. */
const BODY_KEYS = [
  'agent', 'agent_session_id', 'agent_session_path', 'pane_id', 'seq', 'session_start_source', 'source',
];

const roots: string[] = [];

afterEach(() => {
  for (const root of roots.splice(0)) rmSync(root, { recursive: true, force: true });
});

function registryOf(pairs: readonly (readonly [number, string])[]): CliRegistry {
  const registry = new Map<string, CliRegistryEntry[]>();
  for (const [pid, sessionId] of pairs) {
    const entry: CliRegistryEntry = { pid, version: '2.1.337', status: 'idle' };
    registry.set(sessionId, [...(registry.get(sessionId) ?? []), entry]);
  }
  return registry;
}

function agentOf(over: Partial<HerdrAgent> = {}): HerdrAgent {
  return {
    key: 'k1', paneId: PANE, tabId: 'w1:t1', agentSessionId: R, engine: 'claude', termId: null, cwd: CWD,
    status: 'idle', title: '', stateChangeSeq: 7, launchedByRarog: false, interactiveReady: true,
    mode: 'auto', modeReadAt: 0, inScope: true, ...over,
  };
}

interface Rig {
  readonly follow: SessionFollow;
  readonly root: string;
  /** What `agent.get` of the pane answers: its session, directory and engine. */
  readonly herdr: { session: string; cwd: string; engine: 'claude' | 'codex' };
  /** Whether herdr applies a report (its answer is `ok` either way). */
  accepts: boolean;
  /** The error the report rejects with after herdr applied it (an answer lost on the way), or `null`. */
  reportError: Error | null;
  pids: readonly number[] | Error;
  registry: CliRegistry | null | Error;
  /** Runs at each `agent.get`, before it answers. */
  onGet: (() => void) | null;
  /** The clock `now` reads, in milliseconds. */
  clock: number;
  /** Milliseconds each registry reading takes on the clock. */
  tick: number;
  /** The clock at the start of each registry reading. */
  readonly readAt: number[];
  readonly unlisted: Set<string>;
  readonly sent: { method: string; params: Record<string, unknown> }[];
  readonly calls: string[];
  readonly logs: string[];
  readonly audits: HerdrAuditEvent[];
  readonly confirmed: string[];
  /** Puts a fixture head (or the given text) at the transcript path of X. */
  head(fixture: string, text?: string): string;
}

function rig(opts: { sendEnabled?: boolean } = {}): Rig {
  const root = mkdtempSync(join(tmpdir(), 'sf-'));
  roots.push(root);
  const state = {
    herdr: { session: R, cwd: CWD, engine: 'claude' as 'claude' | 'codex' },
    accepts: true,
    reportError: null as Error | null,
    pids: [PID, PID + 1, PID + 2] as readonly number[] | Error,
    registry: registryOf([[PID, X]]) as CliRegistry | null | Error,
    onGet: null as (() => void) | null,
    clock: NOW_MS,
    tick: 0,
    readAt: [] as number[],
    unlisted: new Set<string>(),
    sent: [] as { method: string; params: Record<string, unknown> }[],
    calls: [] as string[],
    logs: [] as string[],
    audits: [] as HerdrAuditEvent[],
    confirmed: [] as string[],
  };
  const requester: HerdrRequester = {
    request: (method, params) => {
      state.calls.push('report');
      state.sent.push({ method, params });
      if (state.accepts) state.herdr.session = String(params['agent_session_id']);
      return state.reportError === null ? Promise.resolve({ type: 'ok' }) : Promise.reject(state.reportError);
    },
  };
  const info = (): HerdrAgentInfo => ({
    ...agentOf(), agentSessionId: state.herdr.session, cwd: state.herdr.cwd, engine: state.herdr.engine,
  });
  const follow = new SessionFollow({
    sendEnabled: opts.sendEnabled ?? true,
    projectsRoot: root,
    now: () => state.clock,
    readRegistry: () => {
      state.calls.push('registry');
      state.readAt.push(state.clock);
      state.clock += state.tick;
      const registry = state.registry;
      if (registry instanceof Error) return Promise.reject(registry);
      return Promise.resolve({ registry, unlistedSessions: state.unlisted });
    },
  }, {
    getAgent: (paneId) => {
      state.calls.push('agent.get');
      expect(paneId).toBe(PANE);
      state.onGet?.();
      return Promise.resolve(info());
    },
    panePids: (paneId) => {
      state.calls.push('process_info');
      expect(paneId).toBe(PANE);
      return state.pids instanceof Error ? Promise.reject(state.pids) : Promise.resolve(state.pids);
    },
    report: (report) => reportAgentSession(requester, report),
    inScope: (fresh) => fresh.engine === 'claude' && fresh.cwd.startsWith('/Users/u/'),
    confirmed: (paneId) => { state.confirmed.push(paneId); },
    audit: { log: (event) => { state.audits.push(event); }, flush: () => Promise.resolve() },
    log: (line) => { state.logs.push(line); },
  });
  return Object.assign(state, {
    follow,
    root,
    head(fixture: string, text?: string): string {
      const dir = join(root, projectSlug(CWD));
      mkdirSync(dir, { recursive: true });
      const path = join(dir, `${X}.jsonl`);
      if (text === undefined) copyFileSync(join(FIXTURES, fixture), path);
      else writeFileSync(path, text);
      return path;
    },
  });
}

describe('session follow: the report on proof', () => {
  it.each(['branch-head.jsonl', 'account-copy-head.jsonl'])(
    '%s: X is reported for the pane with exactly the hook body, confirmed, logged and audited', async (fixture) => {
      const r = rig();
      const path = r.head(fixture);

      await r.follow.check([agentOf()]);

      expect(r.calls).toEqual(['registry', 'process_info', 'agent.get', 'registry', 'report', 'agent.get']);
      expect(r.sent).toHaveLength(1);
      const [{ method, params }] = r.sent as [{ method: string; params: Record<string, unknown> }];
      expect(method).toBe('pane.report_agent_session');
      expect(Object.keys(params).sort()).toEqual(BODY_KEYS);
      expect(params).toEqual({
        pane_id: PANE, source: 'herdr:claude', agent: 'claude', seq: NOW_MS * 1_000_000,
        agent_session_id: X, agent_session_path: path, session_start_source: 'resume',
      });
      expect(Number.isInteger(params['seq'])).toBe(true);
      expect(r.confirmed).toEqual([PANE]);
      expect(r.logs.filter((line) => line.includes('reported'))).toHaveLength(1);
      expect(r.audits).toEqual([expect.objectContaining({
        key: 'k1', paneId: PANE, cwd: CWD, method: 'report_session', mode: 'auto',
        engineSessionId: X, fromSessionId: R,
      })]);
    },
  );

  it('the closed pair is not processed again: the next pass sends nothing and reads no process', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    await r.follow.check([agentOf()]);
    r.calls.length = 0;

    // The supervisor may still hold R until its refresh lands, and then holds X: neither costs a read or a report.
    await r.follow.check([agentOf()]);
    await r.follow.check([agentOf({ agentSessionId: X })]);

    expect(r.calls).toEqual(['registry', 'registry']);
    expect(r.sent).toHaveLength(1);
  });

  it('the fresh read before the write already shows X: nothing is sent and the supervisor refreshes the pane', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    r.herdr.session = X;

    await r.follow.check([agentOf()]);

    expect(r.sent).toEqual([]);
    expect(r.confirmed).toEqual([PANE]);
  });
});

describe('session follow: the registry read again right before the write', () => {
  it('the pane\'s process went back to R (`/resume R`) after the pass read the registry: no report, no audit, '
    + 'one log line, no second `process_info`', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    // herdr still holds R, so the fresh `agent.get` alone cannot tell; the registry now names R for the pane's pid.
    r.onGet = () => { r.registry = registryOf([[PID, R]]); };

    await r.follow.check([agentOf()]);

    expect(r.calls).toEqual(['registry', 'process_info', 'agent.get', 'registry']);
    expect(r.sent).toEqual([]);
    expect(r.audits).toEqual([]);
    expect(r.confirmed).toEqual([]);
    expect(r.logs).toHaveLength(1);
  });

  it('the report\'s `seq` is the time the second registry reading started, not the time it answered', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    r.tick = 1_000;

    await r.follow.check([agentOf()]);

    expect(r.readAt).toHaveLength(2);
    expect(r.sent[0]?.params['seq']).toBe((r.readAt[1] ?? 0) * 1_000_000);
  });
});

describe('session follow: no proof, no report', () => {
  it('a head without a record forked from R (`--fork-session`): nothing, one log line over two passes', async () => {
    const r = rig();
    r.head('fork-session-head.jsonl');

    await r.follow.check([agentOf()]);
    await r.follow.check([agentOf()]);

    expect(r.sent).toEqual([]);
    expect(r.logs).toHaveLength(1);
    expect(r.calls).toEqual(['registry', 'process_info', 'registry']);
  });

  it('a head of the first line only: no proof and one log line; the forked record appended later is read at the next '
    + 'pass and leads to the report', async () => {
    const r = rig();
    const full = readFileSync(join(FIXTURES, 'branch-head.jsonl'), 'utf8');
    r.head('', full.slice(0, full.indexOf('\n') + 1));

    await r.follow.check([agentOf()]);
    await r.follow.check([agentOf()]);
    expect(r.sent).toEqual([]);
    expect(r.logs).toHaveLength(1);
    expect(r.calls.filter((call) => call === 'process_info')).toHaveLength(1);

    r.head('branch-head.jsonl');
    await r.follow.check([agentOf()]);
    expect(r.sent).toHaveLength(1);
    expect(r.logs.filter((line) => line.includes('no proof'))).toHaveLength(1);
  });

  it('a head forked from another conversation than the one herdr holds: nothing', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    r.herdr.session = OTHER;

    await r.follow.check([agentOf({ agentSessionId: OTHER })]);

    expect(r.sent).toEqual([]);
    expect(r.logs).toHaveLength(1);
  });

  it('a record forked from R that belongs to another conversation is no proof', async () => {
    const r = rig();
    const line = (sessionId: string): string => JSON.stringify({
      type: 'user', sessionId, forkedFrom: { sessionId: R, messageUuid: 'b0000000-0000-4000-8000-000000000001' },
    });
    r.head('', `${line(OTHER)}\n${line(OTHER)}\n`);

    await r.follow.check([agentOf()]);

    expect(r.sent).toEqual([]);
  });

  it('the first record forked from R ends past the 64 KB head: nothing', async () => {
    const r = rig();
    const big = JSON.stringify({
      type: 'attachment', attachment: { content: 'x'.repeat(70 * 1024) }, sessionId: X,
      forkedFrom: { sessionId: R, messageUuid: 'b0000000-0000-4000-8000-000000000001' },
    });
    r.head('', `${JSON.stringify({ type: 'session-owner', sessionId: X })}\n${big}\n${big}\n`);

    await r.follow.check([agentOf()]);

    expect(r.sent).toEqual([]);
  });

  it('no transcript file of X: nothing and a log line; the file asked again at the next pass leads to the report',
    async () => {
      const r = rig();

      await r.follow.check([agentOf()]);
      expect(r.sent).toEqual([]);
      expect(r.logs).toHaveLength(1);

      r.head('branch-head.jsonl');
      await r.follow.check([agentOf()]);
      expect(r.sent).toHaveLength(1);
    });
});

describe('session follow: R alive or the process unknown', () => {
  it('the registry lists a live process of R (X = R): nothing, without `process_info`', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    r.registry = registryOf([[PID, R]]);

    await r.follow.check([agentOf()]);

    expect(r.calls).toEqual(['registry']);
  });

  it('a live process still writes R without its registry file: nothing, without `process_info`', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    r.unlisted.add(R);

    await r.follow.check([agentOf()]);

    expect(r.calls).toEqual(['registry']);
  });

  it.each<[string, (r: Rig) => void]>([
    ['no foreground pid is in the registry', (r) => { r.pids = [PID + 7, PID + 8]; }],
    ['two foreground processes are in the registry', (r) => {
      r.registry = registryOf([[PID, X], [PID + 1, OTHER]]);
    }],
    ['`process_info` fails', (r) => { r.pids = new Error('herdr down'); }],
    ['the registry is unknown', (r) => { r.registry = null; }],
    ['the registry read fails', (r) => { r.registry = new Error('read failed'); }],
  ])('%s: nothing ("don\'t know")', async (_name, setup) => {
    const r = rig();
    r.head('branch-head.jsonl');
    setup(r);

    await r.follow.check([agentOf()]);

    expect(r.sent).toEqual([]);
    expect(r.calls).not.toContain('agent.get');
  });

  it('the same unclear process answer is not asked again until the registry changes', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    r.pids = [PID + 7];

    await r.follow.check([agentOf()]);
    await r.follow.check([agentOf()]);
    expect(r.calls.filter((call) => call === 'process_info')).toHaveLength(1);

    r.registry = registryOf([[PID, X], [PID + 7, X]]);
    r.pids = [PID + 7];
    await r.follow.check([agentOf()]);
    expect(r.calls.filter((call) => call === 'process_info')).toHaveLength(2);
    expect(r.sent).toHaveLength(1);
  });

  it('a failed process read is asked again at the next pass without a registry change, and leads to the report',
    async () => {
      const r = rig();
      r.head('branch-head.jsonl');
      r.pids = new Error('timeout');

      await r.follow.check([agentOf()]);
      expect(r.sent).toEqual([]);

      r.pids = [PID];
      await r.follow.check([agentOf()]);
      expect(r.calls.filter((call) => call === 'process_info')).toHaveLength(2);
      expect(r.sent).toHaveLength(1);
    });
});

describe('session follow: work area and the write channel', () => {
  it('a pane outside the work area: nothing, no registry read and no `process_info`', async () => {
    const r = rig();
    r.head('branch-head.jsonl');

    await r.follow.check([agentOf({ inScope: false, cwd: OUTSIDE })]);
    await r.follow.check([agentOf({ engine: 'codex', inScope: false })]);

    expect(r.calls).toEqual([]);
  });

  it('a `cd` out of the work area before the write: nothing sent', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    r.herdr.cwd = OUTSIDE;

    await r.follow.check([agentOf()]);

    expect(r.sent).toEqual([]);
    expect(r.confirmed).toEqual([]);
  });

  it('`RAROG_HERDR_SEND=0`: nothing, no reads, one log line over two passes', async () => {
    const r = rig({ sendEnabled: false });
    r.head('branch-head.jsonl');

    await r.follow.check([agentOf()]);
    await r.follow.check([agentOf()]);

    expect(r.calls).toEqual([]);
    expect(r.logs).toHaveLength(1);
  });
});

describe('session follow: herdr keeps R', () => {
  it('herdr skips the report: a refusal line per pass, a retry at each pass, one warning after the third attempt',
    async () => {
      const r = rig();
      r.head('branch-head.jsonl');
      r.accepts = false;

      for (let pass = 0; pass < SESSION_FOLLOW_MAX_ATTEMPTS + 2; pass += 1) await r.follow.check([agentOf()]);

      expect(SESSION_FOLLOW_MAX_ATTEMPTS).toBe(3);
      expect(r.sent).toHaveLength(SESSION_FOLLOW_MAX_ATTEMPTS);
      expect(r.audits).toHaveLength(SESSION_FOLLOW_MAX_ATTEMPTS);
      expect(r.confirmed).toEqual([]);
      expect(r.logs.filter((line) => line.includes('still holds'))).toHaveLength(SESSION_FOLLOW_MAX_ATTEMPTS);
      expect(r.logs.filter((line) => line.includes('gave up'))).toHaveLength(1);
    });

  it('a refused write (read-only socket) is logged and counts as an attempt', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    const follow = new SessionFollow({
      sendEnabled: true, projectsRoot: r.root, readRegistry: () => Promise.resolve({ registry: registryOf([[PID, X]]) }),
    }, {
      getAgent: () => Promise.resolve({ ...agentOf() }),
      panePids: () => Promise.resolve([PID]),
      report: () => Promise.reject(new HerdrReadOnlyError(foreign('read-only'))),
      inScope: () => true,
      confirmed: (paneId) => { r.confirmed.push(paneId); },
      audit: { log: () => {}, flush: () => Promise.resolve() },
      log: (line) => { r.logs.push(line); },
    });

    for (let pass = 0; pass < SESSION_FOLLOW_MAX_ATTEMPTS + 1; pass += 1) await follow.check([agentOf()]);

    expect(r.confirmed).toEqual([]);
    expect(r.logs.filter((line) => line.includes('failed'))).toHaveLength(SESSION_FOLLOW_MAX_ATTEMPTS);
  });

  it('a report that rejects after herdr applied it is audited once, and the next pass confirms X', async () => {
    const r = rig();
    r.head('branch-head.jsonl');
    r.reportError = new Error('timeout');

    await r.follow.check([agentOf()]);
    r.reportError = null;
    await r.follow.check([agentOf()]);

    expect(r.sent).toHaveLength(1);
    expect(r.audits).toEqual([expect.objectContaining({
      paneId: PANE, method: 'report_session', engineSessionId: X, fromSessionId: R,
    })]);
    expect(r.confirmed).toEqual([PANE]);
  });

  it('one pass at a time: a check while a pass runs does nothing', async () => {
    const r = rig();
    r.head('branch-head.jsonl');

    await Promise.all([r.follow.check([agentOf()]), r.follow.check([agentOf()])]);

    expect(r.calls.filter((call) => call === 'process_info')).toHaveLength(1);
    expect(r.sent).toHaveLength(1);
  });
});
