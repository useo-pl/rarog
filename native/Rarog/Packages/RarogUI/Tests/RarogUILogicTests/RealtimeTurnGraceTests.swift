import Foundation
@testable import RarogUI
import Testing

// The turn grace (`RealtimeConversation+TurnGrace.swift`): the answer to a closed utterance is ordered
// `RealtimeTurnGrace.seconds` after its `committed`; speech within the grace joins the next utterance to it, the
// fixes of an interrupted answer still go first, the mute keeps the owed answer and the end drops it. Fakes:
// `RealtimeHarness` on the manual clock; the VAD events are sent one by one, not through `utterance()`, which lets
// the grace pass. Owner: voice agent.

private typealias Harness = RealtimeHarness

private let sessionUpdated = #"{"type":"session.updated","session":{}}"#

private func started(_ item: String, ms: Int) -> String {
  #"{"type":"input_audio_buffer.speech_started","item_id":"\#(item)","audio_start_ms":\#(ms)}"#
}

private func stopped(_ item: String, ms: Int) -> String {
  #"{"type":"input_audio_buffer.speech_stopped","item_id":"\#(item)","audio_end_ms":\#(ms)}"#
}

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

@MainActor
private func orders(_ h: Harness) -> Int { h.socket.sent("response.create").count }

@MainActor
private func joined(_ h: Harness) -> [Int] {
  h.diagnostics.compactMap { if case let .turnJoined(milliseconds) = $0 { milliseconds } else { nil } }
}

/// A whole utterance by the VAD, closed with its `committed`; the grace is not passed.
@MainActor
private func speak(_ h: Harness, _ item: String = "in1", from start: Int = 100, to end: Int = 2000) {
  h.socket.reply(started(item, ms: start))
  h.socket.reply(stopped(item, ms: end))
  h.socket.reply(RealtimeSample.committed(item))
}

@MainActor
@Suite("voice conversation turn grace: the answer waits, speech within it joins the turn")
struct RealtimeTurnGraceTests {
  @Test("committed → no response.create and listening before the grace ends, one at its end, then thinking")
  func ordersAtTheEndOfTheGrace() async {
    let h = Harness()
    await h.ready()
    speak(h)
    #expect(h.conversation.utterances == 1)
    h.scheduler.advance(RealtimeTurnGrace.seconds - 0.01)
    #expect(orders(h) == 0)
    #expect(h.conversation.phase == .listening)
    h.scheduler.advance(0.01)
    #expect(orders(h) == 1)
    #expect(h.conversation.phase == .thinking)
  }

  @Test("committed, speech 0.3 s later, its committed → one response.create a grace after the second, one joined line")
  func speechWithinTheGraceJoinsTheTurn() async {
    let h = Harness()
    await h.ready()
    speak(h, "in1")
    h.scheduler.advance(0.3)
    h.socket.reply(started("in2", ms: 2500))
    // The clock stands while the user speaks, however long.
    h.scheduler.advance(3)
    #expect(orders(h) == 0)
    h.socket.reply(stopped("in2", ms: 5800))
    h.socket.reply(RealtimeSample.committed("in2"))
    h.scheduler.advance(RealtimeTurnGrace.seconds - 0.01)
    #expect(orders(h) == 0)
    h.scheduler.advance(0.01)
    #expect(orders(h) == 1)
    #expect(h.conversation.utterances == 2)
    #expect(joined(h) == [300])
  }

  @Test("committed while the fixes of a cut answer may come → held after the grace, ordered at response.done, once")
  func fixesOfACutAnswerGoFirst() async {
    let h = Harness()
    await h.ready()
    speak(h, "in1")
    h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(orders(h) == 1)
    h.socket.reply(RealtimeSample.created("r1"))
    h.say("r1", item: "m1", pcm: Data(count: 4800))
    // Speech over the playing answer outlasts the noise window: the cut, r1 still open.
    h.speechStarts()
    h.socket.reply(stopped("in2", ms: 5800))
    h.socket.reply(RealtimeSample.committed("in2"))
    h.scheduler.advance(RealtimeTurnGrace.seconds * 4)
    #expect(orders(h) == 1)
    h.socket.reply(RealtimeSample.done("r1", status: "cancelled"))
    #expect(h.socket.types.last == "response.create")
    #expect(orders(h) == 2)
    h.scheduler.advance(RealtimeTurnGrace.seconds * 4)
    #expect(orders(h) == 2)
  }

  @Test("the fixes went out within the grace → the order at the grace's end, once")
  func fixesWithinTheGraceHoldNothing() async {
    let h = Harness()
    await h.ready()
    speak(h, "in1")
    h.scheduler.advance(RealtimeTurnGrace.seconds)
    h.socket.reply(RealtimeSample.created("r1"))
    h.say("r1", item: "m1", pcm: Data(count: 4800))
    h.speechStarts()
    h.socket.reply(stopped("in2", ms: 5800))
    h.socket.reply(RealtimeSample.committed("in2"))
    h.socket.reply(RealtimeSample.done("r1", status: "cancelled"))
    #expect(orders(h) == 1)
    h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(orders(h) == 2)
    #expect(h.socket.types.last == "response.create")
  }

  @Test(
    "speech within the grace, then the mute: one response.create a grace after the mute, a late committed adds none",
    arguments: [false, true])
  func muteWithTheClockStoppedStartsIt(lateCommit: Bool) async {
    let h = Harness()
    await h.ready()
    speak(h, "in1")
    h.scheduler.advance(0.3)
    h.socket.reply(started("in2", ms: 2500))
    h.scheduler.advance(1)
    #expect(orders(h) == 0)
    // The mute clears the input buffer: the committed of the cut speech may never come.
    h.conversation.setMuted(true)
    h.scheduler.advance(RealtimeTurnGrace.seconds - 0.01)
    if lateCommit {
      h.socket.reply(RealtimeSample.committed("in2"))
      #expect(h.socket.sent("conversation.item.delete").count == 1)
    }
    #expect(orders(h) == 0)
    h.scheduler.advance(0.01)
    #expect(orders(h) == 1)
    h.scheduler.advance(RealtimeTurnGrace.seconds * 4)
    #expect(orders(h) == 1)
    #expect(h.conversation.utterances == 1)
  }

  @Test("a retry after conversation_already_has_active_response within the grace folds into the owed answer")
  func retryWithinTheGraceWaitsForIt() async {
    let h = Harness()
    await h.ready()
    speak(h, "in1")
    h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(orders(h) == 1)
    speak(h, "in2", from: 3000, to: 4500)
    h.socket.reply(
      #"{"type":"error","error":{"type":"invalid_request_error","code":"conversation_already_has_active_response","message":"Conversation already has an active response"}}"#)
    h.socket.reply(RealtimeSample.done("r0", status: "cancelled"))
    #expect(orders(h) == 1)
    h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(orders(h) == 2)
    h.scheduler.advance(RealtimeTurnGrace.seconds * 4)
    #expect(orders(h) == 2)
  }

  @Test("the mute after committed keeps the owed answer: ordered at the grace's end")
  func muteKeepsTheOwedAnswer() async {
    let h = Harness()
    await h.ready()
    speak(h)
    h.conversation.setMuted(true)
    #expect(orders(h) == 0)
    h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(orders(h) == 1)
  }

  @Test("a dropped committed with no answer owed (the mute) starts no grace: nothing ordered after it")
  func droppedCommitOwesNothing() async {
    let h = Harness()
    await h.ready()
    h.conversation.setMuted(true)
    h.socket.reply(RealtimeSample.committed("in1"))
    #expect(h.socket.sent("conversation.item.delete").count == 1)
    h.scheduler.advance(RealtimeTurnGrace.seconds * 4)
    #expect(orders(h) == 0)
    #expect(h.conversation.utterances == 0)
  }

  @Test("the end within the grace orders nothing, and the next conversation inherits no owed answer")
  func endDropsTheOwedAnswer() async {
    let h = Harness()
    await h.ready()
    speak(h)
    let first = h.socket
    h.conversation.end(.closed)
    h.scheduler.advance(RealtimeTurnGrace.seconds * 2)
    #expect(first.sent("response.create").isEmpty)
    await h.ready()
    #expect(h.socket !== first)
    h.scheduler.advance(RealtimeTurnGrace.seconds * 2)
    #expect(orders(h) == 0)
  }

  @Test("speech recorded before readiness and sent from the start buffer gets the same grace")
  func startBufferSpeechGetsTheSameGrace() async throws {
    let h = Harness()
    h.conversation.start()
    #expect(await eventually { h.audio.handlers != nil && !h.sockets.isEmpty })
    h.socket.open()
    let audio = try #require(h.audio.handlers)
    audio.input(Data(repeating: 0x40, count: 4800))
    h.socket.reply(sessionUpdated)
    #expect(h.socket.sent("input_audio_buffer.append").count == 1)
    speak(h, from: 0, to: 1400)
    h.scheduler.advance(RealtimeTurnGrace.seconds - 0.01)
    #expect(orders(h) == 0)
    h.scheduler.advance(0.01)
    #expect(orders(h) == 1)
  }

  @Test("a tool result within the grace goes out with its response.create at once; the grace still orders its own")
  func toolResultWithinTheGraceFlushes() async {
    let h = Harness()
    var release: CheckedContinuation<String, Never>?
    h.askReply = { await withCheckedContinuation { release = $0 } }
    await h.ready()
    speak(h, "in1")
    h.scheduler.advance(RealtimeTurnGrace.seconds)
    h.socket.reply(RealtimeSample.created("r1"))
    h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "ask_session", arguments: #"{"question":"Why?"}"#))
    #expect(await eventually { release != nil })
    h.socket.reply(RealtimeSample.done("r1"))
    #expect(orders(h) == 1)
    // A committed without a speech_started of its own: no cut drops the call in flight.
    h.socket.reply(RealtimeSample.committed("in2"))
    release?.resume(returning: #"{"answer":"Because."}"#)
    #expect(await eventually { orders(h) == 2 })
    #expect(h.socket.sent("conversation.item.create").last?["item"].flatMap { ($0 as? [String: Any])?["type"] as? String }
      == "function_call_output")
    h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(orders(h) == 3)
  }
}
