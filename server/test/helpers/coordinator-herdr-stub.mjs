// herdr stand-in for the coordinator plugin tests: `agent list`, `tab create`, `agent start`, `pane close`,
// `tab close`, `pane process-info`. State lives in the JSON file STUB_STATE, every call is appended to STUB_LOG as a
// JSON array. State knobs (set by the test): `busy` = number of `agent start` calls answered with agent_pane_busy,
// `notready` = number answered with agent_not_ready (the pane is listed without a session, as at a startup dialog),
// `closefail` = number of `pane close` calls that fail and leave the pane, `down` = every call fails, as when herdr
// does not answer. `pane process-info` names the agent's `pid` (set by the
// test) as the pane's foreground process, the shape herdr 0.9.5 gives; a pane without a pid has no foreground process.
import fs from 'node:fs';

const state = process.env.STUB_STATE;
const s = fs.existsSync(state)
  ? JSON.parse(fs.readFileSync(state, 'utf8'))
  : { agents: [], panes: {}, n: 0, busy: 0, notready: 0 };
const args = process.argv.slice(2);
fs.appendFileSync(process.env.STUB_LOG, `${JSON.stringify(args)}\n`);
const save = () => fs.writeFileSync(state, JSON.stringify(s));
const [group, cmd] = args;
const value = (list, flag) => (list.includes(flag) ? list[list.indexOf(flag) + 1] : undefined);

if (s.down) {
  console.error('{"error":{"code":"server_unavailable"}}');
  process.exit(1);
} else if (group === 'pane' && cmd === 'process-info') {
  const pane = value(args, '--pane');
  const agent = s.agents.find((a) => a.pane_id === pane);
  if (!agent && !s.panes[pane]) {
    console.error('{"error":{"code":"pane_not_found"}}');
    process.exit(1);
  }
  const pid = agent?.pid ?? null;
  console.log(JSON.stringify({
    id: 'cli:pane:process-info',
    result: {
      type: 'pane_process_info',
      process_info: {
        pane_id: pane, foreground_process_group_id: pid,
        foreground_processes: pid ? [{ pid, name: 'claude', argv0: 'claude', argv: null }] : [],
      },
    },
  }));
} else if (group === 'agent' && cmd === 'list') {
  console.log(JSON.stringify({ id: 'cli:agent:list', result: { agents: s.agents } }));
} else if (group === 'tab' && cmd === 'create') {
  s.n += 1;
  const tab = `wT:t${s.n}`;
  const pane = `wT:p${s.n}`;
  s.panes[pane] = { tab, cwd: value(args, '--cwd') };
  save();
  console.log(JSON.stringify({ result: { tab: { tab_id: tab }, root_pane: { pane_id: pane } } }));
} else if (group === 'agent' && cmd === 'start') {
  const pane = value(args, '--pane');
  if (s.busy > 0) {
    s.busy -= 1;
    save();
    console.error('{"error":{"code":"agent_pane_busy"}}');
    process.exit(1);
  }
  if (s.notready > 0) {
    s.notready -= 1;
    s.agents.push({
      agent: 'claude', name: args[2], pane_id: pane, tab_id: s.panes[pane].tab, cwd: s.panes[pane].cwd,
      foreground_cwd: s.panes[pane].cwd, agent_status: 'unknown', agent_session: null, argv: null,
    });
    save();
    console.error('{"error":{"code":"agent_not_ready"}}');
    process.exit(1);
  }
  const rest = args.slice(args.indexOf('--') + 1);
  const session = value(rest, '--session-id') ?? value(rest, '--resume');
  const cwd = s.panes[pane].cwd;
  s.agents.push({
    agent: 'claude', name: args[2], pane_id: pane, tab_id: s.panes[pane].tab, cwd,
    foreground_cwd: `${cwd}/.claude/worktrees/${value(rest, '--worktree')}`, agent_status: 'idle',
    agent_session: { agent: 'claude', kind: 'id', source: 'herdr:claude', value: session },
    terminal_title_stripped: value(rest, '--name'), argv: ['claude', ...rest],
  });
  save();
  console.log(JSON.stringify({ result: { agent_started: { argv: ['claude', ...rest] } } }));
} else if (group === 'pane' && cmd === 'close') {
  if (s.closefail > 0) {
    s.closefail -= 1;
    save();
    console.error('{"error":{"code":"internal_error"}}');
    process.exit(1);
  }
  for (const agent of s.agents.filter((a) => a.pane_id === args[2])) {
    if (agent.pid) {
      try {
        process.kill(agent.pid);
      } catch {
        // already gone
      }
    }
  }
  s.agents = s.agents.filter((a) => a.pane_id !== args[2]);
  save();
  console.log('{"type":"ok"}');
} else if (group === 'tab' && cmd === 'close') {
  s.agents = s.agents.filter((a) => a.tab_id !== args[2]);
  save();
  console.log('{"type":"ok"}');
} else {
  console.error(`stub: unsupported ${args.join(' ')}`);
  process.exit(2);
}
