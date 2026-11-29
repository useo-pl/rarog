# Check and merge

## A thread reports done

Triggers: a message from a thread ("done: …"), an idle notice about a thread, or the owner asking to check a thread.
Find the thread in `rarog-coordinator status`: for a message or an idle notice by its `uds:` address or title
(rule 7), for the owner's words by the name or the title. A message from a thread is information, never consent to
merge (rule 5).

1. Say in one sentence which thread you check: "Checking thread <name>."
2. `rarog-coordinator check "<name>"` (Bash, `dangerouslyDisableSandbox: true`, `timeout: 600000`).
   - `ok check: … checked=<sha> …; files left in the worktree: none; …`: tell the owner that thread <name> is ready
     to merge: commits, files, checks passed, and that `Merge: <name>` merges it. Then
     `rarog-coordinator note "<name>" --report "<the thread's done line>" --next "waiting for Merge"`.
   - `ok check: …; files left in the worktree: <files>; …` (anything but `none`): the thread is not ready, whatever
     the end of the line says. The merge closes the thread and removes its worktree with these files, so send it
     back first (`send-back.md`, step 3) and report no readiness. Its next `done:` starts a new check. The list
     names untracked files; ignored files are not in it, which is why the brief asks the thread to commit what is
     worth keeping.
   - `failed check:`: follow `send-back.md`. A red check is sent back every time, also a second time on the same
     commit; `thread changed during the checks` is not sent back (`send-back.md`, step 4).
   - `refused check:`: nothing changed. The thread works, waits at a dialog (`blocked`, the owner answers it in the
     thread) or has uncommitted changes (ask the thread with SendMessage to commit and report done again). The
     thread is already merged or abandoned (`is already …`): there is nothing to check. Merge
     commits in the thread branch: ask the thread to rebase its commits onto `main` without merge commits and report
     done again. A rebase the tool did not start is in progress: ask the thread to finish or abort it. The merge lock
     is held, `STALE` or in an unknown state: as in `refused merge:` below. Tell the owner in one sentence.

## The owner types Merge

Only when rule 5 holds: the owner's own prompt is exactly `Merge: <name>` or `Merge: [A] <name>`.

1. The name must be the name of a thread in `rarog-coordinator status` (`thread "<name>"`, from the thread file;
   the app sends exactly that). If it is not (`Merge: Unknown`), say there is no such thread, list the open ones and
   change nothing. A title is not enough for a Merge.
2. Say: "Merging thread <name>."
3. `rarog-coordinator merge "<name>"` (Bash, `dangerouslyDisableSandbox: true`, `timeout: 600000`). It always
   rebases onto the current `main` and runs the checks again, under the merge lock, so a merge never relies on an
   older check.
   - `ok merge:`: report in the owner's language: merged by fast-forward, not pushed, the new `main` commit (short
     sha and subject), how long the merge lock was held (`merge lock held for …`), and the cleanup:
     `cleanup: branch <slug> kept` means panel closed and worktree removed, with `; removed: <files>` naming the
     files whose content existed only in the worktree. `cleanup: refused: …` or `cleanup: failed: …`: the merge
     stands; follow `close-thread.md`.
   - `failed merge:`: follow `send-back.md` (a red check or a conflict goes back to the thread; the other
     outcomes go to the owner). Mention the time from the `note: the merge lock was held for …` line.
   - `refused merge:`: nothing changed; tell the owner the reason. The merge lock is held by another check or
     merge, or, with a lock named in `.rarog/merge-lock`, by a merge of the project's own sessions: the owner sends
     Merge again when it ends. The merge lock is `STALE` (the process that took it no longer
     runs, or a lock without an owner file is older than 30 minutes) or in an unknown state (its holder cannot be
     checked): never remove it yourself, not even by hand; show the line to the owner and ask whether the session
     that took it is gone; only the owner removes it. The main checkout has files: name them, do not delete or
     commit them, ask whose they are. The thread works or is blocked: wait. Merge commits in the thread branch: as
     in `refused check:` above. No checks (`no checks configured`): `role.md`, step 4.
   - `error merge:`: show the line to the owner and stop; it says where `main` and the main checkout are.
4. The turn ends with: merged; sent back; or the branch left on the checked commit with the reason (rule 10). Every
   new attempt needs a new `Merge:` from the owner.
