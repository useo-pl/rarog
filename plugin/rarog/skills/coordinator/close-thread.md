# Close a thread

A thread that is no longer needed is closed, as a finished subagent is: its herdr panel closes (its session ends)
and its worktree is removed with every file in it, untracked, ignored and changed tracked files included. The branch
always stays with all its commits, and the thread file keeps `merged` or `abandoned`, so the thread stays known. What
matters must be in `main` (or at least committed on the branch) before: that is why files left after a check go back
to the thread before you report it ready (`check-and-merge.md`).

`close` takes the merge lock and the metadata lock and reads the thread file again under them. It refuses, changing
nothing, while the thread works or waits at a dialog, while its process runs without a herdr panel, and while its
worktree is not on the thread branch or is in a rebase or a merge (those states hold commits that are on no branch).
Never close a panel or remove a worktree yourself, not even by hand.

## After a merge

`merge` closes the thread itself. Its line ends with `cleanup: branch <slug> kept`, and `; removed: <files>` when
files or changes existed only in the worktree (at most 20 paths and the count of the rest): name them in the merge
report. When the cleanup is `refused: …` or `failed: …`, the merge stands and `main` has the work; finish the close:

- the thread `is working` or `is waiting at a dialog`: wait until `rarog-coordinator status` shows it neither working
  nor blocked, then `rarog-coordinator close "<name>"`;
- the process `runs, but herdr lists no panel of it`: `close` again once `status` shows it in a panel or gone;
- `removing the worktree could lose commits that are on no branch`: ask the thread (its `uds:` address; a merged
  thread takes messages while its process lives) to put those commits on its branch and finish its rebase or merge,
  then `close`;
- `herdr pane close … failed`, `the thread process … still runs`, `worktree not removed`: `close "<name>"` again; it
  finishes what the first one left;
- `… exists but git does not list it as a worktree`: show the line to the owner;
- a lock `is held`: `close` again after the other call ends (`STALE` or unknown state: show the line to the owner).

## Abandon

Abandon a thread that will not be merged, only when the owner says so or when another thread took over its goal
(name that thread to the owner). A red check, a slow thread or a question waiting for the owner is no reason.

1. Send the thread anything it still needs to hear first: once it is abandoned, the hook refuses every message to it.
2. `rarog-coordinator close --abandon "<name>"` (Bash, `dangerouslyDisableSandbox: true`). It records `abandoned` in
   the thread file before the panel closes.
   - `ok close: thread "<name>" abandoned; branch <slug> kept[; removed: <files>]`: tell the owner in one sentence:
     the thread is abandoned, its branch with its commits stays, and which files were removed.
   - `refused close:`: nothing changed and the thread is still open; act as in "After a merge" above.
   - `failed close: thread "<name>" abandoned; …`: it is already abandoned; `close "<name>"` finishes the cleanup.
   - `note: thread "<name>" was already merged …; --abandon recorded nothing`: it was merged, only cleaned up.

An abandoned thread is never started, checked or merged again (`start` refuses its name with `… was abandoned at …;
choose another name`); new work on the same goal is a new thread with another name.

## Again after an interruption

`close "<name>"` on a merged or abandoned thread whose panel or worktree is still there finishes the cleanup. On an
open thread `close` without `--abandon` is refused (`is not merged`): an open thread ends only through a merge or
through "Abandon" above.
