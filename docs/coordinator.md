# Project coordinator

A coordinator is a Claude Code session that runs a project's parallel work: it starts threads, checks them and merges
them. A thread is a session of its own, on its own branch in a worktree of the project. The coordinator's rules and
tools come as the `rarog` Claude Code plugin in `plugin/rarog/`.

## The plugin

The npm package `@rarog/server` carries the plugin directory as `plugin/rarog/`; Claude Code loads it with
`claude --plugin-dir <directory>`. It has three parts:

- **skill `coordinator`** (`skills/coordinator/`, command `/rarog:coordinator`): the coordinator's rules and one
  procedure file per task (role, starting a thread, check and merge, sending a thread back, closing and abandoning a
  thread). The coordinator asks the owner nothing to get started: at its first claim in a project it writes the
  project files `checks`, `init` and `merge-lock` (below) from the project's agent instructions and reports them in
  one sentence; when the instructions name no checks it writes nothing, and `check` and `merge` refuse until
  `.rarog/checks` exists. It merges only when the owner's own prompt is exactly `Merge: <name>`, `<name>` being the
  name in the thread file (`Merge: [A] <name>` is accepted too). Files a passing `check` lists as left in the
  worktree go back to the thread before the coordinator reports it ready, because closing removes them;
- **`bin/rarog-coordinator`**: the only way the coordinator changes git, herdr and the thread files. Actions: `claim`
  (take the role), `status`, `start` (worktree, thread file and herdr panel of a new thread), `check`, `merge`,
  `close` (panel and worktree of a merged thread; the branch stays), `close --abandon` (the same for a thread that
  will not be merged) and `note`. Each action prints one result line (`ok`, `refused`, `failed`, `copy:` or `error`)
  and refuses to run inside the sandbox;
- **recipient hook** (`hooks/recipient.mjs`, `PreToolUse` on `SendMessage`): a message goes through only from the
  coordinator's process to the `uds:` address of a thread of the same project that is not abandoned ("Addresses and
  names" below). A name, with or without a ref, a conversation id, every other recipient, and every error or
  timeout of the hook block the call; the refusal lists the threads' addresses.

## Files of a project

The coordinator keeps its state in the project's main checkout, in `.rarog/`. `claim` keeps the directory out of git
with the line `/.rarog/` in `.git/info/exclude`.

- `.rarog/threads/<slug>.md`: one file per thread, written only by `rarog-coordinator`; `<slug>` comes from the
  thread's name and is also its branch;
- `.rarog/coordinator.md`: which conversation is the coordinator, and in which process;
- `.rarog/checks`: the project's checks before a merge, one command per line;
- `.rarog/init`: the project's commands that prepare the worktree of a new thread, one per line;
- `.rarog/merge-lock`: optional, the name of the merge lock (below).

The coordinator writes `checks`, `init` and `merge-lock` itself; everything else in `.rarog/` only the tool writes.
A thread's worktree is `<main checkout>/.claude/worktrees/<slug>`. A thread name has ASCII letters, digits and
hyphens, at most four words and 24 characters.

## Addresses and names

A thread is its conversation, the `session` of its thread file; the coordinator is the conversation in
`.rarog/coordinator.md`. Session names mean nothing to the plugin and the server, so the owner may name and rename
the coordinator and its threads freely. A thread's session starts under the name from its thread file
(`--session-id <id> --name "<name>"`); a resume passes `--resume <id>` without `--name`, so the session keeps its
last name, and a title another session already has does not stop a start.

Claude Code 2.1.332 delivers `SendMessage` without a name only to `uds:<socket dir>/<pid>.sock`. The thread's address
(`plugin/rarog/lib/address.mjs`, shared by the tool and the hook) is that socket of the one live Claude Code process
whose arguments carry the thread's conversation id. No such process, or more than one, gives no address. When herdr
names that process's pane with another conversation id (the thread ran `/clear`), there is no address either, with
the reason `conversation changed`; when herdr cannot be read, the arguments decide. `status` prints per thread its
state (`open`, `checked`, `merged` or `abandoned`), `title=` (the pane's current title in herdr) and
`address=uds:…`, or `-` with the reason.

A thread writes to the coordinator at `uds:` followed by the `socket:` line of `.rarog/coordinator.md`, read right
before each message (the brief gives the thread this rule). `claim` in a resumed coordinator writes its new socket
there, and the coordinator then renews each open thread's idle notice with a message that repeats the rule. When a
message to the coordinator cannot be delivered, the thread waits a minute and reads the line again.

## Checks and merge

`check` and `merge` run under the merge lock. Each rebases the thread branch onto the current `main` and runs every
line of `.rarog/checks` with `bash -c` in the thread worktree, with `RAROG_BASE` (the `main` commit the branch now sits
on), `RAROG_HEAD`, `RAROG_MAIN`, `RAROG_WORKTREE` and `RAROG_SLUG` in the environment. A line that exits non-zero is a
red check. A check that commits or changes tracked files voids the result. Both refuse a branch with merge commits.
`merge` also needs a clean main checkout and moves `main` only with `git merge --ff-only`; it never pushes.

The merge lock is a directory in the git directory of the project: `rarog-merge.lock`, or the name written in
`.rarog/merge-lock` (lowercase letters, digits, `-` and `_`, ending in `.lock`, never the lock name of a file git keeps
there). A project whose own sessions take a lock directory there before they merge into `main` names it in that file,
so the coordinator waits for the same lock.

## Closing a thread

`close` and `close --abandon` run under the merge lock and the metadata lock and read the thread file again under
them (`plugin/rarog/lib/close.mjs` checks the worktree). They refuse, changing nothing, while the thread works or
waits at a dialog in any panel of its conversation, while more than one process carries that conversation, while
its process runs without a herdr panel, while that panel holds another conversation (the thread ran `/clear`: closing
would end the new one), while a panel of another agent works in the worktree or below it, and while its worktree is
not on the thread branch
(a detached HEAD or another branch) or is in a rebase or a merge, because those states hold commits that are on no
branch. `--abandon` then records `abandoned` in the thread file before the panel closes, as a merge records `merged`
before its cleanup. The idle thread's panel closes and, once its process is gone, `git worktree remove --force`
removes the worktree with every file in it: untracked, ignored, changed tracked files and changes kept only in the
index (also a staged file deleted from the disk). The result names those files outside `node_modules`
(`removed: …`, at most 20 paths and the count of the rest). The branch always stays. `merge` runs the same close
after the fast-forward and reports it after `cleanup:`; a cleanup that is refused or fails leaves the merge
standing. `close` on a merged or abandoned thread whose panel or worktree is still there finishes an interrupted
cleanup; `close` without `--abandon` refuses an open thread. `start`, `check` and `merge` refuse an abandoned
thread, and the hook refuses messages to it. The coordinator abandons a thread when the owner says so or when another
thread took over its goal.

A thread starts with `claude --worktree`, so ending it by hand with `/exit` shows Claude Code's question whether to
keep or remove the worktree (Claude Code 2.1.332). Keep it: the thread file still names that worktree, and `start`
resumes the thread in it; `close` removes it once the work is merged or abandoned.

## Background subagents

A permission request of a background subagent in a session started with `--plugin-dir` gets no button on the phone,
so such work would wait unseen. The coordinator therefore never starts a background subagent for work that may ask for
permission (editing files, running commands, network); that work goes to a thread. A subagent that only reads or
searches is fine.

## Server reading of a project

The modules in `server/src/coordination/` read a coordinated project; none of them writes to it. The summary overlay
(`summary.ts`, below) puts their result into the session summaries.

- **Thread files** (`thread-file.ts`) are read in the format the plugin writes, with the same keys and limits
  (`plugin/rarog/lib/threads.mjs`). A file is no thread when it is larger than 16 KiB or a symbolic link, or when its
  block has a line that is not `key: value`, a repeated key, a carriage return, a missing key, a slug or name outside
  its alphabet, a session that is not a lowercase UUID, a SHA that is not 40 lowercase hex characters, a branch other
  than the slug, or a worktree other than `<main checkout>/.claude/worktrees/<slug>` or one reached through a symbolic
  link. Unknown keys are skipped. When two files carry the same name or session, neither is a thread. A removed
  worktree keeps its thread, found by its session. A `.rarog` or `threads` that is a symbolic link is not read at all.
  A thread file removed between the listing and its read is no thread either, nor one whose worktree names a main
  checkout that is not there. A thread file that cannot be read for a reason that says nothing about the file (no free
  descriptor, an I/O error, a refused folder) fails the read of the whole project instead, since the file may still
  be a thread.
  A thread is closed once its file records `merged` (a SHA) or `abandoned` (a UTC timestamp); one predicate,
  `isClosed`, says so for every module.
- **Git facts** (`thread-git.ts`): the head of `refs/heads/<slug>`, whether the worktree has no uncommitted or
  untracked change, and the commits and files of the branch against the branch of the main checkout (both 0 once the
  branch is on it). A worktree without its own `.git` file, or on another branch, is unknown, never clean. The facts
  are read again on request, so a session event of the thread catches a write that moved neither `HEAD` nor the index.
- **Watcher** (`watch.ts`): watches `.rarog/` and reports the project once per burst when any entry of `threads/`
  changes, the writer's temporary files included. It watches the main checkout too: when `.rarog` appears, is removed,
  moved away or swapped for another, the watcher of `.rarog` opens again on what stands there now, because a watcher
  stays with the directory it opened. Either watcher that fails reports the project at once and opens again after a
  delay: 1 s, doubling with each reopen up to 60 s, and 1 s again once a watcher of the project reports an event. One
  timer per project reopens its failed watchers, and it goes when the project is no longer watched or its folder closes.
  A project in a guarded folder of home is watched only while the folder is open. Events of a watcher that stays open
  can still be lost below `fs.watch`, so the overlay does not rely on the watcher alone (fallback reads below). On macOS
  with Node 26.13.1, measured in two runs with two recursive watchers open in one process: a file written from 50 ms
  before to 5 ms after the moment a third directory watcher of the same process opens or closes is sometimes not
  reported (most of the losses within 20 ms before it; at worst 13 of 30 writes at one moment), while none of the same
  writes is lost without the third watcher, and both watchers report again right after. The server opens and closes such
  watchers as sessions come and go and start and stop work (`server/src/git-watch.ts`,
  `server/src/herdr/session-pulse.ts`).
- **Merge** (`merge-prompt.ts`): a Merge request is the owner's own prompt in the coordinator's transcript that is
  exactly `Merge: <name>` or `Merge: [A] <name>` (white space around it aside) for the name of a thread, typed or
  absorbed into a running turn. A message from another session, a quote inside a longer prompt, a meta or subagent
  entry, and an entry older than the coordinator's process are not. The thread is merging from that prompt until the
  first of: the coordinator stops working (waiting on a dialog is still work), a message from the coordinator reaches
  the thread, or the thread file records the merge. `merge-events.ts` feeds it the live tail of the coordinator's
  transcript, which the follower of the coordinator's pane passes to the overlay entry by entry: a Merge prompt
  starts the episode, and the end of the coordinator's turn (`system` `turn_duration`, also after an interrupt) ends
  it at the moment the turn ended. The episodes start when the coordinator takes the role and go when it loses it, so
  a Merge typed before a server start or before a new coordinator process is no request.
- **Send-back** (`merge-events.ts`): the follower of the thread's pane passes the live tail of the thread's transcript
  too. A message from another session in it is from the coordinator when its sender process is a live process of the
  coordinator's conversation in the CLI process registry (`~/.claude/sessions/<pid>.json`, the reading the session
  manager already holds). The sender process is `origin.verifiedPeerPid`, else the number in the socket address
  `uds:…/<pid>.sock` of `origin.from` (both measured on Claude Code 2.1.331). Both present and different, a sender
  that is no socket (a subagent), or a registry without that conversation (no reading yet, a coordinator process
  younger than the last reading) is no send-back. A send-back ends the episode, and one read after the coordinator's
  turn end still counts, because the two transcripts are read separately and a message held while the thread worked
  lands after that turn. Until a new checked commit or a new Merge, the thread is not `ready` on the commit that
  Merge was for; its session state speaks.
- **Cards of closed threads** (`closed-cards.ts`): a closed thread's card leaves the session list through the same
  forget path as Hide, with one `sessions-snapshot`. When a session's pane is gone and its card stays closed, the
  overlay reads its project again: the main checkout known for its directory, the project its thread file was last
  found in, and the main checkout its path names in a thread worktree, so a worktree removed before the pane's end
  was seen still leads to the file. No coordinator in the registry is needed (after a server restart a live
  coordinator holds no role and its project is not watched until its process is read, "Launch and resume" below).
  Every successful read of a project, the one on a watcher event included, then forgets each card whose conversation
  is the `session` of a merged or abandoned thread in it, when the card is closed (not `resumable`), has no driver,
  no card holds its pane key (neither its own live pane nor a successor's) and no restart of it is in progress. The
  rule rests on a positive read only: a failed
  read, no thread file, a damaged file or another conversation in the pane (`/clear`) keep the card.
- **Summary overlay** (`summary.ts`, wired in `bootstrap/coordination.ts`; none in the demo, whose seeds carry fixed
  fields). Every summary the session manager builds gets its fields from memory, and the reads that fill the memory
  run in the background; when one changes what a summary carries, the sessions it touches get `session-changed`.
  - `projectRoot` comes from `server/src/project-root.ts`. The project of a session is that main checkout, else the
    real path of its `cwd`.
  - The coordinator is the session the registry (`registry.ts`) gives the role, asked whenever the session's summary
    is built, its state changes or its pane runs another conversation (`/clear`, `/resume`). A new conversation drops
    the facts of the previous one, and the session and the threads of a coordinator it was get fresh summaries. A
    closed session or one whose process is gone holds no role. The registry gives the role only to a process with
    the coordinator plugin: one this server started with it, or the process of a pane found after a server start
    whose arguments name a plugin copy (`ManagerApi.pluginDirOf`, "Launch and resume" below).
  - The thread files of every project seen are read once, and again on each watcher event. The watcher runs for a
    project while it has a live coordinator. A project outside the work area (`RAROG_HERDR_ROOTS`), or in an excluded
    folder, is never read nor watched, even with a coordinator.
  - A watched project is also read without a watcher event (fallback reads): on a `state` event of a session whose
    project it is, when a session's pane in it runs another conversation, and every 45 s. Fallback reads of one
    project start at most once per 1.5 s, so a burst of state events gives one read; reads on watcher events are
    never held back. A read that fails (a refusal, a `threads` that cannot be listed, a thread file that cannot be read
    for a reason outside the file, item "Thread files" above) keeps the threads read before, so their sessions stay
    threads and keep their Merge.
  - A session is a thread when its conversation is the `session` of a thread file of any project read, so a thread
    whose worktree is gone stays one.
  - The git facts of a thread are read when it is first seen, when its thread file changes, on each state change and
    git watcher event of its session, and on the git watcher's change in its directory; never at every summary.
  - Messages another session sent with `SendMessage` are prompt bubbles with their bare text in the transcript of a
    thread of a live coordinator and of a live coordinator (`crossSessionPrompts` in `server/src/transcript-import.ts`);
    in any other session they stay hidden. The follower of every pane (`coordinationFollower` in
    `bootstrap/coordination.ts`) asks the overlay at every line and at the history read, and a send from Rarog with
    the same text does not hide such a bubble. The history read asks once, when the follower opens a conversation: in
    a thread whose thread file is not read at that moment, such as right after a server start, the messages from the
    coordinator in the history stay hidden. Nobody typed such a bubble into the pane's field, so the herdr driver
    (`drivers/herdr-driver.ts`, `drivers/herdr/returned-prompt.ts`) does not take it for the prompt an Esc hands back
    to the field, and what the driver knows the field still holds stays as it was: a prompt a hook blocked, one
    handed back to the field after a turn, or the last queued message waiting for its entry. The session manager
    gets the bubble once, as a `user` message that counts as input of the turn; like any `user` message it also takes
    the resend button of a blocked prompt (`SessionSummary.promptBlocked`) off the card.
  - Unknown commits or files (no branch, a failed read, no read yet) give no `merge` rather than a made-up 0. A
    merged thread is the exception: its branch has no commits over the main branch, so it is `merged` with 0 commits
    and 0 files even when the branch is deleted.
  - An abandoned thread counts in no coordinator's `threads` and its session has no `merge`.

## Closed threads

A closed thread keeps its file in `.rarog/threads/`, but its card leaves the session list, and with it the artifacts
and pull requests of its conversation. `GET /api/sessions/:id/closed-threads` gives them back on request
(`server/src/coordination/closed-threads.ts`, route in `server/src/routes/sessions.ts`); the server announces it with
the capability `closed-threads`.

- **Which project.** The project of the session: the main checkout of a worktree session, else the session directory
  itself (where a coordinator works). Any session may ask. A main checkout outside the work area, or excluded from it,
  answers `threads: []`, and so does the demo, which reads no disk for it. An unknown session is 404
  `session-not-found`, as on the branch diff routes.
- **Which threads.** Every thread file that names `merged` or `abandoned`, read by the same parser as the summary
  overlay; open threads are not listed. A read of the thread files that fails (item "Thread files" in "Server reading
  of a project") answers `threads: []`. Newest close first, at most 20 (`CLOSED_THREADS_MAX`). The close time
  (`closedAt`) of an abandoned thread is its `abandoned` timestamp; of a merged one, the committer time of the
  `merged` commit (`git log -1 --format=%cI <sha>` in the main checkout through the server's git runner), kept in
  memory for good once read. A failed read leaves `closedAt` out, and such threads sort last, by name. The file time
  of a thread file is never a close time, because a note rewrites the file after the close.
- **Artifacts.** The thread's conversation file is read only at
  `~/.claude/projects/<projectSlug(worktree)>/<session>.jsonl`, never searched for elsewhere in the store, and a
  store directory name over 200 characters (which Claude Code shortens with a hash) is not read. The store name is
  lossy (`atlas.public` and `atlas-public` share it), so the file must prove it is the thread's: the first entry with
  a `cwd`, within the first 8 MiB, names the thread's worktree or a directory under it. No such entry, or another
  directory, gives `history: 'none'` and no artifacts (or the thread's archive entry, item "Archive"), and the
  artifact lines are then not read. The whole file goes
  through the scanner of the session's artifact list (`scanMainFileBefore` with the artifact sink of
  `herdr/background/artifacts.ts`), so the list has the rules, cap and order of the session's Artifacts section,
  including `gone` for a page removed on claude.ai. `history` says what the list rests on: `full` (the file read to
  its end, or the thread's archive entry once the file is gone), `partial` (larger than the scanner's ceiling, or the
  read failed: empty lists, or the lists of the archive entry) or `none` (neither a file proven to be the thread's
  nor an archive entry).
- **Reads.** A whole read is kept per file while its size and modification time stay the same, with the `cwd` it
  found, so asking again reads nothing and still checks the proof against the asking thread. One read of a file runs
  at a time: a request that arrives during it waits, then looks at the file again and reads it only if it changed. The
  device is checked again after the read, so a device revoked meanwhile gets 401 and no threads.
- **Pull requests.** Read only from a file that passed the proof above and was read whole (`history: 'full'`), by
  the session PR reader at the same exact address, with the rules of the session's Pull requests section: only PRs
  whose author GitHub confirms as the user's `gh` login, with their GitHub title and, once known, their state and
  review (`server/src/coordination/closed-thread-prs.ts`; `pull-requests.md`, "Closed coordinator threads"). The reader
  goes to the end of the file in portions of 256 MiB, at most four per request; a file left unread past them, or a
  read that fails, gives `history: 'partial'` and the next request reads on. A file gone between the whole read and
  the PR read gives `history: 'partial'` too. `pullRequestsPending: true` means a linked PR still waits for
  GitHub's first answer about its author or state while the PR status can ask (on, `gh` found, no failure pause),
  so the next request may list more. With `RAROG_PR_STATUS=0` the lists are empty and the field is not sent.
- **Archive.** Claude Code deletes conversation files after `cleanupPeriodDays` (30 days by default, "Settings" in
  its documentation), so the server keeps what a whole read gave in `<dataDir>/closed-threads.json`
  (`server/src/coordination/closed-threads-archive.ts`), per project and conversation: the thread's name, state and
  close time, its artifacts, and its pull request links with the time of the conversation's first entry, which the
  owner check needs. Only a `full` reading writes the entry: the file proven and read whole, its links read to the end
  (or not read at all with `RAROG_PR_STATUS=0`, when the entry keeps the links it has). The next such reading replaces
  it, so a page removed or a PR linked after the close reaches the entry. A `partial` reading leaves the entry as it
  is and the thread gets the entry's lists as `partial`; a missing file, or one that now names another worktree,
  never touches it, and the thread gets the entry's lists as `full`. The entry's links go through the PR status
  tracker under `closed:<session>` like links read from the file, so the owner check, the state and
  `pullRequestsPending` work the same.
- **Feeding the archive.** Every successful read of a project's thread files by the summary overlay (a summary of a
  session in a project it has not read, a project gaining its coordinator, a watcher event, a gone pane) feeds the
  archive, with no request from an app. A fallback read (item "Summary overlay") feeds it only when it is the
  project's first successful read or its threads changed. Once the session manager is ready at start, each project
  with a stored coordinator and each project the archive holds is read once, so threads closed while the server was
  down get their entries. The archive reads one project and one
  file at a time, the newest 200 closes of each project, and reads pull request links without telling the tracker.
  The file keeps at most 200 threads per project (the oldest close goes first) and 32 MiB (the oldest closes of all
  projects go first); a broken file reads as empty and the next write replaces it. Deleting the file empties the
  archive; threads whose conversation files still exist get their entries back at their project's next read. The
  demo has no archive.

## Launch and resume

A Launch with `coordinator: true` starts a coordinator (`server/src/sessions/coordinator-start.ts`, wired in
`bootstrap/coordinator-start.ts`, which also gives the summary overlay the same registry). The launch gate decides it
after its other checks and before the launch slot and the start prompt guard (`sessions/launch-gate.ts`):

- **Project:** the Launch directory must be the top folder of a project's main git checkout, with a `.git` directory
  right under it (read through the work-area disk port). A folder without git, a subdirectory and a linked worktree
  get 400 with `session.coordinator-not-project`, because the registry keys a project by its main checkout and the
  thread files live there.
- **Reservation:** the registry reserves the project synchronously, so a second Launch gets 409 with
  `session.coordinator-starting` while the first starts and `session.coordinator-live` while a coordinator of the
  project lives or the CLI process registry shows a live Claude Code process of the conversation the registry stores
  for the project (`CliRegistryState.cliPidsOf`; an unknown reading admits). A reservation has no timeout; every
  failed start frees it: a refused launch slot or start prompt, a failed `launch`, a process that never gets ready,
  and a card closed before ready. When the process is ready and its card still stands, the registry stores the new
  conversation for the project and the session holds the role.
- **Plugin copy:** `ensurePluginCopy` (`distribution.md`, "Coordinator plugin copy") gives the path for
  `--plugin-dir`; the session keeps it (`Session.pluginDir`), its command catalog scans it, and the overlay's plugin
  fact is that path. A failed copy gets 409 with `session.coordinator-plugin-missing` and the code (`source`,
  `data-dir`, `write`); a copy path the argv rule rejects, `session.coordinator-plugin-path`. Copies of other versions
  go unless a live session runs from them; while a live pane's arguments are not known (a pane found after a server
  start and not read yet, or whose read failed), every copy stays.
- **First prompt:** `/rarog:coordinator`, with the user's prompt as its arguments, so the skill's rules come from the
  copy just loaded. The send guard checks the joined text against the catalog with the copy, and the byte ceiling
  counts it whole. The card's label comes from the user's words. A restart that resends a blocked prompt runs the
  same check before `/exit` (`LaunchGate.startPrompt`), joined with the skill command for a session this server started
  from a plugin copy (`Session.pluginDir`).

A resume of the conversation the registry keeps for the project (from the list, "Resume" of the card, a restart)
starts with `--plugin-dir` and the skill command again, unless another start of the project is in progress or another
session holds the role. A resume into a new card, whose id exists only once its pane does, holds the role the same
way. Any other resume and every fork start without the plugin; `coordinator: true` next to `resumeFrom` changes
nothing, so a resume cannot make a conversation the coordinator.

After a server restart the server has no `Session.pluginDir` for the panes it finds, so it reads the plugin from the
pane's own process (`server/src/sessions/plugin-recovery.ts`, over the reader in `pane-process.ts`). It asks herdr
`pane.process_info` of the session's pane (`readPaneProcessArgv`), which gives each foreground process with its argv as
an array, one element per argument. The pane's process is the one foreground process whose pid the CLI process registry
(`CliRegistryState.cliPidsOf`) lists for the session's conversation (herdr and the registry give the same pid for a
Claude Code process, measured on 2.1.333). Its argv after the program must be one the server itself builds for a Claude
Code start (`assertAllowedArgs` in `server/src/herdr/argv.ts`: its closed set of flags, each value in its own element),
so a prompt, `--` or a flag the server never writes gives none. Its plugin directory is the value of `--plugin-dir` when
it equals `<dataDir>/plugins/coordinator/<version>` with a copy name as `<version>` (`isVersionName`), whichever version
it is and whether or not the directory is still there; another root, more segments, `..` or a flag with no value give
none. The argv array keeps argument boundaries, so the flag's text inside another argument, after `--` or as the value
of another flag is never taken for the flag; the joined command line of `ps` cannot tell the two apart. The read starts
when the pane's summary is built and after each reading of the CLI process registry, once per pane, conversation and set
of registry pids. Every change of the pane's plugin directory (a copy found, lost or swapped for another) builds the
pane's summary again, so the registry gives the role back if the pane runs the stored conversation and the project is
watched again, or withdraws the role and the project is let go. The recovered directory also feeds the pane's command
catalog and the copy cleanup. Nothing of it goes to `coordinators.json`, and no start changes. The answer holds while
the registry lists its process; a failed reading of the registry keeps it, and a reading that lists the conversation
without that process makes it unknown and asks the pane again. No matching process, two matching processes, a process
without argv and a herdr error are unknown; the pane is asked again after 30 s (`PANE_PROCESS_RETRY_MS`), at the next
registry reading or summary, or at once when the registry lists another set of processes.

Limits:

- After a server restart a live coordinator is an ordinary session until the process registry is read and its pane
  with it (the slow reading runs every 30 s, the fast one every 1.5 s with `RAROG_CLI_WAITING=1`). It stays one while
  herdr does not answer for its pane (asked again every 30 s), when the registry does not list its process (its registry file is gone or not
  readable yet), or when it runs from a plugin directory outside the data directory; closing it and resuming it from
  the list gives the role back. Meanwhile a Launch with the switch in its project gets `session.coordinator-live`
  while the process registry lists that process, and the stored conversation stays; without a registry reading the
  Launch passes and its conversation replaces the stored one.
- A found pane has no `Session.pluginDir`, so a restart of it that resends a blocked prompt checks the bare prompt
  before `/exit`, even when its process runs from a plugin copy; the text joined with the skill command is checked
  only by the start of the new process. The recovered directory is not used there, because it may be gone from disk
  and the start makes a fresh copy.
- The plugin copy is made by the start of the new process, so a copy that fails during a restart of the coordinator
  is refused only after `/exit`: the old process is gone, and the card is resumable with the reason.
- A coordinator that sends a thread back within a few seconds of its process start may not be in the process
  registry reading yet ("Server reading of a project", the send-back item), so that send-back is not recognised: after
  the coordinator's turn ends, the thread shows `ready` with `outcome: 'not-merged'` while it waits for input on the
  commit that Merge was for.
- The demo has no registry: a Launch with the switch there starts an ordinary session.

## Protocol contract

The protocol has room for the coordinator: the fields below are validated by `shared/` and decoded by the app
(`RarogContract`). The server sets `projectRoot`, `coordination`, the Merge of an Inbox card and the push (see
"Summary overlay" above) and starts a coordinator on the Launch field ("Launch and resume" above). All are additive:
`PROTOCOL_VERSION` stays, and an app that does not know a field ignores it.

- **`SessionSummary.projectRoot`** (`shared/src/protocol.ts`): the main checkout of a worktree session. No field =
  `cwd` is the project.
- **`SessionSummary.coordination`** (`SessionCoordination`, `shared/src/protocol/coordination.ts`):
  `{ role: 'coordinator', threads }` with the number of open threads, or `{ role: 'thread', name, coordinatorId?,
  merge? }`. `name` is the exact name from the thread file; `coordinatorId` is the summary id of the live coordinator,
  no field = no live coordinator. No `coordination` = an ordinary session.
- **`merge`** (`ThreadMerge`): `state` is `ready` (checks passed on the branch head and the thread waits for input
  with nothing working in the background; a subagent waiting on its own command is such work, `background-tasks.md`,
  "What counts as work"),
  `merging` (the coordinator works on a Merge) or `merged`; a thread that failed, was closed or whose process is gone
  shows only `merged`; `commits` and `files` count the branch against its base, `since` is when the thread entered
  the state, and `outcome: 'not-merged'` marks `ready` after a Merge that ended without a merge.
- **Degradation `coordination`** (`shared/src/decode.ts`): an unknown `role`, merge `state` or `outcome` drops the
  whole field, so the session reads as an ordinary one and no Merge is offered on a state the app cannot read. `null`,
  a value of the wrong type, or an unknown `state` next to a broken field rejects the frame.
- **Inbox** (`InboxHeadOf.merge`, `shared/src/protocol/inbox.ts`): a `result` card may carry `merge: { name,
  coordinatorId, checked }`, on the stream head and in `GET /api/inbox` and `GET /api/inbox/:id`; `checked` is the
  full lowercase SHA of the commit the checks passed on, and any other value rejects the frame, the list or the card
  answer.
- **Push** (`shared/src/notify-copy.ts`): the kind `ready-to-merge`, titled `push.title.ready-to-merge` ("Ready to
  merge · {project}") with the detail `push.detail.merge-ready` ("{commits} commits, checks passed"); the app knows
  it as `ApnsPushKind.readyToMerge`. It is sent once per checked commit, from summaries the server builds.
- **Launch** (`createSessionBodySchema`): the body accepts `coordinator: true` and refuses `false`, as for
  `ultracode`; with it the server starts a coordinator or refuses with a sentence ("Launch and resume" above).
- **Branch diff** (`branchDiffFileListSchema`, `shared/src/rest.ts`; `BranchDiffFileList` in the app): the shape of
  `diff/files` plus `commits` (newest first), `base: { branch }` and `head`, the full SHA of the branch head the list
  shows. A missing or bad `head`, an empty `base.branch` or a broken commit rejects the whole answer.
  `GET /api/sessions/:id/branch-diff/files` answers with it and `GET …/branch-diff/file?path=…` with one file's
  `DiffFilePatch` (`server/src/sessions/branch-diff.ts`). Both take the gate and the refusal codes of the session diff
  routes (`bad-path`, `diff-file-not-found`, `session-not-found`, `git-failed`); a session that is not in a linked
  worktree of a project inside the work area gets 400 `bad-request` with `rest.branch-diff-no-project`, and a main
  checkout on no branch, or a branch without a common commit, `rest.branch-diff-no-base`. The demo answers with a
  fixed branch diff over its diff files (`demoBranchDiffFiles`).
- **Closed threads** (`closedThreadsResponseSchema`, `shared/src/rest.ts`; `ClosedThreadsResponse` in the app):
  `{ threads: [{ name, state: 'merged' | 'abandoned', closedAt?, history: 'full' | 'partial' | 'none', artifacts,
  pullRequests }], pullRequestsPending?: true }`, the items in the shape of the summary's `SessionArtifact` and
  `SessionPullRequest`; `pullRequestsPending: false` rejects the answer in the app ("Closed threads" above).

Golden samples. SSE frames in `shared/fixtures/sse/`: `sessions-snapshot.coordination.json` has a coordinator,
threads in every merge state and an ordinary worktree session; `session-changed.coordinator.json` and
`session-changed.thread-ready.json` carry one role each; `session-changed.unknown-*.json` drop an unknown role, merge
state and outcome, and `session-changed.unknown-merge-state-string-files.json` is rejected; `inbox-head.merge.json`
and `inbox-heads.merge.json` carry the Merge of a card. REST answers in `shared/fixtures/rest/`:
`inbox.list.merge.json` and `inbox.card.merge.json` carry a Merge, `branch-diff.files.json` is the branch diff,
`closed-threads.json` has a merged thread with a removed artifact, an abandoned one and one without history. The
request `shared/fixtures/requests/sessions.create.coordinator.json` is the Launch body.

## In the app

The app reads the roles from `SessionSummary.coordination` and computes no thread state of its own
(`native/Rarog/Packages/RarogCore/Sources/RarogCore/Selectors+Coordination.swift`). The Merge and branch diff actions
below live in the app's core; the thread screen calls them.

- **Merge state of a thread** decides alone: `ready` is an amber dot, ranks like a decision, is in Needs You and
  counts as waiting on the Live Activity; `merging` is green, in Working and counts as working; `merged` is quiet, in
  no segment but All, and counts nowhere. A merged thread stays in All only while its pane lives: once the pane is
  gone, the server takes its card off the list ("Cards of closed threads" above), as it does for an abandoned one.
  A tile write from the app is stamped with the newest `stateSince` or `merge.since` of the list, so a change of the
  merge state alone reaches the tile.
- **Project tree:** a coordinator stands at its own age with its threads right under it. Under a filter segment a
  standing thread keeps its coordinator row above it, and that row counts for no segment.
- **Merge** exists only for a `ready` thread with a live coordinator in the list. The app sends `Merge: <name>` in
  English with the thread's `name`, never its label, to `coordinatorId` through the message route, as a typed prompt
  (`RarogStore+Coordination.swift`); a coordinator on a permission, a question or an interrupted turn refuses it the
  way its message field does. The Merge of an Inbox card goes the same way from the card's `name` and
  `coordinatorId`, after a second tap within 5 s of the first.
- **New Session:** the Coordinator switch stands for a project without a live coordinator on the list and sends
  `coordinator: true` with Launch only; a project with one shows the line that the session works on main instead.
  The server's refusals (not a git project, a coordinator already live or starting, the plugin missing) come back as
  Launch refusals.
- **Closing the coordinator's tab** is armed like any close, with its own sentence: the sessions it started keep
  running.
- **Capability `coordination`** in `/api/version`: without it the app shows no coordinator switch and no branch
  changes, and asks for no branch diff. With it a thread's branch changes come from `GET …/branch-diff/files` and
  `GET …/branch-diff/file?path=…`, the path encoded like the session diff's.
- **Capability `closed-threads`:** the coordinator's inspector lists its threads in a THREADS section, the open
  ones from the list and, with the capability, the closed ones from `GET /api/sessions/:id/closed-threads`, each
  with its artifacts and pull requests (`ClosedThreadsStore.swift` in the app's core; look and rules:
  `design.md`, "Session inspector (iPad)"). Without it the section shows the open threads only.
- **Thread screen:** a `ready` thread with its coordinator on the list shows the ready card over the message field,
  with Show Changes (the branch window: files, commits and the base line) and Merge; `merging` keeps the card without
  Merge and hides the field; a merged thread shows the MERGED card in place of the field. Look and rules:
  the ready card's entry in `native/Rarog/docs/rarog-ui.md`.
