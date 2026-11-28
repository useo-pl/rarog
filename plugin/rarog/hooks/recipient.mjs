// PreToolUse hook on SendMessage of the coordinator plugin. A message goes through only when the sender is the
// coordinator (the conversation in the marker .rarog/coordinator.md, in the process whose socket the marker names)
// and the recipient is an open thread of this project: a thread file without `merged` whose Claude Code process
// runs.
// Accepted forms of `to`: "[A] <name>" and "uds:<socket dir>/<pid>.sock", the socket of the thread's process in the
// sender's own socket directory. "[A] <name> [ref]" is refused: the ref names a process, not a thread, and may
// belong to a session of another project; with two sessions of one name the coordinator uses the uds: address from
// `rarog-coordinator status`. Everything else, and every error, is a deny. An exception that escapes exits non-zero,
// and hooks.json sets onFailure "block", so a crash or a timeout blocks the call as well.
import fs from 'node:fs';
import path from 'node:path';
import {
  THREAD_PREFIX, projectPaths, pathProblem, readThreads, readMarker, processTable, sessionPids, commandHasSession,
  socketAddress, socketDir,
} from '../lib/threads.mjs';

const isObject = (value) => value !== null && typeof value === 'object' && !Array.isArray(value);

/** Returns null to let the call through, or the reason of the deny. */
function verdict(input) {
  if (!isObject(input)) return 'the hook input is not a JSON object';
  if (input.tool_name !== 'SendMessage') return `the hook input is for ${JSON.stringify(input.tool_name)}, not SendMessage`;
  if (!isObject(input.tool_input)) return 'the hook input has no tool_input';
  const to = input.tool_input.to;
  if (typeof to !== 'string' || !to.trim()) return 'the message has no recipient';
  const cwd = input.cwd;
  if (typeof cwd !== 'string' || !path.isAbsolute(cwd)) return 'the hook input has no absolute cwd';
  const sender = process.env.CLAUDE_CODE_MESSAGING_SOCKET ?? '';
  if (!path.isAbsolute(sender)) return 'CLAUDE_CODE_MESSAGING_SOCKET is missing in the hook environment';
  let paths;
  try {
    paths = projectPaths(cwd);
  } catch {
    return `${cwd} is not inside a git repository with a main checkout`;
  }
  if (!fs.existsSync(paths.data)) return `there is no coordinator in this project (${paths.data} is missing)`;
  const problem = pathProblem(paths.main, paths.threads);
  if (problem) return `the coordinator directory is unsafe: ${problem}`;
  const marker = readMarker(paths.data);
  if (!marker) return 'there is no coordinator yet; the owner types /rarog:coordinator first';
  if (marker.error) return `the coordinator marker is damaged (${marker.error})`;
  if (marker.marker.conversation !== input.session_id) {
    return 'this conversation is not the coordinator (a copy); it does not message threads';
  }
  if (marker.marker.socket !== sender) {
    return `not the coordinator process: the marker names the socket ${marker.marker.socket}, this process has ${sender}; `
      + 'after a resume run `rarog-coordinator claim` (it records this process), then send again';
  }
  const { threads, errors } = readThreads(paths.threads, paths.main);
  if (errors.length) return `damaged thread files: ${errors.join('; ')}`;
  const procs = processTable();
  const open = threads.filter((t) => !t.merged).map((t) => ({ t, pids: sessionPids(procs, t.session) }));
  if (to.startsWith('uds:')) {
    const socket = to.slice('uds:'.length);
    const match = /^(\d+)\.sock$/.exec(path.basename(socket));
    let isSocket = false;
    try {
      isSocket = fs.lstatSync(socket).isSocket();
    } catch {
      // no such file
    }
    const exact = match && socket === path.join(socketDir(), match[0]);
    const proc = match ? procs.find((p) => p.pid === Number(match[1])) : null;
    if (exact && isSocket && proc && open.some(({ t }) => commandHasSession(proc.command, t.session))) return null;
  } else if (/^\[A\] .+ \[[0-9a-f]{4,16}\]$/.test(to)) {
    return `"${to}": the form "[A] <name> [ref]" is not accepted, because the ref may name a session of another `
      + 'project; write "[A] <name>", or, when two sessions share the name, the thread\'s uds: address from '
      + '`rarog-coordinator status`';
  } else {
    const named = /^\[A\] (.+)$/.exec(to);
    if (named && open.some(({ t, pids }) => t.name === named[1] && pids.length)) return null;
  }
  const reachable = open.filter(({ pids }) => pids.length).map(({ t, pids }) => {
    const address = socketAddress(pids[0]);
    return `"${THREAD_PREFIX}${t.name}"${address ? ` (${address})` : ''}`;
  });
  return `"${to}" is not an open thread of ${paths.main} with a running session; `
    + `open threads: ${reachable.join(', ') || 'none'}`;
}

let reason;
try {
  reason = verdict(JSON.parse(fs.readFileSync(0, 'utf8')));
} catch (error) {
  reason = `the recipient check failed (${error.message})`;
}
if (reason) {
  process.stdout.write(`${JSON.stringify({
    hookSpecificOutput: {
      hookEventName: 'PreToolUse',
      permissionDecision: 'deny',
      permissionDecisionReason: `rarog coordinator: ${reason}`,
    },
  })}\n`);
}
