import Foundation
@testable import RarogUI
import Testing

// The app's sentence that leads an answer (`RealtimeConversation+AppSpeech.swift`, `sayBeforeAnswer`): a tool call
// arms it, and Soniox reads it before the first text of the next answer that speaks after the call's result, as part
// of that answer. Speech over it cuts the answer and it comes back in the next answer until it played out whole; then
// the show's mark moves to the moment its audio stopped, so a yes counts only after it. The answer plays out whole only
// with the sentence and the model's text, and nothing of the sentence reaches OpenAI. Fakes and samples:
// `RealtimeConversationTests.swift`. Owner: voice agent.

private let lead = "Prompt for session Alpha in project atlas."

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// The tool `lead_probe`: its call places the show's mark and its work arms the sentence after its own response, the
/// way the host's `show_prompt` does, and records whether the conversation took it. `holds` is what the conversation
/// asks before it speaks.
@MainActor
private final class LeadProbe {
  weak var harness: RealtimeHarness?
  var holds = true
  private(set) var armed: [Bool] = []

  var spec: RealtimeToolSpec {
    var spec = RealtimeToolSpec(
      name: "lead_probe", schema: ["type": "function", "name": "lead_probe"], tally: nil,
      action: { [unowned self] _ in
        .workAtTurn(checking: false) { turn in
          let taken = self.harness?.conversation.sayBeforeAnswer(lead, after: turn.response) { [unowned self] in
            self.holds
          }
          self.armed.append(taken ?? false)
          return "shown"
        }
      })
    spec.marksShow = true
    return spec
  }
}

@MainActor
extension RealtimeHarness {
  /// Stream ids Soniox was asked to start on the current speech socket, in order.
  fileprivate var leadStreams: [String] { SpeechSample.streams(speechSocket) }

  /// Every frame sent to OpenAI, as text, without microphone audio.
  fileprivate var openAITexts: [String] {
    socket.texts.filter { !$0.contains("input_audio_buffer.append") }
  }

  /// The item ids of the `conversation.item.delete` events sent to OpenAI.
  fileprivate var deletes: [String] {
    socket.sent("conversation.item.delete").compactMap { $0["item_id"] as? String }
  }

  /// The assistant items the conversation created at OpenAI (the fixes to the heard text).
  fileprivate var assistantCreates: Int {
    socket.sent("conversation.item.create").filter { ($0["item"] as? [String: Any])?["role"] as? String == "assistant" }
      .count
  }
}

/// A conversation with the probe, listening.
@MainActor
private func leadHarness(_ probe: LeadProbe) async -> RealtimeHarness {
  let h = RealtimeHarness(tools: [probe.spec])
  probe.harness = h
  await h.ready()
  return h
}

/// The user asks, `response` calls the probe and is over; returns once the result went out with the answer's order.
@MainActor
private func armed(_ h: RealtimeHarness, _ probe: LeadProbe, response: String = "r1") async {
  let orders = h.socket.sent("response.create").count
  h.utterance("in-\(response)")
  h.socket.reply(RealtimeSample.created(response))
  h.socket.reply(RealtimeSample.call(response, id: "c-\(response)", name: "lead_probe"))
  h.socket.reply(RealtimeSample.done(response))
  #expect(await eventually { h.socket.sent("response.create").count == orders + 2 })
}

/// Soniox speaks `stream` with `pcm`, ends it, and the playback drains with all of it played.
@MainActor
private func playStream(_ h: RealtimeHarness, _ stream: String, pcm: Data = Data(count: 9600)) throws {
  h.speechSocket.reply(SpeechSample.audio(stream, pcm))
  h.speechSocket.reply(SpeechSample.terminated(stream))
  h.audio.playedSamples = h.audio.queuedSamples
  try #require(h.audio.handlers).drained()
}

/// `response` is created and speaks the first text of its item `item` ("Answer.").
@MainActor
private func speaks(_ h: RealtimeHarness, _ response: String, item: String) {
  h.socket.reply(RealtimeSample.created(response))
  h.socket.reply(RealtimeSample.textDelta(response, item: item))
}

/// The user's kept utterance `item`, whose `speech_started` carries `startMs`: over an answer that plays it outlasts
/// the noise window, so it cuts; the turn grace passes, so its answer is ordered.
@MainActor
private func spoken(_ h: RealtimeHarness, _ item: String, startMs: Int) {
  h.socket.reply(
    SpeechSample.encoded(["type": "input_audio_buffer.speech_started", "item_id": item, "audio_start_ms": startMs]))
  if h.conversation.bargeInWindow != nil { h.scheduler.advance(RealtimeBargeIn.window) }
  h.socket.reply(SpeechSample.encoded(["type": "input_audio_buffer.speech_stopped", "item_id": item]))
  h.socket.reply(RealtimeSample.committed(item))
  h.scheduler.advance(RealtimeTurnGrace.seconds)
}

/// The input position of the last placed show's mark, in ms.
@MainActor
private func placedMark(_ h: RealtimeHarness) -> Int? {
  for case let .showMark(ms?) in h.showMarks.reversed() { return ms }
  return nil
}

extension RealtimeConversationTests {
  // Catches a sentence that plays after the model's words, in a stream of its own outside the answer, or that goes to
  // OpenAI as text the model would read back.
  @Test("the sentence leads the answer after the call's result: Soniox reads it first, then the model's text")
  func leadBeforeTheModelText() async throws {
    let probe = LeadProbe()
    let h = await leadHarness(probe)
    await armed(h, probe)
    #expect(probe.armed == [true])
    #expect(h.leadStreams.isEmpty, "nothing plays before the answer's text")
    speaks(h, "r2", item: "m2")
    let first = try #require(h.leadStreams.first)
    #expect(h.speechText(first) == lead && h.speechEnded(first))
    #expect(h.leadStreams.count == 1, "one stream at a time: the model's text waits for the sentence")
    h.speechSocket.reply(SpeechSample.audio(first, Data(count: 9600)))
    #expect(h.conversation.phase == .speaking)
    h.speechSocket.reply(SpeechSample.terminated(first))
    let second = try #require(h.leadStreams.last)
    #expect(second != first && h.speechText(second) == "Answer.")
    #expect(!h.openAITexts.contains { $0.contains(lead) }, "nothing of the sentence goes to OpenAI")
  }

  // Catches an answer counted as heard when only the app's sentence played, or one that never counts.
  @Test("the answer plays out whole only once the sentence and the model's text both played")
  func leadCountsForPlayedWhole() async throws {
    let probe = LeadProbe()
    let h = await leadHarness(probe)
    await armed(h, probe)
    let before = h.answers
    speaks(h, "r2", item: "m2")
    h.socket.reply(RealtimeSample.done("r2"))
    let first = try #require(h.leadStreams.first)
    #expect(h.speechText(first) == lead)
    try playStream(h, first)
    #expect(h.answers == before, "the sentence alone is not the answer")
    #expect(!h.conversation.atThreadBoundary, "the model's text still waits")
    #expect(h.leadStreams.count == 2)
    try playStream(h, try #require(h.leadStreams.last))
    #expect(h.answers == before + [.playedWhole])
    #expect(h.conversation.atThreadBoundary)
  }

  // Catches speech over the sentence that lets the answer go on, or a fix that sends the sentence to OpenAI.
  @Test("speech over the sentence cuts the answer: the model's text never plays and only its item is deleted")
  func leadCutBySpeech() async throws {
    let probe = LeadProbe()
    let h = await leadHarness(probe)
    await armed(h, probe)
    speaks(h, "r2", item: "m2")
    let first = try #require(h.leadStreams.first)
    #expect(h.speechText(first) == lead)
    h.speechSocket.reply(SpeechSample.audio(first, Data(count: 96_000)))
    h.audio.playedSamples = 12_000
    h.socket.reply(RealtimeSample.speechStarted)
    #expect(h.conversation.bargeInWindow != nil, "speech over the sentence waits for the verdict, as over the answer")
    h.scheduler.advance(RealtimeBargeIn.window)
    #expect(h.answers.last == .cut)
    #expect(h.socket.sent("response.cancel").count == 1, "the answer's response is cancelled")
    h.socket.reply(RealtimeSample.done("r2"))
    #expect(h.deletes == ["m2"], "the model's item goes with nothing heard; OpenAI never had the sentence")
    #expect(h.assistantCreates == 0)
    h.speechSocket.reply(SpeechSample.terminated(first))
    #expect(h.leadStreams.count == 1, "the model's text never goes to Soniox")
    #expect(!h.openAITexts.contains { $0.contains(lead) })
  }

  // Catches a fix of a stream-only error that writes the sentence into the conversation as the assistant's words.
  @Test("a stream-only error on the sentence: the answer is not heard whole and nothing of the sentence goes to OpenAI")
  func leadStreamOnlyError() async throws {
    let probe = LeadProbe()
    let h = await leadHarness(probe)
    await armed(h, probe)
    let before = h.answers
    speaks(h, "r2", item: "m2")
    h.socket.reply(RealtimeSample.done("r2"))
    let first = try #require(h.leadStreams.first)
    #expect(h.speechText(first) == lead)
    h.speechSocket.reply(SpeechSample.audio(first, Data(count: 9600)))
    h.speechSocket.reply(SpeechSample.error(first, code: 408, type: "request_timeout"))
    h.speechSocket.reply(SpeechSample.terminated(first))
    h.audio.playedSamples = h.audio.queuedSamples
    try #require(h.audio.handlers).drained()
    let second = try #require(h.leadStreams.last)
    #expect(second != first, "the model's text still plays")
    try playStream(h, second)
    #expect(h.deletes.isEmpty && h.assistantCreates == 0, "no fix for the sentence")
    #expect(h.answers == before, "an answer with a cut stream does not count as heard whole")
    #expect(!h.openAITexts.contains { $0.contains(lead) })
    // What Soniox could not say does not hold a send back for ever, and the sentence does not come back.
    #expect(!h.conversation.toolTurn("r3").leadUnheard)
    h.utterance("in-r3")
    speaks(h, "r3", item: "m3")
    #expect(h.speechText(try #require(h.leadStreams.last)) == "Answer.")
  }

  // Catches a sentence lost when the model calls another tool first or the user speaks before the answer, and one that
  // leads a later answer once what it is for no longer holds.
  @Test("an answer with no text keeps the sentence for the next, an utterance's answer too; a no from holds drops it")
  func leadWaitsForTheFirstText() async throws {
    let probe = LeadProbe()
    let h = await leadHarness(probe)
    await armed(h, probe)
    // The answer after the result calls another tool with no text; its result orders the next answer.
    h.socket.reply(RealtimeSample.created("r2"))
    h.socket.reply(RealtimeSample.call("r2", id: "c-r2", name: "ask_session", arguments: #"{"question":"q"}"#))
    h.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { h.socket.sent("response.create").count == 3 })
    speaks(h, "r3", item: "m3")
    let first = try #require(h.leadStreams.first)
    #expect(h.speechText(first) == lead, "the first answer that speaks gets the sentence")
    h.socket.reply(RealtimeSample.done("r3"))
    try playStream(h, first)
    try playStream(h, try #require(h.leadStreams.last))
    #expect(h.conversation.atThreadBoundary)

    // Armed again, and the user speaks before the answer: the utterance's answer opens with the sentence.
    await armed(h, probe, response: "r4")
    h.socket.reply(RealtimeSample.created("r4f"))
    h.utterance("in-r5")
    h.socket.reply(RealtimeSample.done("r4f"))
    speaks(h, "r5", item: "m5")
    let again = try #require(h.leadStreams.last)
    #expect(h.speechText(again) == lead)
    h.socket.reply(RealtimeSample.done("r5"))
    try playStream(h, again)
    try playStream(h, try #require(h.leadStreams.last))
    #expect(h.conversation.atThreadBoundary)

    // Armed again, and what it is for no longer holds when the answer speaks: nothing waits for it.
    await armed(h, probe, response: "r6")
    #expect(h.conversation.toolTurn("r6").leadUnheard)
    probe.holds = false
    #expect(!h.conversation.toolTurn("r6").leadUnheard)
    speaks(h, "r7", item: "m7")
    #expect(h.speechText(try #require(h.leadStreams.last)) == "Answer.")
    #expect(h.leadStreams.filter { h.speechText($0) == lead }.count == 2)
  }

  // Catches a sentence that the user's word cut and that never comes back, so the user never hears it whole, and one
  // that keeps coming back after it played out whole.
  @Test("speech over the sentence: the next answer that speaks opens with it again, until it played out whole")
  func leadComesBackAfterCut() async throws {
    let probe = LeadProbe()
    let h = await leadHarness(probe)
    await armed(h, probe)
    #expect(h.conversation.toolTurn("r1").leadUnheard, "armed, not heard yet")
    speaks(h, "r2", item: "m2")
    let first = try #require(h.leadStreams.first)
    h.speechSocket.reply(SpeechSample.audio(first, Data(count: 96_000)))
    h.audio.playedSamples = 12_000
    h.utterance("in-r3")
    #expect(h.answers.last == .cut)
    h.socket.reply(RealtimeSample.done("r2"))
    h.speechSocket.reply(SpeechSample.terminated(first))
    #expect(h.conversation.toolTurn("r2").leadUnheard, "cut before its end, it still waits")
    speaks(h, "r3", item: "m3")
    let again = try #require(h.leadStreams.last)
    #expect(again != first && h.speechText(again) == lead, "the utterance's answer opens with it")
    h.socket.reply(RealtimeSample.done("r3"))
    try playStream(h, again)
    #expect(!h.conversation.toolTurn("r3").leadUnheard, "played out whole")
    let answer = try #require(h.leadStreams.last)
    #expect(h.speechText(answer) == "Answer.")
    try playStream(h, answer)
    #expect(h.conversation.atThreadBoundary)
    h.utterance("in-r4")
    speaks(h, "r4", item: "m4")
    #expect(h.speechText(try #require(h.leadStreams.last)) == "Answer.", "heard whole, it does not come back")
    #expect(h.leadStreams.filter { h.speechText($0) == lead }.count == 2)
  }

  // Catches a yes that began while the sentence still played and counts because the sentence ended before the app
  // heard the yes.
  @Test("the sentence played out whole moves the show's mark to the moment its audio stopped")
  func leadMovesTheMark() async throws {
    let probe = LeadProbe()
    let h = await leadHarness(probe)
    await armed(h, probe)
    try h.input(milliseconds: 100)
    let shown = try #require(placedMark(h))
    speaks(h, "r2", item: "m2")
    let first = try #require(h.leadStreams.first)
    // The sentence is 200 ms of audio; the model's text plays after it.
    h.speechSocket.reply(SpeechSample.audio(first, Data(count: 9600)))
    h.speechSocket.reply(SpeechSample.terminated(first))
    let second = try #require(h.leadStreams.last)
    h.speechSocket.reply(SpeechSample.audio(second, Data(count: 96_000)))
    try h.input(milliseconds: 100)
    #expect(h.conversation.toolTurn("r2").leadUnheard, "synthesized, not played yet")
    #expect(placedMark(h) == shown)
    // 100 ms past the sentence's end; the next microphone buffer was captured after it and places the mark.
    h.audio.playedSamples = 7200
    try h.input(milliseconds: 100)
    #expect(!h.conversation.toolTurn("r2").leadUnheard)
    let moved = try #require(placedMark(h))
    #expect(moved > shown)
    spoken(h, "in-a", startMs: moved - 50)
    #expect(h.answers.last == .cut, "the yes cut the model's text")
    #expect(!h.conversation.toolTurn("r3").utteranceAfterMark, "it began before the mark")
    spoken(h, "in-b", startMs: moved + 500)
    #expect(h.conversation.toolTurn("r4").utteranceAfterMark)
  }

  // Catches a sentence taken while nothing can speak it, which would wait for an answer of a later run.
  @Test("refused with nothing armed: before the start, for an empty text and for a response not created")
  func leadRefused() async throws {
    let probe = LeadProbe()
    let h = RealtimeHarness(tools: [probe.spec])
    probe.harness = h
    #expect(!h.conversation.sayBeforeAnswer(lead, after: "r1") { true }, "no Soniox client yet")
    await h.ready()
    h.utterance()
    h.socket.reply(RealtimeSample.created("r0"))
    #expect(!h.conversation.sayBeforeAnswer("", after: "r0") { true })
    #expect(!h.conversation.sayBeforeAnswer(lead, after: "r9") { true })
    #expect(!h.conversation.toolTurn("r0").leadUnheard, "a refused sentence holds no send back")
    h.socket.reply(RealtimeSample.done("r0"))
    h.utterance()
    speaks(h, "r1", item: "m1")
    #expect(h.speechText(try #require(h.leadStreams.first)) == "Answer.")
    #expect(h.leadStreams.count == 1)
  }
}
