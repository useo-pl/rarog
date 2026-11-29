// PreToolUse hook on SendMessage of the coordinator plugin. A message goes through only when the sender is the
// coordinator (the conversation in the marker .rarog/coordinator.md, in the process whose socket the marker names)
// and `to` is the address lib/address.mjs resolves for a thread of this project that is not abandoned: a merged
// thread still takes messages while its process lives. The address is `uds:<socket dir>/<pid>.sock`, compared as
// literal text. Every form with a name is refused, also with a ref: a name may change at any time and may belong to a
// session of another project. Everything else, and every error, is a deny that lists the threads' addresses. An
// exception that escapes exits non-zero, and hooks.json sets onFailure "block", so a crash or a timeout blocks the
// call as well.
import fs from 'node:fs';
import path from 'node:path';
import {
  projectPaths, pathProblem, readThreads, readMarker, processTable, commandHasSession,
} from '../lib/threads.mjs';
import { herdrView, threadAddresses } from '../lib/address.mjs';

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
  const addresses = threadAddresses(threads, { procs, view: herdrView() });
  const listed = () => `addresses of the threads of ${paths.main}: ${addresses.list()}; `
    + 'take the address from `rarog-coordinator status` right before each message';
  if (!to.startsWith('uds:')) {
    return `"${to}" is not a uds: address; a thread takes messages only at its uds: address, never at a name, a name `
      + `with a ref or a conversation id; ${listed()}`;
  }
  // the process named by the socket file decides which thread the address may belong to
  const match = /^(\d+)\.sock$/.exec(path.basename(to.slice('uds:'.length)));
  const proc = match ? procs.find((p) => p.pid === Number(match[1])) : null;
  const owners = proc ? threads.filter((t) => commandHasSession(proc.command, t.session)) : [];
  const owner = owners.find((t) => addresses.of(t).address === to) ?? owners[0];
  if (!owner) return `"${to}" is not the address of a live thread process of ${paths.main}; ${listed()}`;
  if (owner.abandoned) return `"${to}": thread "${owner.name}" is abandoned and takes no messages; ${listed()}`;
  const r = addresses.of(owner);
  if (r.address === to) return null;
  if (r.address) return `"${to}" is not the address of thread "${owner.name}", which is ${r.address}; ${listed()}`;
  return `"${to}": thread "${owner.name}" has no address (${r.reason}); ${listed()}`;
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
