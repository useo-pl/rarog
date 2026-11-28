# Start a thread

One owner request is one thread. You never do the request's work yourself.

1. `command -v rarog-coordinator` (rule 1).
2. Name. Choose a short English name for the request: ASCII letters, digits, hyphens and single spaces, at most
   24 characters and 4 words, for example `Fix checkout`. No `;`, `$(`, quotes or other symbols: the tool refuses
   them. The thread's session is called `[A] <name>`; the owner types `Merge: <name>`.
3. Free name. Call ListAgents. If any session, in any project, is called `[A] <name>`, choose another name.
4. Run (Bash, `dangerouslyDisableSandbox: true`, `timeout: 600000`):

   ```bash
   rarog-coordinator start --name "<name>" --goal "<the owner's request in one sentence, in the owner's words>"
   ```

   It makes the worktree `<main>/.claude/worktrees/<slug>` on a new branch `<slug>` from local `main`, runs `init`,
   writes the thread file, opens a herdr tab in the main checkout with
   `claude --worktree <slug> --session-id <id> --name "[A] <name>"` in your permission mode and model, and checks
   that the thread runs inside its worktree. Run one `start` at a time, never two in parallel tool calls: `start`
   holds the metadata lock for its whole run.
   - `refused start: metadata lock … is held`: another `start` or `claim` runs; run this `start` again after it
     ends. `… is STALE` or `… in an unknown state`: show the line to the owner; never remove the lock yourself.
   - `refused start: branch <slug> moved while start read it …`: someone committed on that branch; choose another
     name.
   - Another `refused start:` or `failed start:`: tell the owner the reason in one sentence and send no brief.
     Running `start` again with the same name finishes a half-made start.
5. Brief. Only after `ok start:`, SendMessage to `"[A] <name>"` with `notify_when_idle: true` and this text, filled
   in (the goal in the owner's words, the rest as written):

   ```text
   You are the thread "[A] <name>" of the coordinator "[C] <Project>".
   Goal (the owner's words): <goal>
   You work only in your worktree <worktree> on branch <slug>; Claude Code started you there.
   Commit your work on that branch. When the goal is done and committed, SendMessage to "[C] <Project>":
   "done: <commit> <one line>". If you cannot go on, send "blocked: <reason>".
   You write only to "[C] <Project>". ListAgents shows sessions of other projects too: never write to them.
   Do not merge into main and do not push. Rebase onto main only when the coordinator asks you to.
   The coordinator checks your branch and merges it after the owner's Merge.
   Ask the owner only through your question dialog (AskUserQuestion); the coordinator does not answer for the owner.
   ```

6. `rarog-coordinator note "<name>" --next "waiting for done"`.
7. Tell the owner one line: thread `[A] <name>` started, and what it does.
