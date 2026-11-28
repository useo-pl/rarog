/**
 * Protocol contract, coordination area: the project coordinator and its threads as a session summary carries them
 * (`docs/coordinator.md`, "Protocol contract").
 *
 * A coordinator is a session that starts threads, each one a session of its own on a branch in a worktree. The server
 * reads the thread files the coordinator writes and says per summary which role the session has and whether a thread
 * is ready to merge, merging or merged; the app derives none of it itself. A worktree session's summary also carries
 * `projectRoot`, the main checkout it belongs to, so the app can group it under its project. All fields are additive.
 *
 * Re-exported unchanged by `shared/src/protocol.ts`; code imports the names from there.
 */
import { z } from 'zod';

/**
 * `ready`: the coordinator's checks passed on the branch head, the worktree is clean and the thread is idle;
 * `merging`: the coordinator received Merge for this thread and works on it; `merged`: the branch is on `main`.
 */
export const THREAD_MERGE_STATES = ['ready', 'merging', 'merged'] as const;
export type ThreadMergeState = (typeof THREAD_MERGE_STATES)[number];

/** `not-merged`: `ready` again after a Merge that ended without a merge. */
export const THREAD_MERGE_OUTCOMES = ['not-merged'] as const;
export type ThreadMergeOutcome = (typeof THREAD_MERGE_OUTCOMES)[number];

/** The merge state of a thread; present only when it wins over the session state. */
export interface ThreadMerge {
  state: ThreadMergeState;
  /** Commits of the thread branch past its base. */
  commits: number;
  /** Files the branch changes against its base. */
  files: number;
  /** ISO moment the thread entered `state`. */
  since: string;
  outcome?: ThreadMergeOutcome;
}

/**
 * The role of a session in its project's coordination. `coordinator`: the session the owner launched as coordinator,
 * with the number of its open threads. `thread`: a session the coordinator started; `name` is the exact name from the
 * thread file (the app builds the Merge prompt from it, not from the label), `coordinatorId` the summary id of the
 * live coordinator (absent = no live coordinator). Absent field = an ordinary session.
 */
export type SessionCoordination =
  | { role: 'coordinator'; threads: number }
  | { role: 'thread'; name: string; coordinatorId?: string; merge?: ThreadMerge };

export const SESSION_COORDINATION_ROLES = ['coordinator', 'thread'] as const;

export const threadMergeSchema = z.object({
  state: z.enum(THREAD_MERGE_STATES),
  commits: z.number().int().nonnegative(),
  files: z.number().int().nonnegative(),
  since: z.string(),
  outcome: z.enum(THREAD_MERGE_OUTCOMES).optional(),
});

export const coordinatorRoleSchema = z.object({
  role: z.literal('coordinator'),
  threads: z.number().int().nonnegative(),
});

export const threadRoleSchema = z.object({
  role: z.literal('thread'),
  name: z.string().min(1),
  coordinatorId: z.string().min(1).optional(),
  merge: threadMergeSchema.optional(),
});

export const sessionCoordinationSchema = z.discriminatedUnion('role', [coordinatorRoleSchema, threadRoleSchema]);

type _CoordinationSchemaMatchesType =
  z.infer<typeof sessionCoordinationSchema> extends SessionCoordination ? true : never;
type _CoordinationTypeMatchesSchema =
  SessionCoordination extends z.infer<typeof sessionCoordinationSchema> ? true : never;
const _coordinationSchemaMatchesType: _CoordinationSchemaMatchesType = true;
const _coordinationTypeMatchesSchema: _CoordinationTypeMatchesSchema = true;
void _coordinationSchemaMatchesType;
void _coordinationTypeMatchesSchema;
