/**
 * The branch diff routes of a coordinator's thread (`GET /api/sessions/:id/branch-diff/files` and
 * `…/branch-diff/file?path=…`): the scope gate of the session diff, the main checkout of the session read fresh, then
 * the collectors of `git-branch-diff.ts`. A session that is no thread of a project, or whose branch has no base, gets a
 * refusal with a sentence (400 `bad-request`); git failures and bad paths throw `DiffError` with the codes of the
 * session diff routes. The demo answers from its fixed data. It runs no git itself and does not import `manager.ts`.
 */
import { DIFF_BAD_PATH_ERROR, DIFF_FILE_NOT_FOUND_ERROR } from '@rarog/shared';
import type { DiffFilePatch } from '@rarog/shared';
import type { BranchDiffFileList } from '@rarog/shared/rest';
import { say } from '@rarog/shared/sentences';
import type { WorkAreaDisk } from '../folder-gate/disk.ts';
import { type BranchDiffRefusal, collectBranchDiffFile, collectBranchDiffList } from '../git-branch-diff.ts';
import { DiffError, validateDiffPath } from '../git-diff.ts';
import type { GitArgsRunner } from '../git-status.ts';
import { ProjectRoots } from '../project-root.ts';
import { BadRequestError } from './errors.ts';
import { type DiffSessionPort, diffSession } from './session-scope.ts';

/** What the routes need from the manager: the diff gate, the git runners, the work area and the demo data. */
export interface BranchDiffPort extends DiffSessionPort {
  readonly run: GitArgsRunner;
  /** Runner of the line counts with its own time budget. */
  readonly runNumstat: GitArgsRunner;
  /** The work area (`RAROG_HERDR_ROOTS`) and home: a main checkout outside it gives no branch diff. */
  readonly roots: readonly string[];
  readonly home: string;
  readonly disk?: WorkAreaDisk;
  /** The demo's branch diff list and the patch of one of its files (`null` = not on the list). Demo only. */
  readonly demoList: () => BranchDiffFileList;
  readonly demoFile: (path: string) => DiffFilePatch | null;
}

const REFUSALS: Readonly<Record<BranchDiffRefusal, () => BadRequestError>> = {
  'no-project-root': () => new BadRequestError(say('rest.branch-diff-no-project')),
  'no-base': () => new BadRequestError(say('rest.branch-diff-no-base')),
};

/**
 * The main checkout of the session directory, read now: the rule of the summaries' `projectRoot` (a main checkout
 * inside the work area, read through the work-area disk), without their memory, so a worktree removed or moved since
 * the last summary is seen at once.
 */
function projectRootOf(cwd: string, port: BranchDiffPort): Promise<string | undefined> {
  return new ProjectRoots({
    roots: port.roots, home: port.home, ...(port.disk === undefined ? {} : { disk: port.disk }), changed: () => {},
  }).read(cwd);
}

/** `GET …/branch-diff/files`: the files and commits of the thread's branch past its base. */
export async function branchDiffFiles(id: string, port: BranchDiffPort): Promise<BranchDiffFileList> {
  const session = diffSession(id, port);
  if (session === null) return port.demoList();
  const projectRoot = await projectRootOf(session.cwd, port);
  const answer = await collectBranchDiffList(
    { cwd: session.cwd, projectRoot }, { run: port.run, runNumstat: port.runNumstat },
  );
  if (!answer.ok) throw REFUSALS[answer.refusal]();
  return answer.value;
}

/** `GET …/branch-diff/file?path=…`: the patch of one file of that list. */
export async function branchDiffFile(id: string, path: string, port: BranchDiffPort): Promise<DiffFilePatch> {
  const session = diffSession(id, port);
  // The shape check stands before the demo branch: `?path=../x` is 400 there too, as in production.
  if (validateDiffPath(path) === null) throw new DiffError(DIFF_BAD_PATH_ERROR);
  if (session === null) {
    const patch = port.demoFile(path);
    if (patch === null) throw new DiffError(DIFF_FILE_NOT_FOUND_ERROR);
    return patch;
  }
  const projectRoot = await projectRootOf(session.cwd, port);
  const answer = await collectBranchDiffFile({ cwd: session.cwd, projectRoot }, path, { run: port.run });
  if (!answer.ok) throw REFUSALS[answer.refusal]();
  return answer.value;
}
