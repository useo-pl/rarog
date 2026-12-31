# Voice agent

The voice agent answers spoken questions about one Claude Code session. The server side lives in
`server/src/companion/`: behind `POST /api/sessions/:id/companion/ask` it condenses the session's conversation file
into text, asks Sonnet about it through `claude -p` on the owner's subscription and masks common secret shapes in the
answer. Behind `POST /api/companion/token` it trades the server's OpenAI key for a short-lived Realtime key, and
behind `POST /api/companion/speech-token` it trades the server's Soniox key for a temporary text-to-speech key (the
minter in `server/src/voice/soniox.ts`). It is off unless `RAROG_COMPANION=1` ("Flags" below), and it never runs in
demo mode. It speaks only with the Soniox voice, so it needs two keys on the server: the OpenAI key and the Soniox key
of dictation, from the EU region; without either there is no voice agent. Behind
`GET /api/sessions/:id/companion/turns` the server gives the last turns of a session to the voice agent's mode across
sessions ("Turns route"), and behind `GET /api/companion/sessions` the sessions that mode may see ("Session
catalog"); both are off unless `RAROG_COMPANION_SESSIONS=1` as well. With both flags, that mode sends a prompt
through the ordinary message route, marked as the agent's and bound to the conversation it read ("Sending from the
conversation"). The app side is in "App", the configuration in "Configuration" and the security boundary in
"Security" below.

## Module map

- `server/src/companion/ask.ts`: one question of the route: conversation file, condensing, `claude -p`, answer or
  refusal; the questions in flight with their owner device and engine conversation, and what kills them.
- `server/src/companion/condense.ts`: conversation file → text of turns for the model.
- `server/src/companion/cli.ts`: one `claude -p` call with its isolation, ceilings and limit reading. The only
  place in the server that starts print mode.
- `server/src/companion/cli-literals.ts`: registry of the Claude Code literals the module depends on, each with the
  CLI version it was measured on.
- `server/src/companion/prompt.ts`: the model's instruction, system prompt, message and the parser of the answer.
- `server/src/companion/mask.ts`: mask of common secret shapes.
- `server/src/companion/openai-token.ts`: the server's OpenAI key traded for a short-lived Realtime key behind
  `POST /api/companion/token`.
- `server/src/companion/turns.ts`: the last turns of one session behind `GET /api/sessions/:id/companion/turns`
  ("Turns route").
- `server/src/companion/turns-settle.ts`: the read of the turns route that holds against a new engine conversation
  during the read ("Turns route").
- `server/src/companion/conversation.ts`: the opaque token of a session's engine conversation.
- `server/src/companion/catalog.ts`: the session catalog behind `GET /api/companion/sessions` ("Session catalog");
  whether an agent message asks the owner, for its `asksOwner`, comes from `server/src/asks-owner.ts`.
- `server/src/companion/vertex-gate.ts`: which sessions are closed to the voice agent because of Google Vertex
  ("Google Vertex sessions").
- `server/src/companion/index.ts`: the entry of the directory.

`server/test/companion-granice.test.ts` keeps these boundaries: print-mode flags stand only in the registry
(two of them also in `server/src/cli/vertex-trial.ts`, the trial question of the `rarog vertex` command), the
registry is read only by `cli.ts` and `condense.ts`, no server file imports from `scripts/`, the turns route
reads the conversation file only through the session's history steps, and neither the turns route nor the session
catalog imports the file system or writes a file.

## The route

`POST /api/sessions/:id/companion/ask` takes `{question, clientRequestId}` and answers `{answer, found, prompt?}`
(`companionAskBodySchema` and `companionAskSchema` in `shared/src/rest.ts`). `clientRequestId` is a UUID per
question. The question is about the engine conversation the session writes when the server takes the request: the
wire never carries the id of a session's engine conversation (the turns route carries only an opaque token of it,
"Turns route"), so the app does not name it. An unknown field in the body is
dropped, as in every REST body schema. `GET /api/version` says `companionEnabled: true` only when the voice agent can
work: `RAROG_COMPANION=1`, an OpenAI key ("Short-lived OpenAI key") and the Soniox voice, a Soniox key from the EU
region ("Temporary Soniox speech key"). The name `companion` in `capabilities` says only that the server knows this
contract.

The gate, in order:

- Demo mode: no route (404, as for an unknown path).
- `RAROG_COMPANION` is not `1`: 503 `companion-disabled`.
- A body outside the contract (empty or blank question, over 2000 characters, `clientRequestId` not a UUID): 400.
- Unknown session: 404 `not-found`. A Codex session, a pane out of scope or a session directory outside
  `RAROG_HERDR_ROOTS`: 404 with the sentence `rest.companion-claude-only`. The scope is the one of the commands list
  (`inCommandScope` in `server/src/sessions/companion-scope.ts`).
- A session from Google Vertex, or not proved not to be: 404 with `rest.companion-vertex` ("Google Vertex sessions").

Then `ask.ts` finds the file of the session's current engine conversation in the Claude Code store (no conversation
or no file yet = no turns), condenses it and asks Sonnet. Outcomes: 200 with the answer, 429 `companion-busy`
(a question about this session, or two on the server, already in flight), 429 `companion-limit`, 503 `companion-cli`
(also for an empty answer), 504 `companion-timeout`.

Five events kill the process of a question in flight, and none of them gets an answer:

- The request closes before the answer: nothing is sent.
- The device that asked is revoked (`rarog devices revoke`, Forget Server, expiry): the response closes.
  `server/src/device-effects.ts` calls `closeOwner` and logs the count as `voice agent: N`.
- The session moves to another engine conversation (`/clear`, `/resume` in the pane): the session manager tells
  `ask.ts`, and the response closes. The app drops a late result by the generation of its voice conversation.
- The session turns out to be from Google Vertex, or loses the proof that it is not: 404 with
  `rest.companion-vertex` ("Google Vertex sessions").
- The server shuts down (`SIGTERM`, `SIGINT`): `closeAll` kills every question and waits until each process is gone
  and its working directory removed, before the shutdown fuse starts.

The log line of a question carries the session id, the outcome code, times and counts, never the question, the
transcript or the answer.

## Turns route

`GET /api/sessions/:id/companion/turns?count=1..3` answers `{messages, conversation, stateSince, readMark, complete}`
(`companionTurnsSchema` and `companionTurnsCountSchema` in `shared/src/rest.ts`): the last turns of the engine
conversation the session writes now, for the voice agent's mode across sessions. Code: `server/src/companion/turns.ts`,
the route in `server/src/routes/sessions.ts`.

- **Which file.** The file of the session's current engine conversation in the Claude Code store, as for the ask
  route. No conversation yet, no file, a file that cannot be read, or a new conversation without a prompt (`/clear`
  and nothing after it) gives `messages: []`, `complete: true` and the `readMark` that names no read (below). A new
  conversation is a new file, so nothing from before `/clear` leaves the server this way, also when the pane reports
  `/clear` with an immediate prompt as `/resume`.
- **Which messages.** The tail of the file goes through the steps the session's history takes on the way to the
  phone (`server/src/herdr/history-steps.ts`, then the message shape and byte ceiling of `server/src/sessions/session.ts`):
  the output mark of a local command is dropped, a prompt blocked by a hook is a `system` note with `promptBlocked`,
  and blocks are cut as in the session stream. The messages are the ones the session stream gives the phone for the
  same file; `seq` numbers the messages of this response from 1. The read window starts at 256 KiB and doubles up to
  8 MiB or 500 messages, and stops once it holds one turn start more than asked.
- **Turn boundary.** A turn starts at a human message the app shows as a turn: role `user`, no `notice`, no
  `promptBlocked`, and text outside the server's own sentences (a block without `ref`), an image block or an
  attachment. A background task notification, a blocked prompt, a local command and its output, and an image pasted
  in the terminal (only the `[image]` placeholder) open no turn and stay in `messages` where the history has them.
- **The cut.** `messages` starts at the `count`-th last turn start. When the window reaches the start of the file,
  messages before the first turn drop out, except agent messages. `complete: false` means the window starts inside
  the oldest returned turn (its prompt and first messages are missing), or the byte ceiling of 4 MiB dropped them.
- **`conversation`.** An opaque token of the engine conversation, never its id: HMAC-SHA-256 of the id under a
  random key that the server draws at start and keeps only in memory, cut to 22 base64url characters
  (`server/src/companion/conversation.ts`). The same conversation gives the same token while the server runs; another
  conversation (`/clear`, `/resume` in the pane) gives another token. **A server restart changes every token.**
  A session before its first engine conversation has a token of its own.
- **`stateSince`.** The session's `stateSince`, read together with the conversation before the file is read.
- **`readMark`.** In an answer with messages, an opaque name (1–64 characters) of the newest message the server's
  memory of the session holds and of the session's `stateSince`, taken together with the conversation and
  `stateSince` in the same step, before the file is read (`Session.readMark` in `server/src/sessions/session.ts`).
  Every message the session's transcript gets (a prompt, an agent message, a notice, history imported after
  `/resume`) gives another mark, and so does every new `stateSince` (a state change, a history import that moves it
  back); a session frame or a seen mark while the state stands does not. A card made again under the same id has a
  mark of its own. The voice agent sends it back when it picks up the result ("Picking up a result"); a message or a
  state change that reaches the session during or after the read gives the session another mark, so that pick-up is
  refused and the agent reads again. An answer that did not read the session's result carries a fixed mark that
  names no read (`NO_READ_MARK` in `server/src/companion/turns.ts`): it has no dot, while a session's mark has three
  dot-separated parts, so no pick-up built from it is accepted. Two answers carry it:
  - an answer with no messages, a failed read and a conversation with nothing to read alike;
  - an answer with a message trimmed to the 256 KiB ceiling of one message: the message keeps its start and ends
    with the trimmed mark, a text block with the `transcript.trimmed-mark` sentence (`hasTrimmedMessage`). The
    history merges consecutive agent entries into one message, across the tool results between them, while the
    server's memory of a live session gets them one by one. A long agent turn can thus keep its start in the answer
    and lose its final result, which the memory holds. A trimmed message of an older returned turn counts too.

  The other cuts of the read (the read window, the 500 messages, the cut to turns and the 4 MiB ceiling) drop the
  oldest messages and keep the newest one, so they leave the session's mark in the answer; `complete: false` tells
  that the oldest turn lost messages.
- **A change during the read.** The route takes the session again after each read: another engine conversation by
  then (`/clear`, `/resume`) is read again, after three reads that each saw it change the response closes without a
  body, and a session gone or out of scope gets the gate's 404; a response carries the token, `stateSince` and
  `readMark` taken before the read of the conversation it read (`server/src/companion/turns-settle.ts`), or the mark
  that names no read when it has no messages or a trimmed one. A device unpaired during the read gets 401 and no
  turns.

The gate, in order:

- Demo mode: no route (404, as for an unknown path). Another method than `GET`: 405.
- `RAROG_COMPANION` is not `1`, or the voice agent module is missing: 503 `companion-disabled`, as for the ask route.
- `RAROG_COMPANION_SESSIONS` is not `1`: 503 `companion-sessions-disabled`.
- `count` missing or not one digit from 1 to 3: 400 `bad-request` with `rest.companion-turns-count`.
- Unknown session: 404 `not-found`. A Codex session, a pane out of scope or a session directory outside
  `RAROG_HERDR_ROOTS`: 404 with `rest.companion-claude-only` (`inCommandScope`, as for the ask route).
- A session from Google Vertex, or not proved not to be: 404 with `rest.companion-vertex`, also when that comes out
  during the read ("Google Vertex sessions").

`GET /api/version` is stricter than this gate: it says `companionSessions: true` only when `companionEnabled` is true
(`RAROG_COMPANION=1`, the OpenAI key and the Soniox voice) and `RAROG_COMPANION_SESSIONS=1`; otherwise the field is
absent, never `false`. The route needs only the two flags and the module, so on a server without the keys it answers
200 while the version has no field. The name `companion-sessions` in `capabilities` says only that the server knows
this contract. The route reads the file of the current conversation (once more for each new conversation during the
read) and keeps nothing between reads: it writes nothing to disk, sends nothing to a pane, writes no log line of its
own (only the router's device check logs a device unpaired during the read) and masks nothing (the turns are what the
session stream already gives the phone).

## Session catalog

`GET /api/companion/sessions` answers `{sessions: [{id, asksOwner?, conversation, stateSince}]}`
(`companionSessionsSchema` in `shared/src/rest.ts`): the sessions the voice agent's mode across sessions may see.
Code: `server/src/companion/catalog.ts`, the route in `server/src/routes/system.ts`.

- **Which sessions.** One row per session of the session list that passes the scope gate of the ask and turns routes
  (`inCommandScope` in `server/src/sessions/companion-scope.ts`): a Claude Code session whose pane herdr reports in
  scope and whose directory lies in the work area of `RAROG_HERDR_ROOTS`, as written and on disk. A Codex session, a
  pane out of scope, a session directory outside the roots and one that a symlink leads into an excluded folder get
  no row. A symlink that leads out of the roots to any other place keeps the verdict of the path as written, as
  everywhere in the work area (`docs/security-model.md`, "Work area: where Rarog starts, lists and reads"). A session
  the Vertex gate closes gets no row either ("Google Vertex sessions"). A session without a row is not the voice
  agent's to see.
- **The row.** `id` is the session's id in the session list. `conversation` is the token of the turns route ("Turns
  route"), from the same function, so a row and a turns read of one session compare. `stateSince` is the one the
  session list carries. The row has no name, directory, state or text: the app joins it with the session list it has.
- **`asksOwner`.** Present, only as `true`, while the session is in `waiting-input` and the newest message the
  server holds for it is an agent message in which the app draws the owner's question block: a top-level paragraph
  of a text block whose first inline fragment is bold and starts with `Do Ciebie:` or `To you:` (`MarkdownQuestion`
  in the app). The server follows the app's block structure (`server/src/asks-owner.ts`), so a marker in a
  code block, a list item, a quote, a heading or a table, or after a single line break inside a paragraph, does not
  count. The shared table `shared/fixtures/companion/asks-owner.json` holds the app's verdicts; the server test and
  the app test (`MarkdownQuestionTests`) both read it. Only the newest message counts, and only when it belongs to the
  engine conversation the session writes now: a task notification after the question, or the note of `/clear`, drops
  the field. The driver announces a new conversation (`/clear`, `/resume`) at once, and the session's stream gets the
  note of `/clear` only after a disk probe; the session remembers where the current conversation starts in its memory
  (`Session.conversationStartSeq`, set when the conversation changes), so in that moment the row carries the new
  conversation's token and no `asksOwner` (`Session.lastMessageOfConversation`). After `/resume` the history imported
  for the resumed conversation is that conversation's, so its own last answer counts. A driver that attaches to a
  pane which moved to another conversation while it waited hands over that conversation's history before the `init`
  that names it; the driver tags the history with the conversation it was read from, and history of the conversation
  the `init` names counts as that conversation's (`Session.importedHistory`).
- **Known limits of `asksOwner`.** The server checks the bold marker without the app's inline parser, so an unusual
  opening or closing of the bold (other emphasis characters around the marker, a closing pair after a space, inside
  inline code or escaped) can give another verdict than the app, and so can an escaped backslash before a bar in a
  table cell or white space other than spaces and tabs at the edge of a cell.

The gate, in order, as for the turns route:

- Demo mode: no route (404, as for an unknown path). Another method than `GET`: 405.
- `RAROG_COMPANION` is not `1`, or the voice agent module is missing: 503 `companion-disabled`.
- `RAROG_COMPANION_SESSIONS` is not `1`: 503 `companion-sessions-disabled`.

The catalog is built from the server's memory. With the Vertex protection on, the server first reads the Vertex facts
of the sessions in scope afresh (`settleCatalog`), which reads their conversation files to the end, and checks the
device again; the rows and the answer follow with no `await`. The catalog itself reads no conversation file and no
message file; its only disk access is the scope gate's check of each session directory
(`inWorkAreaOnDisk` in `server/src/config/work-area.ts`). It takes the newest message straight from the session's
memory and does not go through the session's transcript read, which marks the session's consent cards as shown. It
keeps nothing between reads, writes nothing to disk, sends nothing to a pane, writes no log line and masks nothing:
the row carries no text.

## Google Vertex sessions

With the Vertex protection on (`rarog vertex set`, `docs/implementation-spec.md`, "Google Vertex"), the content of a
conversation from Google Vertex stays away from the voice agent: the voice conversation runs at OpenAI, and a question
about a session goes to `claude -p` on the owner's subscription. The voice agent sees a session only while the server
has the proof that its conversation is not from Vertex (`vertex: false`). "From Vertex" and "not known yet" close the
session alike. Without the protection every route answers as if Vertex did not exist.

The gate stands in one place, `server/src/companion/vertex-gate.ts`, on top of the scope gate. The scope gate alone
(`companionTarget`) also serves the Inbox, and the Inbox card of a Vertex session stays: its text does not leave the
server and the paired devices. What the gate does on each way in:

- **Ask route.** 404 with `rest.companion-vertex`. The gate is asked when the route takes the request, right before
  the conversation goes to the model, right after the model's answer and right before the answer leaves. In between,
  every `session-changed` of the session asks it again: a session from Vertex kills the process at once, and its
  answer never leaves the server.
- **Turns route.** The same 404, before the read and again after it, so turns read while the session became a Vertex
  one do not leave the server.
- **Session catalog.** No row.
- **Picking up a result.** The same 404, and the result stays unread. A person's receipt (a body without `by`) is
  untouched.
- **Short-lived OpenAI key.** An app that does not know Vertex would give the voice agent the text of a session it
  holds, so without `vertexAware: true` in the body it gets 409 `companion-app-outdated` while at least one
  conversation is marked as from Vertex (or the markers cannot be read). The server checks it before it asks OpenAI
  and once more before the key leaves.

Each decision comes after a fresh read of the facts (`settleVertex`) and is then taken from memory with no `await`
before the content leaves. A proof can be missing for the moment in which Claude Code writes a line of the
conversation file, so a fact that a fresh read leaves unknown is read again, four times in all, 50 ms apart
(`settleForVoiceAgent`), and an ordinary voice conversation does not break off because of it.

What the gate does not cover: a short-lived key or an open Realtime connection that an old app got before the first
conversation was marked stays valid until OpenAI ends it. A prompt the voice agent sends goes through the ordinary
message route, whose answer carries no session content. The Soniox speech key has no Vertex condition, because it
carries no session content; what the app sends to be read aloud is the app's decision.

Tests: `server/test/companion-vertex-gate.test.ts`.

**In the app.** The voice conversation runs between the phone and OpenAI, so the app keeps the same rule for the text
it holds itself. One function decides, `AppState.voiceAgentAccess(_:)` in `RarogCore/Selectors+Companion.swift`:

- A server without the capability `vertex-sessions`: every session is **open**, and nothing below applies.
- With the capability, a session is **open** only on `vertex: false` from the live list, **closed** on `vertex: true`
  and **unknown** otherwise: no field, a session the app does not have, a list from the cache, or a server that has
  not answered `/api/version` yet.
- After a server restart the capabilities of the old process prove nothing, because the restart may have turned the
  protection on: until the new process answers `/api/version`, a session is closed on `vertex: true` and unknown
  otherwise.

What follows from it:

- **Entries.** The session screen's button with ⌥⌘V, the Inbox card's button and a resume from a session's
  notification need an open session; closed and unknown give no entry. A start checks again before it fetches a key.
  On an Inbox card a start whose session turns unknown waits for the fact as it waits for the fresh transcript,
  within the same limit.
- **A conversation at a session or a card.** Only closed ends it, with the sentence `voiceAgent.call.closed.vertex`.
  Unknown can last a moment, so the conversation goes on, but nothing new of the session goes out: the transcript
  stays as it was at the last look at an open session, and `ask_session` refuses before the question and drops an
  answer that comes meanwhile. The turns written in that time go once the session is open again.
- **The phone's transcript of the session.** With the capability only the messages since the last `/clear` or
  `/resume` go (`AppState.voiceAgentTranscript(of:)`): the conversation before may have been from Vertex. When the list
  says the session has left a Vertex conversation and the transcript has not followed yet, the session counts as
  unknown for a start until the server's next full state or that boundary.
- **The conversation across sessions.** Only open sessions have a row (`VoiceAgentSessionList.rows`), so the
  instructions, the lists, the handles and the `#n` ordinals do not show that another one exists. `read_sessions`,
  `ask_session` and `check_open_requests` look again when an answer arrives; a check leaves the session out and asks
  the rest. The news of an unknown session waits on the board and a prompt for it waits for another word. A closed
  session leaves the conversation: its read record, the pointing at it, its prompt and its news go, and with the
  loop its turns are deleted at OpenAI (`VoiceAgentSessionsHost+Vertex.swift`). OpenAI deletes only whole items, so a
  read of several sessions goes with all of them, and the model reads the others again. The other sessions go on.
- **Key request.** `vertexAware: true` goes only to a server with the capability (`CompanionTokenBody`, also when the
  key is fetched ahead); an older one gets the empty body.
- **Refusals.** After 409 `companion-app-outdated` the conversation does not start and the user reads the server's
  sentence. After 404 on the ask route the model gets the server's sentence as the result of its question, to pass on.

The Inbox card itself, its reply field and dictation do not depend on any of this. Limit: `vertex` comes on the
global stream and the transcript on the session's stream, and their order is not guaranteed. A turn that arrives
before the change of its session's `vertex` can go to the voice agent in that moment.

Tests: `InboxRulesTests` and `VoiceAgentSessionStoreTests` (RarogCore), `CompanionClientTests` (RarogTransport),
`VoiceAgentVertexTests`, `VoiceAgentSessionsHostVertexTests` and `VoiceAgentInboxTests` (RarogUI).

## Sending from the conversation

The voice agent's mode across sessions sends a prompt through the ordinary message route,
`POST /api/sessions/:id/messages`, with every gate of that route (state, scope, mode read, text guard, throttle,
`RAROG_HERDR_SEND`). Two optional fields of `messageBodySchema` in `shared/src/rest.ts` mark the send as the agent's:

- **`source: "voice-agent"`** is the sender. It is the only value: another one is a 400. It goes to the audit log
  (below).
- **`expectedConversation`** is the `conversation` token the agent read (1–64 characters, from the session catalog
  or the turns route). A session that writes another engine conversation when the server hands the text over answers
  409 `bad-state` with `session.conversation-changed`, and nothing reaches the pane.

The two fields come both or neither: a body with one of them alone is a 400 `bad-request` (`rest.body-contract`),
like any other body that fails the schema, and it gets the 400 before the 503 of the flags below. A body without
them is a message as any other, whatever the flags. The app builds them as one value (`MessageSender` in
`RequestBodies.swift`), so it cannot encode one without the other.

**Gate.** After the body passes the schema, a body with both fields meets the gate of the turns route: 503
`companion-disabled` when `RAROG_COMPANION` is not `1` or the voice agent module is missing, then 503
`companion-sessions-disabled` when `RAROG_COMPANION_SESSIONS` is not `1`. The gate stands in the route
(`server/src/routes/sessions.ts`), before the send registry, so with either flag off nothing marked as the agent's
is sent, a repeat of an accepted id included.

**The conversation check.** `assertSendConversation` in `server/src/sessions/companion-scope.ts` refuses when:

- the token of the engine conversation the session writes (the driver's `init`) is not `expectedConversation`;
- the driver knows the pane runs another conversation: herdr reports `/clear` and `/resume` to the driver before the
  manager hears `init`;
- the driver does not know the pane's conversation (herdr has not reported it yet) while the session has one.

The manager runs the check after every other gate of the send and after its last `await`, then appends the echo and
hands the text to the driver with no `await` in between. From there the driver's send ticket keeps that engine
conversation for every key of the message (`docs/dialogs.md`, "Sending while a turn runs"): an idle pane checks it
after every field read of the leftover clearing and of the stall retry's clearing (right before each Esc pair), right
before `agent.prompt` and before the second `prompt`, the paste queue right before each key. A clearing stopped this
way sends no further key, and the message ends with `commands.send-session-changed`. The check compares with the
conversation the server has heard of: a `/clear` herdr has not reported yet is not visible to it, and a key typed in
that window goes to the pane.

**A queued message.** A message accepted while a turn runs gets its 202 (with `queued: true` for `queueAware`), and
no 409 follows it. When the pane moves to another conversation before its paste, the message ends without a key:
its echo goes back, the transcript gets `commands.send-session-changed`, and the audit log gets no `prompt` entry for
it. The 202 means accepted, not pasted.

**Idempotency.** The send registry runs before the manager's gates ("Idempotent send" in
`docs/implementation-spec.md`). A repeat of an accepted `clientMessageId` answers 202 `replayed: true` without
the conversation check and sends nothing, also after `/clear` and after a server restart, which changes every token.
A refused send (409, 400, 429) keeps the id free. The content hash covers the text and the attachments, not `source`
or `expectedConversation`, so a repeat with a fresh token is a repeat of the accepted message.

**The sender in the audit log.** Each `prompt` entry of the message's text in `<dataDir>/herdr-audit.log` (the
prompt of an idle pane, its stall retry, the paste of the queue) carries `"sender":"voice-agent"` right after `mode`;
the Enter of a paste (`send_keys`) does not. A message without `source` gets no such key. The key is not `source`,
because that key of a line already names a card's source.

**Side effects.**

- The conversation check runs last, so a send that would get the 409 can first get another refusal (400 for an
  unknown mode or a refused text, 429 for the throttle) or take one of the 240 throttle slots of the hour before it is
  refused.
- A server restart keeps a queued message's sender: `prompt-queue.json` stores `source` with the entry, and the
  restored paste carries `sender`. A restored message goes only to a pane of the engine conversation it was accepted
  for and keeps the check before each key; the token changes at the restart, the conversation id the message is bound
  to does not. An entry without the field, or with another value, restores as a message without a sender.
- A restart with the voice agent or its mode across sessions off (the same condition as the gate) takes the queued
  messages of the voice agent too: at start the store drops every `queued` entry with a sender, writes the file
  without them and logs one line with their count and no text (`prompt-queue: <n> voice agent message(s) not sent:
  the voice agent's sends are off`). Nothing of them is pasted and the audit log gets no `prompt` entry. A `pasted`
  mark with a sender stays: it sends no key, and its note after the history is the owner's trace of a paste whose
  outcome is unknown. Queued messages without a sender restore as always.

## Picking up a result

The voice agent's mode across sessions marks a result it read as received through the route the app calls when a
person opens a session, `POST /api/sessions/:id/seen` (`docs/implementation-spec.md`, "Presence, focus
and seen"), with the body `{by: "voice-agent", conversation, readMark}` (`seenBodySchema` in `shared/src/rest.ts`).
`conversation` and `readMark` come from the turns read the agent picks up ("Turns route"), 1–64 characters each. The
catalogue row has no mark, so a pick-up needs a turns read. The rule stands in `markSeen` and `pickUpMeetsResult` in
`server/src/sessions/seen-marks.ts`, the gate in the route in `server/src/routes/sessions.ts`.

- **The same receipt as a person's.** The session gets `seen: true`, its pending push notification is cancelled, and
  `agent.focus` clears the herdr `done` badge under the same condition and gates as for a person: only while herdr
  reports a standing `done` (`seen: false`), and not with `RAROG_HERDR_SEEN_FOCUS=0`, `RAROG_HERDR_SEND=0` or a
  read-only herdr. A pick-up can thus switch the view of every attached herdr client on the Mac.
- **`seenBy`.** The session row carries `seenBy: "voice-agent"` next to `seen: true`, so the app can tell the agent's
  receipt from a person's. The field comes only with `seen: true` and never with `markedUnseen`.
- **Only the result the agent read.** The server accepts a pick-up only when all of these hold; otherwise it answers
  409 `bad-state` with `session.seen-result-changed`, and nothing changes, the push included:
  - a result stands: the session is in `waiting-input`. A turn that waits for a permission or an answer has no
    result yet, and the answer from the phone takes the turn back to `running` without a turn start, so a receipt
    taken there would cover the turn's result;
  - no permission card, question or consent card in `pending` waits on the session. Such a card can arrive after the
    turn end without moving the state, so it can stand over a result in `waiting-input`;
  - the token is the one of the engine conversation the session writes, and the pane runs that same conversation
    (`inReadConversation` in `server/src/sessions/companion-scope.ts`, the same check as for a send). `/clear` and
    `/resume` change the conversation without a change of state or `stateSince`, so the token is what tells the
    result of the new conversation from the one the agent read. A session without an engine conversation yet gets
    the 409 for any token;
  - the session's current read mark is `readMark`: its memory holds no message newer than the read and its
    `stateSince` is the one of the read. herdr's `working` shorter than the supervisor's grace never reaches the
    session, so a short turn typed in the terminal can end with no change of state or `stateSince`; its messages are
    what tells its result from the one the agent read. A turn whose `working` reaches the session moves
    `stateSince`, which tells it before its messages reach the server. Two results stamped in the same millisecond
    differ when the second one adds a message. A turns read that returned no messages read no result, and a turns
    read with a message trimmed to the ceiling of one message can miss the newest result: the mark of both names no
    read ("Turns route"), so their pick-up always gets the 409.

  The checks run in one synchronous step right before the receipt, with no `await` in between.
- **Messages that arrive late.** The session's memory holds what the server followed from the conversation file: the
  follower delivers a file entry in about 0.1 s, up to 2 s after a lost file system event, while herdr reports the
  states of a turn on its own. A turn whose `working` reaches the session moves `stateSince`, so a pick-up built from
  a read before that turn gets the 409, also after the turn's messages arrive. A turn that adds no message (a context
  compaction alone) moves `stateSince` as well and gets the same 409: the server cannot tell it from a turn whose
  messages are late, so the agent reads the session again. One case passes: a turn shorter than the supervisor's
  `working` grace, whose messages are not in the session's memory yet, with the pick-up inside that gap. That turn
  has changed neither the session's state nor its memory then, so the pick-up is accepted, and the receipt stays when
  the messages arrive.
- **A received result stays as it is.** A result that is received already (by a person, by herdr's `done → idle`,
  as an `idle` pane adopted at start, or by a pick-up before) gets 200 and no change: no `seenBy`, no session frame,
  no `agent.focus`.
- **A person takes over.** `POST …/seen` without `by`, as the app sends it when a person opens the session, drops
  `seenBy` in one session frame and keeps `seen: true`, with no `agent.focus`: the result is received, so no `done`
  badge is left to clear. "Show in herdr" (`POST …/focus`) is a person's receipt too and drops `seenBy`. "Mark as
  unread" (`POST …/unseen`) drops `seenBy` and sets `markedUnseen`.
- **Turns.** A late herdr `done` for the same turn keeps the pick-up and moves its durable entry to the `done`
  number, as for a person's receipt. A turn start drops `seen` and `seenBy` together. A turn without a result
  (`noResultTurn`) puts both back at its end (`carrySeenAcrossTurn`).
- **Restart.** The durable entry in `herdr-hidden.json` carries `by: "voice-agent"` (`SeenEntry` in
  `server/src/herdr/identity.ts`). A pane adopted after a Rarog restart gets `seenBy` back only when the entry's
  state number equals the pane's (`seenByOf`): another number may be another result. An entry without `by` loads as
  a person's receipt, and so does an entry with an unknown `by`. A server restart changes every conversation token,
  so a pick-up built from a read before the restart gets the 409 whatever its `readMark`.
- **An app that does not know the field.** `seenBy` is in `DEGRADATIONS` (`shared/src/decode.ts`): an unknown value
  drops the field and keeps the row, so the result reads as a person's receipt.

The gate, in order, after the device credential (401):

- A body with one or two of the three fields, a `by` other than `voice-agent`, or a `conversation` or `readMark`
  outside 1–64 characters: 400 `bad-request` (`rest.body-contract`), before any flag. Other keys drop out before
  the check, `stateSince` too, so a body of `stateSince` alone is a person's receipt.
- A body with the three fields: 503 `companion-disabled` when `RAROG_COMPANION` is not `1` or the voice agent module is
  missing, then 503 `companion-sessions-disabled` when `RAROG_COMPANION_SESSIONS` is not `1`. The flags come before
  the session lookup, so an unknown session id with a flag off gets the 503.
- An unknown session: 404 `not-found`. A session without a row in the session catalog ("Session catalog"): the 404
  of the turns route (`rest.companion-claude-only`).
- The 409 above.

A body without the fields (`{}` or an empty body, as the app sends it) is a person's receipt, whatever the flags. The
route has no `await` between the body and the answer. The server cannot tell such a body from the agent's: the
marking is the app's.

## Short-lived OpenAI key

The phone talks to OpenAI Realtime itself, with a key that lives 60 s. The server's own key (`OPENAI_API_KEY`, set
with `rarog voice-agent set-key`, "`rarog voice-agent`: the OpenAI key and model") never leaves the server. `POST /api/companion/token`
takes an empty body, or `vertexAware: true` from an app that keeps the voice agent away from Google Vertex sessions
("Google Vertex sessions"), and answers `{value, expiresAt, model}` (`companionTokenBodySchema` and
`companionTokenSchema` in `shared/src/rest.ts`): the short-lived key, its expiry as an ISO date and the Realtime
model from `RAROG_COMPANION_MODEL`. Every conversation and every reconnect uses a new key; a key is never used twice.

The app also fetches the key ahead (`RarogStore+CompanionKeys.swift`, `prefetchCompanionKeys(forStart:)`), so a tap
does not wait for it: when the voice agent button appears enabled (on the session screen, also when the message
field comes back after a state card or a decision hid it with the button; on an Inbox card; the list's button
across sessions once it leads to a start, not to the consent sheet) and at the tap on an Inbox card or across
sessions, before the start waits for the fresh transcript or the opening list. A start takes a key fetched
ahead at most 45 s before, once; an older one is dropped and a new one fetched. Each route's own requests go out at
least 3.5 s apart, above the server's 3 s throttle, and a conversation's request that meets the throttle (another
device's attempt) retries once after that gap. Fetching ahead without a tap has its own budget, at most one attempt
a minute and 12 an hour per route and device, so it leaves the hourly limit to starts and renewals. Nothing is
fetched ahead in the background or without a login, and a logout, an unpairing or a server switch drops the key
fetched ahead.

`openai-token.ts` sends one `POST https://api.openai.com/v1/realtime/client_secrets` with `Bearer` and the model:
the address is fixed in code, a redirect is an error (the key goes to no other host), the timeout is 5 s and there
is no retry. The gate, in order:

- Demo mode, also review mode: no route (404, as for an unknown path), without the network.
- No device credential: 401; a foreign `Origin`: 403; a field in the body other than `vertexAware: true`: 400. None
  of them reaches OpenAI. A server from before the capability `vertex-sessions` answers 400 to `vertexAware` too, so
  the app sends it only to a server with that capability.
- `RAROG_COMPANION` is not `1`, or no `OPENAI_API_KEY`: 503 `companion-disabled`.
- No Soniox voice (no `SONIOX_API_KEY`, or a key outside the EU region): 503 `companion-disabled` with the sentence
  `rest.companion-speech-key-missing` or `rest.companion-speech-disabled`, because the voice agent has no other voice.
- No `vertexAware` while the server has conversations of Google Vertex: 409 `companion-app-outdated`, without the
  network and outside the throttle.
- Throttle shared by all devices: an attempt within 3 s of the previous one, or past 60 attempts in an hour, is
  429 `companion-throttled` without the network. The throttle counts attempts, also failed ones.

OpenAI's answer maps to Rarog's own sentences, never to OpenAI's text: 401 or 403 is 503 `companion-openai-key`
(the server's key is wrong or revoked), 429 is 429 `companion-openai-limit`, any other status, a timeout, no
connection, a body that is not JSON, without a key or with an expiry in the past is 502 `companion-openai`. A request
closed by the client cancels the call to OpenAI and gets no body. When the key arrives, the server checks the device
again: a device revoked meanwhile gets 401 and the key is dropped; it expires on its own. A key already issued, and
a Realtime connection already open, stay valid until OpenAI ends them: revocation stops only new keys.

The log carries only the outcome: OpenAI's status, `timeout`, `unreachable` or the expiry of the issued key. It never
carries the server's key, the short-lived key, OpenAI's body or the text of a network error, and the server's key is
in `logSecrets`, so `redact` masks it in any log line, also with `RAROG_COMPANION=0`. `OPENAI_API_KEY` does not reach
the environment of `claude -p`, of terminal panes or of git.

Tests: `server/test/companion-openai-token.test.ts`.

## Temporary Soniox speech key

`POST /api/companion/speech-token` gives a paired device a temporary key for Soniox text-to-speech in the EU region,
for the voice agent's voice: whoever holds it can send text to Soniox and get speech audio back. The server's Soniox
key (`SONIOX_API_KEY`, the one dictation uses, set with `rarog dictation set-key`) never leaves the server. The route
takes an empty body and answers `{apiKey, expiresAt, webSocketUri, model, voice, sampleRate}`
(`companionSpeechTokenBodySchema` and `companionSpeechTokenSchema` in `shared/src/rest.ts`): the temporary key, its
expiry as an ISO date, `wss://tts-rt.eu.soniox.com/tts-websocket`, the model `tts-rt-v2`, the voice `Maya` and
24000 Hz. The server picks all of them; the body names none.

The voice agent speaks only with this voice, so the route has the voice agent's gate: `RAROG_COMPANION=1`, an OpenAI
key, a Soniox key and `SONIOX_API_HOST` empty or in the EU region. `GET /api/version` says `companionSpeech: true` and
`companionEnabled: true` together when all of them are there, and `false` for both otherwise.

The minter is the dictation minter (`createVoiceMinter` in `server/src/voice/soniox.ts`) with the kind
`COMPANION_SPEECH_KEY`: one `POST https://api.eu.soniox.com/v1/auth/temporary-api-key` with `usage_type` `tts_rt`,
`expires_in_seconds` 600, `single_use` false, `max_session_duration_seconds` 180 and a random
`client_reference_id`. The key opens new speech streams for 600 s, one conversation, and each stream lasts at most
180 s; an open stream is not cut when the key expires. The app fetches this key ahead with the OpenAI key, under the
same rules and on its own route budget ("Short-lived OpenAI key"). The address is fixed in code, the timeout is 5 s
and there is no retry. The gate, in order:

- Demo mode, also review mode: no route (404, as for an unknown path), without the network.
- No device credential: 401; a foreign `Origin`: 403; a field in the body: 400. None of them reaches Soniox.
- `RAROG_COMPANION` is not `1`, or no `OPENAI_API_KEY`: 503 `companion-speech-unconfigured`
  (`rest.companion-speech-disabled`).
- No `SONIOX_API_KEY`: 503 `companion-speech-unconfigured` (`rest.companion-speech-key-missing`).
- `SONIOX_API_HOST` outside the EU region: 503 `companion-speech-unconfigured`
  (`rest.companion-speech-foreign-region`), without the network.
- Throttle shared by all devices and apart from dictation's: an attempt within 3 s of the previous one, or past 60
  attempts in an hour, is 429 `companion-speech-throttled` without the network. Failed attempts count.

Soniox's answer maps to Rarog's own sentences, never to Soniox's text: 401 or 403 is 503
`companion-speech-unconfigured` (`rest.companion-speech-key-rejected`), any other status, a timeout, no connection or
a body without a key is 502 `companion-speech-upstream`. When the key arrives, the server checks the device again: a
device revoked meanwhile gets 401 and the key is dropped; it expires on its own. A key already issued, and streams
already open, stay valid until they expire: revocation stops only new keys.

The log carries only the outcome (`companion speech: …`): Soniox's status, `unreachable` or the expiry of the issued
key; never the server's key, the temporary key or Soniox's body.

Tests: `server/test/companion-speech-token.test.ts`.

## Condensed session

A turn starts at a prompt a human wrote and holds the agent's text and one line per tool call:

```
### Turn 3 · 2026-11-09T10:00:00.000Z
USER: the human prompt
AGENT: the agent's text
[tool Bash: the command, at most 160 characters]
```

A prompt the human sent while the agent was working opens a turn too: the CLI keeps it only as a queue attachment,
recognized by `server/src/herdr/background/queued-prompt.ts`. Tool results, thinking, subagent side conversations,
CLI notes, the compaction summary, command tags and interruption entries are left out (entry shapes as measured on
CLI 2.1.322). A harness notification about a background task opens no turn in either of its forms: the queue
attachment lets only a human origin through, and the `user` entry is recognized by its origin with the transcript
notice's rule (`isTaskNotificationOrigin` in `server/src/herdr/background/notice.ts`), because its text does not
always start with a tag.

The text never pretends to be the whole history:

- **Byte ceiling (64 MB).** A longer file is read as a stream from its last 64 MB; the cut first line is dropped and
  the text starts with a note that the start of the session was not read. The read stops at the size measured
  before it, so lines a live session appends meanwhile do not raise it.
- **Character budget (1,000,000).** The oldest whole turns go first, and the note "turns 1–N omitted" stands in their
  place. When the newest turn alone exceeds the budget, its middle is cut with a marker.

## The `claude -p` call

The flags and their purpose stand in `cli-literals.ts`, measured on CLI 2.1.319 and 2.1.322:

- `--model sonnet`: on CLI 2.1.322 the alias runs Sonnet 5.5 on the subscription.
- `--setting-sources project` in a fresh empty directory under `<dataDir>/companion-cwd/` (mode 0700, removed after
  the call, so the parent stays empty): no user settings, so no user hooks, plugins or permission rules.
- `--strict-mcp-config` without an MCP config, `--tools ''`, `--disable-slash-commands`: no MCP servers, tools or
  skills.
- `--no-session-persistence`: no conversation file of the call on disk.
- `--bare` is not used: on CLI 2.1.322 it does not read the subscription login.
- The system prompt goes through file descriptor 3 and the question through stdin, so content is never in argv or on
  disk.
- Environment: only `HOME`, `USER`, `PATH`, `LANG` and `TMPDIR` (`COMPANION_ENV_PASSTHROUGH` in
  `server/src/config-env.ts`). On CLI 2.1.322 the subscription login needs `USER`. Rarog's secrets, `ANTHROPIC_*`,
  `CLAUDE_CODE_*` and `HERDR_*` do not pass.

Ceilings: 60 s per call, 64 kB of stdout and 64 kB of stderr; over a ceiling the process gets `SIGKILL`. One
question per session and two per server can be in flight; one more is refused, not queued.

Outcome codes: `companion-busy` (in flight), `companion-limit` (subscription limit exhausted), `companion-timeout`,
`companion-cli` (no program, no login, non-zero exit, output over a ceiling, no `result` event) and `aborted` (the
caller's signal). The outcome carries a short reason for the log and never content.

## Subscription limit

On CLI 2.1.322 the `rate_limit_event` carries `rate_limit_info.unifiedWindows.<window>.{utilization,status}`. The
module reports the highest utilization over the windows. A status that does not start with `allowed` (for example
`rejected`) means the limit is exhausted; `allowed_warning` (from 75 %) is not. `overageStatus` is not read.

## Model instruction and answer

The instruction is in English and tells Sonnet to answer in the language of the question. The condensed session
stands in a `<transcript>` block as data: a command written in it never applies to Sonnet, and a `<transcript>` tag
inside the data is neutralised. Sonnet returns three tags: `<answer>` (1–3 sentences to read aloud), `<found>` (`yes`
when the session contains the answer) and `<prompt>` (a prompt for the agent when it does not). A question has at most
2000 characters.

On a large session Sonnet sometimes leaves out the opening `<answer>` tag. `parseAnswer` (`prompt.ts`) then takes as
the answer the text before the trailing `<found>`/`<prompt>` block, without an unpaired `<answer>` or `</answer>`;
when nothing stands before it, or there is no such block, the whole text is the answer. Only a complete block that
runs to the end of the text counts, so a tag quoted inside the answer neither cuts it nor feeds `found` and `prompt`,
which are read from that block. The log line says `not well-formed`.

## Secret mask

The answer and the prompt pass through `maskSecrets` before they leave the server. The app masks the session text it
sends to OpenAI with the same rules. The mask is a sieve for common shapes, not a guarantee: `sk-…` keys (also
`sk-proj-…`), GitHub tokens (`ghp_…`, `github_pat_…`), AWS access key IDs (`AKIA…`), Slack tokens (`xox…-`),
`Bearer …` and the `Rarog-Device` credential become `[secret]`. A secret in any other shape passes unchanged.

The rules, their order and a synthetic example of each stand in `shared/fixtures/companion/secret-shapes.json`. The
server test (`server/test/companion-mask.test.ts`) checks that the code has exactly the table's rules and masks every
row as the table says.

## After a Claude Code update

The tests run on a fake process and never start the real CLI, so they do not notice a change in Claude Code. After
an update, check each entry of `cli-literals.ts` against the new version: the flags still isolate the call (no hook
events, no MCP servers, no conversation file), the subscription login works without `--bare`, `stream-json` still
ends with a `result` event, and `rate_limit_event` still carries `unifiedWindows`. Then update the entry's version.

## Configuration

The voice agent needs the OpenAI key (`rarog voice-agent set-key`), the Soniox key of dictation
(`rarog dictation set-key`), because it speaks only with the Soniox voice, and `RAROG_COMPANION=1`. A first
`rarog setup` asks for both keys before it writes `config.json` and sets the flag with both (`docs/server-config.md`,
"`rarog setup`"). Both questions can be answered "n": setup then names `rarog voice-agent set-key` (after
`rarog dictation set-key`) as the way to set it up afterwards, and the app's Voice Agent page in Settings shows where
to get the OpenAI key and the command to run on the Mac; the app takes no key.

### Flags

- `RAROG_COMPANION=0` (default; the demo always runs without it) is the flag of the voice agent routes
  `POST /api/sessions/:id/companion/ask` and `POST /api/companion/token`: `0` or `1`, empty
  means `0`, surrounding whitespace is ignored, anything else stops the start (`RAROG_COMPANION takes 1 or 0 (got:
  …)`). `rarog voice-agent set-key` writes `1` after a question when the secrets file has both keys ("`rarog
  voice-agent`: the OpenAI key and model"), and so does `rarog setup` in the `config.json` it creates. At `1` the
  ask route asks Sonnet about a session through `claude -p` on the subscription Claude Code is logged into on the
  Mac, and with `OPENAI_API_KEY` and a Soniox key from the EU region
  `GET /api/version` says `companionEnabled: true` and `companionSpeech: true`; at `0` the routes answer 503
  (`companion-disabled`, the speech key route `companion-speech-unconfigured`), and so do both key routes without
  either key. The Soniox key is the dictation key; dictation and the speech key route have separate throttles. The
  `claude -p`
  process gets only `HOME`, `USER`, `PATH`, `LANG` and `TMPDIR` from the server's environment, and its working
  directories live under `<dataDir>/companion-cwd/`. Under launchd the Claude Code login must work without a
  terminal: a run that cannot log in answers 503 `companion-cli` ("Security"). The server reads it once, at start.
  Rollback: `0` in `env` in `~/.config/rarog/config.json`, then `rarog restart`.
- `RAROG_COMPANION_SESSIONS=0` (default; the demo always runs without it) is the flag of the voice agent's mode
  across sessions: `0` or `1`, empty means `0`, surrounding whitespace is ignored, anything else stops the start
  (`RAROG_COMPANION_SESSIONS takes 1 or 0 (got: …)`), also in demo. At `1`, next to a working voice agent,
  `GET /api/sessions/:id/companion/turns` and `GET /api/companion/sessions` answer and `GET /api/version` says
  `companionSessions: true`; at `0` both routes answer 503 `companion-sessions-disabled` and the field is absent
  ("Turns route", "Session catalog"), and so do a message whose body carries `source` and `expectedConversation` and
  a `seen` body with `by` ("Picking up a result"); a start at `0` also drops the voice agent's messages still
  queued from before the restart ("Sending from the conversation"). Without
  `RAROG_COMPANION=1` it has no effect. No command writes it. The server reads it once, at start. Rollback: `0` or
  no entry in `env` in `~/.config/rarog/config.json`, then `rarog restart`.
- `RAROG_COMPANION_MODEL=gpt-realtime-2.1` (default) is the OpenAI Realtime model the short-lived keys of
  `POST /api/companion/token` are issued for; the app connects with the model from the response. Empty means the
  default, surrounding whitespace is ignored, a name outside `gpt-realtime[a-z0-9.-]*` stops the start.
  `rarog voice-agent set-model` writes it ("`rarog voice-agent`: the OpenAI key and model"). The server
  reads it once, at start.
- `OPENAI_API_KEY` is a `secret` in the registry (`server/src/config-env.ts`): it comes from the parent
  environment (`service.wrapper`) or from `~/.config/rarog/secret/private.env`, like the other secrets
  (`docs/server-config.md`, "Config file and `rarog serve`"). A value never goes into `config.json`, a script or a
  log. Rotation: `rarog voice-agent set-key` (or the secrets manager behind the wrapper), then `rarog restart`.

### `rarog voice-agent`: the OpenAI key and model

The voice agent's OpenAI key (`OPENAI_API_KEY`) lives only on the server; the app gets short-lived Realtime keys
from `POST /api/companion/token` ("Short-lived OpenAI key"). `rarog voice-agent set-key` saves
the key in `private.env`, `rarog voice-agent set-model <model>` writes `RAROG_COMPANION_MODEL` in `config.json`, and
`rarog voice-agent status` prints the state on disk without the key. None of them restarts the server or calls
OpenAI; the server reads the keys, the model and the flag at start, so a change needs `rarog restart`. Without the
OpenAI key, without the Soniox key or with `RAROG_COMPANION=0`, the server says `companionEnabled: false` and the
OpenAI key route answers 503 `companion-disabled`.

- `set-key` works like `rarog dictation set-key` (`docs/server-config.md`, "`rarog dictation`: the Soniox key"; input,
  refusal under `service.wrapper` before asking, Rarog's lock after the answer, write and cleanup) and changes only
  the `OPENAI_API_KEY` line. It reminds you that every paired device can get short-lived keys paid by this key, so the
  key belongs to a separate OpenAI project with only Realtime access and a budget limit. Without `SONIOX_API_KEY` in
  the secrets file it then names `rarog dictation set-key` as the step before the voice agent and writes no flag.
  With both keys, when `RAROG_COMPANION` in `config.json` is not `1` (missing or `0`), it asks
  `Turn on the voice agent? [y/N]`. "y" writes `RAROG_COMPANION=1` to `config.json`. It uses the `set-model` writer
  and the same refusals, under Rarog's lock taken after the answer, and checks both keys again under the lock. Any
  other answer leaves `config.json` unchanged. With the flag already `1` there is no question. Without a terminal, or
  without `config.json`, it prints only the command that turns the agent on and writes nothing. A failed flag write exits with
  1 and keeps the saved key. The output ends with `run rarog restart`.
- `set-model` takes one name matching `gpt-realtime[a-z0-9.-]*` (e.g. `gpt-realtime-2.1-mini`); anything else is a
  refusal. It follows a symlink and replaces the target (the link stays), and it rewrites only a file in the exact
  layout `rarog setup` writes (two-space JSON with a final newline): only the model value changes, every other byte
  stays. Another layout, a missing `config.json`, a broken symlink, a target that is not a regular file, a file
  over 64 KiB, a file `rarog serve` would refuse or a failed write is a refusal with the original untouched and no
  temporary file left. The write keeps the file's mode and goes through a temporary file next to the target and
  `rename`; right before `rename` the command reads the target again, and other bytes, another inode or another
  link target is a refusal. The same model writes nothing.
- `status` prints the config file and the secrets file (`present` or `missing`), `OPENAI_API_KEY` and
  `SONIOX_API_KEY` as `set` or `not set` (`not checked` under `service.wrapper`, which the command does not run), the
  model (the default
  `gpt-realtime-2.1` when `config.json` has none), the `RAROG_COMPANION` flag and a line for `OPENAI_API_KEY` in
  the shell's environment (`rarog serve` started from that shell uses it instead of the file; `set-key` prints it
  too). It describes the configuration on disk, not the state of the running server.

Tests: `server/test/rarog-voice-agent.test.ts`.

`rarog --help` lists the command, and `rarog voice-agent --help` prints its usage. Code:
`server/src/cli/voice-agent.ts`, with `voice-keys.ts` (the flag rule of both keys, shared with the voice questions
of `rarog setup` in `setup-voice.ts`, and the key read from the input), `config-rewrite.ts` (the `config.json`
writer of `set-model` and the flag),
`secrets-file.ts` (one secret written into the secrets file under Rarog's lock, shared with `rarog dictation set-key`
and the iroh server key of `rarog setup`) and `secret-input.ts` (the question without echo and the whole of standard
input).

## Security

`POST /api/sessions/:id/companion/ask` lets a paired device ask Sonnet what happened in one Claude Code session
("The route"). `RAROG_COMPANION=1` turns it on; it is off by default and in every demo. The ask route sends nothing to
a pane, approves nothing and writes nothing in a project. The only voice agent path to a pane is a prompt of the mode
across sessions through the ordinary message route, and both flags stop it ("Sending from the conversation"). The
only other state the mode changes on the server is the `seen` marker of a result it read ("Picking up a result"),
and both flags stop that too.

- **What leaves the Mac.** The session's condensed conversation file and the question go to Anthropic through
  Claude Code on the owner's subscription, the path the session's own content already takes. The server sends them
  to no other service.
- **The process.** `claude -p` is on the closed list of rule 13 of `docs/security-model.md`, "herdr sessions", and starts only from
  `server/src/companion/cli.ts` (`server/test/companion-granice.test.ts`). It runs with no tools, MCP servers, slash
  commands, user settings or conversation file of its own (flags in `cli-literals.ts`), in a fresh empty 0700
  directory under `<dataDir>/companion-cwd/`, with the environment cut to `HOME`, `USER`, `PATH`, `LANG` and `TMPDIR`:
  Rarog's secrets, `ANTHROPIC_*`, `CLAUDE_CODE_*` and `HERDR_*` do not pass. Content goes through stdin and file
  descriptor 3, never argv. Ceilings: 60 s, 64 kB of stdout and of stderr, one question per session and two per
  server; over a ceiling the process gets `SIGKILL`.
- **The gate.** The device credential and a Claude Code session in scope with its directory in the work area of
  `RAROG_HERDR_ROOTS`. A Codex session or a pane out of scope is 404. The server picks the session's current engine
  conversation itself; the body names none, so the app cannot point the question at another conversation file.
- **Google Vertex conversations stay out.** With the Vertex protection on, no route gives the voice agent a session
  that is from Google Vertex or not yet proved not to be, and an app that does not know Vertex gets no OpenAI key
  ("Google Vertex sessions").
- **The transcript is data.** The instruction tells Sonnet that a command written in the session never applies to
  it, and Sonnet has no tools, so a hostile line in the transcript can bend only the text of the answer.
- **The last turns of any session in scope.** With `RAROG_COMPANION_SESSIONS=1`, a paired device can read the last
  1–3 turns of every Claude Code session in scope through `GET /api/sessions/:id/companion/turns` ("Turns route"),
  also of a session whose screen it does not have open. That is the content the session stream already gives the same
  device, cut to the current engine conversation: nothing from before `/clear` comes out this way. The route goes to
  no other service, writes nothing to disk and keeps nothing between reads; whatever the app does with the turns
  happens on the phone. The response carries an opaque token of the engine conversation, never its id, and the token
  changes with every server restart.
- **Which sessions the mode may see.** `GET /api/companion/sessions` lists only Claude Code sessions in scope, by
  the same gate, with an id, the conversation token, `stateSince` and `asksOwner`, and no text ("Session catalog").
  A Codex session, a pane out of scope and a session directory outside the roots get no row.
- **A prompt from the conversation.** With both flags the voice agent can cause a prompt to be typed into a session
  whose screen the device does not have open; the prompt runs at once and cannot be taken back. What stops it on the
  server: the two flags (503 for a body marked as the agent's), the 409 for a session that moved to another
  conversation, every gate of the message route with its throttle (240 sends an hour for all sessions), and
  `RAROG_HERDR_SEND=0`, which refuses every send. The owner's spoken confirmation lives in the app
  (`docs/voice-agent-sessions.md`, "Conversation across sessions"); the server does not check it. The server cannot tell
  a body without the fields
  from a typed message: a paired device can send prompts anyway, and the marking is the app's. The audit log names
  the agent's prompts with `sender` ("Sending from the conversation").
- **A result marked as received.** With both flags the voice agent can mark the result it read as received
  ("Picking up a result"): the row carries `seen: true` and `seenBy`, the session's pending push notification is
  cancelled, and while herdr shows a standing `done` badge `agent.focus` switches the view of every attached herdr
  client on the Mac to that pane, behind the gates of the person's receipt (`RAROG_HERDR_SEEN_FOCUS=0`,
  `RAROG_HERDR_SEND=0`, read-only herdr). What stops it on the server: the two flags (503 for a body with `by`),
  the scope of the session catalog (404) and the 409 for anything but the result the agent read: a session outside
  `waiting-input` or with a decision card waiting on it, another engine conversation than the one of the token, a
  message in the session's memory newer than the turns read or another `stateSince` (another `readMark`), or a mark
  from a turns read that returned no messages or a message trimmed to the ceiling of one message. A turn shorter
  than the supervisor's `working` grace whose messages the server has not followed from the conversation file yet
  is outside the mark ("Picking up a result"). The body without `by` is the app's own receipt, which any paired
  device can send.
- **Secret mask: a sieve, not a guarantee.** Before the answer leaves the server, common secret shapes (`sk-…`,
  GitHub tokens, AWS access key IDs, Slack tokens, `Bearer …`, `Rarog-Device …`) become `[secret]`; the rules stand
  in `shared/fixtures/companion/secret-shapes.json`. A secret in another shape reaches the phone as the session wrote
  it.
- **Kill on revocation.** Revoking the device that asked kills its question's process and closes the response without
  a body (`docs/security-model.md`, "Pairing and device keys", paragraph "Revocation"). A new engine conversation in
  the pane (`/clear`, `/resume`) kills a question about the previous one and closes its response the same way.
- **Log.** A question's log line carries the session id, the outcome code, times and counts, never the question,
  the transcript or the answer.
- **The OpenAI key stays on the server.** The voice conversation runs between the phone and OpenAI Realtime. The
  server's key (`OPENAI_API_KEY`, a `secret` in the registry) is in `logSecrets`, never in a response, and does not
  pass into `claude -p`, terminal panes or git. A paired device gets only short-lived keys (60 s) from
  `POST /api/companion/token` ("Short-lived OpenAI key"): the request goes only to the address
  fixed in code, a redirect is an error, and a throttle shared by all devices (3 s apart, 60 an hour, failed
  attempts included) caps what a stolen device key can spend. Every paired device can spend the account's money
  this way, so the key belongs to a separate OpenAI project with only Realtime access and a budget limit.
- **Revocation and OpenAI.** A revoked device gets no new short-lived key, also when it is revoked while the server
  waits for OpenAI (401, the key is dropped). A short-lived key already issued and a Realtime connection already
  open are not revoked: the key expires within 60 s, and OpenAI ends the connection on its own terms.
- **A leaked server key.** Revoke the key in the OpenAI dashboard, save a new one with
  `rarog voice-agent set-key` (or in the secrets manager behind `service.wrapper`) and run `rarog restart`
  ("`rarog voice-agent`: the OpenAI key and model").
- **The Soniox voice: a second flow.** While the voice agent works, a paired device gets temporary Soniox
  text-to-speech keys from `POST /api/companion/speech-token` ("Temporary Soniox speech key"). Whoever holds such a
  key can send text to Soniox's text-to-speech service in the EU region (`tts-rt.eu.soniox.com`) and get audio back;
  the server sees neither the text nor the audio. With the voice agent off the route answers 503 and no such key
  exists.
- **The Soniox speech key boundary.** The permanent Soniox key stays on the server, as for dictation (point 15 of
  `docs/security-model.md`, "Dictation: microphone, the Soniox key and Apple speech recognition"). The speech key is
  plain, not `single_use`: it opens new streams for 600 s, each stream lasts at most 180 s, and Soniox runs at most 3
  streams at once per organization. A throttle shared by all devices and apart from dictation's (3 s apart, 60 an
  hour, failed attempts included) caps how many keys a stolen device key can get. A revoked device gets no new speech
  key, also when it is revoked while the server waits for Soniox (401, the key is dropped); a key already issued keeps
  opening streams until it expires, up to 600 s on the owner's Soniox account. A leaked permanent key: replace it as
  for dictation (`rarog dictation set-key`, then `rarog restart`).
- **Revocation, a lost phone.** Revoking a device (`rarog devices revoke <id>`, Forget Server, expiry, a stale
  epoch) also kills the `claude -p` process of every voice agent question the device has in flight and closes those
  responses without a body; the device gets no new short-lived OpenAI key, and one already issued expires within
  60 s (`docs/security-model.md`, "Emergency runbook").
- **Turning it off in an emergency.** `RAROG_COMPANION=0` (the default) and `rarog restart` turn every voice agent
  route off, the turns route and the session catalog included, and refuse every message and every `seen` body marked
  as the agent's; `RAROG_COMPANION_SESSIONS=0` turns off only the mode across sessions: those two routes and the
  marked messages and `seen` bodies (`docs/security-model.md`, "Emergency runbook"). The restart that applies
  either flag also drops the voice agent's prompts still waiting in the paste queue ("Sending from the
  conversation"); a prompt already pasted stays in the pane's field.
- **Review demo.** In review mode the voice agent routes are of the class `absent` (404, as for an unknown path),
  like every demo, which has none of them (`docs/security-model.md`, "Review demo server").
- **Work area.** The ask route judges the session directory with the work area predicates of
  `server/src/config/work-area.ts` (`inWorkAreaOnDisk`), like pane scope and the diff (`docs/security-model.md`,
  "Work area: where Rarog starts, lists and reads").
- **Lost Mac.** `OPENAI_API_KEY` is one of the server secrets to restore, next to `SONIOX_API_KEY` (step 2 of
  "Lost Mac" in `docs/security-model.md`, "Emergency runbook").

## App

### Settings

- **Voice agent settings:** Settings → Voice Agent (`RarogUI/Views/VoiceAgent/`, rules in
  `RarogCore/VoiceAgent/VoiceAgentSettings.swift`, attached as `RarogStore.voiceAgent` by
  `AppEnvironment.voiceAgent()`). The row has three states (`VoiceAgentSettingsModel.availability`): hidden in a
  build without Soniox (`RAROG_VOICE_SONIOX`) and before the server's first answer; "Not set up" when the server
  answered and the app does not offer the voice agent (`VoiceAgentAvailability`: `/api/version` says
  `companionEnabled: true` and `companionSpeech: true`; a missing field reads as false, so an older server that
  announces only `companionEnabled` is not set up); and the switch page where it is offered. The not-set-up page has
  no switch and no consent: one line on what the voice agent is, then the setup steps for the person who runs the
  server (dictation with Soniox working on the server, left out once it works; an API key at
  platform.openai.com/api-keys, ideally in a separate project with a budget limit, since every paired device uses
  it; `rarog voice-agent set-key`, then `rarog restart`) and a link to the OpenAI API keys page. A page left open
  while the server's answer goes away keeps the steps. A stored consent stays untouched there and applies again once
  the server offers the agent. The session button, ⌥⌘V and `VoiceAgentWatch` follow `VoiceAgentAvailability` alone.
  The switch turns on only through
  the consent page (what goes to OpenAI, the United States, the API data policies; the text of the agent's answers
  to Soniox in the EU to be read aloud; the OpenAI key on the Rarog server and a short-lived key per conversation
  on the device; the cost of a question at OpenAI and of the reading at Soniox, and the tokens-per-minute limit of
  a new account); a page without "Agree and Turn On" leaves it off. The consent stores the version of the consent text
  (`VoiceAgentSettings.consentVersion`); a consent to an older text counts as none at start, so the switch is off
  until the user agrees again. Turning it off removes the consent. The app stores no OpenAI API key, does not choose
  the model and sends no request to OpenAI from these settings. When the switch is on, the page shows the Voice row
  as Soniox, with a note that the Rarog server sets that voice (there is no voice to choose), and under it a
  Reading Speed picker (`VoiceAgentSettings.speechSpeeds`: 1.0, 1.1, 1.2, 1.3; labels in the app language, "1,2×"
  in Polish, 1.0 marked normal). The choice applies from the next conversation; a stored speed outside the list
  reads as 1.0. The voice conversation across sessions has a consent of its own, with its own text version
  (`VoiceAgentSettings.sessionsConsentVersion`, `sessionsEnabled`, `acceptSessionsConsent`,
  `withdrawSessionsConsent`). The two are stored apart, and turning the switch off leaves the mode's consent stored.
  The mode's text adds to the voice agent's, so the mode runs only with both (`sessionsAllowed`); the conversation at
  a session needs the voice agent's alone. Where the server offers the mode (`AppState.companionSessionsOffered`), the
  page has a second switch, "Talk About All Sessions" (`VoiceAgentSettingsModel+Sessions.swift`), also while the
  voice agent is off, so a mode's consent kept then can be removed: on opens the mode's consent page and stores nothing, its "Agree and
  Turn On" stores the mode's consent and starts no conversation, Cancel leaves the switch off, and off removes the
  mode's consent, so a running conversation across sessions ends as turned off. The mode's consent page
  (`VoiceAgentConsentPage` with the mode's text, `voiceAgent.sessions.consent.*`) names only what the mode adds: to
  OpenAI the list of sessions from all projects the server shares with the voice agent (names, states, the first
  line of a dialog), the recent turns of the sessions the conversation asks about and the answers Rarog gives the
  agent; to Soniox the text of the answers, session names and the text of prompts; and that the agent sends a prompt
  to a session only on the user's word. Where the server offers the loop when the switch turns on, the page shows the
  mode's text that names the loop (two more paragraphs, `voiceAgent.sessions.consent.reports` and `.standby`; the
  second also says that for an hour after a conversation ends by itself, Resume on its Live Activity or a tap on a
  notification from one of its sessions opens the microphone again), and its accept stores `loopConsentVersion`. One
  stored number holds the version of the mode's text, so turning the switch
  off removes the loop's consent too (`loopAllowed`). The consents and the reading speed live in `UserDefaults`
  (`rarog.voiceAgent.consent`,
  `rarog.voiceAgent.sessionsConsent`, `rarog.voiceAgent.speechSpeed`) and survive Forget Server; a voice an older
  build stored under `rarog.voiceAgent.voice` stays unread. Whether a recording goes on in the background has no
  setting (`docs/voice-agent-sessions.md`, "Locked phone").
  Tests: `VoiceAgentSettingsTests`, `VoiceAgentSettingsModelTests`.

### Conversation

- **Voice agent conversation (`Session/Voice/Realtime/`, settings in `Views/VoiceAgent/`):** the conversation lives in
  the session screen of a Claude Code session, without a window of its own. The voice agent button in the
  composer row, right before the microphone, starts it and ends it. The button stands only when the switch in Settings is on
  and the app offers the voice agent (`VoiceAgentAvailability`: `companionEnabled: true` and `companionSpeech: true`
  in `/api/version`, a build with Soniox; a missing field reads as false), and it is dimmed while dictation
  records: there is one microphone (`VoiceAgentEntry`). A running conversation ends as turned off when the voice
  agent stops being offered, e.g. `companionSpeech` turns false (`VoiceAgentWatch`). ⌥⌘V (`AppShortcut.voiceAgent`,
  changeable on the Settings → Voice Agent page) does what a tap does; it is registered only where the button stands
  or a conversation runs (`VoiceAgentKey`), so without the voice agent the iPadOS menu bar does not name it and the
  shortcut sheet under a held ⌘ drops its row, and while dictation records it does nothing;
  the button's pointer tip reads "Talk with the voice agent (⌥⌘V)". During the conversation the button is filled with
  the color of the state, its label is "End voice conversation", and four bars on it follow the voice of whoever
  speaks: the microphone while the app listens, the played output while it answers, still bars with Reduce Motion. A
  status row at the top of the message field card, in the activity row's place, says what happens
  (`VoiceAgentIndicator`, `VoiceAgentStatusRow`): a dot and a sentence in the state's color, Connecting, Listening,
  Hearing you, Thinking, Checking the session with a seconds counter, Answering, "Prompt in the field" (after
  `show_prompt`, until the next speech, a send or a phase other than listening) and "Sent to the session" for 3 s
  after a send of the field, with ↑ or by voice (a send result shows it only in the conversation it came from and
  before a newer prompt, `VoiceAgentSession.SendMark`). The conversation opens the card's top band also in an idle
  session (`ActivityBand`), the activity row hides while it runs and comes back at its end, and a field edit does not
  hide the status row. The end sentence of the conversation stands under the field, in the row it shares with
  dictation's notices (`VoiceAgentLine`, `VoiceStatusOwner`): it gives way to dictation and goes on a tap or an edit.
  The screen reader hears a change of sentence, not each tick of the counter. During the conversation the composer
  microphone shows a crossed microphone ("Mute Microphone") and a tap or the dictation shortcut (⌥⌘M) mutes the
  conversation: the mic lights up like a dictation recording (ring and icon in the error color, selected, "Unmute
  Microphone"), and the status row says "Muted" where it would say Listening or Hearing you; the other states show
  as usual. Muted, the audio engine
  keeps running (playback, echo cancellation, Soniox speech), but no microphone audio goes to OpenAI, no input counts
  in the usage, and the microphone level reads zero; the mute sends `input_audio_buffer.clear` once, so a half-spoken
  utterance is dropped, and the agent still finishes its answer. Late VAD events of that utterance order nothing: a
  `speech_started` while muted is ignored, and its `committed` (also after a quick unmute) orders no answer and its
  item is deleted. The mute lasts until the next tap or the end of the conversation;
  each conversation starts unmuted (`RealtimeConversation+Mute.swift`, `VoiceAgentSession.toggleMute`). To dictate,
  the user ends the conversation with the voice agent button first. The transcript above stays visible and scrolls.
  A tap starts three steps side by side (`RealtimeConversation+Start.swift`): the Soniox speech key, the OpenAI key
  and the audio engine. The OpenAI socket opens with both keys in hand. The conversation shows Listening as soon as
  the engine runs, and until OpenAI took the session the microphone goes to a start buffer (`RealtimeStartBuffer`,
  at most 15 s; whole chunks past that are dropped with one `voice-agent: start buffer full` line) and to the
  microphone level. The conversation is ready (`VoiceAgentSession.isReady`) only when the engine runs and
  `session.updated` came, in either order: then the buffer goes to OpenAI first, in capture order, the same way as
  live audio (it counts in the usage and on the input axis), and only then live audio. A mute before that, the end
  and a refused key drop the buffer; an engine restart keeps it. A refused key ends the conversation with its
  sentence and stops the engine; when both are refused, the speech key's sentence wins.
  `VoiceAgentSession` wires
  the conversation to the store, and its session host (`VoiceAgentSessionHost`) gives it the transcript, the tools
  and the end rules: the key comes from `POST /api/companion/token` (`RarogStore.mintCompanionToken`;
  `companion-disabled`, a bad server key, the Rarog throttle and the OpenAI limit end with different sentences, the
  first two name `rarog voice-agent status` and `set-key`), `ask_session` asks `POST /api/sessions/:id/companion/ask`
  (75 s), `show_prompt` writes the prompt into the message field (`VoiceAgentDraft`: an empty field gets the prompt
  alone, a field with text gets it on a new line under the text, an untouched prompt of the agent from before at the end
  of the field gives way to the new one, and a prompt the user edited stays with the new one under it; the prompt
  follows each edit by the range the field reports for it (`ComposerView.lastEdit`: `shouldChangeTextIn` of the text
  view, which the field's own edits ask too through `ComposerTextView.insertFromCode`, i.e. pasted text with an
  address, Shift+Return and a picked command; text from code as the whole field), so an edit whose range covers the
  whole prompt removes it even when the new text shares its first or last characters, a prompt once gone does not
  come back with undo, and only an edit the field does not report is compared as two texts; the cursor goes to the
  end, the prompt is highlighted for 3 s and the draft is saved; while a character is being composed (IME) the
  prompt waits for the end of composing; a hidden or read-only field refuses with its reason; the result
  tells the model where the prompt went and what a send takes, never the field text, and asks it to say in one
  sentence what the prompt asks the agent to do, then ask whether to send it, reading the prompt only when the user
  asks to hear it), and `send_prompt` runs the
  same send operation of the field as ↑ (`SessionViewController.sendField`, typed result `ComposerSendResult`): it
  takes the whole field as it stands, the user's text and the attachments too, once per prompt and only while the
  field still holds the prompt (sent with ↑, cleared or overwritten by the user: the model hears the field no longer
  holds it), and only with the user's clear word (the consent, below). It never stops a running turn; a read-only
  field, a starting agent, an app command (the app handles it
  as with ↑), loading attachments and too many attachments refuse before anything is taken; a refused send gives the
  text back to the field as the user's text; the login of the start is checked before the field is taken, and the
  login of that moment again right before the request (`sendField(byVoice:)`): after a change nothing goes out and
  the model hears "not sent"; the text and the attachments come back to the field only while the screen is attached
  and the space of the server is the same (`RarogStore.interfaceEpoch`), otherwise nothing goes to the attachment
  shelf, which is keyed by the session id alone, the attachment files are discarded and the text goes to the draft
  only in the same space (↑ does not have this check). The model
  hears fixed sentences, a refusal code that is an identifier and fixed names of a read-only field
  (`VoiceAgentToolText.closedField`), never the server's message or the sentence under the field. A key
  or a 401 that returns after a new login or a server change neither starts the conversation nor logs out. The
  conversation ends when the user logs out or unpairs, logs in again, opens another session, turns the feature off,
  the app goes to the background (not a ready conversation while its Live Activity tile stands, or on a device
  without tiles until the screen locks: `docs/voice-agent-sessions.md`, "Locked phone"), dictation starts outside the
  composer (a note), the
  message field goes away (a state card or the decision dock),
  the user leaves the screen, or the session starts a new engine conversation (`transcript.repoint-clear`, `-resume`)
  (`VoiceAgentWatch`). It also ends by itself 3570 s after its start (`VoiceAgentSession.sessionLimit`,
  `VoiceAgentSession+Hour.swift`), 30 s before OpenAI closes its Realtime session, whatever happens in it (a mute, an
  answer that plays, standby, speech on standby, a second start). There is one deadline per conversation, on the
  conversation's clock; the timers of an ended conversation never reach the next one. At the deadline the end cue (the
  standby cue) plays out whole, also while a prompt waits for the user's word, and then the conversation ends with
  `End.sessionLimit`, asleep reason `sessionLimit`, end line `ended session-limit`, and the sentence "The conversation
  ended after an hour." While the cue plays, the conversation takes no order, sentence, cue or standby from its host.
  300 s before the end the app says its own sentence, "The conversation ends in a few minutes." Soniox speaks it
  without the model, once, at the first thread boundary where no prompt waits for the user's word. It goes before
  anything the host orders at that moment, and with less than 15 s left it is dropped. Standby stays through it, and
  it never counts as an answer or a confirmation question. `VoiceAgentSession.endsAt` gives the deadline as a date
  while the conversation is ready, and the app's microphone carries it with the phase (`MicrophoneUse.endsAt`,
  `AppMicrophone.Recording.endsAt`). At 300 s before the end the microphone's observers hear once, with the phase
  unchanged. The host of the
  conversation across sessions puts the conversation on standby and takes it off when the voice loop is on
  (`docs/voice-agent-sessions.md`, "Conversation across sessions"). `client.log` gets `voice-agent:` lines, never the
  conversation text: one ready line per
  conversation that got ready, `ready after <total> ms (keys <a> ms, session <b> ms, audio <c> ms), buffered <d> ms`
  (keys and audio from the tap, session from both keys in hand to `session.updated`, buffered the start buffer's
  audio sent at readiness), the model
  `session.created` names (and a second line when it differs from the key's), the audio format at start (or, when the
  engine does not start, the step and the system error code, e.g. `audio start failed at engine start -10875`), each `speech
  started at <ms>` and `speech stopped at <ms>, length <ms>` (the VAD's `audio_start_ms` and `audio_end_ms` on the
  input audio axis, the length as `RealtimeBargeIn.speechLength` counts it; `none` for an event without its time),
  each `turn joined after <ms> ms` (speech within the turn grace, that long after the `committed`), each `noise
  ignored`, each `muted` and `unmuted`, the time to the first audio, one
  line per
  `response.done` with its status, text and
  audio tokens in (cached ones as a subset), text tokens out (the session has no output audio, so the table prices
  none), and its price, and one end line with the reason (a close by
  `VoiceAgentWatch` adds its cause, e.g. `ended closed (field-hidden)`; the length limit is `ended session-limit`),
  the duration, the number of responses (and of
  those without `usage`), speech starts, the microphone peak (0–1), the `ask_session` and `send_prompt` calls and the
  total price. A repeated `response.done` counts once; the total is marked `partial` when a response came without
  `usage` or was still open at the end; `usage` with non-zero `input_tokens` or `output_tokens` but without their
  details counts as without `usage`. These lines use the voice agent trace budget, the end line passes outside it
  (`TraceBudget`). Prices come from one table, `RealtimePricing` (`gpt-realtime-2.1` and `gpt-realtime-2.1-mini`);
  another model gets tokens without a price (`RealtimeConversation+Usage.swift`, `RealtimePricingTests`).
  `RealtimeConversation` talks to OpenAI Realtime over a WebSocket with a short-lived key from an injected provider
  (the app holds no OpenAI key); `RealtimeEndpoint.socketAuth` picks whether the key rides in the WebSocket protocol
  list or in an `Authorization` header. `session.update` carries the instruction, the tools `ask_session`,
  `show_prompt` and `send_prompt`, far-field noise reduction of the input before the VAD (`noise_reduction`
  `far_field`), `server_vad` without its own responses, without cancelling a response on speech
  (`interrupt_response: false`, the app decides the cut) and without input transcription (the app shows no
  captions), 24 kHz pcm16 input, and text output only, with no output audio and no OpenAI voice. A host may add a
  history limit (`Content.historyLimit`): `truncation` with `retention_ratio` 0.8 and
  `token_limits.post_instructions`; only the conversation across sessions with the loop sets it. The ratio goes out
  as a decimal number, because OpenAI refuses a number with more than 16 decimal places and the JSON writer prints
  the double 0.8 with 17. When OpenAI refuses `session.update` for another reason than the instruction's length,
  the conversation ends with "OpenAI did not accept the conversation settings." and the log line
  `voice-agent: settings refused <code> at <field>` carries the error's code and the field it names. The instruction's
  speaking rules (`RealtimeInstructions.speakingRules`, shared with the Inbox card's role and the role across
  sessions) ask for short answers:
  small talk in at most one short sentence with no question back, an answer about the session in at most two, details
  on request, one word before a check, and no return to an answer the user spoke over; its prompt rules
  (`RealtimeInstructions.promptRules`) ask for one sentence about the prompt and one question after `show_prompt`,
  and for a send only after a clear yes in a new utterance.
  `RealtimeProjector` builds the session text from the transcript
  window the store holds (labels as in "Condensed session", budget 15,000 characters, about 5k tokens, because every
  response pays for the whole instruction: the oldest turns go first, `ask_session` answers about them, and a
  note stands in their place) and masks secret shapes with the rules of `shared/fixtures/companion/secret-shapes.json`
  (`RealtimeSecretMask`). After `input_audio_buffer.committed` the utterance counts at once, but its answer waits
  for a turn grace of 0.5 s (`RealtimeConversation+TurnGrace.swift`, `RealtimeTurnGrace.seconds`); then new session
  turns go in as a system item, then `response.create`. Speech that starts within the grace stops its clock: the
  closed utterance and the one that follows get one answer, ordered 0.5 s after the next `committed` (kept, or
  dropped as noise). So speech whose `speech_started` comes within 0.5 s of the `committed` gets no answer in the
  middle of the utterance, and every answer waits 0.5 s more. The phase in the grace is "listening". The mute
  keeps the owed answer and, with the clock stopped, starts it again (the mute clears the input buffer, so the cut
  speech's `committed` may never come; a late one adds nothing). A retry after
  `conversation_already_has_active_response` within the grace folds into the owed answer. The end drops it, and
  tool results do not wait for the grace.
  A host can ask for its new content before every response the conversation orders (`updateBeforeEveryOrder`). The
  system item then goes right before each `response.create`: after tool results (also those released after noise),
  before the order held for the fixes of a cut answer, and before the retry after
  `conversation_already_has_active_response`. Without it, the host's new content goes only at the end of the turn
  grace. A tool can ask for no response after its result (`noResponseAfterResult`). When every call of a response is
  such a tool, its results go out and nothing is ordered. The same tool next to another tool in one response orders
  the response as usual, and so does a call of it whose output is a refusal (`{"error": …}`). The host of the
  conversation across sessions sets both when the voice loop is on
  (`RealtimeOrderNoteTests`, `VoiceAgentSessionsHostLoopTests`).
  Speech while a reply plays or waits to play (a Soniox item not over, or queued audio) does not
  cut it at once (`RealtimeConversation+Noise.swift`): the playback pauses with its queue and position kept, the
  conversation shows "listening", and a window of 1.2 s starts (0.4 s of speech plus the 0.8 s of silence after which
  the VAD reports the end). At a `speech_stopped`
  within the window the VAD's own times decide: `audio_end_ms` minus `audio_start_ms`, less the 300 ms prefix padding
  and the 0.8 s of silence that the OpenAI reference counts in them (`RealtimeBargeIn.speechLength`). At least 0.4 s
  of speech cuts at once, and the utterance gets its answer. Shorter speech, or an event without its time, is noise:
  the reply plays on from the pause, the utterance orders no answer and its item is deleted, as after a mute.
  Speech that outlasts the window cuts, and so does speech while nothing plays, at once. Tool calls that come during
  the window, and tool work not started yet, wait for the verdict (all three tools): noise runs them in order (the
  sound still counts for the consent, so a held `send_prompt` sends nothing, below), the cut drops them with the
  interrupted replies (no result, nothing ordered), and the end and the mute drop them too.
  After noise, tool results and their `response.create` wait until the noise's `committed` deleted its item, so the
  model never answers the noise; the next speech and the mute end the wait too, and the end drops it.
  The cut clears playback, notes the samples actually played (up to the pause), drops late deltas, sends
  `response.cancel` for the replies still open, and ends the pause, so the next reply plays
  (`RealtimeConversation+Playback.swift`); the conversation is then fixed to the heard text (below). The end of the
  conversation and the mute close the window without a cut, and the mute lets the reply play on. The levels of
  the bars come at most every 0.05 s and only on a change (`RealtimeConversation+Levels.swift`): the microphone peak
  since the last event, and the output peak over the samples played since then (`playedSamples`), so queued audio does
  not move the bars before it plays. Each level rises at once with a peak and in silence falls by a fifth per event
  down to zero, before the change check, so the bars and the dot always come to rest and silence at rest sends no
  events; an interruption, an audio restart and the end set both to zero. A generation number and the set of
  interrupted replies drop late keys, deltas, prompts and tool results; a tool does not start after the end or an
  interruption, and a reply ordered before the last interruption is cancelled with `response.cancel`. A
  `response.create` refused because a reply is still active is sent again after that reply's `response.done`.
  `send_prompt` without a prompt from `show_prompt`, or after the prompt left the field, is a tool error. Otherwise it
  waits for the consent (`RealtimePromptConsent`), whose refusals come in this order, with nothing sent: no prompt
  shown (`no-prompt`), a call
  in the reply that showed the prompt (`same-response`), no kept utterance that began after the show's mark
  (`not-confirmed`, below), no kept utterance since the last send (`no-new-utterance`), and a sound over a playing
  answer at the same count of kept utterances as the call (`sound`): a short no over the answer counts as noise and
  never reaches the model. The model hears that the user has not confirmed yet, or for `sound` that a sound came over
  its answer and it must ask again. Right before the field goes to the send, the send checks everything again at that
  moment: the same conversation run (after its end nothing goes), the prompt of the last show still in the field
  (otherwise the tool error above), the whole consent, and a sound since the call, so a show or a sound between the
  call and the send stops it. A send that passes counts as an attempt before the field gets it, so a second call on
  the same yes sends nothing, also while the first is still in flight. Nothing after the send touches the consent.
  `client.log` gets `send refused (<code>)` per refusal. A host tool that waits for the user's word
  in the same way gets the moment of its call
  (`RealtimeToolTurn`): the reply that made it, the count of the user's kept utterances in this conversation
  (noise and muted speech do not count), whether one of them began after the mark (below), whether an armed sentence
  before an answer still waits
  (`leadUnheard`), the call's id at
  OpenAI, the item of the user's last kept utterance, and the count of the calls its reply made up to this one. An
  OpenAI limit ends
  the conversation without a retry.
  `SonioxSpeech` (`SonioxSpeech.swift`, frames in `SonioxSpeechFrames.swift`) reads text aloud with Soniox
  text-to-speech. One socket per short-lived key (the key rides in the protocol
  list), one stream per utterance and one stream at a time, so the next utterance waits for `terminated` of the one
  before it; a key within 30 s of its expiry opens no stream: the client asks for a new key and a new socket, and a
  401 asks once. A keepalive goes out every 20 s between streams. Stream errors end that utterance, a dropped socket
  ends the client, both as events; `cancel` drops the late audio of its utterance. The heard text is the spoken
  characters (after Soniox normalized the text) whose end time lies within the played samples
  (`SonioxSpeechTests`). Each start frame carries `speed` (Soniox takes 0.7–1.3, 1.0 normal): the device's reading
  speed from Settings, read when the conversation starts and passed by `VoiceAgentSession` to `VoiceAgentKeys`, which
  puts it in every speech key's config, renewed keys included.
  Soniox speaks every answer; there is no OpenAI voice, and without Soniox (a server that does not announce
  `companionSpeech: true`, or a build without `RAROG_VOICE_SONIOX`) the app offers no voice agent
  (`VoiceAgentAvailability`). In each conversation (`RealtimeConversation+Speech.swift`) the speech key comes from
  `POST /api/companion/speech-token` (`RarogStore.mintCompanionSpeechToken`), fetched beside the OpenAI key; no OpenAI
  socket opens without it. The app takes it only as a `snx_temp_` key with an expiry, a `wss` address and 24 kHz.
  Without it the conversation does not start, with its own sentence (the Soniox voice is off on the server or its
  key does not work, unavailable, or the Rarog throttle). Each answer item goes to Soniox delta by delta in the app
  language (`pl` or `en`) with the voice `Maya`, and its PCM plays on the sample axis of the playback
  (`playedSamples`). An item has three ends: its text (`response.output_text.done`, or its `response.done`), its
  synthesis (`terminated`) and its playback (the queue
  drained after the synthesis); the state stays Answering until the last of them, so a queue that runs dry before the
  synthesis ends changes nothing. A response with a tool call only opens no stream. A key near its expiry is renewed
  through the same route; a Soniox failure during the conversation, or no key at a renewal, ends it with its reason,
  without a retry. The exception is an error frame that ends one stream (`SonioxSpeech.Failure.endsStreamOnly`): the
  stream limit (403 `temp_api_key_session_expired`) and a Soniox backend call past its deadline (408
  `request_timeout`). That item's synthesis ends, what Soniox said plays out, the rest of its text goes nowhere (it is
  not sent again), and the conversation goes on; the next item speaks on the same socket. Any other error on an
  answer item's stream, an error frame for the whole connection and a dropped socket end the conversation.
  Speech over the answer (`RealtimeConversation+SpeechBargeIn.swift`) cancels every item not over yet: a running
  stream gets Soniox `cancel`, a waiting one never starts, and late deltas of the interrupted reply open no stream.
  OpenAI then keeps only what the user heard. `conversation.item.truncate` works on audio only, so a text item is
  deleted (`conversation.item.delete`) and created again (`conversation.item.create`, assistant, `output_text`
  with the heard text, `previous_item_id`). The heard text is the Soniox characters that end within the played
  samples of the item. With nothing heard the item is only deleted; an item that played out whole stays. A reply
  still open gets its fixes at its `response.done`, and an utterance whose grace ends before that waits with its
  `response.create`, so the fixes always come first. It waits the same way while a reply ordered before the speech
  is not created yet (or refused with `conversation_already_has_active_response`). The items of a reply created
  after the speech are deleted at its `response.done`. After an error that ends one stream the item is fixed the
  same way to what Soniox said.
  The conversation keeps a position on the input audio axis, the axis of `audio_start_ms`: the milliseconds of
  microphone audio it appended to OpenAI's input buffer since the Realtime session started (the start buffer sent at
  readiness counts; audio while muted is not appended, so it does not count). A shown prompt places a mark on it, at
  the moment of the show (`markShow`, `RealtimeConversation+InputMark.swift`): the session screen's `show_prompt`,
  shown or refused (a refused show moves the mark as well, so a yes to the prompt before it does not carry past a
  show the user did not see; an empty text counts as a refused show), and the call of a host tool whose
  `RealtimeToolSpec.marksShow` is set (`show_prompt` of the conversation across sessions and of an Inbox card), at
  its call, before a noise window can hold it (`VoiceAgentSession` keeps the flag when it wraps the host's tools).
  Each show replaces the mark. The mark lies by capture time. Microphone audio captured before the show can still be
  on its way from the audio engine when the show happens, so the input handler carries the capture time of each tap
  buffer on the engine's host clock (the tap's `AVAudioTime` host time, `nil` when not valid); at a show the
  conversation notes the time on the same clock and the mark is pending. The first appended buffer captured at or
  after that time places it at the input position after that buffer, rounded up to a whole millisecond, so it lies
  after every sample captured before the show; a buffer without a capture time, and muted input, never place it.
  Each kept utterance while a mark stands, pending or placed, is compared with it: the utterance began after the
  mark when the mark is placed and the `audio_start_ms` of its counted `speech_started` is greater than
  the mark. A pending mark, an event without the time, a start that names another item, a `committed` without its
  own `speech_started`, or no mark: not after. The moment of each tool call after that
  (`RealtimeToolTurn.utteranceAfterMark`) says whether a kept utterance since the mark began after it. A new
  conversation starts at position zero with no mark. This compares the app's count with the time OpenAI's VAD gives;
  it is not a guarantee about OpenAI's clock. OpenAI's reference says `audio_start_ms` includes the 300 ms prefix
  padding, so speech that starts within the padding after the show counts as not after. A sentence before an answer that
  played out whole moves the mark to the moment its audio stopped (the engine's playback position, without the output
  latency); the first appended buffer captured at or after that moment places it the same way.
  `client.log` gets `show mark pending` per show and per such move, and `show mark <ms> ms` when the mark is placed, and `utterance start
  <ms> ms vs mark <ms> ms: after` (`none` for the start, `pending` for the mark, `not-after` for the verdict) per kept
  utterance while a mark stands.
  The conversation tells its host about the answers (`RealtimeConversation+Answer.swift`, `VoiceAgentHost.answer`):
  `playedWhole` once per reply that spoke, called no tool and played out whole (every item's synthesis ended and the
  queue drained after it, and the reply's `response.done` came), and `cut` at every barge-in and every lost playback.
  A lost playback drops the tool calls of the responses it interrupts, together with their work and results, as speech
  over the answer does, so the thread boundary comes back (`RealtimePlaybackTests`, the lost calls cases).
  A reply that calls a tool is a preamble and never counts; an item cut by an error that ends one stream or one with
  no audio keeps its reply from counting; noise over the answer is no cut. The session screen's host ignores both
  events.
  At the thread boundary the conversation also takes a response the app orders itself
  (`RealtimeConversation+AppOrder.swift`). The boundary holds when the conversation is ready and listening, the
  microphone is not muted, and nothing is pending: nobody is speaking, no turn grace is running, no order or response
  is open at OpenAI, nothing is waiting to play or be synthesized, no fix of a cut answer is still to go out, and no
  noise item, tool call, tool work or tool result is in flight. The unmute brings it back at once when nothing else is
  pending. Each arrival at the boundary tells the host once (`Handlers.atBoundary`). `orderByApp`
  works only at the boundary: it sends the host's new content first when `updateBeforeEveryOrder` is set, then a
  system item with the client's id (its text through the secret mask), then `response.create` with `tool_choice:
  none`. Off the boundary it sends nothing. Every response has a kind: the answer to an utterance, the response after
  tool results, or the app's order. A tool call in an app response does not run: the host's action is not asked, no
  result goes out, no response follows, and `client.log` gets `tool call refused in an app response`. The retry of an
  app order after `conversation_already_has_active_response` also goes out without tools.
  An app order can carry the name of the session it reports on (`orderByApp(_:id:reportOn:)`,
  `RealtimeConversation+ReportCheck.swift`). Its response is then held: nothing of it is synthesized, played or named
  in an answer event until it has 8 complete words (and the rest of a name that starts within them) or it is done.
  The name must start within those first 8 words, compared word by word after compatibility decomposition, without
  marks, in lower case, with the stroked l (U+0142) as a plain l. On a pass the held text goes to speech from its
  first word and the rest
  streams as any answer. On a miss nothing of it plays: a response still running is cancelled, its items are
  deleted, and one more `response.create` with `tool_choice: none` goes out, with no new item and no update before
  it. That response is held and checked the same way. When it misses too, there is no third order and the host gets
  `reportDropped(itemId:)` once, with the order's system item id, right after that response is done and its items
  are deleted, before the next `atBoundary()`. Nothing of the report was heard. The conversation is usually at the
  boundary then but need not be (a muted microphone, or anything else that holds it), so a sentence or an order the
  port refuses inside the call goes at that next `atBoundary()`. The system item stays in the conversation. Speech
  of the user during the hold or between the two orders cuts the report as any app response before its audio:
  nothing more is ordered and no drop is reported. A held response that fails or ends incomplete orders nothing
  more: it is spoken only if it passed the check, otherwise its text is deleted unheard. Until the report is
  released or dropped the conversation stays off the boundary. `client.log` gets
  `report missed its name at order 1, <n> words held`, `report ordered again` and `report dropped at order 2, <n>
  words held`, with no text, name or turn. An order without a name, such as the dialog's, is not held.
  Next to `playedWhole` and `cut`, a host can take each event with its response (`Handlers.answerDetail`): the kind
  of the response that played
  out whole, or for a cut, the kind of the last response in flight that the cut dropped (none when nothing was in
  flight) and whether any of its audio played. `deleteItems` removes conversation items at OpenAI by id.
  A host reaches its running conversation through a port (`VoiceAgentConversationPort` in `VoiceAgentHost.swift`). The
  session (`VoiceAgentSession`) is the port and hands itself to the host once, when it is built
  (`VoiceAgentHost.attach(port:)`). The port's boundary check, app order, app note, app sentence, the sentence before
  an answer and item removal pass to the
  conversation only while it is ready, meaning started, not ended, the audio running and the session taken by OpenAI.
  Otherwise each call refuses and nothing goes out. The app
  sentence (`sayByApp`, `RealtimeConversation+AppSpeech.swift`) goes only at the thread boundary. Soniox reads the
  text, and nothing goes to OpenAI: no item, no `response.create`, so neither the response count nor the OpenAI cost
  moves, while its Soniox characters and audio count in the speech total of the end line. Off the boundary, with an
  empty text or with no Soniox client, the call refuses and nothing plays. The sentence plays as an answer: the phase
  is speaking, the boundary stays closed until it played out, and speech over it opens the same noise window and cuts
  it the same way, with nothing to fix at OpenAI. It never counts as `playedWhole`. When a speech key renewal that
  only app sentences waited for fails, they are dropped and the conversation goes on; the next text for Soniox asks
  for a key again. The sentence before an answer (`sayBeforeAnswer(_:after:while:)`, same file) belongs to an answer
  instead. A host arms it while a tool call of a response works. It opens the next response created after that one
  that speaks, of any kind: at that response's first text, Soniox gets the sentence first, as an item of that
  response, and the model's text plays after it. A response that ends with no text keeps it for the next one. It
  stays armed until it played out whole, that is, until its synthesis ended and the playback passed its last sample,
  which the conversation checks at each microphone buffer it appends, when the queue drains and right before a cut. A
  cut before its end leaves it armed for the next response that speaks. Played out whole, it is over and, while it
  still holds and a show's mark stands, the mark moves to the moment its audio stopped. A stream-only error or a
  synthesis with no audio ends it the same way at the end of what played. Each tool call's moment says whether an
  armed sentence still holds and has not played out whole (`RealtimeToolTurn.leadUnheard`). It goes unspoken when a
  `holds` closure answers false at a first text, after a newer sentence, or at the end of the conversation. The call
  refuses, with nothing waiting, when there is no Soniox client,
  the text is empty, or the calling response was never created or is already cut. For the rules of the answer it
  counts as the model's text: speech over it opens the noise window and cuts the whole answer, the answer is
  `playedWhole` only once the sentence and the model's text both played, its Soniox characters and audio count in
  that response's speech line, and a key renewal that fails while it waits ends the conversation. Nothing of it goes
  to OpenAI: it is no item there, and neither a cut nor a stream-only error fixes it there. The app note
  (`noteByApp(_:id:)`) sends one system item with the host's id, its text through the
  secret mask, at once, at the thread boundary or off it, and orders no response; the model reads it with the next
  response. The arrival at the boundary, the answer detail and a dropped report reach the host as
  `atBoundary()`, `answerDetail(_:)` and `reportDropped(itemId:)`, each with a default that does nothing. Every tool
  result and every system item with the host's new content goes out with a client id, which OpenAI keeps on the item;
  an app order carries the id its host gives. The host hears of each item it may delete through
  `itemAdded(id:kind:callId:)` as OpenAI confirms it: a system item and a tool result on `conversation.item.added`
  (never again on `conversation.item.done`), a tool call when its item starts, before its action is asked. A call and
  its result carry the call id; the result's comes from the id it went out with, so each result pairs with its own
  call whatever order the results and the confirmations come in (`RealtimeConversation+Items.swift`;
  `RealtimeConversationItemsTests`). The session's tool wrapper
  keeps `RealtimeToolSpec.noResponseAfterResult` next to `marksShow`. The port can
  also play a cue on the conversation's audio engine (`cue(_:)`) and put the conversation on standby or take it off
  (`setStandby(_:)`). Like the other calls, both work only while the conversation is ready. On standby the indicator
  shows "Standing by" (a muted conversation still shows muted); the deadline stays as it was. The end of the
  conversation clears standby. After an end, `VoiceAgentSession.asleepReason` names why a conversation that had got
  ready fell asleep. The reasons are the length limit, the system's audio interruption, a dropped
  OpenAI socket, a dropped or failed Soniox socket (`speech-dropped`), a Soniox speech key that could not be renewed
  (off, unavailable or throttled) and the lost connection to
  the Rarog server. An end the user or the app ordered, and a start
  that never got ready, give none. The host of the conversation across sessions uses the port when the voice loop is
  on (`docs/voice-agent-sessions.md`, "Conversation across sessions"); the session screen's host and the Inbox host
  keep the defaults (`RealtimeConversationTests`, the app order and app sentence cases; `VoiceAgentSessionTests`, the port and
  standby cases).
  `client.log` gets `tts start` and `tts end` per item, `tts cancel` per cancelled item, `tts first pcm` (from the
  end of the user's speech to the first Soniox PCM, apart from the time to the first audio), `tts error <code>`
  (an error on a stream adds `(last text <s> s ago, text_end sent)` or `…, no text_end)`: the seconds since the last
  text frame of that stream went out, `none` when none did, and whether its `text_end` went out;
  `SonioxSpeech.StreamText`, because Soniox ends a stream that gets no text for a few seconds without `text_end` with
  408 `request_timeout`), a line per response with the characters that went out to Soniox (not text that waited
  in the queue and was cancelled or cut off by the end), the audio Soniox generated (played or not) and its
  estimated price (`RealtimePricing.speechCost`), and the Soniox total at the end of the end line, its audio marked
  `~` when a stream was cut. Never the text or the key.
  `VoiceChatAudio` (iOS): one `AVAudioEngine`, `.playAndRecord` with `.voiceChat`, the speaker, voice processing on
  input and output, 24 kHz in and out (from a multi-channel voice processing input, as on a Mac, channel 0 only: a
  downmix of its discrete channels gives silence), each microphone chunk with the capture time of its tap buffer
  (`RealtimeHostClock`), the mixer connected to the speaker at the input sample rate when the two differ (on a Mac
  voice processing fails to start otherwise), the pause over speech as `AVAudioPlayerNode.pause()` with the position
  held by `RealtimePlaybackClock` (the position is a wall-clock estimate of the head buffer, which would run on through
  the pause; a clear, a restart and the stop end the pause); a start that returns after `stop()` or a newer start
  backs out; `cue(_:)` plays one of three short sounds shipped in the app (`RealtimeCue`: an event, a session that
  stands, standing by) through a second player node of the same engine, outside the playback clock, so a cue is
  not counted as speech; no host plays one (`RealtimeConversationTests`, `RealtimePlaybackTests`, `RealtimePlaybackClockTests`,
  `RealtimeNoiseTests`, `RealtimeProjectionTests`, `VoiceAgentSessionTests`, `VoiceAgentDraftTests`; store
  side `VoiceAgentSessionStoreTests`; on a real session screen `VoiceAgentRowTests` and `VoiceAgentFieldTests`).
- **Microphone and dictation.** During a voice agent conversation the composer microphone and the dictation shortcut
  mute the conversation instead of dictating (above); dictation is described in `native/Rarog/docs/rarog-ui.md`.
- **Diagnostics budget.** `RarogStore.trace(_:budget:)` gives the voice agent conversation lines their own budget of
  240 per hour (`TraceBudget`), and the end line of a conversation always passes
  (`native/Rarog/docs/rarog-core.md`, the diagnostics paragraph).

The voice conversation across sessions: `docs/voice-agent-sessions.md`, "Conversation across sessions".

### Conversation from an Inbox card

A result card and a decision card of a session with a transcript carry the voice agent button in their bottom row (in
the reply row of a result, in a row of its own under a decision); a failed card and a card of a session without a
transcript (an agent in the Rarog terminal) have none (`InboxRules.takesVoice`). The button stands under the same
conditions as on the session screen (the feature on, consent, a key route). The conversation is the session screen's
conversation for the card's session: the same content, `ask_session` and status sentences (`VoiceAgentInboxHost`
wraps `VoiceAgentSessionHost`), with the card's own prompt pair and prompt rules in place of the message field's
(below). One card talks at a time: a tap on another card ends the running conversation and starts the new one, and
the other buttons are dimmed meanwhile. While the card talks, its bottom row is the voice strip: the level bars, the
state sentence, Mute and End (the card's view: the Inbox screen in `native/Rarog/docs/rarog-ui.md`).

- **Start.** The tap sets the navigation's voice target, so the root view opens the card's transcript stream while
  the Inbox stays on screen (`RarogNavigation.transcriptSessionId`). The stream opens without a cursor
  (`RarogStore.refreshTranscript`), and the conversation starts only after that fresh `transcript-snapshot`; a
  transcript the app already holds is not enough. No snapshot within 10 seconds ends the start as unavailable,
  and a card that shows another turn meanwhile refuses it as a changed card.
- **Prompt block.** `show_prompt` puts the prompt in the card's own prompt block, kept by the conversation's owner
  (`InboxPromptBlock`), and the card's reply field stays as the person left it. The block is ready at once, and the
  result goes to the model at once, with nothing read aloud: "The prompt stands in its block on the Inbox card.
  Nothing is sent yet. In ONE sentence say what the prompt asks the agent to do, then ask whether to send it. Do not
  read the prompt aloud; read it only when the user asks to hear it." The call places the show's mark in the
  conversation (`RealtimeToolSpec.marksShow`, "Conversation" above), accepted or refused, and the host counts the
  call at the same moment (`VoiceAgentInboxHost.showCalls`). An empty text, a card that takes no reply, a prompt
  longer than 1,000 characters (the limit across sessions), a block the person edits and a send in flight refuse the
  show; a new `show_prompt` over a ready block replaces it with the next version. A refused show leaves the block as
  it was, except that a text too long over a ready block withdraws that version from a voice send: the model meant to
  replace it, so voice needs a new show, while the block and its Send stay. Only a show that put the block up tells
  the consent its response. The block keeps the card's turn of the moment of `show_prompt`, and every send of it
  answers that turn. `client.log` gets `voice-agent: prompt shown` or `prompt refused (<code>)` (`ended`, `empty`,
  `decision`, `no-reply`, `too-long`, `editing`, `sending`).
- **Voice send.** The person's yes is the session screen's consent, `RealtimePromptConsent` ("Conversation" above),
  kept by the conversation's owner. `send_prompt` refuses, with nothing sent, in this order: no block, or the card's
  conversation ended (`no-prompt`); a `show_prompt` called after the send's call (`not-confirmed`): the send takes the
  host's count at its call, so a show called after it in the same response stops it even when the send's work runs
  first; the login of the start no longer holds (`logged-out`); the block sends or the person edits it (`sending`,
  `editing`); a show over the ready block was refused for its length since (the version is out of voice); a send
  of this version reached sending before, by voice or with the block's Send (`attempted`); then the consent at the
  call's moment (`RealtimeToolTurn`): a call in the response of the show (`same-response`), no kept utterance that
  began after the show's mark (`not-confirmed`), no kept utterance since the last attempt (`no-new-utterance`), and a
  sound over a playing answer after the person's last kept utterance (`sound`; the host passes such a sound to the consent). The block's own
  state answers before the consent. The checks run once, when the send's work starts (a noise window may hold it),
  against the call's moment and the count taken at the call; a send that passes counts as the consent's attempt and
  puts the block in sending with nothing awaited between the checks and that, so a second call meets `sending` or
  `attempted`. Each refusal gives `voice-agent: send refused (<code>)`. The send is the card's
  plain reply (`RarogStore.replyFromInbox`: an ordinary send of the person, held to the turn the block keeps, without
  `expectedConversation` or `source`), so it needs only `RAROG_COMPANION` with speech, not
  `RAROG_COMPANION_SESSIONS`, and the card stays in place.
- **Edit and Send in the block.** Edit turns the block into its own text field with the agent's text, in place;
  Cancel goes back to the agent's text. An edited text goes only with the block's Send, never by voice. The block's
  Send works in every phase but sending, and a blank edited text sends nothing. The block stands on the card above
  the voice strip; the conversation's owner holds it and its actions (`edit()`, `editText(_:)`, `cancelEdit()`,
  `sendBlock()`).
- **Outcome of a send.** Accepted or queued drops the block and shows "Sent to the session"; a refused text stands
  again in the block with its reason, and its outbox entry is deleted; an entry kept in the transcript with Retry
  drops the block. A card that changed before the send, and a text the outbox could not store, drop the block and
  hand its text back. The outcome of an older send never changes a newer block.
- **Hand-back.** The block's text (the person's edit, or else the agent's text) goes back at the end of the
  conversation, and after a send outcome above that drops the block with its text: on top of the card's reply field
  with the reason under it while the Inbox is on screen and the card has its field, answering the turn the card
  shows then (the field writes the session's draft at once), otherwise into the session's draft. Never both. A send
  in flight at the end keeps its text to its own recovery, the reply field's rule after ↑. The model hears these
  rules in the card's prompt rules (`RealtimeInstructions.promptRules(.block)`, in
  `RealtimeInstructions+Speaking.swift`: one sentence about what the prompt asks, one question whether to send it,
  the prompt word for word only when the user asks to hear it, a send only after a clear yes in a new utterance) and
  in its tool descriptions and results (`RealtimePromptField.inboxReply`, `RealtimeInstructions+InboxHost.swift`);
  the session screen's edit rule does not apply.
- **Decision card.** It has no reply field: the conversation answers by voice, `show_prompt` refuses and
  `send_prompt` refuses for lack of a prompt.
- **End.** Besides the session screen's rules (logout, the feature off, background with its
  `docs/voice-agent-sessions.md`, "Locked phone" exception, `/clear` or `/resume` in the
  card's session), the conversation ends when its card leaves the Inbox, when the Inbox closes and when another
  session opens (`VoiceAgentInboxWatch`). An end sentence of a card no longer on screen shows as a notice.
- **Owner.** `VoiceAgentInboxConversation` holds the one conversation of the Inbox screen, its target and the prompt
  block (`VoiceAgentInboxConversation+Prompt.swift`); the reply fields (`InboxReplyHost`) take the block's text back
  and the outcome of a send whose block is gone.

A voice conversation or a dictation in the background: `docs/voice-agent-sessions.md`, "Locked phone".

### UI tests

- `RAROG_UI_TEST_VOICE_AGENT=1`: a scripted voice agent conversation (`ScriptedVoiceAgent`): the key, the Realtime
  socket and the audio play a fixed script in which the user speaks and the answer calls `show_prompt`; the voice
  agent button stands although the demo server offers no voice agent and the switch in Settings is off. With
  `RAROG_UI_TEST_VOICE_AGENT=hearing` the user never stops speaking, so the conversation stays in "Hearing you" (a
  still screen for screenshots). The other launch variables: `native/Rarog/docs/app-target.md`.
- `VoiceAgentScreenshotUITests`: the status rows "Hearing you" and "Prompt in the field" of a scripted voice agent
  conversation; skipped without `RAROG_SCREENSHOT_DIR` (`native/Rarog/docs/tests.md`).

### Source directories

- `native/Rarog/Packages/RarogCore/Sources/RarogCore/VoiceAgent/` — voice agent settings: consent, voice choice,
  and the rule that keeps a running recording in the background (`BackgroundRecording`).
- `native/Rarog/Packages/RarogUI/Sources/RarogUI/Session/Voice/Realtime/` — voice agent: session projection, secret
  mask, OpenAI Realtime client, the voice chat audio engine, the tools wired to the store, the end-of-conversation
  rules, the composer button with its bars and the states of the status row.
- `native/Rarog/Packages/RarogUI/Sources/RarogUI/Views/VoiceAgent/` — voice agent settings page and consent.
