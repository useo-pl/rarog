# Send a thread back

After `failed check:` or `failed merge:`, and after an `ok check:` that names files left in the worktree. A
send-back is a SendMessage from you to the thread's `uds:` address (rule 7) and one sentence to the owner. Leave
`checked` as the tool left it. A red check never leaves it on the failed commit. A conflict leaves it unchanged, and
a passing check with files left records it, so it can name the thread's head and `status` then shows the thread as
checked: the thread file alone looks ready, but the thread is not. Your send-back and the note (step 5) say so; do
not tell the owner the thread is ready to merge until a new `check` passes with no files left.

Write the send-back in the owner's language (rule 12), also after compaction. The templates below give the content
in English: translate them; keep the shas, file names, the check command, the output tail, `git rebase main` and
the literal `done: <commit> <one line>` as they are.

Send back after every red check and every conflict, also when the same commit failed before and you already sent
it back once (the owner asked to check again): each `failed` line gets its own send-back.

1. Conflict (`rebase … hit a conflict in <files>; rebase aborted, branch back at <sha>`). Content:

   ```text
   I did not merge: rebasing your branch onto main <main sha> hit a conflict in <files>. Nothing reached main and
   your branch is back at <sha>. Rebase onto main yourself (git rebase main in your worktree), resolve the
   conflict, run the checks, commit, and send "done: <commit> <one line>" again.
   ```

2. Red check (`check \`<command>\` failed … at <sha> (rebased onto main <sha>)`). Content:

   ```text
   I did not merge: the check `<command>` failed on <sha>. Nothing reached main. Your branch now sits on main
   <main sha> (rebased; all your commits are kept). Files left in your worktree: <files or none>.
   Output tail: <tail from the tool line>. Fix it, commit, and send "done: <commit> <one line>" again.
   ```

3. Files left after a passing check (`ok check: …; files left in the worktree: <files>; …`). Content:

   ```text
   Your checks passed on <sha>, but files are left in your worktree: <files>. Closing the thread after the merge
   removes the worktree with every file in it. Commit each file that belongs to the goal, delete the rest, and send
   "done: <commit> <one line>" again. Nothing reached main yet.
   ```

   Tell the owner the thread is not ready yet, and why; do not report it as ready to merge.
4. Another `failed`: do not send the thread back; tell the owner the reason.
   - main moved during the check, the main checkout got files or switched away from `main`, the merge lock was
     taken over: the owner sends Merge again;
   - `thread changed during the checks` (HEAD moved, branch switched or tracked files modified while the checks ran):
     name the change; when `status` shows the thread idle, run `check` again. If a check command itself modifies
     tracked files, it fails this way every time: show the owner the files and the `checks` file.
5. `rarog-coordinator note "<name>" --next "sent back: <reason in a few words>"`.
6. Tell the owner one sentence: which thread went back, why, and that nothing reached `main`.
