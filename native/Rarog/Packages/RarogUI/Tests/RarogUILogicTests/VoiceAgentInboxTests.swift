import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The voice agent on an Inbox card (`VoiceAgentInboxConversation`, `VoiceAgentInboxHost`): the start waits for a fresh
// transcript snapshot of the card's session, `show_prompt` puts the prompt in the card's block and answers at once,
// `send_prompt` sends it as the card's plain reply only after the person's word begun after the show
// (`RealtimePromptConsent`), the block's Send button and the send's recovery, the hand-back of the text at the end,
// a decision card talks without a prompt, one
// card at a time, and the ends with their reasons. Fakes: the route to Rarog `FakeVoiceAgentBackend`,
// `VoiceAgentFakeDevice`, the reply fields as `InboxReplies` keeps them, drafts in memory. All session data is
// synthetic. Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

extension FakeVoiceAgentBackend: VoiceAgentInboxBackend {}

private func frame(_ json: String) -> ServerEvent {
  // swiftlint:disable:next force_try
  try! EventDecoder.decode(Data(json.utf8)).get().event
}

private func head(_ id: String, turn: String? = nil, kind: String = "result", state: String = "waiting-input") -> String {
  #"""
  {"sessionId":"\#(id)","turnId":"\#(turn ?? "t-\(id)")","version":"v-\#(turn ?? id)","kind":"\#(kind)",
   "state":"\#(state)","at":"\#(Sample.iso(60))"}
  """#
}

private func json(_ value: String) -> String {
  String(decoding: try! JSONEncoder().encode(value), as: UTF8.self)
}

/// The tool result is a result, not an error.
private func isResult(_ output: String) -> Bool {
  ((try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any])?["result"] != nil
}

private func error(_ output: String) -> String {
  ((try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any])?["error"] as? String ?? ""
}

/// The reply fields of the Inbox screen as the screen's host keeps them (`InboxReplies`): a field stands for a result
/// card on screen.
@MainActor
private final class Fields: VoiceAgentInboxField {
  var replies = InboxReplies()
  /// Cards whose reply field is on screen.
  var shown: Set<String> = ["A", "B"]
  private(set) var handedBack: [String] = []
  private(set) var finished: [(outcome: InboxReplyOutcome, text: String)] = []

  func handBack(_ text: String, note: String?, noteIsError: Bool, into sessionId: String) -> Bool {
    guard shown.contains(sessionId) else { return false }
    replies.giveBack(sessionId, text: text, note: note, isError: noteIsError, shownTurn: "t-\(sessionId)")
    handedBack.append("\(sessionId) \(text)")
    return true
  }

  func voiceReplyFinished(_ outcome: InboxReplyOutcome, text: String, sessionId: String) {
    finished.append((outcome, text))
  }
}

/// The Inbox with three cards over the fakes: result cards A and B, a decision card D, on a server that offers the
/// voice agent without the mode across sessions. A has a transcript in memory from an earlier visit.
@MainActor
private final class Rig {
  let backend = FakeVoiceAgentBackend()
  let settings: VoiceAgentSettings
  let center = DictationCenter()
  let device = VoiceAgentFakeDevice()
  let clock = ManualScheduler()
  let fields = Fields()
  let drafts = ComposerDrafts()
  var place = VoiceAgentInboxPlace(inboxOnScreen: true, openedSession: nil, background: false)
  /// The navigation's voice target, as the owner sets it.
  private(set) var target: String?
  private(set) var owner: VoiceAgentInboxConversation!

  /// `noTiles`: a device that shows no Live Activity tiles (an iPad); otherwise a phone.
  init(noTiles: Bool = false) {
    settings = VoiceAgentSettings(preferences: .memory(), background: BackgroundRecording(noTiles: noTiles))
    var state = appState(
      [session("A", label: "Alpha"), session("B", label: "Birch"),
       session("D", label: "Dunes", state: "waiting-permission")],
      sessionsMode: false)
    state.capabilities = Capabilities(
      Sample.decode(
        VersionInfo.self,
        #"{"version":"1","protocolVersion":3,"serverStartId":"s","companionEnabled":true,"companionSpeech":true,"inbox":true}"#))
    _ = state.apply(
      .frame(
        frame(#"{"type":"inbox-heads","heads":[\#(head("A")),\#(head("B")),\#(head("D", kind: "decision", state: "waiting-permission"))]}"#),
        source: .global, cursor: nil),
      now: Sample.now)
    backend.state = state
    snapshot("A")
    settings.acceptConsent()
    owner = VoiceAgentInboxConversation(
      backend: backend, settings: settings, sonioxAllowed: true, drafts: drafts, microphone: center, scheduler: clock,
      dependencies: { [unowned self] in self.device.dependencies($0) })
    owner.field = fields
    owner.place = { [unowned self] in self.place }
    owner.onTarget = { [unowned self] in self.target = $0 }
  }

  func card(_ id: String) throws -> InboxCardModel {
    try #require(backend.state.inboxCardModels.first { $0.id == id })
  }

  /// A `transcript-snapshot` of `id` arrives (its stream opened), and the app state change reaches the owner.
  func snapshot(_ id: String, messages: String = "[]") {
    apply(
      #"{"type":"transcript-snapshot","sessionId":"\#(id)","messages":\#(messages),"pendingPermissions":[],"pendingQuestions":[]}"#,
      source: .session(id))
  }

  /// The server says `fact` of A, and B is not from Google Vertex; `protected`: the server has the capability
  /// `vertex-sessions`.
  func say(_ fact: VertexFact, protected: Bool = true) {
    backend.state.capabilities = vertexState([], protected: protected).capabilities
    backend.state.sessions["A"] = session("A", label: "Alpha", extra: fact.field)
    backend.state.sessions["B"] = session("B", label: "Birch", extra: VertexFact.notVertex.field)
    owner.observe()
  }

  func apply(_ json: String, source: FrameSource = .global) {
    _ = backend.state.apply(.frame(frame(json), source: source, cursor: nil), now: Sample.now)
    owner?.observe()
  }

  /// Starts the conversation on card `id` and brings it to listening after the fresh snapshot.
  func ready(_ id: String) async throws {
    let before = device.sockets.count
    owner.toggle(try card(id))
    snapshot(id)
    await device.ready(try #require(owner.session), socketsBefore: before)
  }

  /// The person asks, and `response` calls `show_prompt` with `text` and is over: its result goes to the model at once,
  /// nothing is read, and 1000 ms of microphone audio captured after the call place the show's mark 1000 ms further on
  /// the input axis (at 1000 ms for the first show of a conversation). Returns the result.
  @discardableResult
  func show(_ text: String, response: String = "r1") async throws -> String {
    device.utterance("in-\(response)")
    let output = await call(response, name: "show_prompt", arguments: #"{"text":\#(json(text))}"#)
    try device.input(milliseconds: 1000)
    return output
  }

  /// A tool call in its own response that answers at once (no reading), and the model's silent answer to its result;
  /// returns its output.
  func call(_ response: String, name: String, arguments: String = "{}") async -> String {
    let before = device.outputs.count
    device.socket.reply(RealtimeSample.created(response))
    device.socket.reply(RealtimeSample.call(response, id: "c-\(response)", name: name, arguments: arguments))
    device.socket.reply(RealtimeSample.done(response))
    #expect(await eventually { device.outputs.count > before })
    answered("\(response)f")
    return device.outputs.last ?? ""
  }

  /// The model's silent answer `response` (after a tool result).
  func answered(_ response: String) {
    device.socket.reply(RealtimeSample.created(response))
    device.socket.reply(RealtimeSample.done(response))
  }

  /// The person's word begun at `startMs` on the input axis (by the VAD's time; after the first show's mark by
  /// default), then `send_prompt` in `response`; its output.
  func confirmAndSend(_ response: String = "r2", startMs: Int = 50_000) async -> String {
    device.utterance("in-\(response)", startMs: startMs)
    return await call(response, name: "send_prompt")
  }
}

/// Ways the conversation of a card ends from outside.
enum InboxVoiceEnd: String, CaseIterable, Sendable {
  case cardRemoved = "the card removed"
  case inboxLeft = "the Inbox left"
  case otherSession = "another session opened"
  case cleared = "/clear in the card's session"

  var reason: VoiceAgentWatch.Reason {
    switch self {
    case .cardRemoved: .cardGone
    case .inboxLeft: .inboxLeft
    case .otherSession: .sessionChanged
    case .cleared: .sessionCleared
    }
  }
}

@MainActor
@Suite("voice agent on an Inbox card: fresh transcript, the prompt block, the plain reply, one card, the ends")
struct VoiceAgentInboxTests {
  @Test("a start sets the voice target and asks a fresh snapshot; the transcript kept in memory is not enough")
  func startWaitsForFreshSnapshot() async throws {
    let rig = Rig()
    #expect(rig.backend.state.transcripts["A"]?.snapshots == 1, "A's transcript is in memory from an earlier visit")
    rig.owner.toggle(try rig.card("A"))
    #expect(rig.target == "A" && rig.backend.refreshes == ["A"])
    #expect(rig.owner.isActive && rig.owner.indicator == .connecting && rig.owner.indicatorCard == "A")
    rig.owner.observe()
    try? await Task.sleep(for: .milliseconds(20))
    #expect(rig.owner.session == nil && rig.device.sockets.isEmpty && rig.backend.tokenCalls == 0)
    rig.snapshot("A")
    await rig.device.ready(try #require(rig.owner.session))
    #expect(rig.owner.indicator == .listening)
  }

  @Test("a start fetches both keys for the start before the fresh snapshot, not after it")
  func startFetchesKeysBeforeSnapshot() throws {
    let rig = Rig()
    var refreshesAtPrefetch: [String]?
    rig.backend.onPrefetch = { _ in refreshesAtPrefetch = rig.backend.refreshes }
    rig.owner.toggle(try rig.card("A"))
    #expect(rig.backend.prefetches == [true] && refreshesAtPrefetch == [])
    #expect(rig.owner.session == nil, "the snapshot is still awaited")
    rig.snapshot("A")
    #expect(rig.backend.prefetches == [true], "the snapshot asks for nothing more")
  }

  @Test("the button fetches the keys ahead where it stands and works: not on a running card, not with the agent off")
  func buttonFetchesKeysAhead() async throws {
    let rig = Rig()
    rig.owner.prefetchKeys(try rig.card("A"))
    #expect(rig.backend.prefetches == [false])
    try await rig.ready("A")
    rig.owner.prefetchKeys(try rig.card("B"))
    #expect(rig.backend.prefetches == [false, true], "a dimmed button during a conversation fetches nothing")
    rig.owner.end()
    #expect(await eventually { !rig.owner.isActive })
    rig.owner.prefetchKeys(try rig.card("B"))
    #expect(rig.backend.prefetches == [false, true, false], "the dimming ended: the button fetches again")
    rig.settings.disable()
    rig.owner.prefetchKeys(try rig.card("B"))
    #expect(rig.backend.prefetches == [false, true, false], "no button: nothing")
  }

  @Test("no snapshot within the limit → the start is refused with a sentence, no key, the target goes")
  func noSnapshotRefusesStart() throws {
    let rig = Rig()
    rig.owner.toggle(try rig.card("A"))
    rig.clock.advance(VoiceAgentInboxConversation.snapshotLimit)
    #expect(!rig.owner.isActive && rig.owner.indicator == .ended(.unavailable))
    #expect(rig.owner.session == nil && rig.backend.tokenCalls == 0 && rig.target == nil)
    // A late snapshot starts nothing.
    rig.snapshot("A")
    #expect(rig.owner.session == nil)
  }

  @Test("the card changes while the snapshot is awaited (another turn) → the start is refused")
  func cardChangeWhileConnecting() throws {
    let rig = Rig()
    rig.owner.toggle(try rig.card("A"))
    rig.apply(#"{"type":"inbox-head","head":\#(head("A", turn: "t-A2"))}"#)
    #expect(!rig.owner.isActive && rig.owner.indicator == .closed(.cardChanged) && rig.target == nil)
    rig.snapshot("A")
    #expect(rig.owner.session == nil && rig.backend.tokenCalls == 0)
  }

  // MARK: - show_prompt

  /// Catches a prompt that lands in the person's field, a show that still waits for the app to read the prompt aloud,
  /// a result that carries the prompt or asks for it to be read, and a show that places no mark for the yes.
  @Test("show_prompt puts the prompt in its block, ready at once; the result asks for one sentence, nothing is read")
  func showAnswersAtOnce() async throws {
    let rig = Rig()
    try await rig.ready("A")
    let text = "Run the tests  🐛, then fix what fails."
    let result = try await rig.show(text)
    #expect(isResult(result) && result.contains("ONE sentence") && !result.contains("Run the tests"), "\(result)")
    #expect(SpeechSample.streams(rig.device.speechSocket).isEmpty, "nothing is read aloud")
    let block = try #require(rig.owner.block)
    #expect(block.text == text && block.turnId == "t-A" && block.phase == .ready && block.version == 1)
    #expect(rig.fields.replies.field("A") == nil, "the reply field is untouched")
    for line in ["voice-agent: show mark pending", "voice-agent: show mark 1000 ms"] {
      #expect(rig.backend.traces.contains(line), "\(rig.backend.traces)")
    }
    #expect(rig.backend.inboxReplies.isEmpty)
  }

  // Catches a card's conversation that names another session or passes the block's text to the app's microphone, a
  // waiting block the Live Activity never shows, and a Send button whose block change no observer learns (the
  // activity would keep asking for a yes or no).
  @Test("the microphone names the card's session; a shown block waits for the word at once, without its text")
  func microphoneSubject() async throws {
    let rig = Rig()
    try await rig.ready("A")
    let target = try #require(rig.backend.state.sessions["A"])
    let subject = MicrophoneSubject.session(project: target.title, name: target.label)
    expectNamesOnly(rig.center.use, subject, phase: .listening, hiding: [])
    let text = "Run the tests, then fix what fails."
    try await rig.show(text)
    expectNamesOnly(rig.center.use, subject, phase: .prompt, hiding: [text])
    let calls = Calls()
    rig.center.observe { [calls] in calls.count += 1 }
    rig.owner.sendBlock()
    #expect(calls.count > 0 && rig.center.use?.phase == .listening, "the sending block waits for no word")
  }

  @Test(
    "show_prompt: 1000 characters stand in the block; 1001 and a blank text are refused with a reason",
    arguments: ["1000", "1001", "blank"])
  func showArguments(_ input: String) async throws {
    let rig = Rig()
    try await rig.ready("A")
    switch input {
    case "1000":
      let output = try await rig.show(String(repeating: "x", count: 1000))
      #expect(isResult(output), "\(output)")
      #expect(rig.owner.block?.phase == .ready && rig.owner.block?.text.count == 1000)
    default:
      let text = input == "1001" ? String(repeating: "x", count: 1001) : "  \n "
      let output = await rig.call("r1", name: "show_prompt", arguments: #"{"text":\#(json(text))}"#)
      #expect(error(output).contains(input == "1001" ? "longer than 1000" : "empty"), "\(output)")
      #expect(rig.owner.block == nil)
    }
    #expect(SpeechSample.streams(rig.device.speechSocket).isEmpty, "nothing is read aloud")
  }

  // MARK: - send_prompt

  /// Catches a send of a prompt not confirmed, a second request, and a send that takes the card's turn of the send
  /// instead of the turn the person saw the prompt against.
  @Test("send_prompt after the person's word begun after the show sends once, with the turn of the show")
  func sendAfterWordOnceWithShowTurn() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    let early = await rig.call("r2", name: "send_prompt")
    #expect(error(early).contains("Not confirmed"), "\(early)")
    #expect(rig.backend.traces.contains("voice-agent: send refused (not-confirmed)"), "\(rig.backend.traces)")
    // The card moves on to another turn of the session; the block keeps the turn of the show.
    rig.apply(#"{"type":"inbox-head","head":\#(head("A", turn: "t-A2"))}"#)
    #expect(rig.owner.isActive)
    let sent = await rig.confirmAndSend("r3")
    #expect(isResult(sent), "\(sent)")
    #expect(rig.backend.inboxReplies.map { "\($0.sessionId) \($0.turnId) \($0.text)" } == ["A t-A Run the tests"])
    #expect(rig.owner.block == nil)
    #expect(await eventually { rig.owner.indicator == .sent }, "the card says the prompt went")
    let again = await rig.confirmAndSend("r4", startMs: 60_000)
    #expect(!isResult(again) && rig.backend.inboxReplies.count == 1, "\(again)")
    #expect(rig.backend.sends.isEmpty, "no voice agent prompt with source and expectedConversation")
  }

  /// Catches a send in the response that showed the prompt: the person has not answered yet.
  @Test("show_prompt and send_prompt in one response: the show stands, the send refuses with same-response")
  func sendInTheShowsResponse() async throws {
    let rig = Rig()
    try await rig.ready("A")
    rig.device.utterance("in-r1")
    rig.device.socket.reply(RealtimeSample.created("r1"))
    rig.device.socket.reply(
      RealtimeSample.call("r1", id: "c-show", name: "show_prompt", arguments: #"{"text":"Run the tests"}"#))
    rig.device.socket.reply(RealtimeSample.call("r1", id: "c-send", name: "send_prompt"))
    rig.device.socket.reply(RealtimeSample.done("r1"))
    #expect(await eventually { rig.device.outputs.count == 2 })
    #expect(rig.device.outputs.contains { error($0).contains("Not confirmed") }, "\(rig.device.outputs)")
    #expect(rig.backend.traces.contains("voice-agent: send refused (same-response)"), "\(rig.backend.traces)")
    #expect(rig.owner.block?.phase == .ready && rig.backend.inboxReplies.isEmpty)
  }

  /// Catches a yes counted from an utterance the person began before the prompt was shown, because its `committed`
  /// came after the show.
  @Test("a word begun before the show's mark and closed after it is no confirmation: nothing goes")
  func wordBegunBeforeTheShow() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    let output = await rig.confirmAndSend("r2", startMs: 500)
    #expect(error(output).contains("Not confirmed"), "\(output)")
    #expect(rig.backend.traces.contains("voice-agent: utterance start 500 ms vs mark 1000 ms: not-after"))
    #expect(rig.backend.traces.contains("voice-agent: send refused (not-confirmed)"), "\(rig.backend.traces)")
    #expect(rig.backend.inboxReplies.isEmpty && rig.owner.block?.phase == .ready)
  }

  /// Catches a version sent twice by voice after its first send came back.
  @Test("a voice send that came back stands again in the block; a second send_prompt after a new word refuses")
  func secondVoiceSendRefuses() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    rig.backend.inboxReplyOutcome = .sent(.refused(UUID(), code: "conflict", message: "Test: refused."))
    let first = await rig.confirmAndSend("r2")
    #expect(!isResult(first), "\(first)")
    #expect(await eventually { rig.owner.block?.phase == .ready && rig.owner.block?.reason != nil })
    rig.backend.inboxReplyOutcome = .sent(.accepted(UUID()))
    let second = await rig.confirmAndSend("r3", startMs: 60_000)
    #expect(error(second).contains("already sent once"), "\(second)")
    #expect(rig.backend.traces.contains("voice-agent: send refused (attempted)"), "\(rig.backend.traces)")
    #expect(rig.backend.inboxReplies.count == 1)
  }

  /// Catches a standing prompt that still goes by voice after the model meant to replace it with one too long.
  @Test("a show_prompt too long over a ready block withdraws it from a voice send; the block's Send still sends it")
  func tooLongShowWithdraws() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    let long = String(repeating: "x", count: 1001)
    let refused = await rig.call("r2", name: "show_prompt", arguments: #"{"text":\#(json(long))}"#)
    #expect(error(refused).contains("longer than 1000"), "\(refused)")
    #expect(rig.owner.block?.text == "Run the tests" && rig.owner.block?.phase == .ready)
    let output = await rig.confirmAndSend("r3", startMs: 60_000)
    #expect(error(output).contains("was refused"), "\(output)")
    #expect(rig.backend.traces.contains("voice-agent: send refused (withdrawn)"), "\(rig.backend.traces)")
    #expect(rig.backend.inboxReplies.isEmpty)
    rig.owner.sendBlock()
    #expect(await eventually { rig.backend.inboxReplies.map(\.text) == ["Run the tests"] })
  }

  /// Catches a call the noise window held and ran afterwards as if no sound had come: a short no over the answer
  /// counts as noise and never reaches the model.
  @Test("noise over the answer after the confirming word stops send_prompt; the same word again too; a new word sends")
  func soundAfterTheWordStopsTheSend() async throws {
    let rig = Rig()
    try await rig.ready("A")
    let device = rig.device
    try await rig.show("Run the tests")
    device.utterance("in-r2", startMs: 5000)
    device.socket.reply(RealtimeSample.created("r2"))
    device.say("r2", item: "m-r2", pcm: Data(count: 96_000))
    device.socket.reply(RealtimeSample.speechStarted)
    device.socket.reply(RealtimeSample.call("r2", id: "c-r2", name: "send_prompt"))
    device.scheduler.advance(0.2)
    device.socket.reply(RealtimeSample.speechStopped)
    #expect(await eventually { rig.backend.traces.contains("voice-agent: send refused (sound)") })
    #expect(rig.backend.inboxReplies.isEmpty)
    // The noise's own utterance is dropped and counts as no word: the same call again is refused.
    let before = device.outputs.count
    device.socket.reply(RealtimeSample.committed("noise"))
    device.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { device.outputs.count == before + 1 })
    try device.playOut("m-r2")
    rig.answered("r2f")
    let again = await rig.call("r3", name: "send_prompt")
    #expect(again == RealtimeConversation.toolError(VoiceAgentToolText.soundAfterWord), "\(again)")
    #expect(rig.backend.inboxReplies.isEmpty)
    // The model asks again, and the person's new word lets the send go.
    let sent = await rig.confirmAndSend("r4", startMs: 9000)
    #expect(isResult(sent), "\(sent)")
    #expect(rig.backend.inboxReplies.map(\.text) == ["Run the tests"])
  }

  /// Catches a send that goes past a show the model called after it in the same response: the yes was to the earlier
  /// prompt, and the show moved the mark it must begin after.
  @Test("send_prompt then show_prompt in one response, the send's work first: nothing is sent, the new prompt stands")
  func showCalledAfterTheSendInOneResponse() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    rig.device.utterance("in-r2", startMs: 50_000)
    rig.device.socket.reply(RealtimeSample.created("r2"))
    rig.device.socket.reply(RealtimeSample.call("r2", id: "c-send", name: "send_prompt"))
    rig.device.socket.reply(
      RealtimeSample.call("r2", id: "c-show", name: "show_prompt", arguments: #"{"text":"Run the linter"}"#))
    rig.device.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { rig.device.outputs.count == 3 })
    #expect(rig.backend.traces.contains("voice-agent: send refused (not-confirmed)"), "\(rig.backend.traces)")
    #expect(rig.backend.inboxReplies.isEmpty)
    #expect(rig.owner.block?.text == "Run the linter" && rig.owner.block?.version == 2)
  }

  /// Catches a prompt sent twice by two calls on one yes, and a show that replaces the block under a send in flight.
  @Test("a second send_prompt and a show_prompt during a send in flight refuse; the prompt goes once")
  func sendAndShowDuringASendInFlight() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    rig.device.utterance("in-r2", startMs: 50_000)
    rig.backend.holdReply = true
    rig.device.socket.reply(RealtimeSample.created("r2"))
    rig.device.socket.reply(RealtimeSample.call("r2", id: "c-send1", name: "send_prompt"))
    rig.device.socket.reply(RealtimeSample.call("r2", id: "c-send2", name: "send_prompt"))
    rig.device.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { rig.backend.replyPending })
    #expect(await eventually { rig.backend.traces.contains("voice-agent: send refused (sending)") })
    let show = await rig.call("r3", name: "show_prompt", arguments: #"{"text":"Run the linter"}"#)
    #expect(error(show).contains("in flight"), "\(show)")
    #expect(rig.owner.block?.text == "Run the tests" && rig.owner.block?.phase == .sending)
    rig.backend.releaseReply()
    #expect(await eventually { rig.owner.block == nil })
    #expect(rig.backend.inboxReplies.map(\.text) == ["Run the tests"])
  }

  // MARK: - The block's Send button and the recovery

  /// Catches a second send of the block while its first is in flight.
  @Test("the block's Send sends the agent's text once; a second Send during the send does nothing")
  func sendButtonOnce() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    rig.backend.holdReply = true
    rig.owner.sendBlock()
    #expect(await eventually { rig.backend.replyPending })
    #expect(rig.owner.block?.phase == .sending)
    rig.owner.sendBlock()
    rig.backend.releaseReply()
    #expect(await eventually { rig.owner.block == nil })
    #expect(rig.backend.inboxReplies.map(\.text) == ["Run the tests"])
  }

  /// Catches a block that stands again against a card that changed (every Send would meet the same refusal), a text
  /// lost, and one that lands both in the field and in the draft.
  @Test(
    "a changed card ends the block and hands its text to the card's field with the reason, otherwise to the draft once",
    arguments: [("agent", true), ("agent", false), ("edited", true)])
  func changedCardHandsTheTextBack(_ text: String, _ fieldShown: Bool) async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    if text == "edited" {
      rig.owner.edit()
      rig.owner.editText("Run the tests twice")
    }
    let sent = text == "edited" ? "Run the tests twice" : "Run the tests"
    if !fieldShown { rig.fields.shown = [] }
    rig.backend.inboxReplyOutcome = .cardChanged
    rig.owner.sendBlock()
    #expect(await eventually { rig.owner.block == nil })
    #expect(rig.backend.inboxReplies.map(\.text) == [sent])
    if fieldShown {
      #expect(rig.fields.handedBack == ["A \(sent)"])
      #expect(rig.fields.replies.field("A")?.note == UICopy.inboxReplyCardChanged)
      #expect(rig.drafts.peek(for: "A").draft == nil)
    } else {
      #expect(rig.fields.handedBack.isEmpty)
      #expect(rig.drafts.take(for: "A") == ComposerDrafts.Draft(text: sent, note: UICopy.inboxReplyCardChanged))
      #expect(rig.drafts.take(for: "A") == nil, "once")
    }
    #expect(rig.owner.isActive, "the conversation goes on")
  }

  @Test("a refused send stands again in the block, edited text included, and its outbox entry is deleted")
  func refusedSendRestoresTheBlock() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    rig.owner.edit()
    rig.owner.editText("Run the tests twice")
    let entry = UUID()
    rig.backend.inboxReplyOutcome = .sent(.refused(entry, code: "conflict", message: "Test: refused."))
    rig.owner.sendBlock()
    #expect(await eventually { rig.owner.block?.phase == .editing })
    #expect(rig.owner.block?.edited == "Run the tests twice" && rig.owner.block?.reason != nil)
    #expect(rig.backend.discarded == [entry])
    #expect(rig.backend.inboxReplies.map(\.text) == ["Run the tests twice"])
  }

  @Test("the Inbox out of sight when a send could not be stored → the block goes and its text lands in the draft once")
  func unstoredSendOutOfSightGoesToTheDraft() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    rig.backend.holdReply = true
    rig.backend.inboxReplyOutcome = .sent(.notPersisted("disk full"))
    rig.owner.sendBlock()
    #expect(await eventually { rig.backend.replyPending })
    rig.place.inboxOnScreen = false
    rig.backend.releaseReply()
    #expect(await eventually { rig.owner.block == nil })
    #expect(rig.drafts.take(for: "A") == ComposerDrafts.Draft(text: "Run the tests", note: UICopy.notPersisted))
    #expect(rig.fields.handedBack.isEmpty && rig.backend.unhandled.count == 1)
  }

  @Test("a blank edited text: the block's Send sends nothing")
  func blankEditSendsNothing() async throws {
    let rig = Rig()
    try await rig.ready("A")
    _ = try await rig.show("Run the tests")
    rig.owner.edit()
    rig.owner.editText("  \n")
    #expect(!rig.owner.blockSendable)
    rig.owner.sendBlock()
    try? await Task.sleep(for: .milliseconds(20))
    #expect(rig.backend.inboxReplies.isEmpty && rig.owner.block?.phase == .editing)
  }

  // MARK: - The end hands the text back

  /// Catches a text lost at the end, and one that lands both in the field and in the draft.
  @Test(
    "the end hands the block's text back: the field on screen takes it, otherwise the session's draft",
    arguments: [("button", true), ("button", false), ("inbox left", true)])
  func endHandsTheTextBack(_ end: String, _ fieldShown: Bool) async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    rig.owner.edit()
    rig.owner.editText("Run the tests twice")
    if !fieldShown { rig.fields.shown = [] }
    if end == "button" {
      rig.owner.toggle(try rig.card("A"))
    } else {
      rig.place.inboxOnScreen = false
      rig.owner.observe()
    }
    #expect(await eventually { !rig.owner.isActive })
    #expect(rig.owner.block == nil)
    if fieldShown && end == "button" {
      #expect(rig.fields.handedBack == ["A Run the tests twice"])
      #expect(rig.drafts.peek(for: "A").draft == nil)
    } else {
      #expect(rig.fields.handedBack.isEmpty)
      #expect(rig.drafts.take(for: "A")?.text == "Run the tests twice")
    }
    #expect(rig.backend.inboxReplies.isEmpty)
  }

  /// Catches an outcome of an earlier send that changes the newer block, or that marks the newer conversation sent.
  @Test("the outcome of A's send after its conversation ended leaves B's block alone and goes the field's way")
  func olderSendOutcomeLeavesTheNewerBlock() async throws {
    let rig = Rig()
    try await rig.ready("A")
    try await rig.show("Run the tests")
    rig.backend.holdReply = true
    rig.owner.sendBlock()
    #expect(await eventually { rig.backend.replyPending }, "A's reply is on its way")
    try await rig.ready("B")
    #expect(rig.fields.handedBack.isEmpty, "the text in flight keeps its own recovery")
    try await rig.show("Tag the release", response: "b1")
    let shown = try #require(rig.owner.block)
    rig.backend.inboxReplyOutcome = .cardChanged
    rig.backend.releaseReply()
    #expect(await eventually { rig.fields.finished.count == 1 }, "A's outcome came")
    #expect(rig.fields.finished.first?.text == "Run the tests")
    #expect(rig.owner.block == shown, "B's block is as it was")
    #expect(rig.owner.indicator != .sent && rig.owner.target == "B" && rig.owner.isActive)
  }

  // MARK: - The model's texts, the decision card, mute

  /// The card's conversation gets its own edit rule: on the session screen the person may edit the prompt and a send
  /// takes the field as it is, on the card an edit in the block cancels the voice send. Both reach the model through
  /// the instructions and the tool descriptions of each host's content.
  @Test("the card's instructions and tool descriptions state the card's edit rule; the session screen keeps its own")
  func cardEditRuleReachesTheModel() throws {
    let backend = FakeVoiceAgentBackend()
    let card = VoiceAgentInboxHost(
      sessionId: "A", backend: backend, showPrompt: { _, _ in "" }, sendPrompt: { _, _ in "" }
    ).content()
    let screen = VoiceAgentSessionHost(sessionId: "A", backend: backend).content()
    func texts(_ content: RealtimeConversation.Content) -> (instructions: String, show: String, send: String) {
      let descriptions = Dictionary(
        uniqueKeysWithValues: content.tools.map { ($0.name, $0.schema["description"] as? String ?? "") })
      return (
        content.instructions(RealtimeProjector.budget), descriptions[RealtimeTool.showPrompt.rawValue] ?? "",
        descriptions[RealtimeTool.sendPrompt.rawValue] ?? ""
      )
    }
    let cardTexts = texts(card)
    let screenTexts = texts(screen)
    let cardRule = RealtimePromptField.inboxReply.editRule
    let screenRule = RealtimePromptField.messageField.editRule
    #expect(cardRule != screenRule)
    #expect(cardTexts.instructions.contains(cardRule) && !cardTexts.instructions.contains(screenRule))
    #expect(cardTexts.send.contains(cardRule))
    #expect(screenTexts.instructions.contains(screenRule) && !screenTexts.instructions.contains(cardRule))
    // The card's texts never let the model count on an edited prompt going out by voice, and carry the block's
    // prompt rules: one sentence, the prompt read only on request.
    for text in [cardTexts.instructions, cardTexts.show, cardTexts.send] {
      #expect(!text.contains("may edit") && !text.contains("may have edited"), "\(text)")
    }
    #expect(cardTexts.instructions.contains(RealtimeInstructions.promptRules(.block)))
    #expect(screenTexts.instructions.contains("may edit") && screenTexts.send.contains("may have edited"))
    #expect(cardTexts.show != screenTexts.show && cardTexts.send != screenTexts.send)
  }

  @Test("a decision card: the conversation answers by voice, show_prompt and send_prompt refuse")
  func decisionCardTalksWithoutPrompt() async throws {
    let rig = Rig()
    try await rig.ready("D")
    rig.device.utterance("in1")
    rig.device.socket.reply(RealtimeSample.created("r1"))
    rig.device.socket.reply(
      RealtimeSample.call("r1", id: "c1", name: "ask_session", arguments: #"{"question":"What does it want?"}"#))
    rig.device.socket.reply(
      RealtimeSample.call("r1", id: "c2", name: "show_prompt", arguments: #"{"text":"Allow it"}"#))
    rig.device.socket.reply(RealtimeSample.done("r1"))
    #expect(await eventually { rig.device.outputs.count == 2 })
    #expect(rig.backend.questions == ["What does it want?"])
    #expect(rig.device.outputs.contains { $0.contains("answer") })
    #expect(rig.device.outputs.contains { error($0).contains("decision") })
    #expect(rig.owner.block == nil)
    rig.device.socket.reply(RealtimeSample.created("r1f"))
    rig.device.socket.reply(RealtimeSample.done("r1f"))
    let result = await rig.confirmAndSend("r2")
    #expect(!isResult(result))
    #expect(rig.backend.inboxReplies.isEmpty && rig.owner.isActive)
  }

  @Test("the row's microphone mutes the card's conversation and unmutes it; the end resets it")
  func muteFollowsTheConversation() async throws {
    let rig = Rig()
    try await rig.ready("A")
    rig.owner.toggleMute()
    #expect(rig.owner.muted && rig.owner.session?.muted == true)
    rig.owner.toggleMute()
    #expect(!rig.owner.muted)
    rig.owner.toggleMute()
    rig.owner.toggle(try rig.card("A"))
    #expect(!rig.owner.isActive && !rig.owner.muted)
    rig.owner.toggleMute()
    #expect(!rig.owner.muted, "no conversation: nothing")
  }

  @Test("a mute while the conversation connects shows at once and holds once the conversation runs")
  func muteWhileConnecting() async throws {
    let rig = Rig()
    let before = rig.device.sockets.count
    rig.owner.toggle(try rig.card("A"))
    #expect(rig.owner.isActive && rig.owner.session == nil)
    rig.owner.toggleMute()
    #expect(rig.owner.muted, "the button shows the mute before the conversation runs")
    rig.snapshot("A")
    await rig.device.ready(try #require(rig.owner.session), socketsBefore: before)
    #expect(rig.owner.session?.muted == true && rig.owner.muted)
    rig.owner.toggleMute()
    #expect(!rig.owner.muted && rig.owner.session?.muted == false)
  }

  // MARK: - One card, the ends

  @Test("a start on card B during the conversation on A ends A and starts B; the other buttons are dimmed")
  func startOnAnotherCard() async throws {
    let rig = Rig()
    try await rig.ready("A")
    let first = try #require(rig.owner.session)
    #expect(rig.owner.dims("B") && rig.owner.dims("D") && !rig.owner.dims("A"))
    try await rig.ready("B")
    #expect(!first.isActive, "the conversation on A ended")
    #expect(rig.owner.session !== first && rig.owner.session?.isActive == true)
    #expect(rig.target == "B" && rig.backend.refreshes == ["A", "B"])
    #expect(rig.owner.dims("A") && !rig.owner.dims("B"))
    rig.owner.toggle(try rig.card("B"))
    #expect(!rig.owner.isActive && rig.target == nil && !rig.owner.dims("A"), "a second tap on B ends it")
  }

  @Test("the conversation of a card ends from outside with its reason, and the voice target goes", arguments: InboxVoiceEnd.allCases)
  func ends(_ end: InboxVoiceEnd) async throws {
    let rig = Rig()
    try await rig.ready("A")
    switch end {
    case .cardRemoved:
      rig.apply(#"{"type":"inbox-removed","sessionId":"A","turnId":"t-A"}"#)
    case .inboxLeft:
      rig.place.inboxOnScreen = false
      rig.owner.observe()
    case .otherSession:
      rig.place = VoiceAgentInboxPlace(inboxOnScreen: false, openedSession: "B", background: false)
      rig.owner.observe()
    case .cleared:
      rig.snapshot(
        "A",
        messages: #"[{"seq":7,"role":"system","blocks":[{"type":"text","text":"New conversation.","ref":{"code":"transcript.repoint-clear"}}],"at":"\#(Sample.iso(1))"}]"#)
    }
    #expect(await eventually { !rig.owner.isActive })
    #expect(rig.owner.indicator == .closed(end.reason))
    #expect(rig.target == nil)
  }

  // Catches a card conversation that its length limit does not end, or that ends without its sentence.
  @Test("the conversation of a card ends at its length limit with its sentence, and the voice target goes")
  func sessionLimit() async throws {
    let rig = Rig()
    try await rig.ready("A")
    rig.device.scheduler.advance(VoiceAgentSession.sessionLimit)
    #expect(await eventually { !rig.owner.isActive })
    #expect(rig.owner.indicator == .ended(.sessionLimit))
    #expect(rig.target == nil)
  }

  // Catches a card conversation that the background ends while its tile stands (the tile would do nothing at the
  // Inbox), or one the background keeps on a phone without its tile.
  @Test(
    "on a phone the background keeps a ready card conversation only while its tile stands", arguments: [false, true])
  func backgroundFollowsTheTile(tile: Bool) async throws {
    let rig = Rig()
    rig.settings.background.tile(shown: tile)
    try await rig.ready("A")
    rig.place.background = true
    rig.owner.observe()
    try? await Task.sleep(for: .milliseconds(20))
    if tile {
      #expect(rig.owner.isActive && rig.owner.session?.isActive == true && rig.target == "A")
      #expect(!rig.device.socket.closed && rig.device.audio.stops == 0)
    } else {
      #expect(!rig.owner.isActive && rig.owner.indicator == .closed(.background))
      #expect(rig.device.socket.closed && rig.device.audio.stops > 0)
    }
  }

  // Catches a card conversation that outlives its tile removed while the app is in the background, or one that the
  // lock does not end on a device without tiles: the owner must follow both without any other change.
  @Test("the tile removed in the background, or the lock without tiles, ends a ready card conversation at once")
  func backgroundRuleChangesInTheBackground() async throws {
    for noTiles in [false, true] {
      let rig = Rig(noTiles: noTiles)
      rig.settings.background.tile(shown: !noTiles)
      try await rig.ready("A")
      rig.place.background = true
      rig.owner.observe()
      try? await Task.sleep(for: .milliseconds(20))
      #expect(rig.owner.isActive, "noTiles \(noTiles): kept in the background")
      if noTiles { rig.settings.background.screenLocked() } else { rig.settings.background.tile(shown: false) }
      #expect(await eventually { !rig.owner.isActive }, "noTiles \(noTiles)")
      #expect(rig.owner.indicator == .closed(.background))
      #expect(rig.device.socket.closed && rig.device.audio.stops > 0)
    }
  }

  // Catches a start that the tile lets through in the background, or a start waiting for its snapshot that it keeps:
  // the microphone would open with the app in the background.
  @Test("with the tile up the background ends a start that waits for its snapshot and refuses a new one; no audio")
  func backgroundStartWithTile() async throws {
    let rig = Rig()
    rig.settings.background.tile(shown: true)
    rig.owner.toggle(try rig.card("A"))
    rig.place.background = true
    rig.owner.observe()
    #expect(!rig.owner.isActive && rig.owner.indicator == .closed(.background))
    rig.owner.toggle(try rig.card("A"))
    rig.snapshot("A")
    try? await Task.sleep(for: .milliseconds(20))
    #expect(!rig.owner.isActive && rig.owner.indicator == .closed(.background))
    #expect(rig.device.audio.starts == 0 && rig.device.sockets.isEmpty && rig.backend.tokenCalls == 0)
  }

  @Test("the voice agent switched off in Settings ends the card's conversation by itself: the microphone and the stream close")
  func settingsSwitchOffEnds() async throws {
    let rig = Rig()
    try await rig.ready("A")
    // No call from outside and no change of the app state: the owner follows the switch itself.
    rig.settings.disable()
    #expect(await eventually { !rig.owner.isActive })
    #expect(rig.owner.indicator == .closed(.disabled))
    #expect(rig.device.socket.closed && rig.device.audio.stops > 0)
    #expect(rig.target == nil)
  }

  // MARK: - Google Vertex

  // Catches a button on a card from Vertex or on one nobody has judged yet, a card without the protection that loses
  // it, and a start from a card model kept from before.
  @Test("the card's button: with the protection only on the proof, without it as before; the reply field stays",
    arguments: VertexFact.allCases, [true, false])
  func vertexButton(fact: VertexFact, protected: Bool) throws {
    let rig = Rig()
    let before = try rig.card("A")
    rig.say(fact, protected: protected)
    let offered = !protected || fact == .notVertex
    let card = try rig.card("A")
    #expect(card.voice == offered && card.footer == .reply)
    #expect(try rig.card("B").voice, "the other card is not from Vertex")
    rig.owner.toggle(card)
    #expect(rig.owner.isActive == offered)
    guard !offered else { return }
    rig.owner.toggle(before)
    #expect(rig.owner.session == nil && rig.backend.tokenCalls == 0 && rig.device.sockets.isEmpty)
  }

  // Catches a start that gives up on a fact missing for a moment, and one that goes on without it.
  @Test("not known while the snapshot is awaited: the start waits for it too, then goes on")
  func vertexUnknownWhileConnecting() async throws {
    let rig = Rig()
    rig.say(.notVertex)
    rig.owner.toggle(try rig.card("A"))
    rig.say(.unknown)
    rig.snapshot("A")
    #expect(rig.owner.isActive && rig.owner.session == nil && rig.backend.tokenCalls == 0)
    rig.say(.notVertex)
    await rig.device.ready(try #require(rig.owner.session))
    #expect(rig.owner.indicator == .listening)
  }

  @Test("not known until the limit, or known to be from Vertex, while connecting: refused with a sentence and no key",
    arguments: [VertexFact.unknown, .vertex])
  func vertexRefusesConnecting(fact: VertexFact) throws {
    let rig = Rig()
    rig.say(.notVertex)
    rig.owner.toggle(try rig.card("A"))
    rig.say(fact)
    rig.snapshot("A")
    if fact == .unknown { rig.clock.advance(VoiceAgentInboxConversation.snapshotLimit) }
    #expect(!rig.owner.isActive && rig.target == nil)
    #expect(rig.owner.indicator == (fact == .vertex ? .closed(.vertex) : .ended(.unavailable)))
    #expect(rig.owner.session == nil && rig.backend.tokenCalls == 0)
  }

  // Catches a conversation that a fact missing for a moment ends, one that a Vertex session keeps, and a card strip
  // that goes with the button.
  @Test("a conversation on a card goes on while it is not known and ends with its reason once the card is from Vertex")
  func vertexDuringConversation() async throws {
    let rig = Rig()
    rig.say(.notVertex)
    try await rig.ready("A")
    rig.say(.unknown)
    #expect(rig.owner.isActive && rig.owner.talks("A") && rig.target == "A")
    rig.say(.vertex)
    #expect(await eventually { !rig.owner.isActive })
    #expect(rig.owner.indicator == .closed(.vertex) && rig.target == nil)
    #expect(rig.device.socket.closed)
  }
}
