import Foundation
@testable import RarogUI
import Testing

// The response the app orders at the thread boundary (`RealtimeConversation+AppOrder.swift`): refused off the
// boundary, a system item and a response without tools on it, no tool run in it, its kind in the answer events, and
// one call of the host per arrival at the boundary. Fakes: `RealtimeHarness` (sockets, audio, clock); the rig builds
// its own conversation from the harness's dependencies and content, with handlers that record the boundary and the
// answer details. Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// OpenAI refuses a `response.create` while a response is still active.
private let activeResponseError =
  #"{"type":"error","error":{"type":"invalid_request_error","code":"conversation_already_has_active_response","#
  + #""message":"Conversation already has an active response"}}"#

/// What the rig's handlers and probe tool saw.
@MainActor
private final class AppOrderLog {
  var boundaries = 0
  var details: [RealtimeConversation.AnswerDetail] = []
  var toolActions = 0
  var onBoundary: () -> Void = {}
}

/// A conversation on the harness's fakes, with a probe tool (`probe_tool`) that counts each time its action is asked.
@MainActor
private final class AppOrderRig {
  let h: RealtimeHarness
  let log = AppOrderLog()
  let conversation: RealtimeConversation

  init(update: (@MainActor () -> String?)? = nil, updateBeforeEveryOrder: Bool = false) {
    let log = log
    let probe = RealtimeToolSpec(
      name: "probe_tool", schema: ["type": "function", "name": "probe_tool"], tally: nil,
      action: { _ in
        log.toolActions += 1
        return .answer(#"{"result":"probe"}"#)
      })
    h = RealtimeHarness(speech: SpeechFakeKeys(), tools: [probe])
    var handlers = h.conversation.handlers
    handlers.atBoundary = {
      log.boundaries += 1
      log.onBoundary()
    }
    handlers.answerDetail = { log.details.append($0) }
    var content = h.conversation.content
    if let update { content.update = update }
    content.updateBeforeEveryOrder = updateBeforeEveryOrder
    conversation = RealtimeConversation(dependencies: h.conversation.dependencies, content: content, handlers: handlers)
  }

  /// Both keys and the engine → socket → `session.updated` → listening, as `RealtimeHarness.ready`.
  func ready() async {
    conversation.start()
    #expect(await eventually { h.sockets.count == 1 })
    h.speechSocket.open()
    h.socket.open()
    h.socket.reply(#"{"type":"session.updated","session":{}}"#)
    #expect(await eventually { conversation.phase == .listening })
  }

  /// `speech_started` of speech that goes on: over an answer that plays, the noise window passes and the cut follows.
  func speechStarts() {
    h.socket.reply(RealtimeSample.speechStarted)
    if conversation.bargeInWindow != nil { h.scheduler.advance(RealtimeBargeIn.window) }
  }

  /// A kept utterance, and its answer ordered after the turn grace.
  func utterance() {
    speechStarts()
    h.socket.reply(RealtimeSample.speechStopped)
    h.socket.reply(RealtimeSample.committed())
    h.scheduler.advance(RealtimeTurnGrace.seconds)
  }

  /// Response `id` speaks one item and plays it out whole.
  func answer(_ id: String, item: String) throws {
    h.socket.reply(RealtimeSample.created(id))
    h.say(id, item: item, pcm: Data(count: 4800))
    h.socket.reply(RealtimeSample.done(id))
    try h.playOut(item)
  }

  /// Frames sent from `index` on, without microphone audio.
  func frames(from index: Int) -> [[String: Any]] {
    h.socket.texts[index...].compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
      .filter { $0["type"] as? String != "input_audio_buffer.append" }
  }

  /// The `tool_choice` of each `response.create` sent (`nil`: none).
  var toolChoices: [String?] {
    h.socket.sent("response.create").map { ($0["response"] as? [String: Any])?["tool_choice"] as? String }
  }

  /// The texts of every system item sent.
  var systemTexts: [String] {
    h.socket.sent("conversation.item.create").compactMap { $0["item"] as? [String: Any] }
      .filter { $0["role"] as? String == "system" }
      .compactMap { (($0["content"] as? [[String: Any]])?.first)?["text"] as? String }
  }

  func order(_ text: String = "Report.", id: String? = nil) -> Bool { conversation.orderByApp(text, id: id) }
}

private typealias Detail = RealtimeConversation.AnswerDetail

extension RealtimeConversationTests {
  @Test("an order off the thread boundary is refused and sends nothing, in every state that waits")
  func appOrderOffBoundary() async throws {
    let r = AppOrderRig()
    #expect(!r.order(), "no conversation yet")
    await r.ready()
    r.h.socket.reply(RealtimeSample.speechStarted)
    #expect(!r.order(), "speech started, not committed")
    r.h.socket.reply(RealtimeSample.speechStopped)
    r.h.socket.reply(RealtimeSample.committed())
    #expect(!r.order(), "within the turn grace")
    r.h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(!r.order(), "ordered, not created")
    r.h.socket.reply(RealtimeSample.created("r1"))
    #expect(!r.order(), "created, nothing said yet")
    r.h.say("r1", item: "m1", pcm: Data(count: 96_000))
    r.h.socket.reply(RealtimeSample.done("r1"))
    #expect(!r.order(), "the answer plays")
    r.h.socket.reply(RealtimeSample.speechStarted)
    #expect(r.conversation.bargeInWindow != nil)
    #expect(!r.order(), "the window of speech over the answer")
    r.h.socket.reply(RealtimeSample.speechStopped)
    #expect(r.conversation.bargeInWindow == nil, "noise")
    #expect(!r.order(), "the noise item is not deleted yet")
    r.h.socket.reply(RealtimeSample.committed("in2"))
    try r.h.playOut("m1")
    #expect(r.conversation.atThreadBoundary)
    #expect(!r.systemTexts.contains("Report."))
    #expect(r.toolChoices == [nil], "only the utterance's response.create went out")
  }

  @Test("an order off the boundary while a tool works, and while a retry waits")
  func appOrderOffBoundaryTools() async throws {
    let r = AppOrderRig()
    var finish: CheckedContinuation<Void, Never>?
    r.h.askReply = {
      await withCheckedContinuation { finish = $0 }
      return #"{"answer":"Done."}"#
    }
    await r.ready()
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "ask_session", arguments: #"{"question":"Why?"}"#))
    r.h.socket.reply(RealtimeSample.done("r1"))
    #expect(await eventually { finish != nil })
    #expect(!r.order(), "a tool works")
    finish?.resume()
    #expect(await eventually { r.h.socket.sent("response.create").count == 2 })
    r.h.socket.reply(activeResponseError)
    #expect(!r.order(), "a retry waits for the active response's done")
    #expect(r.toolChoices == [nil, nil])
  }

  @Test("at the boundary: a system item with the client's id, then response.create with tool_choice none; kind app")
  func appOrderAtBoundary() async throws {
    let r = AppOrderRig()
    await r.ready()
    let mark = r.h.socket.texts.count
    #expect(r.order("Session atlas finished.", id: "rarogsys1"))
    let frames = r.frames(from: mark)
    #expect(frames.count == 2)
    let item = try #require(frames.first?["item"] as? [String: Any])
    #expect(frames.first?["type"] as? String == "conversation.item.create")
    #expect(item["id"] as? String == "rarogsys1")
    #expect(item["type"] as? String == "message")
    #expect(item["role"] as? String == "system")
    let content = try #require((item["content"] as? [[String: Any]])?.first)
    #expect(content["type"] as? String == "input_text")
    #expect(content["text"] as? String == "Session atlas finished.")
    #expect(frames.last?["type"] as? String == "response.create")
    #expect((frames.last?["response"] as? [String: Any])?["tool_choice"] as? String == "none")
    #expect(r.conversation.phase == .thinking)
    #expect(!r.order("Another.", id: nil), "one order at a time")
    try r.answer("r1", item: "m1")
    #expect(r.h.answers.last == .playedWhole)
    #expect(r.log.details.last == Detail(event: .playedWhole, kind: .app, audible: true))
    #expect(r.conversation.atThreadBoundary)
  }

  @Test("an order without an id sends no id, and the answers keep their own kinds: utterance, then after tools")
  func appOrderKinds() async throws {
    let r = AppOrderRig()
    await r.ready()
    let mark = r.h.socket.texts.count
    #expect(r.order())
    let item = try #require(r.frames(from: mark).first?["item"] as? [String: Any])
    #expect(item["id"] == nil)
    try r.answer("r1", item: "m1")
    r.utterance()
    try r.answer("r2", item: "m2")
    #expect(r.log.details.last == Detail(event: .playedWhole, kind: .utterance, audible: true))
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r3"))
    r.h.socket.reply(RealtimeSample.call("r3", id: "c1", name: "probe_tool"))
    r.h.socket.reply(RealtimeSample.done("r3"))
    #expect(r.log.toolActions == 1, "a tool of an utterance's answer runs")
    try r.answer("r4", item: "m4")
    #expect(r.log.details.last == Detail(event: .playedWhole, kind: .tools, audible: true))
    #expect(r.toolChoices == ["none", nil, nil, nil])
  }

  @Test("the host's new content goes before the order's system item only with updateBeforeEveryOrder")
  func appOrderUpdateFirst() async throws {
    for every in [false, true] {
      let r = AppOrderRig(update: { "<session-update> atlas: finished" }, updateBeforeEveryOrder: every)
      await r.ready()
      #expect(r.order("Report."))
      let expected = every ? ["<session-update> atlas: finished", "Report."] : ["Report."]
      #expect(r.systemTexts == expected, "updateBeforeEveryOrder \(every)")
    }
  }

  @Test("a tool call in a response of kind app does not run: no action, no result, no response; the boundary returns")
  func appOrderRefusesTools() async throws {
    let r = AppOrderRig()
    await r.ready()
    #expect(r.order())
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "probe_tool"))
    #expect(r.log.toolActions == 0)
    #expect(r.h.diagnostics.contains(.toolRefused))
    r.h.socket.reply(RealtimeSample.call("r1", id: "c2", name: "send_prompt"))
    r.h.socket.reply(RealtimeSample.done("r1"))
    #expect(r.h.socket.sent("conversation.item.create").allSatisfy {
      ($0["item"] as? [String: Any])?["type"] as? String != "function_call_output"
    })
    #expect(r.toolChoices == ["none"], "no response follows")
    #expect(r.conversation.atThreadBoundary)
    #expect(r.log.boundaries == 2, "at the readiness gate, then after the refused response")
  }

  @Test("an app order refused for an active response is retried after its done, still without tools")
  func appOrderRetry() async throws {
    let r = AppOrderRig()
    await r.ready()
    #expect(r.order())
    r.h.socket.reply(activeResponseError)
    #expect(!r.conversation.atThreadBoundary)
    r.h.socket.reply(RealtimeSample.done("r0"))
    #expect(r.toolChoices == ["none", "none"])
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "probe_tool"))
    #expect(r.log.toolActions == 0, "the retry is an app response too")
  }

  @Test("speech while the refused app order waits for its retry drops it, and the cut names app")
  func appOrderRetryCut() async throws {
    let r = AppOrderRig()
    await r.ready()
    #expect(r.order())
    r.h.socket.reply(activeResponseError)
    r.speechStarts()
    #expect(r.log.details.last == Detail(event: .cut, kind: .app, audible: false))
    r.h.socket.reply(RealtimeSample.done("r0"))
    #expect(r.toolChoices == ["none"], "no retry after the cut")
  }

  @Test("the order's text goes through the secret mask")
  func appOrderMasked() async throws {
    let r = AppOrderRig()
    await r.ready()
    #expect(r.order("token ghp_000000000000000000000000000000000000 leaked"))
    #expect(r.systemTexts == ["token [secret] leaked"])
  }

  @Test("speech before the report's audio cuts it, and the cut names the kind app, before and after its creation")
  func appOrderCutBeforeAudio() async throws {
    let r = AppOrderRig()
    await r.ready()
    r.speechStarts()
    #expect(r.log.details.last == Detail(event: .cut, kind: nil, audible: false), "nothing was in flight")
    r.h.socket.reply(RealtimeSample.speechStopped)
    r.h.socket.reply(RealtimeSample.committed())
    r.h.scheduler.advance(RealtimeTurnGrace.seconds)
    try r.answer("r1", item: "m1")

    // Ordered, not created yet.
    #expect(r.order())
    r.speechStarts()
    #expect(r.h.answers.last == .cut)
    #expect(r.log.details.last == Detail(event: .cut, kind: .app, audible: false))
    r.h.socket.reply(RealtimeSample.speechStopped)
    r.h.socket.reply(RealtimeSample.committed("in2"))
    r.h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(r.toolChoices == [nil, "none"], "the utterance's order waits for the stale order")
    r.h.socket.reply(RealtimeSample.created("r2"))
    #expect(r.h.socket.sent("response.cancel").contains { $0["response_id"] as? String == "r2" }, "the stale order")
    r.h.socket.reply(RealtimeSample.done("r2", status: "cancelled"))
    #expect(r.toolChoices == [nil, "none", nil])
    r.h.socket.reply(RealtimeSample.created("r3"))
    r.speechStarts()
    #expect(
      r.log.details.last == Detail(event: .cut, kind: .utterance, audible: false),
      "the stale app response counted for its own cut only")
  }

  @Test("speech over the report: before its first audio the cut names app, unheard; after it, app, heard")
  func appOrderCutAfterText() async throws {
    for audio in [false, true] {
      let r = AppOrderRig()
      await r.ready()
      #expect(r.order())
      r.h.socket.reply(RealtimeSample.created("r1"))
      if audio {
        r.h.say("r1", item: "m1", pcm: Data(count: 96_000))
      } else {
        r.h.socket.reply(RealtimeSample.textDelta("r1", item: "m1"))
      }
      r.speechStarts()
      #expect(r.log.details.last == Detail(event: .cut, kind: .app, audible: audio), "audio \(audio)")
    }
  }

  @Test("each arrival at the boundary calls atBoundary once; the host may order inside the call; none after the end")
  func appOrderBoundaryOnce() async throws {
    let r = AppOrderRig()
    await r.ready()
    #expect(r.log.boundaries == 1, "the readiness gate")
    r.h.socket.reply(#"{"type":"rate_limits.updated","rate_limits":[]}"#)
    r.h.socket.reply(#"{"type":"session.updated","session":{}}"#)
    #expect(r.log.boundaries == 1, "events that change nothing")
    r.utterance()
    try r.answer("r1", item: "m1")
    #expect(r.log.boundaries == 2)
    r.log.onBoundary = { [unowned r] in
      r.log.onBoundary = {}
      #expect(r.order())
    }
    r.utterance()
    try r.answer("r2", item: "m2")
    #expect(r.log.boundaries == 3)
    #expect(r.toolChoices == [nil, nil, "none"], "the host ordered from inside the call")
    #expect(r.conversation.phase == .thinking)
    try r.answer("r3", item: "m3")
    #expect(r.log.boundaries == 4)
    r.conversation.end()
    r.h.socket.reply(#"{"type":"rate_limits.updated","rate_limits":[]}"#)
    #expect(r.log.boundaries == 4)
  }

  // Catches: a mute in silence that leaves the boundary closed after the unmute until the user speaks again, because
  // the server only clears the buffer and no `committed` comes to open it.
  @Test("a mute in silence, the buffer cleared, the unmute: back at the boundary, the host told once, an order goes")
  func appOrderAfterSilentMute() async {
    let r = AppOrderRig()
    await r.ready()
    #expect(r.log.boundaries == 1)
    r.conversation.setMuted(true)
    r.h.socket.reply(#"{"type":"input_audio_buffer.cleared"}"#)
    #expect(r.log.boundaries == 1)
    r.conversation.setMuted(false)
    #expect(r.conversation.atThreadBoundary)
    #expect(r.log.boundaries == 2, "the unmute is an arrival at the boundary")
    #expect(r.order())
    #expect(r.toolChoices == ["none"])
  }

  // Catches: an order that goes out while the microphone is muted, once the cut utterance's late `committed` came.
  @Test("muted: the order is refused, in silence and after the cut utterance's late committed")
  func appOrderMuted() async {
    let r = AppOrderRig()
    await r.ready()
    r.conversation.setMuted(true)
    #expect(!r.conversation.atThreadBoundary)
    #expect(!r.order(), "muted in silence")

    let late = AppOrderRig()
    await late.ready()
    late.h.socket.reply(RealtimeSample.speechStarted)
    late.conversation.setMuted(true)
    late.h.socket.reply(RealtimeSample.speechStopped)
    late.h.socket.reply(RealtimeSample.committed("in1"))
    late.h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(!late.conversation.atThreadBoundary)
    #expect(!late.order(), "muted after the late committed")
    #expect(late.toolChoices.isEmpty)
  }

  // Catches: the late `committed` of an utterance the mute cut answered once an app order went out in between.
  @Test("mute while half-spoken, unmute, an app order; the late committed orders nothing and its item goes")
  func appOrderThenLateCommit() async {
    let r = AppOrderRig()
    await r.ready()
    r.h.socket.reply(RealtimeSample.speechStarted)
    r.conversation.setMuted(true)
    r.conversation.setMuted(false)
    #expect(r.order())
    r.h.socket.reply(RealtimeSample.speechStopped)
    r.h.socket.reply(RealtimeSample.committed("in1"))
    r.h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(r.toolChoices == ["none"], "only the app's order")
    #expect(r.h.socket.sent("conversation.item.delete").compactMap { $0["item_id"] as? String } == ["in1"])
  }

  // Catches: an order that goes out while the noise's item still stands, so the model answers the noise.
  @Test("noise over an answer: the boundary stays closed until the noise's committed, even after the answer played")
  func appOrderWaitsForNoiseCommit() async throws {
    let r = AppOrderRig()
    await r.ready()
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.say("r1", item: "m1", pcm: Data(count: 96_000))
    r.h.socket.reply(RealtimeSample.done("r1"))
    r.h.socket.reply(RealtimeSample.speechStarted)
    r.h.socket.reply(RealtimeSample.speechStopped)
    #expect(r.conversation.bargeInWindow == nil, "noise")
    try r.h.playOut("m1")
    #expect(!r.conversation.atThreadBoundary)
    #expect(!r.order(), "the noise's committed is still awaited")
    let before = r.log.boundaries
    r.h.socket.reply(RealtimeSample.committed("in2"))
    #expect(r.conversation.atThreadBoundary)
    #expect(r.log.boundaries == before + 1)
    #expect(r.order())
  }

  // Catches: the mute releasing the noise's waiting results also opening the boundary after the unmute, while the
  // noise's `committed` is still on its way.
  @Test("noise, a mute and the unmute: the boundary stays closed until the noise's committed deleted its item")
  func appOrderWaitsForNoiseCommitAfterMute() async throws {
    let r = AppOrderRig()
    await r.ready()
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.say("r1", item: "m1", pcm: Data(count: 96_000))
    r.h.socket.reply(RealtimeSample.done("r1"))
    r.h.socket.reply(RealtimeSample.speechStarted)
    r.h.socket.reply(RealtimeSample.speechStopped)
    try r.h.playOut("m1")
    r.conversation.setMuted(true)
    r.conversation.setMuted(false)
    #expect(!r.conversation.atThreadBoundary)
    #expect(!r.order(), "the noise's committed is still awaited")
    let before = r.log.boundaries
    r.h.socket.reply(RealtimeSample.committed("in2"))
    #expect(r.h.socket.sent("conversation.item.delete").compactMap { $0["item_id"] as? String } == ["in2"])
    #expect(r.conversation.atThreadBoundary)
    #expect(r.log.boundaries == before + 1)
    #expect(r.order())
  }

  @Test("deleteItems sends conversation.item.delete for each id")
  func deleteItems() async {
    let r = AppOrderRig()
    await r.ready()
    r.conversation.deleteItems(["rarogsys1", "rarogout1"])
    let deleted = r.h.socket.sent("conversation.item.delete").compactMap { $0["item_id"] as? String }
    #expect(deleted == ["rarogsys1", "rarogout1"])
  }
}
