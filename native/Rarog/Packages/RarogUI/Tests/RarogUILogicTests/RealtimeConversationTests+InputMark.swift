import Foundation
@testable import RarogUI
import Testing

// The mark of a shown prompt on the input audio axis (`RealtimeConversation+InputMark.swift`): the position counts the
// microphone audio sent to OpenAI, a show places the mark by capture time, and each kept utterance is compared with
// it. Fakes: `RealtimeHarness` with the turn probe; the input helpers below serve `RealtimePromptConsentTests` and the
// other conversation tests too. Owner: voice agent.

private typealias Harness = RealtimeHarness

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

@MainActor
extension RealtimeHarness {
  /// `milliseconds` of microphone audio from the engine (24 kHz s16le), captured at `capturedAt` on the harness's
  /// host clock (its scheduler's time; default: now).
  func input(milliseconds: Int, capturedAt: TimeInterval? = nil) throws {
    try #require(audio.handlers).input(Data(count: milliseconds * 24 * 2), capturedAt ?? scheduler.now)
  }

  /// The user's utterance `item`, whose `speech_started` names `startItem` (default: `item`) and carries `startMs`
  /// (`nil`: no time). Nothing plays then, so it is no noise; the turn grace passes, so its answer is ordered.
  func utterance(_ item: String, startMs: Int?, startItem: String? = nil) {
    var started: [String: Any] = ["type": "input_audio_buffer.speech_started", "item_id": startItem ?? item]
    if let startMs { started["audio_start_ms"] = startMs }
    socket.reply(SpeechSample.encoded(started))
    socket.reply(SpeechSample.encoded(["type": "input_audio_buffer.speech_stopped", "item_id": item]))
    socket.reply(RealtimeSample.committed(item))
    scheduler.advance(RealtimeTurnGrace.seconds)
  }

  /// The answer that the last tool result ordered is created and over.
  func answered(_ response: String) {
    socket.reply(RealtimeSample.created(response))
    socket.reply(RealtimeSample.done(response))
  }

  /// Response `response` calls `turn_probe` as `call` and is over, and the answer to its result too; returns the
  /// moment the probe got.
  func turnCall(_ response: String, call: String) async throws -> RealtimeToolTurn {
    socket.reply(RealtimeSample.created(response))
    socket.reply(RealtimeSample.call(response, id: call, name: "turn_probe"))
    socket.reply(RealtimeSample.done(response))
    #expect(await eventually { !outputs(call).isEmpty })
    answered(response + "f")
    return try #require(turns.last)
  }

  /// Response `response` calls `show_prompt` as `call` and is over; the show's result went out.
  func showCall(_ response: String, call: String) async {
    socket.reply(RealtimeSample.created(response))
    socket.reply(RealtimeSample.call(response, id: call, name: "show_prompt", arguments: #"{"text":"Run the tests"}"#))
    socket.reply(RealtimeSample.done(response))
    #expect(await eventually { !outputs(call).isEmpty })
  }

  /// A show (response `response`) with `milliseconds` of microphone input more on the axis, the last 10 ms captured
  /// at the show, so they place its mark there; the answer to its result is over.
  func markedShow(_ response: String, call: String, after milliseconds: Int) async throws {
    try input(milliseconds: milliseconds - 10)
    await showCall(response, call: call)
    try input(milliseconds: 10)
    answered(response + "f")
  }

  var comparisons: [RealtimeConversation.Diagnostic] {
    diagnostics.filter { if case .utteranceCompared = $0 { true } else { false } }
  }

  var showMarks: [RealtimeConversation.Diagnostic] {
    diagnostics.filter { if case .showMark = $0 { true } else { false } }
  }
}

extension RealtimeConversationTests {
  @Test("an utterance that began after the show's mark → a tool called after it learns so; the log has both")
  func utteranceAfterShowMark() async throws {
    // Bug caught: the mark never places, or a placed mark is not compared, so no yes to a shown prompt counts.
    let h = Harness(turnProbe: true)
    await h.ready()
    h.utterance()
    try await h.markedShow("r1", call: "c1", after: 1000)
    #expect(h.showMarks == [.showMark(ms: nil), .showMark(ms: 1000)])
    h.utterance("in2", startMs: 1001)
    #expect(h.comparisons == [.utteranceCompared(startMs: 1001, markMs: 1000, after: true)])
    #expect(h.comparisons.first?.traceLine == "voice-agent: utterance start 1001 ms vs mark 1000 ms: after")
    #expect(try await h.turnCall("r2", call: "c2").utteranceAfterMark)
  }

  @Test(
    "an utterance at the mark, before it (its event after the show), without a time or of another item: not after",
    arguments: ["at-the-mark", "before-the-mark", "no-time", "another-item"])
  func utteranceNotAfterShow(_ start: String) async throws {
    // Bug caught: speech the user began before the show, or one the app cannot date, counts as a yes to the prompt.
    let h = Harness(turnProbe: true)
    await h.ready()
    h.utterance()
    try await h.markedShow("r1", call: "c1", after: 1000)
    switch start {
    case "at-the-mark": h.utterance("in2", startMs: 1000)
    case "before-the-mark": h.utterance("in2", startMs: 400)
    case "no-time": h.utterance("in2", startMs: nil)
    default: h.utterance("in2", startMs: 1500, startItem: "in-other")
    }
    let logged = start == "at-the-mark" ? 1000 : start == "before-the-mark" ? 400 : nil
    #expect(h.comparisons == [.utteranceCompared(startMs: logged, markMs: 1000, after: false)])
    #expect(try await h.turnCall("r2", call: "c2").utteranceAfterMark == false)
  }

  @Test("a second show replaces the mark: an utterance after the first but before the second show is not after")
  func secondShowReplacesMark() async throws {
    // Bug caught: the yes to the first prompt carries past a second show, or the second show's mark never places, so
    // no yes to the second prompt counts.
    let h = Harness(turnProbe: true)
    await h.ready()
    h.utterance()
    try await h.markedShow("r1", call: "c1", after: 1000)
    h.utterance("in2", startMs: 1200)
    try await h.markedShow("r2", call: "c2", after: 1000)
    #expect(h.showMarks.last == .showMark(ms: 2000))
    h.utterance("in3", startMs: 1500)
    #expect(try await h.turnCall("r3", call: "c3").utteranceAfterMark == false)
    h.utterance("in4", startMs: 2100)
    #expect(try await h.turnCall("r4", call: "c4").utteranceAfterMark)
    #expect(
      h.comparisons == [
        .utteranceCompared(startMs: 1200, markMs: 1000, after: true),
        .utteranceCompared(startMs: 1500, markMs: 2000, after: false),
        .utteranceCompared(startMs: 2100, markMs: 2000, after: true),
      ])
  }

  @Test("muted microphone input does not move the input position the mark is taken from")
  func mutedInputKeepsPosition() async throws {
    // Bug caught: the position counts audio that never went to OpenAI, so the mark runs ahead of OpenAI's axis.
    let h = Harness()
    await h.ready()
    h.utterance()
    try h.input(milliseconds: 600)
    h.conversation.setMuted(true)
    try h.input(milliseconds: 1000)
    h.conversation.setMuted(false)
    try h.input(milliseconds: 390)
    await h.showCall("r1", call: "c1")
    try h.input(milliseconds: 10)
    #expect(h.showMarks.last == .showMark(ms: 1000))
  }

  @Test("audio captured before the show and handed over after it lies before the mark")
  func markCoversAudioCapturedBeforeTheShow() async throws {
    // Bug caught: speech the user began before the show, whose audio the engine handed over after it, passes as an
    // utterance after the show.
    let h = Harness(turnProbe: true)
    await h.ready()
    h.utterance()
    try h.input(milliseconds: 1000)
    h.scheduler.advance(1)
    await h.showCall("r1", call: "c1")
    try h.input(milliseconds: 200, capturedAt: h.scheduler.now - 0.2)
    try h.input(milliseconds: 100)
    h.answered("r1f")
    #expect(h.showMarks == [.showMark(ms: nil), .showMark(ms: 1300)])
    h.utterance("in2", startMs: 1150)
    #expect(h.comparisons == [.utteranceCompared(startMs: 1150, markMs: 1300, after: false)])
    #expect(try await h.turnCall("r2", call: "c2").utteranceAfterMark == false)
    h.utterance("in3", startMs: 1301)
    #expect(try await h.turnCall("r3", call: "c3").utteranceAfterMark)
  }

  @Test(
    "while the mark waits for audio captured after the show, an utterance is not after; undated or muted audio waits",
    arguments: ["nothing", "no-time", "muted"])
  func pendingMarkIsNotAfter(_ input: String) async throws {
    // Bug caught: a word compared before the app has every sample captured before the show counts as a yes, or audio
    // the app cannot date places the mark.
    let h = Harness(turnProbe: true)
    await h.ready()
    h.utterance()
    try h.input(milliseconds: 1000)
    await h.showCall("r1", call: "c1")
    switch input {
    case "no-time":
      try #require(h.audio.handlers).input(Data(count: 4800))
    case "muted":
      h.conversation.setMuted(true)
      try h.input(milliseconds: 100)
      h.conversation.setMuted(false)
    default:
      break
    }
    h.answered("r1f")
    h.utterance("in2", startMs: 50_000)
    #expect(try await h.turnCall("r2", call: "c2").utteranceAfterMark == false)
    #expect(h.comparisons == [.utteranceCompared(startMs: 50_000, markMs: nil, after: false)], "compared while pending")
    #expect(h.comparisons.first?.traceLine == "voice-agent: utterance start 50000 ms vs mark pending: not-after")
    #expect(h.showMarks == [.showMark(ms: nil)])
  }

  @Test("the end of the conversation drops the mark: the next conversation counts from zero and has no mark")
  func endDropsMark() async throws {
    // Bug caught: a word in a new conversation, whose input axis starts again, passes as a yes to an old show.
    let h = Harness(turnProbe: true)
    await h.ready()
    h.utterance()
    try await h.markedShow("r1", call: "c1", after: 1000)
    h.conversation.end()
    let before = h.comparisons.count
    await h.ready()
    h.utterance("in1", startMs: 5000)
    #expect(try await h.turnCall("r1", call: "c3").utteranceAfterMark == false)
    #expect(h.comparisons.count == before)
    try await h.markedShow("r2", call: "c4", after: 300)
    #expect(h.showMarks.last == .showMark(ms: 300))
  }
}
