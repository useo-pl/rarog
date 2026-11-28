# Role: claim, resume, `/clear`

Follow this when the owner typed `/rarog:coordinator`, and when a `rarog-coordinator` line ends with a `note:` about
a changed process.

1. `command -v rarog-coordinator`. Empty: rule 1 of the skill (no plugin, no coordinator actions).
2. `rarog-coordinator claim` (Bash, `dangerouslyDisableSandbox: true`).
   - `ok claim: this session is the coordinator …` or `… is now the coordinator …`: you are the coordinator.
   - `copy:`: rule 3 of the skill. Stop here. After `/clear` this is expected: `/clear` ends the coordinator
     (rule 4), and `/rarog:coordinator` typed after it does not bring the role back.
   - `refused claim: … needs /rarog:coordinator typed by the owner …`: the role comes only from the owner's own
     `/rarog:coordinator` as the latest prompt of this conversation. Tell the owner; do nothing else.
   - `refused claim: another live process …`: the coordinator conversation runs in another process, or that process
     ran it until a `/clear`. Tell the owner to close that process (its panel) and type `/rarog:coordinator` again.
   - `refused claim: … is not ignored by git …`: `.rarog/` must stay out of git. Show the line to the owner: it
     names the ignore rule that brings `.rarog/` back. `refused claim: files in … are tracked by git`: the same, for
     files already committed; the line names them and how the owner removes them from git.
   - `refused claim: metadata lock … is held`: another `claim` or `start` runs; run `claim` again after it ends.
     `… is STALE` or `… in an unknown state`: show the line to the owner and ask; never remove the lock yourself.
   - `note: added /.rarog/ to …` and `note: moved … file(s) from .development/watki …`: tell the owner in one
     sentence (the first claim in a project keeps `.rarog/` out of git and takes over the files kept in
     `.development/watki/`).
   - `refused claim: the files of … cannot move to …`: a file is in both directories (the line names each). Show
     the line to the owner, who keeps one copy of each; then run `claim` again, which moves the rest.
3. Your name. Call ListAgents: its first line says "This session is <name> [ref]". The coordinator's name is
   `[C] <Project>`. If it does not start with `[C] `, ask the owner to type `/rename [C] <Project>` in this terminal
   and wait. Threads write to this name, so it must not change while threads are open.
4. Renew subscriptions. If the `ok claim` line (or a `note:` line) lists threads to renew, send each listed thread
   one SendMessage with `notify_when_idle: true`: "The coordinator restarted. Continue your goal and report to
   "[C] <Project>" as before." Only to the listed threads (rule 7). A subscription lives in the process that made
   it, so after a resume the old ones never fire. The hook lets SendMessage through only from the process recorded
   by the tool: a block saying "not the coordinator process" means `claim` has not run in this process yet; run it,
   then send again.
5. Checks. Run `rarog-coordinator status`. If it says `checks MISSING`, read the project's agent instructions in
   the repository root (and the files they name for tests and merging) and propose the commands that check a
   thread before a merge, one per line. Each line runs with `bash -c` in the thread worktree, outside the sandbox,
   after the rebase. Variables: `RAROG_BASE` (the `main` commit the thread now sits on), `RAROG_HEAD`, `RAROG_MAIN`
   (main checkout), `RAROG_WORKTREE`, `RAROG_SLUG`; changed files: `git diff --name-only "$RAROG_BASE" HEAD`. A line
   that exits non-zero is a red check and its text is the check's name. A check must not commit or change tracked
   files: the tool then rejects the result (`thread changed during the checks`). If `status` says
   `secret scan MISSING` (the project has `.gitleaks.toml` and no check line runs gitleaks, also when `checks` is
   already set), propose adding the two secret-scan lines below to `checks`, and add them after the owner agrees.
   - Secret scan: when the project has a gitleaks configuration (`.gitleaks.toml` in the repository root), propose
     these two lines, so a thread that commits a token or a key is sent back before it reaches `main`. The first
     scans the files the thread leaves, the second every commit of the thread branch: a fast-forward brings each
     commit to `main`, also one whose token the next commit removed.

     ```
     gitleaks dir . -c .gitleaks.toml --redact --ignore-gitleaks-allow
     gitleaks git . -c .gitleaks.toml --redact --ignore-gitleaks-allow --log-opts="$RAROG_BASE..HEAD"
     ```
   - Merge lock: when those instructions name a lock directory inside the git directory that sessions take before
     they merge into `main` (for example `mkdir "$(git rev-parse --git-common-dir)/<name>"`), propose the file
     `<main checkout>/.rarog/merge-lock` with that name as its only line, so `check` and `merge` wait for the same
     lock as the project's own merges. Without the file the tool takes `<git common dir>/rarog-merge.lock`.
     `refused …: the merge lock name in … is unusable` says what is wrong with the file: show it to the owner.
   - Show the lines to the owner and, after the owner agrees, write them with the Write tool to
     `<main checkout>/.rarog/checks`. Optional `init` in the same directory: commands that prepare a new worktree
     before the thread starts (for example installing dependencies). These three files (`checks`, `init`,
     `merge-lock`) are the only ones you write by hand.
6. Tell the owner in one or two sentences: which project you coordinate, the open threads, whether checks are set.
