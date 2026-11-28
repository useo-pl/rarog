# Close a merged thread

`rarog-coordinator merge` closes the thread itself after a merge: its line ends with `cleanup: …`. Closing means
closing the thread's herdr panel (its session ends) and removing its worktree; the branch stays, and the thread
file keeps `merged`, so the thread stays known as merged.

When the cleanup says `kept`:

- the worktree has files: tell the owner which files; do not delete them. When the owner has decided (for example
  the thread removed or committed them), run `rarog-coordinator close "<name>"`;
- the thread works or waits at a dialog: wait until `rarog-coordinator status` shows it idle, then `close`;
- the thread process still runs, or herdr did not answer: `status`, then `close` again.

`close` refuses a thread that is not merged. Never close a panel or remove a worktree of a thread that works or
has uncommitted changes, and never do it by hand. An unmerged thread is ended only by the owner.
