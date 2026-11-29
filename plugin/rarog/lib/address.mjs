// Shared by lib/coordinator.mjs and hooks/recipient.mjs: the messaging address of a thread, resolved from the
// conversation id in its thread file. A thread is its conversation, never its name: the owner may rename any session
// at any time, and a name may also belong to a session of another project. Claude Code 2.1.332 delivers SendMessage
// without a name only to `uds:<socket dir>/<pid>.sock`, so that is the only address the plugin hands out or lets
// through. herdr runs here only for reading (`agent list`, `pane process-info`).
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { sessionPids, socketAddress, socketDir } from './threads.mjs';

const HERDR = 'herdr';
// Each read of herdr gets at most this long, and all reads of one call together at most READ_BUDGET_MS, so the hook
// (30 s limit in hooks.json) always ends in time; herdr that does not answer in time counts as unreadable, and the
// argv decides.
const READ_TIMEOUT_MS = 5_000;
const READ_BUDGET_MS = 12_000;

const oneLine = (text) => String(text ?? '').replace(/\s+/g, ' ').trim();

/** Runs herdr; never throws. Returns { ok, json } (json null when the command prints none) or { ok: false, err }. */
export function herdr(args, timeoutMs = 120_000) {
  const r = spawnSync(HERDR, args, { encoding: 'utf8', timeout: timeoutMs, maxBuffer: 64 * 1024 * 1024 });
  if (r.error) return { ok: false, err: oneLine(r.error.message), timedOut: r.error.code === 'ETIMEDOUT' };
  if (r.status !== 0) return { ok: false, err: oneLine(`${r.stderr ?? ''} ${r.stdout ?? ''}`) || `exit ${r.status}` };
  let json = null;
  try {
    json = JSON.parse(r.stdout);
  } catch {
    // some commands print no JSON
  }
  return { ok: true, json };
}

/**
 * One reading of herdr for one call of the tool or the hook: the agent list once, the foreground processes of a pane
 * at most once per pane. Never throws: herdr unreadable gives `agents()` null with the reason in `error`, and a pane
 * whose processes cannot be read gives null. herdr that does not answer at all is not asked again in this call.
 */
export function herdrView({ budgetMs = READ_BUDGET_MS, now = Date.now } = {}) {
  let agents;
  let down = false;
  const deadline = now() + budgetMs;
  // The time left for the next read, or 0 when the budget is spent (herdr then counts as unreadable).
  const slice = () => Math.min(READ_TIMEOUT_MS, Math.max(0, deadline - now()));
  const panes = new Map();
  const view = {
    error: '',
    agents() {
      if (agents !== undefined) return agents;
      const ms = slice();
      const r = ms > 0 ? herdr(['agent', 'list'], ms) : { ok: false, err: 'the herdr read budget is spent' };
      agents = null;
      if (!r.ok) {
        view.error = `cannot read the herdr agent list (${r.err})`;
        down = true;
      } else if (!Array.isArray(r.json?.result?.agents)) {
        view.error = 'the herdr agent list has no result.agents';
      } else {
        agents = r.json.result.agents.filter((a) => a !== null && typeof a === 'object');
      }
      return agents;
    },
    /** Pids herdr names as the pane's foreground processes, or null when it cannot say. */
    panePids(pane) {
      if (typeof pane !== 'string' || !pane || down) return null;
      if (panes.has(pane)) return panes.get(pane);
      const ms = slice();
      if (ms <= 0) {
        down = true;
        return null;
      }
      const r = herdr(['pane', 'process-info', '--pane', pane], ms);
      if (r.timedOut) down = true;
      const info = r.ok ? r.json?.result?.process_info : null;
      let pids = null;
      if (info && typeof info === 'object') {
        pids = new Set();
        if (Number.isInteger(info.foreground_process_group_id)) pids.add(info.foreground_process_group_id);
        for (const p of Array.isArray(info.foreground_processes) ? info.foreground_processes : []) {
          if (Number.isInteger(p?.pid)) pids.add(p.pid);
        }
      }
      panes.set(pane, pids);
      return pids;
    },
  };
  return view;
}

const carries = (agent, session) => agent.agent_session?.value === session
  || (Array.isArray(agent.argv) && agent.argv.includes(session));

/**
 * The herdr agent whose pane runs `pid` in its foreground, or null when herdr cannot say (unreadable, or no pane of
 * an agent it lists runs that process). The panes that herdr ties to the conversation come first, so the usual case
 * asks herdr about one pane; the rest are asked only when that one does not run the process (after a /clear herdr
 * reports the new conversation id for the pane, and herdr 0.9.5 lists `argv` null for some starts).
 */
function agentOfPid(view, pid, session) {
  const agents = view.agents();
  if (!agents) return null;
  const first = agents.filter((a) => carries(a, session));
  const rest = agents.filter((a) => !carries(a, session) && a.agent === 'claude');
  for (const agent of [...first, ...rest]) {
    if (view.panePids(agent.pane_id)?.has(pid)) return agent;
  }
  return null;
}

/** The socket file's identity (device and inode), or '' when it is gone. */
function socketIdentity(pid) {
  try {
    const st = fs.lstatSync(path.join(socketDir(), `${pid}.sock`));
    return st.isSocket() ? `${st.dev}:${st.ino}` : '';
  } catch {
    return '';
  }
}

function pidAlive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return error.code === 'EPERM';
  }
}

/**
 * Whether the process checked before the herdr reads is still the one behind the socket: it runs and its socket is
 * the same file. A new Claude Code process that got the pid meanwhile binds a new socket file (another inode); a
 * process of another kind leaves the old file with no listener, so nothing is delivered to it. No second `ps`: on a
 * loaded machine one `ps` can take many seconds and the hook has 30.
 */
const unchangedSince = (pid, identity) => identity !== '' && pidAlive(pid) && socketIdentity(pid) === identity;

/**
 * The messaging address of the conversation `session`: exactly one live Claude Code process whose argv carries the id
 * (after --session-id or --resume), and its socket in this user's socket directory. Zero or several such processes,
 * or no socket, give no address. When herdr names that process's pane with another conversation id (the thread ran
 * /clear: process, socket and argv stay, the conversation is new), there is no address either, with the reason
 * "conversation changed". herdr unreadable, the process in no pane herdr lists, or herdr without a conversation id
 * for the pane (as for some seconds after a start): the argv decides.
 * Returns { address: 'uds:…' | null, reason, missing, pids, agent }: `missing` is '' with an address, else what is
 * missing ('process', 'processes' for more than one, 'socket', 'conversation'); `agent` is herdr's agent of that
 * process's pane, or null.
 */
export function resolveAddress(session, { procs, view, unchanged = unchangedSince }) {
  const pids = sessionPids(procs, session);
  const none = (missing, reason, agent = null) => ({ address: null, reason, missing, pids, agent });
  if (!pids.length) return none('process', 'no live process');
  if (pids.length > 1) {
    return none('processes', `${pids.length} live processes carry its conversation id (pid ${pids.join(', ')})`);
  }
  const [pid] = pids;
  const address = socketAddress(pid);
  if (!address) return none('socket', `no messaging socket ${path.join(socketDir(), `${pid}.sock`)}`);
  const identity = socketIdentity(pid);
  const agent = agentOfPid(view, pid, session);
  const herdrSession = agent?.agent_session?.value;
  if (typeof herdrSession === 'string' && herdrSession && herdrSession !== session) {
    return none('conversation', 'conversation changed', agent);
  }
  // The herdr reads above may take seconds; the process may have ended and its pid gone to another process meanwhile.
  if (!unchanged(pid, identity)) {
    return none('process', 'the process changed while herdr was read');
  }
  return { address, reason: '', missing: '', pids, agent };
}

/**
 * Resolves the threads' addresses once each for one call: `of(thread)` returns the resolveAddress result, and `list()`
 * the text that names every thread that takes messages by its address ("<name>: uds:…", a merged one marked) and
 * every open thread without one with the reason. Abandoned threads take no messages and are left out.
 */
export function threadAddresses(threads, { procs, view }) {
  const results = new Map();
  const of = (t) => {
    if (!results.has(t.session)) results.set(t.session, resolveAddress(t.session, { procs, view }));
    return results.get(t.session);
  };
  const list = () => {
    const parts = [];
    for (const t of threads) {
      if (t.abandoned) continue;
      const r = of(t);
      if (r.address) parts.push(`${t.name}${t.merged ? ' (merged)' : ''}: ${r.address}`);
      else if (!t.merged) parts.push(`${t.name}: no address (${r.reason})`);
    }
    return parts.join(', ') || 'none';
  };
  return { of, list };
}
