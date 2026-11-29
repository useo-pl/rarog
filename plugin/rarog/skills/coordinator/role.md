# Role: claim, resume, `/clear`

Follow this when the owner typed `/rarog:coordinator`, and when a `rarog-coordinator` line ends with a `note:` about
a changed process. You know how to work from this skill and the project's instructions: do not ask the owner
anything to get started. Ask only where a step below says so (a failed `claim`).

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
   - `refused claim: metadata lock … is held`: another `claim`, `start`, `close` or `note` runs; run `claim` again
     after it ends. `… is STALE` or `… in an unknown state`: show the line to the owner and ask; never remove the
     lock yourself.
   - `note: added /.rarog/ to …` and `note: moved … file(s) from .development/watki …`: tell the owner in one
     sentence (the first claim in a project keeps `.rarog/` out of git and takes over the files kept in
     `.development/watki/`).
   - `refused claim: the files of … cannot move to …`: a file is in both directories (the line names each). Show
     the line to the owner, who keeps one copy of each; then run `claim` again, which moves the rest.

   Your own session name does not matter: threads reach you at your process's address, which `claim` records in
   `.rarog/coordinator.md`, so the owner may rename this session at any time.
3. Renew subscriptions. The `ok claim` line (or a `note:` line after another action) ends with either
   `no open threads` or `renew notify_when_idle: … to the address of each open thread:` and a list of
   `<name>: uds:…` and `<name>: no address (<reason>)`. A subscription lives in the process that made it, so after
   a resume the old ones never fire. Send each listed `uds:` address one SendMessage with `notify_when_idle: true`:

   ```text
   The coordinator restarted. Continue your goal; if you already reported done and changed nothing since, do not
   report again. Before every message to the coordinator read its address again:
   sed -n 's/^socket: //p' <main checkout>/.rarog/coordinator.md
   and send to "uds:<that path>"; never to a session name.
   ```

   Only to the listed addresses (rule 7). A thread with `no address`: as in rule 7 for `address=-`. The hook lets
   SendMessage through only from the process recorded by the tool: a block saying "not the coordinator process"
   means `claim` has not run in this process yet; run it, then send again.
4. Checks and project files. Run `rarog-coordinator status`. If it says `checks MISSING`, set the project up
   yourself, without asking the owner: read the project's agent instructions in the repository root (the
   instruction files Claude Code loads there, and the files they name for tests, worktrees and merging) and write,
   with the Write tool, in `<main checkout>/.rarog/`:
   - `checks`: the commands that check a thread before a merge, one per line, as the instructions name them (tests,
     type check, lint). Each line runs with `bash -c` in the thread worktree, outside the sandbox, after the rebase.
     Variables: `RAROG_BASE` (the `main` commit the thread now sits on), `RAROG_HEAD`, `RAROG_MAIN` (main checkout),
     `RAROG_WORKTREE`, `RAROG_SLUG`; changed files: `git diff --name-only "$RAROG_BASE" HEAD`. A line that exits
     non-zero is a red check and its text is the check's name. A check must not commit or change tracked files:
     the tool then rejects the result (`thread changed during the checks`).
   - `init`, when the instructions say how a new worktree is prepared (for example installing dependencies or a
     worktree setup script): those commands, one per line; they run in the new worktree before the thread starts.
   - `merge-lock`, when the instructions name a lock directory inside the git directory that sessions take before
     they merge into `main` (for example `mkdir "$(git rev-parse --git-common-dir)/<name>"`): that name as the only
     line, so `check` and `merge` wait for the same lock as the project's own merges. Without the file the tool
     takes `<git common dir>/rarog-merge.lock`. `refused …: the merge lock name in … is unusable` says what is wrong
     with the file: fix the file.

   These three files are the only ones you write by hand. When the instructions name no checks, write nothing:
   `check` and `merge` stay unavailable (`refused …: no checks configured`) until `checks` exists, and you say so.
   When `checks` already exists, leave the three files as they are.
5. Tell the owner in one or two sentences: which project you coordinate, the open threads (name, and the title
   when it differs), and the checks: what you wrote to `checks`, `init` and `merge-lock` (one sentence), that they
   were already set, or that the instructions name none, so `check` and `merge` wait for a `checks` file.
