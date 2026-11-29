# Start a thread

One owner request is one thread. You never do the request's work yourself.

1. `command -v rarog-coordinator` (rule 1).
2. Name. Choose a short English name for the request: ASCII letters, digits, hyphens and single spaces, at most
   24 characters and 4 words, for example `Fix checkout`. No `;`, `$(`, quotes or other symbols: the tool refuses
   them. The thread file keeps this name, the thread's session starts under it, and the owner types
   `Merge: <name>`. Sessions elsewhere with the same name or title do not matter: messages go by address (rule 7).
3. Run (Bash, `dangerouslyDisableSandbox: true`, `timeout: 600000`):

   ```bash
   rarog-coordinator start --name "<name>" --goal "<the owner's request in one sentence, in the owner's words>"
   ```

   It makes the worktree `<main>/.claude/worktrees/<slug>` on a new branch `<slug>` from local `main`, runs `init`,
   writes the thread file, opens a herdr tab in the main checkout with
   `claude --worktree <slug> --session-id <id> --name "<name>"` in your permission mode and model, and checks that
   the thread runs inside its worktree. For a thread that exists and whose session ended, the same command (with
   `--name`, without `--goal`) opens it again with `--resume <id>` and no `--name`, so the session keeps the name it
   had. Run one `start` at a time, never two in parallel tool calls: `start` holds the metadata lock for its whole
   run.
   - `ok start: thread "<name>" started: …; next: SendMessage the brief to uds:… with notify_when_idle: true`: go
     on with step 4 to that address. `… no address yet (<reason>); next: run rarog-coordinator status …`: run
     `status` and use the `address=uds:…` of this thread's line; while it shows `-`, run `status` again.
   - `refused start: metadata lock … is held`: another `start`, `claim`, `close` or `note` runs; run this `start`
     again after it ends. `… is STALE` or `… in an unknown state`: show the line to the owner; never remove the lock
     yourself.
   - `refused start: the name "<name>" belongs to thread …`, `… thread <slug> was merged at …` or
     `… was abandoned at …; choose another name`, `refused start: branch <slug> already exists …` or
     `… moved while start read it …`: choose another name.
   - Another `refused start:` or `failed start:`: tell the owner the reason in one sentence and send no brief.
     Running `start` again with the same name finishes a half-made start.
4. Brief. Only after `ok start:`, SendMessage to the thread's `uds:` address with `notify_when_idle: true` and this
   text, filled in (the goal in the owner's words, the rest as written):

   ```text
   You are the thread "<name>" of the project coordinator.
   Goal (the owner's words): <goal>
   You work only in your worktree <worktree> on branch <slug>; Claude Code started you there.
   Commit your work on that branch. When the thread is closed, its worktree is removed with every file in it,
   ignored files included; only the branch stays. Commit what is worth keeping and delete the rest.
   When the goal is done and committed, send the coordinator "done: <commit> <one line>". If you cannot go on,
   send "blocked: <reason>".
   The coordinator's address: right before every message read it with
     sed -n 's/^socket: //p' <main checkout>/.rarog/coordinator.md
   and SendMessage to "uds:<that path>". Never write to a session by its name, and never to another session.
   If the message cannot be delivered, wait 60 seconds, read the address again and send again; after 10 failed
   tries ask the owner through your question dialog.
   Do not merge into main and do not push. Rebase onto main only when the coordinator asks you to.
   The coordinator checks your branch and merges it after the owner's Merge.
   Ask the owner only through your question dialog (AskUserQuestion); the coordinator does not answer for the owner.
   ```

5. `rarog-coordinator note "<name>" --next "waiting for done"`.
6. Tell the owner one line: thread `<name>` started, and what it does.
