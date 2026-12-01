import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// Standby of the voice loop in the host across sessions (`VoiceAgentSessionsHost+Standby.swift`): the quiet after a
// whole answer and `stand_by` put the conversation on standby with its cue, a waiting prompt keeps it off, news,
// speech and a tap end it, a false wake leaves the conversation as before it, and entering it trims the context. The
// owner's tap on the lit circle and the asleep reason of a dropped Soniox socket run over a real conversation on the
// fake device. Fakes: `LoopPort` and `LoopRig` (`VoiceAgentSessionsHostTests+Loop.swift`), `FakeVoiceAgentBackend`,
// `VoiceAgentFakeDevice` and the samples of `VoiceAgentSessionsHostTests.swift`. All session data is synthetic.
// Owner: voice agent.

@MainActor
private func soon(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<500 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// Lets the host's tasks run without waiting for a condition.
@MainActor
private func calm() async {
  for _ in 0..<20 { await Task.yield() }
  try? await Task.sleep(for: .milliseconds(20))
}

@MainActor private var accepted: String { RealtimeConversation.toolResult(VoiceAgentLoopText.standByResult) }
@MainActor private var refused: String { RealtimeConversation.toolError(VoiceAgentLoopText.standByRefused) }

@MainActor
@Suite("voice conversation across sessions: standby in the loop")
struct VoiceAgentSessionsHostStandbyTests {
  /// "Notes" (atlas) works and the conversation reads it alone, then "Docs" (atlas) alone, the discussed session;
  /// "Waves" (demo) works and was never read.
  private func conversation(loop: Bool = true) async -> LoopRig {
    let sessions = [
      session("id-x", project: "atlas", label: "Notes", state: "running"),
      session("id-y", project: "atlas", label: "Docs"),
      session("id-w", project: "demo", label: "Waves", state: "running"),
    ]
    let rig = LoopRig(sessions, catalog: sessions.map(\.id))
    rig.backend.turns["id-x"] = turnsAnswer([("user", "Write the notes."), ("assistant", "Started.")])
    rig.backend.turns["id-y"] = turnsAnswer([("user", "Fix the docs."), ("assistant", "Docs fixed.")])
    rig.backend.turns["id-w"] = turnsAnswer([("user", "Draw waves."), ("assistant", "Drawing.")])
    await rig.start(loop: loop)
    await rig.read("Notes")
    await rig.read("Docs")
    return rig
  }

  /// The app state where `id`'s session ended its turn; the board's window passes.
  private func finish(_ rig: LoopRig, _ id: String) {
    func state(_ session: String, _ working: String) -> String { session == id ? "waiting-input" : working }
    rig.change([
      session("id-x", project: "atlas", label: "Notes", state: state("id-x", "running")),
      session("id-y", project: "atlas", label: "Docs"),
      session("id-w", project: "demo", label: "Waves", state: state("id-w", "running")),
    ])
    rig.pass(VoiceAgentSessionsBoard.debounce)
  }

  /// An answer to the user played out whole and the conversation came back to the boundary.
  private func wholeAnswer(_ rig: LoopRig) {
    rig.port.boundary = false
    rig.answer(.playedWhole, .utterance, audible: true)
    rig.arrive()
  }

  private func onStandby() async -> LoopRig {
    let rig = await conversation()
    #expect(await standBy(rig.host) == accepted)
    #expect(rig.host.standingBy)
    return rig
  }

  // MARK: - Entry

  // Catches a loop that never rests by itself: the length limit would run out while everyone waits for a session.
  @Test("15 s of quiet after a whole answer with an empty queue: standby and its cue")
  func quietEntersStandby() async {
    let rig = await conversation()
    wholeAnswer(rig)
    rig.pass(VoiceAgentSessionsHost.standbyQuiet - 1)
    #expect(!rig.host.standingBy && rig.port.cues.isEmpty)
    rig.pass(1)
    #expect(rig.host.standingBy)
    #expect(rig.port.steps.last == .standby(true))
    #expect(rig.port.cues == [.standby])
    #expect(rig.backend.traces.contains("voice-agent: standby on quiet"))
  }

  // Catches standby and its cue over a prompt that waits for the user's word: the cue would sound like a yes.
  @Test("a prompt waits for the user's word: no standby and no cue after the quiet")
  func promptKeepsStandbyOff() async {
    let rig = await conversation()
    let shown = await call(
      rig.host, .showPrompt, #"{"handle":"\#(rig.handle("Docs"))","text":"Run the tests."}"#,
      turn: RealtimeToolTurn(response: "r-show", utterances: 1))
    #expect(!isError(shown) && rig.host.promptWaits)
    wholeAnswer(rig)
    rig.pass(VoiceAgentSessionsHost.standbyQuiet * 4)
    #expect(!rig.host.standingBy)
    #expect(!rig.port.steps.contains(.standby(true)))
    #expect(rig.port.cues.isEmpty)
  }

  @Test("stand_by: standby with its cue, and no response follows its result")
  func standByTool() async throws {
    let rig = await conversation()
    let spec = try #require(rig.host.content().tools.last)
    #expect(spec.name == VoiceAgentLoopText.standByName && spec.noResponseAfterResult)
    #expect(await standBy(rig.host) == accepted)
    #expect(rig.host.standingBy)
    #expect(rig.port.steps == [.standby(true)])
    #expect(rig.port.cues == [.standby])
    #expect(rig.backend.traces.contains("voice-agent: standby on tool"))
  }

  // Catches a standby that hides a prompt waiting for the user's yes, or one begun next to another tool's work.
  @Test("stand_by while a prompt waits, or after another call of the same response: refused, no standby")
  func standByRefused() async {
    let rig = await conversation()
    let shown = await call(
      rig.host, .showPrompt, #"{"handle":"\#(rig.handle("Docs"))","text":"Run the tests."}"#,
      turn: RealtimeToolTurn(response: "r-show", utterances: 1))
    #expect(!isError(shown))
    #expect(await standBy(rig.host) == refused)
    let other = await conversation()
    let second = RealtimeToolTurn(response: "r-two", utterances: 1, callId: "c2", callsInResponse: 2)
    #expect(await standBy(other.host, turn: second) == refused)
    for rig in [rig, other] {
      #expect(!rig.host.standingBy)
      #expect(!rig.port.steps.contains(.standby(true)) && rig.port.cues.isEmpty)
      #expect(rig.backend.traces.contains("voice-agent: standby refused"))
    }
  }

  // Catches a standby that keeps every session's turns: each response on standby would carry them all.
  @Test("entering standby deletes the items of the sessions not discussed, and their read records")
  func standbyTrimsContext() async {
    let rig = await conversation()
    let both = RealtimeToolTurn(response: "r-both", utterances: 1, callId: "c-both")
    _ = await call(
      rig.host, .readSessions, #"{"handles":["\#(rig.handle("Notes"))","\#(rig.handle("Waves"))"]}"#, turn: both)
    rig.host.itemAdded(id: "out-both", kind: .functionOutput, callId: "c-both")
    let docs = RealtimeToolTurn(response: "r-docs", utterances: 2, callId: "c-docs")
    _ = await call(rig.host, .readSessions, #"{"handles":["\#(rig.handle("Docs"))"]}"#, turn: docs)
    rig.host.itemAdded(id: "out-docs", kind: .functionOutput, callId: "c-docs")
    #expect(rig.host.discussed?.sessionId == "id-y")
    #expect(!rig.port.steps.contains { if case .delete = $0 { true } else { false } })
    #expect(await standBy(rig.host) == accepted)
    #expect(rig.port.steps.contains(.delete(["out-both"])))
    #expect(rig.host.reads["id-x"] == nil && rig.host.reads["id-w"] == nil)
    #expect(rig.host.reads["id-y"] != nil, "the discussed session keeps its read")
  }

  // MARK: - News, speech and the tap

  @Test("an event of a session of this conversation on standby: a report at once, heard: standby ends")
  func reportOnStandby() async {
    let rig = await onStandby()
    rig.arrive()
    finish(rig, "id-x")
    #expect(await soon { rig.port.orders.count == 1 }, "on standby the report does not wait for the quiet")
    #expect(rig.port.orders.first?.name == "Notes")
    #expect(rig.host.standingBy, "the report is not heard yet")
    rig.answer(.playedWhole, .app, audible: true)
    #expect(!rig.host.standingBy)
    #expect(rig.port.steps.last == .standby(false))
    #expect(rig.backend.traces.contains("voice-agent: standby off report"))
    #expect(rig.backend.prefetches.last == false, "the exit fetches the voice keys ahead")
  }

  @Test("an event of a session outside the conversation on standby: the app's sentence, standby goes on")
  func outsideSentenceKeepsStandby() async {
    let rig = await onStandby()
    rig.arrive()
    finish(rig, "id-w")
    #expect(await soon { !rig.port.sentences.isEmpty })
    #expect(rig.port.sentences == [UICopy.voiceAgentSessionsNews(.turnEnded, name: "Waves")])
    #expect(rig.port.orders.isEmpty)
    rig.arrive()
    await calm()
    #expect(rig.host.standingBy)
    #expect(!rig.port.steps.contains(.standby(false)))
  }

  @Test("speech on standby: the answer to it ends standby; a tool that runs ends it too")
  func speechEndsStandby() async {
    let rig = await onStandby()
    rig.answer(.playedWhole, .utterance, audible: true)
    #expect(!rig.host.standingBy)
    #expect(rig.port.steps == [.standby(true), .standby(false)])
    #expect(rig.backend.traces.contains("voice-agent: standby off answer"))

    let tool = await onStandby()
    _ = await call(tool.host, .listSessions, turn: RealtimeToolTurn(response: "r-list", utterances: 2))
    #expect(!tool.host.standingBy)
    #expect(tool.backend.traces.contains("voice-agent: standby off tool"))
  }

  // Catches a false wake that stays in the conversation: the TV's words and the pair would ride in every response.
  @Test("speech on standby answered by stand_by alone: the utterance and the pair go, standby stays, a false wake line")
  func falseWake() async {
    let rig = await onStandby()
    rig.host.itemAdded(id: "item-call", kind: .functionCall, callId: "c-wake")
    let wake = RealtimeToolTurn(response: "r-wake", utterances: 2, callId: "c-wake", utteranceItem: "item-tv")
    #expect(await standBy(rig.host, turn: wake) == accepted)
    #expect(rig.host.standingBy)
    #expect(rig.port.cues == [.standby], "no second cue")
    #expect(rig.port.steps == [.standby(true)], "nothing goes before OpenAI confirmed the output")
    rig.host.itemAdded(id: "item-output", kind: .functionOutput, callId: "c-wake")
    #expect(rig.port.steps == [.standby(true), .delete(["item-tv", "item-call", "item-output"])])
    #expect(rig.backend.traces.filter { $0 == "voice-agent: false wake" }.count == 1)
  }

  // Catches the delete of an utterance the model went on to serve: its answer would stand on nothing.
  @Test("a tool of the same response after a false wake's stand_by: standby ends and the utterance stays")
  func toolAfterFalseWake() async {
    let rig = await onStandby()
    rig.host.itemAdded(id: "item-call", kind: .functionCall, callId: "c-wake")
    let wake = RealtimeToolTurn(response: "r-wake", utterances: 2, callId: "c-wake", utteranceItem: "item-ask")
    #expect(await standBy(rig.host, turn: wake) == accepted)
    await rig.read("Docs")
    #expect(!rig.host.standingBy)
    rig.host.itemAdded(id: "item-output", kind: .functionOutput, callId: "c-wake")
    #expect(!rig.port.steps.contains { if case .delete = $0 { true } else { false } })
  }

  @Test("a tap on standby ends the standby only; off standby the tap does nothing to the host")
  func tapEndsStandby() async {
    let rig = await onStandby()
    #expect(rig.host.wake())
    #expect(!rig.host.standingBy)
    #expect(rig.port.steps == [.standby(true), .standby(false)])
    #expect(rig.backend.traces.contains("voice-agent: standby off tap"))
    #expect(!rig.host.wake())
    #expect(rig.port.steps.count == 2)
  }

  // Catches a tap that ends the whole conversation on standby: the user wants the agent back, not gone.
  @Test("the owner's tap on the lit circle: while the indicator stands by it ends the standby, else the conversation")
  func ownerTap() async throws {
    let backend = FakeVoiceAgentBackend()
    backend.state = loopState([session("id-a", project: "atlas", label: "Docs")])
    backend.catalog = .sessions([catalogRow("id-a")])
    let settings = VoiceAgentSettings(preferences: .memory(), background: BackgroundRecording(noTiles: false))
    settings.acceptConsent()
    settings.acceptLoopConsent()
    let device = VoiceAgentFakeDevice()
    let owner = VoiceAgentSessionsConversation(
      backend: backend, settings: settings, sonioxAllowed: true, microphone: DictationCenter(),
      dependencies: { device.dependencies($0) })
    #expect(await owner.start() == .started)
    let session = try #require(owner.session)
    await device.ready(session)
    #expect(await soon { session.isReady })
    let host = try #require(owner.host)
    #expect(host.loop)
    #expect(await standBy(host) == accepted)
    #expect(session.standby && owner.indicator == .standby)
    owner.circleTapped()
    #expect(!session.standby && session.isActive && owner.isActive)
    // A muted standby shows muted and its circle says End, so the tap ends the conversation.
    #expect(await standBy(host) == accepted)
    session.toggleMute()
    #expect(session.standby && owner.indicator != .standby)
    owner.circleTapped()
    #expect(!session.isActive)
  }

  // MARK: - Without the loop and the asleep reason

  @Test("without the loop: no stand_by, no standby after the quiet, a tap is not a wake")
  func noLoop() async {
    let rig = await conversation(loop: false)
    #expect(!rig.host.content().tools.contains { $0.name == VoiceAgentLoopText.standByName })
    wholeAnswer(rig)
    rig.pass(VoiceAgentSessionsHost.standbyQuiet * 2)
    #expect(!rig.host.standingBy && !rig.host.wake())
    #expect(rig.port.steps.isEmpty && rig.port.cues.isEmpty)
  }

  // Catches a dropped speech socket that leaves no sleep: no push would bring the conversation back.
  @Test("a ready conversation ended by a failed Soniox socket gives an asleep reason")
  func speechFailedAsleep() async throws {
    let backend = FakeVoiceAgentBackend()
    backend.state = loopState([session("id-a", project: "atlas", label: "Docs")])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = VoiceAgentSessionsHost(backend: backend, sonioxAllowed: true, loop: true)
    #expect(await host.prepare() == nil)
    let device = VoiceAgentFakeDevice()
    let session = VoiceAgentSession(host: host, backend: backend, dependencies: { device.dependencies($0) })
    session.start()
    await device.ready(session)
    try #require(device.speechSockets.last).drop()
    #expect(session.phase == .ended(.speechFailed))
    #expect(session.asleepReason == .speechDropped)
  }
}
