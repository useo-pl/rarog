import Foundation
@testable import RarogUI
import Testing

// The host's port to its running conversation (`VoiceAgentConversationPort`, `VoiceAgentSession`): the app order, the
// app's note, the app's sentence, the removal of items and the boundary pass to the conversation only while it is
// ready and has not ended; the boundary and the answer details reach the host; the session's tool wrapper keeps the
// flag "no response after the result". Fakes: `FakeVoiceAgentBackend`, `VoiceAgentFakeDevice`. Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// A host that keeps the port it is given and records what reaches it; `onBoundary` runs inside each arrival at the
/// thread boundary.
@MainActor
private final class PortHost: VoiceAgentHost {
  weak var port: (any VoiceAgentConversationPort)?
  private(set) var attached = 0
  private(set) var boundaries = 0
  private(set) var details: [RealtimeConversation.AnswerDetail] = []
  /// The boundaries (`nil`) and the answer details in the order they reached the host.
  private(set) var sequence: [RealtimeConversation.AnswerDetail?] = []
  var onBoundary: () -> Void = {}

  func content() -> RealtimeConversation.Content {
    RealtimeConversation.Content(budget: 1000, instructions: { _ in "Probe." }, update: { nil }, tools: [])
  }

  func startRefusal() -> VoiceAgentWatch.Reason? { nil }
  func endReason() -> VoiceAgentWatch.Reason? { nil }

  func attach(port: any VoiceAgentConversationPort) {
    attached += 1
    self.port = port
  }

  func atBoundary() {
    boundaries += 1
    sequence.append(nil)
    onBoundary()
  }

  func answerDetail(_ detail: RealtimeConversation.AnswerDetail) {
    details.append(detail)
    sequence.append(detail)
  }
}

/// A session with a `PortHost` on the fake device.
@MainActor
private struct PortRig {
  let backend = FakeVoiceAgentBackend()
  let device = VoiceAgentFakeDevice()
  let host = PortHost()
  let session: VoiceAgentSession

  init() {
    let device = device
    session = VoiceAgentSession(host: host, backend: backend, dependencies: { device.dependencies($0) })
  }

  /// The texts of every system item sent to OpenAI.
  var systemTexts: [String] {
    device.socket.sent("conversation.item.create").compactMap { $0["item"] as? [String: Any] }
      .filter { $0["role"] as? String == "system" }
      .compactMap { (($0["content"] as? [[String: Any]])?.first)?["text"] as? String }
  }

  /// The `tool_choice` of each `response.create` sent (`nil`: none).
  var toolChoices: [String?] {
    device.socket.sent("response.create").map { ($0["response"] as? [String: Any])?["tool_choice"] as? String }
  }

  /// The `item_id` of each `conversation.item.delete` sent.
  var deleted: [String] {
    device.socket.sent("conversation.item.delete").compactMap { $0["item_id"] as? String }
  }

  /// Every call of the port refuses and nothing goes to OpenAI or Soniox.
  func expectRefused(_ label: String) {
    let socketTexts = device.sockets.map(\.texts.count)
    let speechSent = device.speechSockets.map(\.sent.count)
    #expect(!session.atThreadBoundary, "\(label): boundary")
    #expect(!session.orderByApp("Session atlas finished.", id: "rarogsys1"), "\(label): order")
    #expect(!session.sayByApp("Session atlas finished."), "\(label): sentence")
    #expect(!session.noteByApp("Session atlas finished.", id: "rarognote0"), "\(label): note")
    #expect(!session.deleteItems(["rarogsys0"]), "\(label): delete")
    #expect(device.sockets.map(\.texts.count) == socketTexts, "\(label): nothing to OpenAI")
    #expect(device.speechSockets.map(\.sent.count) == speechSent, "\(label): nothing to Soniox")
  }
}

extension VoiceAgentSessionTests {
  // Catches a session that never hands its host the port: no host could order anything.
  @Test("the host gets the session as its port once, when the session is built")
  func portAttached() {
    let rig = PortRig()
    #expect(rig.host.attached == 1)
    #expect(rig.host.port === rig.session)
  }

  // Catches a port that passes calls to a conversation that is not ready or has ended (the removal of items has no
  // boundary check of its own in the conversation).
  @Test("the port refuses before the start, while the conversation connects and after its end; nothing goes out")
  func portRefusesWhenNotActive() async {
    let rig = PortRig()
    rig.expectRefused("before the start")
    #expect(rig.device.sockets.isEmpty)
    rig.session.start()
    #expect(await eventually { !rig.device.sockets.isEmpty })
    rig.device.speechSockets.last?.open()
    rig.device.socket.open()
    #expect(rig.session.isActive && !rig.session.isReady)
    rig.expectRefused("connecting, before session.updated")
    rig.device.socket.reply(#"{"type":"session.updated","session":{}}"#)
    #expect(await eventually { rig.session.isReady })
    rig.session.end()
    #expect(!rig.session.isActive)
    rig.expectRefused("after the end")
    #expect(rig.systemTexts.isEmpty)
    #expect(rig.deleted.isEmpty)
  }

  // Catches a port whose gate lags the conversation: the host orders from inside the first boundary call.
  @Test("ready: the host orders from inside the boundary call; system item, response without tools, kind app")
  func portOrdersAtBoundary() async throws {
    let rig = PortRig()
    var ordered: Bool?
    rig.host.onBoundary = { [weak host = rig.host] in
      guard ordered == nil else { return }
      ordered = host?.port?.orderByApp("Session atlas finished.", id: "rarogsys1")
    }
    rig.session.start()
    // The order goes at the readiness itself, so the phase passes listening at once (`VoiceAgentFakeDevice.ready`
    // waits for listening).
    #expect(await eventually { !rig.device.sockets.isEmpty })
    rig.device.speechSockets.last?.open()
    rig.device.socket.open()
    rig.device.socket.reply(#"{"type":"session.updated","session":{}}"#)
    #expect(await eventually { ordered != nil })
    #expect(ordered == true)
    #expect(rig.host.boundaries == 1)
    #expect(rig.systemTexts == ["Session atlas finished."])
    #expect(rig.toolChoices == ["none"])
    #expect(!rig.session.atThreadBoundary, "the order waits for its response")
    #expect(!rig.session.orderByApp("Another.", id: nil), "off the boundary the conversation refuses")
    #expect(rig.toolChoices == ["none"])
    rig.device.socket.reply(RealtimeSample.created("r1"))
    rig.device.say("r1", item: "m1", pcm: Data(count: 4800))
    rig.device.socket.reply(RealtimeSample.done("r1"))
    try rig.device.playOut("m1")
    #expect(rig.host.details.last == RealtimeConversation.AnswerDetail(event: .playedWhole, kind: .app, audible: true))
    #expect(rig.session.atThreadBoundary)
    #expect(rig.host.boundaries == 2, "back at the boundary, the host told again")
    // The host takes a boundary with no outcome of its order for an order nobody heard.
    #expect(
      Array(rig.host.sequence.suffix(2))
        == [RealtimeConversation.AnswerDetail(event: .playedWhole, kind: .app, audible: true), nil],
      "the outcome reaches the host before the boundary")
  }

  // Catches a held report whose outcome comes after the next boundary: the host would take a heard report for one
  // nobody heard, delete it and report it again.
  @Test("a report released by its name check: played out whole reaches the host before the next boundary")
  func portReportOutcomeBeforeBoundary() async throws {
    let rig = PortRig()
    rig.session.start()
    await rig.device.ready(rig.session)
    #expect(rig.session.orderByApp("Report.", id: "rarogsys1", reportOn: "atlas"))
    rig.device.socket.reply(RealtimeSample.created("r1"))
    let before = SpeechSample.streams(rig.device.speechSocket)
    rig.device.socket.reply(
      RealtimeSample.textDelta("r1", item: "m1", "Session atlas is done and all of its tests pass now."))
    let stream = try #require(SpeechSample.streams(rig.device.speechSocket).first { !before.contains($0) })
    rig.device.speechSocket.reply(SpeechSample.audio(stream, Data(count: 4800)))
    rig.device.socket.reply(RealtimeSample.done("r1"))
    rig.device.speechSocket.reply(SpeechSample.terminated(stream))
    rig.device.audio.playedSamples = rig.device.audio.queuedSamples
    try #require(rig.device.audio.handlers).drained()
    #expect(rig.session.atThreadBoundary)
    #expect(
      Array(rig.host.sequence.suffix(2))
        == [RealtimeConversation.AnswerDetail(event: .playedWhole, kind: .app, audible: true), nil])
  }

  @Test("speech before the app response's audio: the cut reaches the host with the kind app, unheard")
  func portCutNamesApp() async {
    let rig = PortRig()
    rig.session.start()
    await rig.device.ready(rig.session)
    #expect(rig.session.orderByApp("Session atlas finished.", id: nil))
    rig.device.socket.reply(RealtimeSample.created("r1"))
    rig.device.socket.reply(RealtimeSample.speechStarted)
    #expect(rig.host.details.last == RealtimeConversation.AnswerDetail(event: .cut, kind: .app, audible: false))
  }

  // Catches a note held for the boundary or followed by a response: the model must know at once what the app said,
  // before the user's next utterance reaches it, with nothing spoken about it.
  @Test("ready: the app's note goes at once as a system item with its id, also off the boundary, with no response")
  func portNotesByApp() async throws {
    let rig = PortRig()
    rig.session.start()
    await rig.device.ready(rig.session)
    #expect(rig.session.orderByApp("Session atlas finished.", id: "rarogsys1"))
    #expect(!rig.session.atThreadBoundary, "the order waits for its response")
    #expect(rig.session.noteByApp("Session demo finished.", id: "rarognote1"))
    #expect(rig.systemTexts == ["Session atlas finished.", "Session demo finished."])
    let items = rig.device.socket.sent("conversation.item.create").compactMap { $0["item"] as? [String: Any] }
    #expect(items.last?["id"] as? String == "rarognote1")
    #expect(rig.toolChoices == ["none"], "the note orders no response")
  }

  @Test("ready: the removal of items passes to the conversation, one conversation.item.delete per id")
  func portDeletesItems() async {
    let rig = PortRig()
    rig.session.start()
    await rig.device.ready(rig.session)
    #expect(rig.session.deleteItems(["rarogsys1", "call_out_2"]))
    #expect(rig.deleted == ["rarogsys1", "call_out_2"])
  }

  // Catches a port that does not pass the sentence on: the host's sentence would never play.
  @Test("ready: the app's sentence passes to the conversation and goes to Soniox, with no response of the model")
  func portSaysByApp() async {
    let rig = PortRig()
    rig.session.start()
    await rig.device.ready(rig.session)
    let speechSent = rig.device.speechSocket.sent.count
    let openAISent = rig.device.socket.sent("response.create").count
    #expect(rig.session.sayByApp("Session atlas finished."))
    #expect(rig.device.speechSocket.sent.count > speechSent, "the sentence went to Soniox")
    #expect(rig.device.socket.sent("response.create").count == openAISent, "no response of the model")
  }

  // Catches a session that rebuilds its host's tools without the flag: the conversation would order a response
  // after a result the host wanted to stand alone.
  @Test("the session's tool wrapper keeps noResponseAfterResult and marksShow, and the name, schema and tally")
  func wrapperKeepsFlags() {
    for (flag, marks) in [(true, false), (false, true), (true, true), (false, false)] {
      var tool = RealtimeToolSpec(
        name: "stand_probe", schema: ["type": "function", "name": "stand_probe"], tally: .ask,
        action: { _ in .answer("ok") })
      tool.noResponseAfterResult = flag
      tool.marksShow = marks
      let wrapped = VoiceAgentSession.wrapped(tool, session: nil)
      #expect(wrapped.noResponseAfterResult == flag, "flag \(flag)")
      #expect(wrapped.marksShow == marks, "marks \(marks)")
      #expect(wrapped.name == "stand_probe")
      #expect(wrapped.schema["name"] as? String == "stand_probe")
      #expect(wrapped.tally == .ask)
    }
  }
}
