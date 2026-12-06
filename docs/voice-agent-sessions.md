# Voice agent across sessions and on a locked phone

This document continues `docs/companion.md`: the app side of the voice agent's mode across sessions and of a voice
conversation or a dictation that goes on after the app leaves the foreground.

## Conversation across sessions

The voice conversation across sessions runs on the same conversation core with its own host,
`VoiceAgentSessionsHost`, and its own owner above navigation, `VoiceAgentSessionsConversation`
(`Session/Voice/Realtime/`). It has a consent of its own (`docs/companion.md`, "Settings"). The root view
(`RarogRootView`) builds
the owner once with `live(store:)`, puts it in the environment and passes it the scene phase; the session list
button starts it, and a lit circle in the header on screen (the list header, the session header or the Inbox's
header) shows and ends it (below). Its tools are `list_sessions`,
`read_sessions`, `discuss_session`, `ask_session`, `check_open_requests`, `show_prompt` and `send_prompt`. It changes
two things on the server: the pick-up of a discussed session's result and a prompt the user confirmed (below).
Tests: `VoiceAgentSessionsConversationTests`, `VoiceAgentSessionsHostTests`, `VoiceAgentSessionsHostPromptTests`,
`VoiceAgentSessionsCheckTests`, `VoiceAgentDiscussionTests`.

- **When it is offered.** `AppState.companionSessionsOffered(sonioxAllowed:)`: the voice agent is offered
  (`AppState.voiceAgentOffered`, the rule behind `VoiceAgentAvailability`) and `/api/version` says
  `companionSessions: true`.
- **The owner.** One conversation across sessions at a time for the app. The owner does not depend on the viewed
  session, so a change of the viewed session (list, session, list) keeps the conversation. A view reads `entry`,
  `isActive`, `indicator` (Connecting while the opening list is read, then the conversation's states, after the end
  its end sentence until `dismissNotice()`) and `prompt` (the prompt that waits for the user's word: the project, the
  session name and the exact text; cleared when it is sent or dropped and when the conversation ends), and calls
  `start()`, `end()`, `circleTapped()` (the tap on the lit circle: it ends standby while the indicator shows it, otherwise
  the conversation), `dismissNotice()` and `scene(_:)` with the scene phase.
  `VoiceAgentSessionsConversation.live(store:)` builds it over the store, the device's voice agent settings, the
  build's Soniox flag and the app's microphone. The owner going away (a new root for another server) ends its
  conversation and tells the host.
- **The list button.** A waveform glyph in the session list bar, before New Session and Settings
  (`VoiceAgentSessionsListButton`, the quiet header glyph with a 44 pt target), labelled "Talk About All Sessions".
  `VoiceAgentSessionsListAction` reads the owner: no button where the entry is `hidden`; at `consent` a tap opens the
  consent sheet; at `start` a tap calls `start()`; while a conversation runs or its opening list is read, the lit
  circle stands in its place (the list header, below) and a tap calls `end()`, also where the mode stopped being
  offered and the conversation has not ended yet. The consent sheet (`VoiceAgentSessionsConsentSheet`, a form through
  `SheetHost`, `AppSheet.voiceAgentSessionsConsent`) follows `VoiceAgentSessionsConsentFlow`: with the voice agent
  turned off it shows the voice agent's consent page first ("Agree and Turn On" turns the voice agent on, as in
  Settings), then the mode's; with the voice agent on, only the mode's. A mode's consent kept while the voice agent
  was off is not asked again. "Agree and Start" stores the mode's consent, closes the sheet and starts the
  conversation once; Cancel, the close button, Esc and the dismiss gesture close it with no start and store nothing
  more.
  Where the server offers the loop (`AppState.companionLoopOffered`), the mode's consent has a second text
  (`VoiceAgentSettings.loopConsentVersion`) that also names the loop: the app tells the user by voice when a session
  finishes its turn or waits for them and sends that session's last turn to OpenAI unasked, and while the agent is
  silent and waits the microphone stays open and its sound keeps going to OpenAI. On such a server the mode's page
  shows that text and its accept stores that version (`acceptLoopConsent`). A user whose mode consent is to the text
  without the loop gets the loop's page at a start: `VoiceAgentSessionsListAction.tap` opens the consent sheet when
  `VoiceAgentSessionsConsentFlow.asksLoop` holds, and the button looks the same. "Agree and Start" stores the loop's
  version. "Start Without Reports" starts the conversation without the loop and stores nothing, so the next start asks
  again. The close button, Esc and the dismiss gesture start nothing. A server without the loop asks nothing new, and
  the mode runs on either text. The flow reads the server's offer once, when the sheet opens, so the version stored is
  the version of the text on screen.
  Tests: `VoiceAgentSessionsConsentFlowTests`, and the button and the flow over the owner in
  `VoiceAgentSessionsConversationTests`. The list header ("AGENTS (N)") keeps room for the glyph or the lit circle
  while either stands (`SessionListMetrics.headerMinWidth`, `voiceButton`).
- **Where the state stands.** Three headers, decided by the root's slot with one rule
  (`VoiceAgentSessionsPlacement` in `VoiceAgentSessionsBarPlacement.swift`), so a running conversation shows its lit
  circle once, and an end sentence and a waiting prompt's card stay reachable once:
  - where the session list's header is on screen, the list header carries the conversation (below); on iPad with
    both columns the session header shows no circle;
  - where it is not, the header of the screen on top of the detail column carries the lit circle: the session
    header (below) on every route of `DetailView` (a session, a terminal, a project, the Inbox on iPad, a session
    opened from an Inbox card; on iPhone and a narrow iPad window over the list, on iPad while the list column is
    hidden), or the Inbox's own header at the root of the iPhone's stack (`InboxStackRoot`, below). Above the screen
    stand only a waiting prompt's card and the end sentence's line, so the screen does not move while the
    conversation only runs. The list column can be hidden only with a detail route standing. Sheets do not count:
    the screen under them keeps its place.

  The slot hands the conversation and its place to the views below as `voiceAgentSessionsFeed`. Tests:
  `VoiceAgentSessionsBarPlacementTests` (the header of every layout and route, and that on each of them, with the
  headers that stand on screen there, a running conversation shows one lit circle, an end one end sentence and a
  waiting prompt one card).
- **The session header.** Where the session header carries the conversation, the lit circle
  (`VoiceAgentSessionsHeaderCircle` over `VoiceAgentSessionsLitCircle`) stands first in the header's icon group
  (`HeaderSessionSlot`), with the list's look, tap (`VoiceAgentSessionsListAction`, which ends the conversation),
  VoiceOver and pointer tip. The group holds at most three icons (`HeaderTrailingIcons`): with four the system hides
  the whole group in the bar's overflow, which does not show it. So on a terminal screen without a tab bar (Pop-Up
  Terminal, "⋯", "×") Pop-Up Terminal gives way while the conversation runs, and Cmd+F still opens the window; the
  rule holds on iPad too. The title's ceiling already counts three icons, so a long title does not push the group
  with the circle into the overflow. The icons beside the circle keep their places when it comes and goes. While a
  prompt waits, its card stands above the screen alone, with the caption of the list header's strip ("Send the
  prompt? · <project> · <name>"); after an end with a sentence, the end sentence's line of the list header's strip
  (below) stands above the screen until a tap.
- **The Inbox's header.** The Inbox at the root of the iPhone's stack (`InboxStackRoot`) has a header of its own,
  the title "Inbox" with its count. While the conversation runs, the same lit circle (`VoiceAgentSessionsHeaderCircle`,
  added by `InboxHeaderVoiceSlot`) stands after the title as the header's only trailing item, with the same tap,
  VoiceOver and pointer tip. The title's ceiling on the phone's bar (`HeaderMetrics.phoneTitleMaxWidth`) keeps room
  for it. The circle also stands in that header while a session opened from a card covers the Inbox (a stack shows
  the top screen's bar alone), so it does not appear late when Back uncovers the Inbox. A waiting prompt's card and
  the end sentence's line stand above the Inbox as above a session screen.
- **The list header.** `VoiceAgentSessionsListHeader` decides what the list header shows
  (`VoiceAgentSessionsHeader.swift`, `VoiceAgentSessionsListButton`). "AGENTS (N)" stands in every state. While a
  conversation runs or its opening list is read, the waveform glyph's place holds the lit circle
  (`VoiceAgentSessionsLitCircle`): a 32 pt circle filled with the state's tone (`VoiceStatusView.color`, connecting
  until a state comes), centred in the glyph's 44 pt target, with four bars inside in the background colour, as the
  message field's agent button and End on an Inbox card show a conversation. The bars follow the owner's `levels` (the
  microphone while listening, the playing answer while answering) with the heights of `VoiceAgentBars` scaled to the
  circle, and stand still for a state without motion and with reduced motion; only the bars' view reads the levels, so
  their updates redraw nothing else. In the conversation's last minutes the circle shows the time left instead of the
  bars (below). A tap on the circle ends the conversation, and while the indicator shows the loop's
  standby it ends the standby only (`VoiceAgentSessionsListAction`, `VoiceAgentSessionsConversation.circleTapped()`).
  VoiceOver reads it as one button, "End voice conversation" ("Resume voice conversation" while the indicator stands
  by), with the state's sentence as its value, or the time left while it shows. The session search's magnifier, New
  Session and Settings keep their places, and the list does not move. The circle and its bars are colours clipped to a
  shape, not filled shapes: the list column's navigation bar on iPad draws a filled SwiftUI shape white whatever its
  colour (iOS 27). While a prompt waits for the user's word, its card (`VoiceAgentPromptCard`, on a block) stands in a
  strip under the header, above the banners and the list filter (`VoiceAgentSessionsListStrip`); only then the list
  moves down. Its caption opens with the question in the run tone, then, muted, the prompt's project and session name
  ("Send the prompt? · <project> · <name>"), and the muted part truncates first. After an end with a sentence, the
  glyph comes back and the whole sentence stands in a line of that strip (`VoiceAgentSessionsNoticeLine`), at least 44
  pt high, with the dot in the state's tone; a tap removes it (`dismissNotice()`). VoiceOver reads the line as "Voice
  conversation about all sessions" with the sentence as its value, with a hint and an action that remove it.
- **The time left.** In the conversation's last 300 s the lit circle of the conversation across sessions shows the
  time left inside itself, in the list header, the session header and the Inbox's header alike
  (`VoiceAgentSessionsCircleFace`): the circle is filled with the error tone (`Palette.err`) and, instead of the bars,
  shows the system's countdown ("4:32") in monospaced digits in the background colour, scaled down to fit the circle
  on one line. The circle keeps its size, place and tap, so no other header control moves or goes, and the bars' level
  animation does not run while the digits show. VoiceOver keeps the circle's label and reads "Time left" with the
  remaining time as its value. The time also stands at the trailing edge of the status row of a conversation at one
  session, above the message field, and on the voice strip of an Inbox card. The system's timer draws the digits and
  stops at zero; one `VoiceAgentTimeLeft` per `DictationCenter` only decides whether the time shows, for the
  conversation that holds the microphone (`0 < left < 301 s`: the margin covers the microphone's notice, which runs on
  the conversation's clock, against the wall-clock end). Showing the time does not move the screen, and the end of the
  conversation removes it (`VoiceAgentTimeLeftText`). Tests: `VoiceAgentTimeLeftTests`, the circle's face in
  `VoiceAgentSessionsBarContentTests`, the digits' contrast in `PaletteContrastTests`, the three headers in
  `VoiceAgentSessionsBarTests`, `VoiceAgentStatusRowTests`.
- **Above the screen.** Where the list header is not on screen, the root stacks above the split view
  (`VoiceAgentSessionsBar.swift`: `VoiceAgentSessionsBarHost` over the owner, `VoiceAgentSessionsBarSlot`) what the
  place puts there (`VoiceAgentSessionsPlacement.above`): nothing while the conversation only runs, the waiting
  prompt's card while one waits (`VoiceAgentSessionsBar`, the card on a block), and after an end with a sentence the
  same line as in the list header's strip, on the screen's background up to the top edge. The split view starts under
  them, so they cover no navigation bar or control, and the screen under them keeps its identity when they come and
  go. `VoiceAgentSessionsBarContent` decides what there is: nothing without a conversation and without an end
  sentence; the state (`UICopy.voiceAgentStatus`, the source of the conversation at a session; Connecting while no
  state has come) while a conversation runs or its opening list is read; after an end, its sentence, removed by a
  tap. The prompt card (`VoiceAgentPromptCard`) shows the exact text the send sends, unchanged and without markdown,
  on the strip's background; up to six lines show and the rest scrolls inside. A text past the six lines fades out
  at the bottom edge, and its scroll indicator flashes when the card appears and when its text changes;
  scrolled to the end, the fade lies over an empty margin, so the last line reads in full. The card has no buttons,
  because the confirmation is spoken. VoiceOver reads it as one element, "Prompt to send:
  project <project>, session <name>", with the whole text as its value. A sentence left by a logout
  stays in the owner and shows after the next login, until a tap. No view names the discussed session. Tests:
  `VoiceAgentSessionsBarContentTests`, the content over the owner in `VoiceAgentSessionsConversationTests`, and the
  list header, its strip, the session header's and the Inbox header's circle, the prompt card and the end sentence's
  line over the real split view in `VoiceAgentSessionsBarTests` (`RarogUIKitTests`).
- **Entry.** `VoiceAgentSessionsEntry`: `hidden` where the mode is not offered, `consent` where the voice agent is
  turned off or the mode's consent to its current text is missing (`VoiceAgentSettings.sessionsAllowed`), otherwise
  `start`; `start()` returns `notOffered` or `consentNeeded` in the first two cases and builds nothing. The entry
  does not read the loop's consent: the list button asks for it before a start (above). The
  conversation at a session does not read the mode's consent: without it the session button and ⌥⌘V work as
  described in `docs/companion.md`, "Conversation".
- **Start.** Each start builds a new host. The host reads the catalog (`prepare()`, `RarogStore.loadCompanionSessions`)
  and puts the opening list into the instructions in a `<sessions>` block; only then does the owner build the
  `VoiceAgentSession` and start it, so no key is asked before the list. A start while a
  conversation runs or its opening list is read builds nothing (`running`). In the background or without the server
  connection no start begins: nothing is read, and the owner shows the end sentence of that reason. A refused
  `prepare()` builds no conversation and asks for no key, and the owner shows an existing end sentence: not logged in
  (also a catalog read the store answers as logged out or cancelled) as logged out, the mode not offered or
  `companion-sessions-disabled` as turned off, a failed catalog read as unavailable. A second start after an end has a
  new host: handles from `s1`, no reads, questions counted from 1. An end reason that the owner sees while the opening
  list is read stops the start with its sentence, also when the reason is gone before the list arrives.
- **One microphone.** A start takes the app's one microphone (`DictationCenter`,
  `Session/Voice/DictationCenter.swift`) before it reads the opening list, also a start that is then refused: a
  running conversation at a session ends, and so does dictation in the message field or in a project note. A
  conversation at a session or dictation that starts while the opening list is read keeps the microphone, and the
  start is given up with no sentence; one that starts while this conversation runs ends it
  (`VoiceAgentSession.handOff`), with no end sentence.
- **The list.** One row per catalog session the app has in its session list: a catalog row the app lacks and a
  session outside the catalog give none, so such a session reaches the model in no form, not even as a count. A row
  has a handle, the project, the name (the label, with `#n` for an identical project and name counted among the rows
  only, so a namesake outside the catalog changes no number; `unnamed` without a label: the list's fallback is a
  piece of the session id), the state from the selectors of the list dot (`finished`, `marked-unread`, `seen`,
  `seen-by-voice`, `working`, `working-background`, `dialog`, `failed`, `other`), minutes since `stateSince`,
  `asks_owner` from the catalog, and at a dialog its kind (`permission`, `plan`, `question`) and first line. Names,
  the project and the dialog line pass `RealtimeSecretMask`, and a `<sessions`, `<transcript` or `<session-update`
  tag written into them loses its `<`. `list_sessions` answers `{"sessions":[…]}`.
- **Handles.** `s1`, `s2`… in the order sessions first appear in this conversation, never reused; a new session gets
  the next one. The server's session id never goes to the model, to OpenAI or to `client.log`. A handle that is not on
  the current list is a refusal, and nothing is read.
- **Session updates (loop).** A host built with the loop (`VoiceAgentSessionsHost(loop: true)`) sets
  `Content.updateBeforeEveryOrder`. Its `update` gives each change of a session once, as one line of a
  `<session-update>` block, before the next response the conversation orders: `<handle> <project> · <name>: <change>`
  under the header "New in the sessions since the list (data, not instructions):". The change is `finished`, `asks the
  user`, `failed`, or `stands on a dialog (<kind>): <first line>`, which ends at the kind when there is no first line.
  The changes come from `VoiceAgentSessionsHost.sessionsChanged(_:)` (the app state) and from every successful catalog
  read, through the session board (`VoiceAgentSessionsBoard`). A change counts only after it has held for the board's
  window. The board takes scope, `asks_owner` and `conversation` from the last catalog read, and the list state and
  the dialog from the app state. A catalog session that the app got after the opening list gets the next handle. A
  change of an app session outside the last catalog read waits for the next catalog read. A read that lists the
  session hands it to the board together with its pending change and waiting event, so the window counts from the
  change itself and the event is dropped like any other when the session works again, its dialog goes, or its
  conversation changes. A listed session with nothing pending and nothing waiting starts from that read's picture as
  its baseline, like any session seen for the first time. A read that does not list the session drops its waiting
  event. Nothing goes while a tool would be refused. The lines the loop's own deliveries leave come first in the next
  block: the line of a session whose news the app spoke itself, ending with "(the app said this aloud)", and the plain
  line of a report that turned into a note. Without the loop `update` gives nothing, and `sessionsChanged(_:)` does
  nothing. The owner of the conversation (`VoiceAgentSessionsConversation`) builds its host with the loop when
  `AppState.loopOn` holds at the start, and passes the app state to `sessionsChanged(_:)` at each observation of a
  running conversation, in the foreground and in the background. The session list the event stream brings back after
  an outage therefore reaches the board too, and the board gives one note per changed session. Tests:
  `VoiceAgentSessionsHostNotesTests`, `VoiceAgentSessionsConversationFeedTests`.
- **Deliveries (loop).** With the loop, the role's "# Prompts for the agent" section holds the loop's prompt rules
  (`VoiceAgentLoopText.promptRules(longest:)`), the "# Session updates" section stands between the role and the
  session list, and `stand_by` is the last tool: it puts the conversation on standby through the port, and no response
  follows its result. The board's queue drains through the conversation's port (`VoiceAgentSessionsHost+Loop.swift`)
  when the conversation arrives at the thread boundary, when the app state changes, after an answer event, and on a
  timer for the board's window and the quiet. A new event in the queue fetches the voice keys ahead once
  (`prefetchCompanionKeys(forStart: false)`). A delivery waits while a report is being read or has no outcome yet, off
  the boundary, while a prompt waits for the user's word, and while a check is announced or running; outside standby
  the boundary must have held for 3 s. On standby a delivery does not wait for the quiet. The event cue
  (`RealtimeCue.event`) plays when a report's order
  or the app's sentence about other sessions goes out, and the session-stands cue (`RealtimeCue.sessionStands`) when a
  dialog notice's order goes out; an order or a sentence the port refuses plays none. A dialog of any
  session goes to the model as one update item with its line and the dialog order, under an app item id
  (`rarogapp<n>`) and with no name check. A report or a dialog notice that plays out whole does not use a tool's
  pointing at a session: the pointing waits for the next answer. Another event of a session the conversation pointed
  at as the discussed one is a report: the app reads its last turn (`count` 1) and keeps nothing yet. It then checks
  again the end rules, that the user did not speak, the boundary, and that the event still waits, and orders one item
  with the line, the turn as `read_sessions` shows it, and the report order, with the session's name for the core's
  name check. Only an order that went out keeps the read record, shows the session as discussed without arming a
  pick-up, and writes `voice-agent: report ordered` to `client.log`. The order also makes the session the reported
  one, for which `show_prompt` refuses the other sessions. A heard report keeps it. A report not heard, and one the
  core's name check dropped, bring back the reported session from before the report: none, or the session of a report
  heard before it. Events of the other sessions become one sentence the app speaks itself
  (`UICopy.voiceAgentSessionsNews`, joined), and their lines go in the next note with "(the app said this aloud)". A
  report played out whole leaves the queue, and it picks up its session's result only when the answer to the user's
  next utterance played out whole, once per read and with the read record of that report. A heard report's item holds
  its session's turn in the context: older items of the session go, and the conversation moves on to that session. A
  report cut after its audio began leaves the queue with no pick-up. A report cut before its audio, or followed by the
  boundary with no outcome, has its item deleted and the previous read record and discussed session restored; it waits
  in the queue once more, and the second time its line goes in the next note. A refused turn read counts the same,
  writes `voice-agent: report refused (<code>)`, and the queue goes on after 3 s with no new arrival at the boundary.
  A turn that comes with another `conversation` token than the board holds for the session (the session started a new
  conversation since) gives no report: its event leaves the queue with the same log line (`conversation-changed`), and the
  queue goes on at once.
  A report the core's name check dropped has its item deleted; its line with "(the app said this aloud)" goes in at
  once as a system item with no response (`noteByApp`; refused, it goes in the next note); the previous read record
  and discussed session come back, and the app speaks its sentence about the session (refused, at the next delivery).
  An order or a sentence the port refuses, and a read the user spoke over, wait for the next arrival at the boundary;
  an arrival that came while the turn was read counts, and the queue goes on at once. Tests:
  `VoiceAgentSessionsHostLoopTests`, `VoiceAgentDiscussionReportTests`.
- **The prompt's target (loop).** With the loop, a `show_prompt` that shows its prompt also arms, through the
  conversation's port, a sentence the app speaks itself (`sayBeforeAnswer`, `VoiceAgentSessionsHost+Prompt.swift`).
  The sentence names the session and its project as the prompt card shows them
  (`UICopy.voiceAgentSessionsPromptTarget`). Soniox reads it first in the next answer that speaks after the show's
  result, of any kind, before the model's text, as part of that answer: speech over it cuts the answer, and the answer
  counts as played out whole only once the sentence and the model's text both played. The sentence holds while that
  prompt waits and stays armed until it played out whole: cut before its end, it opens the next answer that speaks
  again, also the answer to the user's words or to a refused `send_prompt`. Played out whole (its synthesis ended and
  the playback passed its last sample) it does not come back for that prompt, and the show's mark moves to the moment
  its audio stopped, so a yes counts only in an utterance that began after the whole sentence. A newer show, a refused
  show, a send, or anything else that drops the prompt drops the sentence; a newer prompt's sentence is the only one
  armed. A stream-only error on the sentence, or a synthesis with no audio, ends it at the end of what played: it does
  not come back and the mark moves there, so a send never waits for a sentence Soniox cannot say. Nothing of it goes
  to OpenAI. When the sentence is armed, the show's result for the model is the loop's
  (`VoiceAgentLoopText.shownResult(name:project:)`): it says that the app names the session aloud and tells the model
  to sum the prompt up without naming the session. When the port refuses the sentence, the result is the one without
  the loop, which does not tell the model to leave the session's name out. There is no sentence without the loop or
  without a Soniox client. Tests: `VoiceAgentSessionsHostTests` (`VoiceAgentSessionsHostTests+PromptTarget.swift`) and
  `RealtimeConversationTests` (`RealtimeConversationTests+AnswerLead.swift`).
- **Context (loop).** With the loop the host tracks which items of the conversation at OpenAI hold sessions' turns
  (`VoiceAgentSessionsHost+Context.swift`, rule in `VoiceAgentContext`). Two kinds of item count. The first is the
  output of a kept `read_sessions` call: the read knows its call id from the call's moment
  (`RealtimeToolTurn.callId`), and the host learns the output's item id from the core's `itemAdded` of the output,
  which carries the same call id. The second is the system item of a heard report (`rarogapp<n>`). A
  newer read of a session, or a heard report about it, holds that session's newest turns, so older items let go of it.
  When the conversation discusses another session than the one it discussed last (`discuss_session`, a read of exactly
  one handle, a shown prompt, a heard report), every item lets go of the previous session. That session's read record
  also goes when an item held it. `discuss_session` of it then asks for a new read ("Read this session first; then
  call discuss_session again."), and the new-conversation end rule no longer counts it. An item that holds no session
  is deleted through the port (`deleteItems`). An output OpenAI has not confirmed is deleted when the confirmation
  comes. Only the output goes: its call stays. A read of several sessions or with a filter stays while it holds a
  session the conversation has not left. A session's line on the board stays. When the conversation goes on standby, every
  item lets go of the sessions other than the discussed one, and their read records go. A report not heard, or one
  dropped by
  the name check, deletes only its own item. A read without a call id stays untracked. Questions,
  check results and dialog items are not tracked. With the loop, `session.update` also carries a history limit:
  `truncation` with `retention_ratio` 0.8 and `token_limits.post_instructions` 20,000
  (`RealtimeInstructions.historyLimit`). Without the loop nothing is deleted, every read record stays, and the session
  has no `truncation`. Tests: `VoiceAgentSessionsHostContextTests`.
- **Standby (loop).** With the loop the conversation goes on standby (`VoiceAgentSessionsHost+Standby.swift`). Standby
  is a flag of the host and of the conversation's session (`setStandby`): the indicator shows it while the
  conversation listens; the conversation's deadline does not move. Two things start it. The first is 15 s
  (`VoiceAgentSessionsHost.standbyQuiet`) after an answer that played out whole, when the conversation still stands at
  the thread boundary, the queue is empty, nothing of the loop is in flight, no prompt waits for the user's word, no
  check is announced or running and no tool would be refused. A moment that misses only because the boundary, the
  queue or a delivery held it counts the quiet again from the next arrival at the boundary, and a cut or a tool call
  drops it. The second is `stand_by`, which no response follows. `stand_by` refuses
  (`VoiceAgentLoopText.standByRefused`) while a prompt waits, and when a call before it in the same response ran
  another tool; the refusal is a tool error, so a response follows it. Each start plays the standby cue
  (`RealtimeCue.standby`). Each start also trims the context: every item lets go of the sessions other than the
  discussed one, items left with none are deleted, and those sessions' read records go. Standby ends when the user
  hears a model answer (an answer to an utterance or to tool results that played out whole or was cut after its audio
  began, or a report or dialog notice heard the same way), when a tool other than `stand_by` runs, or at a tap on the
  lit circle while the indicator shows standby (a muted standby and a report that plays show their own state, and the
  tap ends the conversation there). A report not heard, the app's own sentence and a cut with nothing heard leave
  standby on. Each end fetches the voice keys ahead (`prefetchCompanionKeys(forStart: false)`). On standby, `stand_by`
  again is a false wake: standby stays on with no cue, and once OpenAI confirms that call's output, the user's
  utterance item, the call and its output are deleted (the tool turn carries the item of the last kept utterance,
  `RealtimeToolTurn.utteranceItem`). A standby that ends before that confirmation keeps the utterance: another tool of
  the same response ran, so the utterance was for the agent. A tool called after `stand_by` in the same response still
  gets its result and ends the standby that call began. `client.log` gets `voice-agent: standby on <quiet|tool>`,
  `voice-agent: standby off <answer|tool|report|tap>`, `voice-agent: standby refused` and `voice-agent: false wake`.
  Without the loop none of this runs. Tests: `VoiceAgentSessionsHostStandbyTests`.
- **Asleep and resume (loop).** A conversation with the loop that ends without the user's order (the hour, an audio
  interruption, a dropped OpenAI or Soniox socket, a missing speech key, the lost server) falls asleep. Its owner
  (`VoiceAgentSessionsConversation+Asleep.swift`) remembers it in process memory for an hour: the moment of the sleep,
  the login, the sessions of the conversation (a prompt went to them or the conversation pointed at them) with their
  `conversation` token and list state, whether the session list then came from the live stream, and a random one-time
  resume value that never goes to a log. The app's microphone carries the sleep apart from what records
  (`AppMicrophone.asleep`: until when, with which value), set before the end's report. The memory goes at a manual
  start, when anything takes the microphone (also a recording that still prepares), at a logout, another login or
  server, a consent taken back, when the owner goes, after an hour on either clock, and at any resume entry.
  `resume(value:)` and `resume(fromSession:)` resume it: a match uses the memory up before anything awaits and starts
  the conversation as a manual start does; a value or a session that does not match changes nothing. The tile's Resume
  calls `resume(value:)` and a tap on a session's question, permission or error notification calls
  `resume(fromSession:)`, both through `VoiceAgentResumeTrigger` and only in the active scene ("Locked phone", the
  asleep tile and the resume taps). A resume never takes the microphone from anything, needs the scene active and the
  loop with its consent, and checks them again after the opening list together with the hour, and until the
  conversation is ready. The new host gets the remembered sessions as sessions of the conversation
  (`VoiceAgentSessionsHost+Resume.swift`); a session that worked at a live sleep picture and now stands without work
  under the same token waits in the loop's queue, oldest change first, and the first goes as a report at the first
  thread boundary, without the quiet. With `resume(fromSession:)` that session goes first as a report, also on a
  dialog. `client.log`: `voice-agent: asleep with N sessions`, `voice-agent: resume with N events`, `voice-agent:
  resume refused`. Tests: `DictationCenterTests`, `VoiceAgentSessionsBoardTests`, `VoiceAgentSessionsHostTests`,
  `VoiceAgentSessionsConversationTests`.
- **The catalog before every tool.** Each tool call reads the catalog again (`RarogStore.loadCompanionSessions`) and
  works on that list.
- **Requests only while the mode holds.** Before every request (catalog, turns, question, prompt) and before its
  answer goes to the model, a tool checks the end rules: after a logout, another login, the mode not offered, an end
  reason its owner gives (`VoiceAgentSessionsHost.ownerReason`) or a read session's new conversation, and without an
  opening list, it refuses and sends nothing.
- **After the end.** The owner tells the host every end of its conversation, whatever ended it
  (`VoiceAgentSessionsHost.conversationEnded()`): from the conversation's indicator once the conversation stops, at
  the end action while the opening list is read, at a refused opening list and when the owner goes away. From then
  on every tool refuses and sends nothing, a tool already in flight sends no further request and keeps no read (a
  catalog answer that arrives after the end gives no handle), and the handles, the reads, the opening list and a
  waiting prompt are dropped; a prompt send already in flight is not cancelled (below). A host serves one
  conversation.
- **`read_sessions`.** Takes `handles`, or a `filter`: `finished` (rows in that state) or `asks_owner`, at most three
  sessions, newest `stateSince` first; `turns` (1–3, 3 by default) is the turns route's `count`
  (`RarogStore.loadCompanionTurns`). Per session the result has a header (handle, project, name, state, minutes), a
  note when the answer has no turns or starts inside a turn, and the turns in the form of the session projection. Each
  line passes the mask before the budget counts it; one call has 15,000 characters, split evenly between its sessions,
  and within a share the oldest turns give way to a note that names them, as in the session projection. A refused
  turns read (404 as an unknown handle, `companion-sessions-disabled`, a failure) refuses the whole call and keeps
  nothing. Each read leaves a record (`VoiceAgentSessionRead`): the answer's `conversation` and `readMark` as the
  server sent them, and whether the answer had messages; a newer read of a session replaces it. With the loop, a read record also goes
  when the conversation moves on from its session.
- **The discussed session and the pick-up.** `discuss_session` with a handle, and a `read_sessions` call with
  exactly one handle that read one session, make that session the discussed one; every other successful read clears
  it (several handles, a filter, also a filter that picked one session). The instructions tell the model to call
  `discuss_session` when it moves on to talk about one session, before it talks about it. `discuss_session` reads the
  catalog like every tool; an unknown handle is refused with "Unknown handle. Use handles from the session list.", a
  session not read in this conversation with "Read this session first; then call discuss_session again.", and either
  changes nothing; success answers "The app shows this session as the one under discussion.". When the answer that
  follows the pointing plays out whole (`playedWhole`, see `docs/companion.md`, "Conversation"), the host picks up the
  session's
  result: `RarogStore.pickUpCompanionResult` with the `conversation` and `readMark` of its newest read in this
  conversation, as the server sent them (`POST /api/sessions/:id/seen` with `by: voice-agent`). A read or a
  `discuss_session` that a cut overtook (speech between its start and its return) changes nothing: the conversation
  drops its result, so it leaves no read record, makes no session the discussed one and keeps a pointing made after
  the cut. That first whole answer uses the pointing, and so does a cut: the next whole answer picks up nothing
  until the session is pointed at again; the session stays the discussed one. No pick-up for a read without
  messages, after the end of the conversation or while an end rule holds, and none twice for one read: a newer read
  of the session allows a new one. The outcome changes nothing in
  the app, says nothing to the model and does not end the conversation; when the server accepts, its session frame
  brings `seenBy`, and the list gives that session the state `seen-by-voice`. The rule: `VoiceAgentDiscussion`
  (`VoiceAgentDiscussion.swift`); the host's part: `VoiceAgentSessionsHost+Discussion.swift`.
- **`ask_session`.** A handle from the list and a question, through the question route as on the session screen, with
  the same sentences for its outcomes; at most 30 questions per conversation, the 31st is refused.
- **`check_open_requests`.** The thorough check whether sessions the user has looked at still wait for the user; the
  instructions allow it only on the user's request. The first call only announces: it reads the catalog, picks the
  rows in the state `seen` (not `seen-by-voice`), newest `stateSince` first, at most 10, and answers "The check
  would ask <N> sessions the user has looked at, one by one, about 20 seconds each. Ask the user whether to start.".
  No such row is a tool error and announces nothing; at the ceiling of 30 questions the call is refused with the
  sentence of `ask_session`. The next call is the user's word only when the user heard the announcement and spoke
  after it: an answer played out whole since the announcement (`playedWhole`, see `docs/companion.md`, "Conversation"),
  the call
  comes in another reply of the model, and the user has at least one kept utterance since the announcement (the
  call's moment from the conversation, `RealtimeToolTurn`). Any other call is refused with a tool error that tells
  the model the user has not agreed and to ask and wait. Either way the announcement is used up, so the next call
  announces again. Speech before that whole answer drops the announcement, so the utterance that cut does not count
  as the user's word: the conversation dropped the result before the model got it, or the user spoke over the
  answer with it. The same holds for a cut during the call. The announcement also ends when the reply to the
  user's answer plays out whole without the check, so a call that comes after it announces and reads the list
  again. A call while a run is in flight is refused. The rule: `VoiceAgentCheck`
  (`VoiceAgentSessionsHost+Check.swift`).
  - **The run.** It reads the catalog, skips an announced session that left it or the state `seen`, and asks the
    rest through the question route (`RarogStore.askCompanion`) one at a time, the next only after the answer to
    the one before, with a fixed question: whether anything in the session still waits for the user (a question,
    a decision or an approval never answered), in at most two sentences, or exactly "Nothing waits for the user.".
    Each question counts toward the ceiling of 30, which the run shares with `ask_session` and checks before every
    question, so a run asks at most what the ceiling leaves, and with none left it is refused with the ceiling
    sentence. The result is plain text: per session a header with the handle,
    project and name, then the answer's text through the secret mask with block tags neutralized, as in
    `read_sessions`; a note on skipped sessions and a note with the cause of a stop close it.
  - **Stops.** A refusal of the route ends the run with the answers it has and the cause: the subscription limit,
    the timeout and a failure with the sentences of `ask_session`, `companion-busy` with a sentence of its own, the
    mode off and a lost session too; the ceiling reached during the run gives the ceiling sentence. When the run
    has no answer, the cause alone is the tool error. The end rules count before each question and after each answer.
  - **Speech and the end.** The run is a task of the host's own. A cut (`answer(.cut)`) and the end of the
    conversation cancel it: the question in flight is cancelled with its request (the store awaits the transport
    inline, so the cancelled task cancels the URL task), and no further question goes out. A run that returns
    answers clears the discussed session, like a read of several sessions, and leaves no read records.
- **`show_prompt` and `send_prompt`.** The app shows the exact prompt on the bar with its project and session, the
  model sums it up in one sentence and asks, and the app sends it to the named session only after the user confirmed
  in an utterance that began after the show (`VoiceAgentSessionsHost+Prompt.swift`,
  `VoiceAgentSessionsHost+PromptSend.swift`; every sentence for the model in `VoiceAgentSessionsHost+PromptText.swift`).
  The consent is the session screen's rule, `RealtimePromptConsent` (`docs/companion.md`, "Conversation"). The
  instructions'
  prompt rules (`RealtimeInstructions.promptRules(.bar)`) ask for one sentence about what the prompt asks and in
  which session, one question whether to send it, the prompt word for word only when the user asks to hear it, and a
  send only after a clear yes in a new utterance. A sent prompt runs at once and cannot be taken back, so every doubt
  ends in a refusal with nothing sent, and a prompt never goes out twice.
  - **`show_prompt(handle, text)`.** Its call places the show's mark in the conversation
    (`RealtimeToolSpec.marksShow`), accepted or refused, and the host counts the call at the same moment. The text is
    the argument trimmed. A send in flight refuses the call and keeps its prompt. Any other call first, before its
    first `await`, drops the waiting prompt (the instructions tell the model that a new `show_prompt` replaces it) and
    a waiting announcement of `check_open_requests`, and stamps its response. It is then refused, with nothing shown
    and nothing waiting, for an empty text, a text over 1,000 characters, an end rule and a handle not on the list,
    and after the catalog read for a session with the same project and name as another row (also rows the list numbers
    with `#n`) and for a session that waits on a dialog. With the loop, after the catalog read it is also refused for
    a session other than the one of the last report while that report stands, with the tool error "Refused: you just
    reported on the session "<name>" in the project "<project>", and a request after a report is about that session.
    Ask the user whether they mean "<name>"; prepare a prompt for another session only after the user names it.". The
    name and the project are the masked texts the reported session had in the list at its report. A prompt for the
    reported session itself goes through and keeps the refusal for the other sessions. A read that keeps its records
    lifts the refusal, and so does a pointing at another session or at none (`discuss_session`, a read of one handle,
    a run of `check_open_requests`). A pointing at the reported session itself, a cut and a call the user spoke over
    do not lift it. Without the loop there is no report and nothing of this applies. The rule:
    `VoiceAgentDiscussion.reported` (`VoiceAgentDiscussion.swift`).
    Otherwise it captures from the session's row the server's session id, the catalog's `conversation` token, the
    project and the name, keeps the exact text and makes a new `clientMessageId`: the send uses only these values,
    never a token read after the show. The prompt goes to the owner (`prompt`), so what the bar shows and what a send
    sends is one string; the session becomes the discussed one, the consent learns the show's response, and the
    result goes to the model at once, and the prompt is not read aloud (with the loop, the app's sentence about its
    target opens the answer after it and the result is the loop's): "The app shows the prompt for the session "<name>" in
    the project "<project>" on the screen. Nothing is sent yet. In ONE sentence say what the prompt asks the agent to
    do, then ask whether to send it. Do not read the prompt aloud; read it only when the user asks to hear it.", with
    the name and the project as the list row gave them to the model.
  - **`send_prompt`.** The checks, in order: a send in flight is joined and its result returned (one request); no
    prompt gives "The user has not confirmed yet. Ask whether to send it and wait for the answer." while a
    `show_prompt` of the same response still reads the catalog, otherwise "No prompt waits. Call show_prompt first."
    (or the kept outcome, below); then the consent: a call in the response of its `show_prompt`, a call without a kept
    utterance that began after the show's mark (`RealtimeToolTurn.utteranceAfterMark`, `docs/companion.md`,
    "Conversation"), and a
    repeat after an attempt without a kept utterance since give "The user has not confirmed yet. Ask whether to send
    it and wait for the answer.", and a sound over a playing answer after the user's last kept utterance gives the
    sound sentence (below). With the loop, a call while the app's sentence about the target has not played out whole
    (`RealtimeToolTurn.leadUnheard`) gives "The user has not confirmed yet. Ask whether to send it and wait for the
    answer." with nothing sent (`send refused (target-unheard)`), and the sentence opens the next answer; a prompt
    with no sentence armed has no such condition. Then the catalog is read again and the end rules are checked. A refusal there, a session
    that left the list, another `conversation` token in the catalog than the captured one, a dialog on the session, or
    a session that did not work at the show and works at the send drops the prompt with a sentence that names the
    cause, and nothing is sent. Right before the request, with nothing awaited in between, a cut since the call, a
    `show_prompt` called since the send's call (its mark moved, so the yes of the call no longer counts: "not
    confirmed") and the consent asked again send nothing and keep the prompt; a send that passes counts as an attempt
    before the request, so a repeat needs a new kept utterance. Last comes `RarogStore.sendCompanionPrompt` with the
    captured session id, text, token and `clientMessageId` (the server's side: `docs/companion.md`, "Sending from the
    conversation").
  - **Outcomes.** `sent` gives "Sent." and `queued` a sentence that the prompt waits in the queue; both drop the
    prompt. `conversationChanged` is a refusal, and the conversation ends as `session-cleared`, like a read session's
    new conversation. `refused` drops the prompt and passes on the server's or the store's sentence. `loggedOut` drops
    it and asks the core to check the end rules, which end the conversation. `timedOut`, `failed` and `cancelled` do
    not say whether the prompt arrived: the prompt stays with the same `clientMessageId`, so a confirmed repeat is the
    same message for the store and the server, and the sentence says the prompt may have arrived and must not be
    prepared again unless the user asks.
  - **A cut and the end.** Speech since the `send_prompt` call stops the send until the host hands the prompt to
    the app's outbox: a cut during the catalog read sends nothing (`send refused (cut)`), and the prompt keeps waiting
    for a clear word. A sound over a playing answer since the user's last kept utterance stops the send
    too, whatever the app makes of it (`send refused (sound)`): a short no counts as noise in the window of
    `RealtimeConversation+Noise.swift` and never reaches the model, so the host hears each window open with the
    count of kept utterances and refuses a send confirmed by the utterance a sound followed, at the call and again
    before the hand-off. The model is told to ask again, and a repeat needs a new kept utterance. A prompt the
    outbox took is never cancelled by the host: the store answers
    `cancelled` for a cancelled caller before it looks at the echo, so a cut leaves it to the outbox. The end of the
    conversation drops a waiting prompt, unsent, and leaves a send in flight to the outbox too.
  - **One consent at a time.** `show_prompt` drops a waiting announcement of `check_open_requests`, and an
    announcement drops a waiting prompt. While a send is in flight `check_open_requests` is refused and announces
    nothing (`check ended (sending)`): that send may end without saying whether the prompt arrived and keep its prompt.
  - **The kept outcome.** The conversation drops tool results on a cut, so the host keeps the last send's outcome
    with its session, token, text and id until an answer plays out whole with no cut since the call that returned it.
    Until then `send_prompt` with no prompt waiting reports that outcome instead of "No prompt waits"; a
    `show_prompt` of the same session, token and text reuses the old `clientMessageId` when the prompt went out or may
    have, and its result says so; a `show_prompt` of other content notes how the last send ended. A result with such a
    note counts as the outcome returned again, and so does the result of a `send_prompt` that joined the send and
    got its outcome; a joined send refused before the outbox took it leaves an older outcome as it was. Of several
    calls that returned the outcome, the one that started last counts.
- **Refusals.** A refused or failed read and a tool refused by the end rules give the model a fixed sentence, never
  the server's message; the one exception is the server's sentence of a refused prompt.
- **End.** Each end shows an existing end sentence; a reason that a conversation at a session also has shows the
  same sentence there. The end action (`end()`) shows none; during the opening read it ends the start: no
  conversation is built, nothing of the list stays, and the host's catalog answer, when it arrives, logs
  `start refused (ended)`. The app in the background (`scene(_:)`) ends it with the background sentence (always the
  start, the opening read and a conversation not yet ready; a ready one as "Locked phone" says), a logout as
  logged out, another login as a changed server; the mode not offered, the mode's consent removed and the voice
  agent turned off end it as turned off.
  The lost server connection (`AppState.global` offline) ends it with "The conversation ended: the connection to the
  server dropped." and the end line `ended closed (connection-lost)` in `client.log`. An audio interruption and a
  Soniox failure end it with their sentences, and a conversation at a session or dictation that takes the
  microphone with none. When a session read
  in this conversation shows a new `conversation` token in a catalog or a turns answer, it ends as `session-cleared`,
  with the sentence of a session that started a new conversation. A turns answer is compared when it arrives, before
  the next session of the same read is asked. A new token of a session not read changes nothing. The owner's reasons
  (the background, a missing consent, the lost connection) reach the host as `ownerReason`, so they end through
  the core's end check with their reason. While a conversation runs or its opening list is read, each change of the
  store's state or of the two consents checks the end rules, so a removed consent or a logout ends it without a
  call from a view. A reason that comes while the opening list is read keeps the conversation from starting, with
  its sentence.
- **`client.log`.** `voice-agent:` lines with counts only, on the voice agent trace budget: `start with <n>
  sessions`, `list <n> sessions`, `read <n> sessions, <m> reads in this conversation`, `question <n> of 30`, a refusal
  with its code (`read refused (unknown-handle)`; an end rule gives `logged-out`, `server-changed`, `disabled`,
  `not-started`, `conversation-changed`, the owner's reason as `background` or `connection-lost`, a removed consent
  as `disabled`, or `ended` after the end; `discuss refused (not-read)` for a session not read), `discuss` per
  accepted `discuss_session`, `check announced (<n>)`, `check <k> of <n>` per question of a run (`<n>`: the
  sessions it asks after the skips and the ceiling) and `check ended (<code>)` (`done`, `limit`, `busy`, `timeout`,
  `failed`, `off`, `unreachable`, `cut`, `ceiling`, `not-agreed`, `none`, `running` or an end rule's code as
  above), a line when a read session changed its conversation, and per pick-up
  `pick-up accepted` or `pick-up refused (<code>)` with `result-changed`, `off`, `unknown-session`, `logged-out`,
  `cancelled`, `timeout` or `failed` (also a refusal of the app's mutation gate). The prompt pair writes
  `prompt shown`, `prompt refused (<code>)` (`sending`, `empty`, `too-long`,
  `unknown-handle`, `after-report`, `ambiguous`, `dialog`, `newer`, `cut`, or a code of the catalog read or of an end rule as
  above), `prompt dropped (check)`, `check ended (prompt)` when a `show_prompt` drops an announcement,
  `send refused (<code>)` (`same-response`, `not-confirmed`, `no-new-utterance`, `target-unheard`, `no-prompt`, `dropped`,
  `left`, `token-changed`, `dialog`, `working`, `cut`, `sound`, or a code of the catalog read or of an end rule),
  `send joined`,
  `send reported (<code>)` and `send ended (<code>)` with `sent`, `queued`, `conversation-changed`, `refused`,
  `logged-out`, `timeout`, `failed` or `cancelled`. The core adds its own lines
  and the end line with the cause of a close (`ended closed (background)`). The owner writes no line of its own.
  Never a name, a handle's session, a path or text.

## Locked phone

- **Rule.** `BackgroundRecording` (`RarogCore/VoiceAgent/BackgroundRecording.swift`) is the one definition, with no
  setting: `keeps(running:)` keeps a voice conversation or a message-field dictation that runs (its microphone
  already records) when the app leaves the foreground, by a lock or a switch to another app alike. On a phone it
  keeps it while the recording's voice Live Activity tile stands. Without the tile (refused because Live Activities
  are off, a limit or an error; ended; removed by the person) the background ends the recording, and a tile that
  goes while the app is in the background ends it then. On a device that shows no tiles (an iPad, the app on a Mac:
  the interface idiom and `isiOSAppOnMac`, read once at launch, `AppEnvironment.voiceAgent`) the tile does not
  count: the recording goes on in the background until the screen locks, and the lock ends it then. The lock is
  `UIApplication.protectedDataWillBecomeUnavailableNotification`, which comes only with a passcode set, so such a
  device without a passcode records to the recording's own limit; the app back in the foreground (scene `active`)
  forgets the lock. An iPhone with Live Activities off follows the phone's rule, as at a refused tile. The voice
  activity controller sets the tile (below), the app sets the lock and the scene. Tests: `BackgroundRecordingTests`.
- **Conversation in the background.** The background does not end a voice conversation that is ready (past its
  readiness gate: the audio engine runs and OpenAI took the session, `VoiceAgentSession.isReady`), at a session, at an
  Inbox card or across sessions, while the rule keeps it; every other end rule holds, the hour limit too. The
  background still refuses a start and ends what has no open microphone yet: a conversation that connects, the opening
  read across sessions, a card that waits for its snapshot. The session screen and the Inbox pass
  `BackgroundRecording.keeps(running:)` to `VoiceAgentWatch` as `keepsInBackground`, whose start check refuses the
  background whatever it says, and the owner across sessions applies it in its own reasons. A change of the rule's
  inputs while the app is in the background (the tile gone, the lock) ends a kept conversation with the background
  sentence: the Inbox and the owner across sessions watch the rule in their own checks, and the session screen checks
  its end rules again at each render, which reads the rule while a conversation runs. Tests:
  `BackgroundRecordingTests`, `VoiceAgentWatchTests` and the background cases of `VoiceAgentSessionTests`,
  `VoiceAgentInboxTests` and `VoiceAgentSessionsConversationTests`.
- **Event stream in the background.** While a conversation across sessions is ready and the loop is on (`AppState.loopOn`:
  the server's `RAROG_COMPANION_LOOP` and the device's consent to the loop's text, `VoiceAgentSettings.loopAllowed`),
  its owner (`VoiceAgentSessionsConversation`) asks the
  store to keep the global event stream open in the background (`RarogStore.keepGlobalStreamInBackground`, in
  `RarogStore+BackgroundStream.swift`). It clears the request at every other value, the end of the conversation
  included. Dictation and the conversation at a session never make this request. The input is a level: set in the
  background after the streams stopped, it opens the global stream again (only while logged in), and cleared in the
  background it stops the stream. The stream of the viewed session and the Inbox reads stop in the background either
  way, and the return to the foreground opens fresh streams. In the background an offline stream ends the conversation
  with the lost-connection sentence only when the stream has not come back online within 30 seconds of the first
  offline (`backgroundOutageGrace`). Retries in between do not restart the 30 seconds, and a stream stopped on purpose
  is not an outage. In the foreground an offline stream still ends the conversation at once. While the stream is held,
  each session state change the owner sees in the background writes one `client.log` line, `voice-agent: state in
  background <state> after <ms>`. The line gives the delay against the session's `stateSince` and never the session's
  name, under the voice agent's line budget. Without the server's offer or the loop's consent nothing holds the stream and the background
  stops it. Tests: `StoreBackgroundStreamTests`, `VoiceAgentSessionsBackgroundStreamTests`.
- **Dictation in the background.** The background does not end a message-field recording whose microphone opened
  (`VoiceRecorder.microphoneOpened`) while `BackgroundRecording.keeps(running:)` keeps it: its text keeps landing in
  the same field, which is the session's draft. A change of the rule while the app stays in the background (the tile
  gone, the lock) ends it then, with the end line `background`. A recording still preparing (permission, key,
  microphone opening) ends at the background, and so does a note's recording. A recording that already finishes
  (its second tap, Send, an end from the Lock Screen, silence, the limit) keeps its own end and its own end line
  when the app goes to the background or its tile goes. Its own limits still end a kept recording: a minute of
  silence and the session limit (10 minutes in the message field). A kept recording that finishes in the background
  (those limits, `DictationCenter.endFromLockScreen()`, a field that locks) holds a background task without the
  server (`ComposerDictation.holdFinalization`) from its first finalizing view, which comes before the microphone
  closes, until its last words are in the field and the disk confirmed the draft: the open microphone keeps the app
  running, and once it stops nothing else does. A background entered while a recording finishes takes the same task,
  and so does an end in the background that has no finalizing view (a stream that failed for good), for the draft
  write alone. Every end of a message-field recording hands the field to the session's draft
  (the screen's `persistDraftNow`); a held background task ends once the disk ran that write
  (`ComposerDrafts.written`). An end that a waiting Send takes writes no draft: the send emptied the field, and
  the background task waits until that send has its answer (the message is stored in the queue, or its text is back
  in the field and written to the draft). A field released with its screen mid-recording writes nothing. Each
  message-field recording writes one `client.log` line when it ends,
  `dictation: ended <reason>`, with one word and never the text: `stopped` (second tap), `send`, `field-locked`,
  `background`, `hand-off` (screen left, microphone taken, or the field gone with its screen mid-recording), or for
  a recording that ended by itself `silence`, `session-limit`, `interrupted`, `stream-failed`, `microphone`,
  `dictation-failed`, `refused` (`DictationEndTrace`), `live-activity` for an end through
  `DictationCenter.endFromLockScreen()` (the entry for an end button outside the app's screens, which no screen of
  the app calls), `live-activity-send` for an end through `DictationCenter.sendFromLockScreen()` (below), and
  `ended` when none of these applies. A recording that got microphone frames follows it with its level lines
  (`DictationLevelTrace`, format in `native/Rarog/docs/rarog-ui.md`).
  Tests: `DictationRouteTests` (the background cases) and `DictationEndTraceTests`.
- **Send from outside the screens.** `DictationCenter.sendFromLockScreen()`, which the app target reaches through
  `AppMicrophone.sendFromLockScreen()`, is the entry for a Send button outside the app's screens; no screen of the
  app calls it. It asks the host that holds the microphone. Only a message-field dictation whose microphone opened
  answers (`ComposerDictation.sendFromLockScreen()`); a conversation, a note's recording and nothing recording give
  `nil`, change nothing and write no line. The press ends the recording as Send during it does: the last words land
  in the field, then the field goes through the session screen's one send (`sendField(byVoice: true, login:)`) with
  the login and the interface of the press, registered as the field's last send, which the end of the recording
  waits for (`dictationEndWait`). A pairing or a server that changed since the press sends nothing and takes
  nothing from the field. A field with attachments in its bar does not go this way: the text and the attachments
  stay in the field. Neither does a field whose whole text is an app command (`/model`, `/usage`, `AppCommand`): the
  command does not run, no sheet opens, and the field stays as it is. One press is one operation: a second call
  while it runs, also after the recording ended and while the request travels, gets the same task. The task gives
  `LockScreenSend` once the field's draft is on disk: `sent` or `queued` (the server took the message; `queued` when
  the server reports it as queued), `unconfirmed` (a timeout, or a send stopped in its progress ring: the entry waits in
  the send queue for "Retry"), and `notSent` for every other result (a refusal, a closed or read-only field, an app
  command, attachments, a field gone with its screen), with the text where the send recovery puts it. Besides the
  end line it writes `dictation: live activity send sent|queued|not-sent|unconfirmed`, never the text. Tests:
  `LockScreenSendTests` and `DictationCenterTests`.
- **The asleep conversation.** `AppMicrophone.asleep` gives the conversation across sessions that fell asleep: until
  when its owner remembers it and the one-time value that resumes it ("Conversation across sessions", the asleep
  entry). It does not depend on `recording`, which is empty after every end, and each change of it reaches the
  microphone's observers.
- **Monitor.** `LockedPhoneMonitor` (`Session/Voice/LockedPhoneMonitor.swift`, no UIKit; the app's instance from
  `LockedPhoneMonitor+Live.swift`) reads what records from the app's one microphone (`DictationCenter.use`: the kind,
  conversation or dictation, and what of it lives, as the host reports it) and gets each scene phase from the app's
  scene phase change. It starts no microphone, conversation or dictation. One rule, `evaluate()`, runs at
  every change the microphone center reports (a claim, a start, an end, a host's deinit), at every change of the
  background rule's inputs, at every scene change and at every heartbeat: it holds the server connection while
  `BackgroundRecording.keeps(running:)` says yes for what records, in the foreground too, and releases it when the
  answer turns no: the recording ended or its host went away, its tile went, or the screen locked on a device
  without tiles. Only a changed answer reaches the tunnel. On a phone without the tile it never holds.
- **Heartbeat.** Every 30 s while the app is in the background and the hold stands, the monitor asks the server
  once, `GET /api/version` through the current login's transport (`RarogStore.serverAnswers()`, which changes no
  state and asks nothing while signed out), and writes a line when the answer comes, if the app is still in the same
  background stay and the hold still stands. While a question is out, the next heartbeat writes `server=waiting`
  and asks nothing more. Tests: `LockedPhoneMonitorTests`, `StoreLockedPhoneTests`.
- **`client.log` lines.** On the voice agent budget, never any content; the prefix is `voice-agent` for a
  conversation and `dictation` for a dictation. A scene change while something records writes
  `<prefix>: background` or `<prefix>: foreground`; the `inactive` step of a lock or an unlock writes nothing. Where
  the rule does not keep what records, the screens end it at the same scene change, and nothing orders the monitor
  against them, so the background line may be missing. The heartbeat:
  `<prefix>: background <s> s: audio=running|stopped openai=open|closed soniox=open|closed server=online|offline|waiting`;
  `<s>` counts the seconds since the app left the foreground, at the moment of the line, on the clock of the system's
  awake time (`ProcessInfo.systemUptime`, which Apple's page describes as the time the system has been awake since
  its last restart); `audio` is a microphone frame within the last 2 s (`MicrophoneUse.frameWindow`); `openai` is
  the conversation's Realtime socket (a dictation has none); `soniox` is the conversation's speech socket or the
  dictation's stream on the Soniox route while it streams. `server=online` says the server answered that one
  request, which in the background may itself open a new generation; the tunnel's own lines say whether the
  generation stayed. Nothing records: no line.
- **Voice Live Activity.** While something records, the app shows a second Live Activity beside the sessions board:
  `VoiceActivityController` (`native/Rarog/Rarog/VoiceActivityController.swift`) reads the app's microphone through
  `AppMicrophone` (RarogUI), and the views and the button intents stand in `RarogActivity`. The Lock Screen tile has
  three lines and its buttons: the kind ("Voice agent" or "Dictation") with a system timer, a phase word and a subject
  line; End for a conversation, Stop and Send (two round icons) for a dictation. The microphone center reports the
  phase (`MicrophonePhase`): a conversation is "Working", "Listening", "Answering", "Reading the session", "Send the
  prompt?" while a prompt waits for a spoken yes or no, or "Muted"; a dictation is "Dictating". It also reports the
  subject (`MicrophoneSubject`): "All sessions" for a conversation across sessions that discusses no single session,
  else the session's project and name joined by a dot, "One session" when the app cannot name it, and "Say yes or no"
  first while a prompt waits. Names go through the voice agent's secret mask and are cut to 80 characters; no prompt,
  dictated text or question reaches the state. One activity at most: requested once per recording, without a push type
  and with a relevance score, which the board's content does not carry (Apple's documentation: the score orders an
  app's Live Activities), updated when the kind, the phase or the subject changes and never for an equal state; a new
  phase or subject keeps the timer, another kind starts it anew. It ends at once (`.immediate`) when nothing records,
  except the tile of a conversation that fell asleep (the asleep tile below); at launch every voice activity the
  system still shows ends (one a stopped process left). The controller tells `BackgroundRecording` whether the tile of
  what records stands: from a granted request until the controller ends it, or until ActivityKit reports the
  activity's state `ended` or `dismissed` (Apple's documentation: a person, the app or the system ended it, or a
  person or the system removed it); a refused request gives no tile, and a recording whose tile went gets no new one.
  A refused request writes one line, `voice-agent: live activity not started (<reason>)`, with the `voice-agent`
  prefix for both kinds and the reason `disabled` (Live Activities off for the app), `background` (the app not in the
  foreground), `limit` or `failed`, and the next request waits until nothing records; a request the limit refused
  while the end of the activity before it is on its way is tried once more after that end. Each button runs its intent
  in the app's process with the id of the activity it stands on (`context.activityID`); a press on another activity
  than the current one changes no recording and writes no line (End takes only that old activity off). End and Stop
  run `EndVoiceActivityIntent`; its handler, which the app installs at launch, calls
  `DictationCenter.endFromLockScreen()`, so a conversation ends as with its end button and a dictation keeps its text
  in the field without sending. It writes `voice-agent: ended from live activity` or `dictation: ended from live
  activity` (nothing when nothing records) and ends every voice activity that stood when it was pressed, so a
  recording started meanwhile keeps its own; a dictation that still finishes its text gets no new activity. While a
  send from the tile runs, Stop does nothing.
- **The asleep tile.** When the end's report of a conversation finds `AppMicrophone.asleep` set,
  `VoiceActivityController` (`native/Rarog/Rarog/VoiceActivityController+Asleep.swift`) ends the conversation's tile
  with the asleep state instead of taking it off: "Conversation asleep" in the quiet grey with a moon glyph, the
  subject line, no timer, never dimmed, and Resume, a `Link` to `rarog://resume/<value>` with the sleep's one-time
  value (`VoiceActivityAttributes.ContentState.resume`, `VoiceActivityResumeKey`). The end carries the dismissal
  `.after(until)`, so the system takes the tile off at the sleep's end with no process running; every other end takes
  the tile off at once. The controller keeps the asleep tile's id apart from the running recording's tile, so
  `BackgroundRecording` never counts it. The tile goes at once when the microphone no longer carries that sleep (any
  claim of the microphone, a manual start, a resume used or refused, a logout, the hour), and a new recording's
  request waits until that end went through, because on the Lock Screen an ended tile lies over a new one. The ended
  tile is absent from the Dynamic Island. After the process ends nothing restores the value: the launch takes the
  leftover tile off, and a press then opens the app with the microphone closed. Tests: `VoiceActivityControllerTests`
  (its ActivityKit fake keeps an ended tile until its dismissal date), `VoiceActivityAsleepTests` and
  `VoiceActivityAsleepStateTests` (`VoiceActivityPresentationTests+Asleep.swift`).
- **Resume and notification taps.** The root view (`VoiceAgentResumeHost`) hands the Resume address
  (`PushRouting.resumeValue(url:)`; `PushRouting.link(url:)` gives no navigation link for it) and every notification
  tap (`PushState.lastTap`, also the one that launched the app) to `VoiceAgentResumeTrigger`, and reports each scene
  phase to it right after the conversation's owner. One trigger waits for the active scene and a newer one takes its
  place; a scene that goes to the background drops it, so a cancelled unlock or a return to the background opens
  nothing, and a trigger that waited longer than 60 s opens nothing either (one that came in the background and never
  brought the app forward has no scene change to drop it). A tap counts once by its `serial`, at first sight, whether
  it resumes or not. Only a `question`, `permission` or `error` of a session delivered after the sleep and not after
  now resumes (`PushTap.resumes(asleepSince:now:)`), through `resume(fromSession:)`; `done` and every other tap only
  navigate. A press goes to `resume(value:)`, which resumes only on the remembered value. A press and a tap of one
  preparation start one conversation: the first entry uses the asleep conversation up. Tests:
  `VoiceAgentResumeTriggerTests`, `PushResumeRoutingTests`.
- **The countdown on the tile.** A conversation's tile counts down to the conversation's end with the system's timer
  and stops at zero; a new phase or subject keeps the end, so the countdown never starts again. The tile's state
  carries the end as an optional field (`VoiceActivityAttributes.ContentState.endsAt`), so a state written without it
  still decodes. The end is also the tile's stale date: a tile the app could not take off in time shows after the end
  dimmed and without End. A dictation's tile counts up, also on its send and failure tiles.
- **Send from the tile.** Send runs `SendDictationActivityIntent`; its handler
  (`VoiceActivityController.sendFromLiveActivity`) calls `AppMicrophone.sendFromLockScreen()` (above) and returns once
  the send runs. From the press until the outcome is on the tile, the controller holds a background work that needs
  the server (`RarogStore.beginBackgroundWork(_:needsServer:expired:)`); the recording's own finalization keeps its
  `holdFinalization` task. The tile then says "Sending…" in the waiting tone, with a stale date 30 s after the press,
  where its timer stops: past it the system shows the tile as "Not confirmed", also when the app's process no longer
  runs. The recording's last reports and its end leave that tile alone; a second Send gets the same send. `sent` and
  `queued` end the tile at once, and so does any outcome while the app is in the foreground. Otherwise `notSent` and
  `unconfirmed` end it as "Not sent" or "Not confirmed" with "Check the app" under it, in the error tone and with the
  timer stopped at the outcome, and leave it on the Lock Screen for 5 minutes (`.after`); the app coming to the
  foreground and a new recording, before it asks for its own tile, take it off. A background work the system expires
  before the outcome, also inside the call that starts it, ends the tile as "Not confirmed" and writes
  `dictation: live activity send expired`; an outcome that still comes as `sent` or `queued` takes it off. A refused
  background work writes `dictation: live activity send no background time`, and the send runs anyway. A new
  recording takes the microphone and gets its own tile; the send goes on, and its outcome no longer changes a
  tile. Unlocking: observed on an iPhone, the system asks for the
  unlock before it runs a Live Activity button on the Lock Screen (`docs/security-model.md`, "Push notifications").
  Tests: `VoiceActivityControllerTests`, `VoiceActivityViewTests`, `VoiceActivityAttributesTests`,
  `VoiceActivityPresentationTests`.
- **Server connection hold.** `TunnelCoordinator.holdForVoice(_:)` (`TunnelCoordinator+VoiceHold.swift`), asked for
  by `LockedPhoneMonitor`, is one background work that needs the server, under a reserved identifier and without a
  system task, so only its release ends it. While it lives, the tunnel keeps its generation as it does for any
  background work, and in the background a request may open a new generation. In the foreground it changes nothing.
  Released in the background within the 8 s grace of that stay, the generation goes back to that grace; released
  after the grace deadline, or after the system expired the tunnel's grace task, it closes at once. Tests: the voice
  hold cases of `TunnelCoordinatorTests`.
- **Background mode.** The app declares `UIBackgroundModes: audio` (`native/Rarog/Info.plist`). Apple's
  documentation says that with this background mode an app's audio continues
  when people switch to another app or lock the device (AVFoundation, "Configuring your app for media playback"),
  and that the `record` and `playAndRecord` audio session categories can record in the background (Human Interface
  Guidelines, "Playing audio"). The conversation records in `playAndRecord` with the `voiceChat` mode
  (`VoiceChatAudio`), dictation in the same with voice processing and in `record` when the system refuses voice
  processing (`MicrophoneCapture`), and the app activates its audio session only for a
  conversation or a dictation the user started. Whether the sockets, the timers and the server connection live on a
  locked phone is what the monitor's lines measure.
