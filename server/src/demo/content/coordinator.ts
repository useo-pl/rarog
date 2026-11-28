/**
 * The coordinator scene of the demo: project `atlas` with a coordinator and six threads, each in its own worktree
 * under the project, one per group of the coordinator's dot line (failed, two waiting, done, working, idle). The
 * structure (ids, states, worktree paths, merge states and numbers) is here once; `en.ts` and `pl.ts` give the text.
 *
 * The seeds carry the role fields of the summary as the server derives them from the thread files: `merge` only
 * where it wins over the session state, `coordinatorId` = the coordinator seed, `threads` = the threads not merged.
 * `en` and `pl` start the scene after the 8 sessions of the roles in their `seeds`.
 */
import type { DemoSeed } from '../seeds.ts';
import type { DemoSeedKit } from './types.ts';

const MIN = 60_000;

/** Project of the scene, next to the demo projects of the roles; not in the New Session picker. */
export const DEMO_COORDINATOR_PROJECT = 'atlas';

/** Threads of the scene in list order; the key is also the branch, the worktree directory and the id suffix. */
export const DEMO_THREAD_KEYS = [
  'fix-checkout', 'rate-limits', 'invoice-export', 'search-index', 'release-notes', 'login-copy',
] as const;
export type DemoThreadKey = (typeof DEMO_THREAD_KEYS)[number];

/** Text of one thread: its name from the thread file, the coordinator's brief, the last answer and its summary. */
export interface DemoThreadText {
  /** ASCII letters, digits, single spaces and hyphens, up to 24 characters and 4 words (the thread file rule). */
  readonly name: string;
  readonly brief: string;
  readonly reply: string;
  readonly summary: string;
}

/** Text of the scene in one language. */
export interface DemoCoordinatorText {
  readonly coordinator: { readonly label: string; readonly prompt: string; readonly reply: string; readonly summary: string };
  readonly threads: Readonly<Record<DemoThreadKey, DemoThreadText>>;
  /** The shell command the `rate-limits` thread waits to run. */
  readonly permissionCommand: string;
}

/** The coordinator and its threads in the order of {@link DEMO_THREAD_KEYS}. */
export function coordinatorSeeds(kit: DemoSeedKit, text: DemoCoordinatorText): DemoSeed[] {
  const root = `${kit.project('main').replace(/\/[^/]+$/u, '')}/${DEMO_COORDINATOR_PROJECT}`;
  const coordinatorId = 'demo-atlas-coordinator';
  const since = (agoMs: number): string => new Date(kit.now - agoMs).toISOString();
  const threads = DEMO_THREAD_KEYS.map((key) => threadSeed(kit, root, coordinatorId, key, text, since));
  const open = threads.filter((seed) => seed.coordination?.role === 'thread' && seed.coordination.merge?.state !== 'merged');

  const coordinator: DemoSeed = {
    id: coordinatorId,
    model: 'claude-opus-4-6',
    effort: 'high',
    cwd: root,
    title: DEMO_COORDINATOR_PROJECT,
    label: text.coordinator.label,
    // Waits for input, so the Merge of a card reaches it as a prompt.
    state: 'waiting-input',
    stateSinceAgoMs: 4 * MIN,
    createdAtAgoMs: 180 * MIN,
    lastActivityAgoMs: 4 * MIN,
    branch: 'main',
    lastSummary: text.coordinator.summary,
    coordination: { role: 'coordinator', threads: open.length },
    messages: [
      { role: 'user', agoMs: 180 * MIN, blocks: kit.text(text.coordinator.prompt) },
      { role: 'assistant', agoMs: 4 * MIN, blocks: kit.text(text.coordinator.reply) },
    ],
    // A live driver, so a Merge sent to the coordinator in the demo starts a turn.
    live: { kind: 'idle' },
  };
  return [coordinator, ...threads];
}

/** Per-thread structure: state, clocks, merge state and numbers. */
const THREADS: Readonly<Record<DemoThreadKey, {
  readonly state: DemoSeed['state'];
  readonly agoMs: number;
  readonly createdAgoMs: number;
  readonly dirtyCount?: number;
  readonly merge?: { readonly state: 'ready' | 'merging' | 'merged'; readonly commits: number; readonly files: number };
}>> = {
  // Checks passed on the branch head, clean worktree, idle session: ready to merge.
  'fix-checkout': { state: 'waiting-input', agoMs: 6 * MIN, createdAgoMs: 150 * MIN, merge: { state: 'ready', commits: 3, files: 6 } },
  'rate-limits': { state: 'waiting-permission', agoMs: 2 * MIN, createdAgoMs: 140 * MIN, dirtyCount: 2 },
  'invoice-export': { state: 'error', agoMs: 12 * MIN, createdAgoMs: 130 * MIN, dirtyCount: 1 },
  'search-index': { state: 'running', agoMs: 40_000, createdAgoMs: 90 * MIN, dirtyCount: 4 },
  // A finished turn whose branch has no passed checks yet: an unread result, no merge state.
  'release-notes': { state: 'waiting-input', agoMs: 9 * MIN, createdAgoMs: 70 * MIN, dirtyCount: 1 },
  'login-copy': { state: 'done', agoMs: 35 * MIN, createdAgoMs: 170 * MIN, merge: { state: 'merged', commits: 2, files: 3 } },
};

function threadSeed(
  kit: DemoSeedKit, root: string, coordinatorId: string, key: DemoThreadKey, scene: DemoCoordinatorText,
  since: (agoMs: number) => string,
): DemoSeed {
  const shape = THREADS[key];
  const text = scene.threads[key];
  const id = `demo-atlas-${key}`;
  const merge = shape.merge === undefined ? undefined : { ...shape.merge, since: since(shape.agoMs) };
  const seed: DemoSeed = {
    id,
    model: 'claude-opus-4-6',
    effort: 'high',
    cwd: `${root}/.claude/worktrees/${key}`,
    title: key,
    label: text.name,
    state: shape.state,
    stateSinceAgoMs: shape.agoMs,
    createdAtAgoMs: shape.createdAgoMs,
    lastActivityAgoMs: shape.agoMs,
    branch: key,
    ...(shape.dirtyCount === undefined ? {} : { dirtyCount: shape.dirtyCount }),
    lastSummary: text.summary,
    projectRoot: root,
    coordination: {
      role: 'thread', name: text.name, coordinatorId, ...(merge === undefined ? {} : { merge }),
    },
    messages: [
      { role: 'user', agoMs: shape.createdAgoMs, blocks: kit.text(text.brief) },
      { role: 'assistant', agoMs: shape.agoMs, blocks: kit.text(text.reply) },
    ],
  };
  if (shape.state === 'waiting-permission') {
    const permId = `demo-perm-${key}`;
    seed.permission = kit.shellPermission(permId, scene.permissionCommand, shape.agoMs);
    // A driver that holds the card, so Allow and Deny reach it in the demo.
    seed.live = { kind: 'awaiting-permission', reqId: permId };
  }
  // A turn in progress, so Stop works on it in the demo; a thread waiting for input takes a message like any other
  // demo session, because the server refuses a send to a session without a driver.
  if (shape.state === 'running' || shape.state === 'waiting-input') seed.live = { kind: 'idle' };
  return seed;
}
