import Foundation
@testable import RarogUI
import Testing

// The app's own sentence (`RealtimeConversation+AppSpeech.swift`): Soniox reads it at the thread boundary with no
// response of the model, it is refused off the boundary, speech over it cuts it as an answer, it moves neither the
// response count nor the OpenAI usage, and without a speech key it is dropped while the conversation goes on. Fakes and
// samples: `RealtimeConversationTests.swift`. Owner: voice agent.

private let sentence = "Session atlas finished."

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
  /// Frames sent to OpenAI, without microphone audio.
  fileprivate var openAIFrames: [[String: Any]] {
    socket.sent.filter { $0["type"] as? String != "input_audio_buffer.append" }
  }

  /// Stream ids Soniox was asked to start on the current speech socket, in order.
  fileprivate var speechStreamIds: [String] { SpeechSample.streams(speechSocket) }

  /// Soniox returns `pcm` for `stream`, ends it, and the playback drains with all of it played.
  fileprivate func playStream(_ stream: String, pcm: Data = Data(count: 48_000)) throws {
    speechSocket.reply(SpeechSample.audio(stream, pcm))
    speechSocket.reply(SpeechSample.terminated(stream))
    audio.playedSamples = audio.queuedSamples
    try #require(audio.handlers).drained()
  }
}

extension RealtimeConversationTests {
  @Test("a sentence at the thread boundary goes to Soniox with no response.create, plays, and the boundary comes back")
  func appSentenceAtBoundary() async throws {
    let h = RealtimeHarness()
    await h.ready()
    let before = h.openAIFrames.count
    #expect(h.conversation.sayByApp(sentence))
    let stream = try #require(h.speechStreamIds.first)
    #expect(h.speechText(stream) == sentence)
    #expect(h.speechEnded(stream), "the whole text goes at once, with its end")
    #expect(!h.conversation.atThreadBoundary, "the sentence holds the boundary")
    h.speechSocket.reply(SpeechSample.audio(stream, Data(count: 48_000)))
    #expect(h.conversation.phase == .speaking)
    #expect(h.audio.queuedSamples == 24_000)
    h.speechSocket.reply(SpeechSample.terminated(stream))
    h.audio.playedSamples = h.audio.queuedSamples
    try #require(h.audio.handlers).drained()
    #expect(h.conversation.phase == .listening)
    #expect(h.conversation.atThreadBoundary)
    #expect(h.openAIFrames.count == before, "nothing goes to OpenAI: no item, no response.create")
    #expect(h.answers.isEmpty, "the sentence is no answer: no playedWhole")
    #expect(h.conversation.sayByApp("Session costs has a question."), "the next sentence goes too")
    #expect(h.speechStreamIds.count == 2)
  }

  @Test("a sentence off the thread boundary is refused and nothing plays")
  func appSentenceOffBoundary() async throws {
    let h = RealtimeHarness()
    #expect(!h.conversation.sayByApp(sentence), "no conversation yet")
    await h.ready()
    #expect(!h.conversation.sayByApp(""), "an empty sentence")
    h.utterance()
    #expect(!h.conversation.sayByApp(sentence), "an answer is ordered")
    h.socket.reply(RealtimeSample.created("r1"))
    h.say("r1", item: "m1", pcm: Data(count: 48_000))
    #expect(!h.conversation.sayByApp(sentence), "the answer plays")
    #expect(h.speechStreamIds.count == 1, "only the answer's stream")
    #expect(h.audio.queuedSamples == 24_000, "only the answer's audio")
    #expect(h.socket.sent("response.create").count == 1)
  }

  @Test("speech over the sentence cuts it as an answer: Soniox cancel, playback cleared, no fix, the utterance answered")
  func appSentenceCutBySpeech() async throws {
    let h = RealtimeHarness()
    await h.ready()
    #expect(h.conversation.sayByApp(sentence))
    let stream = try #require(h.speechStreamIds.first)
    h.speechSocket.reply(SpeechSample.audio(stream, Data(count: 96_000)))
    h.audio.playedSamples = 12_000
    h.socket.reply(RealtimeSample.speechStarted)
    #expect(h.conversation.bargeInWindow != nil, "speech over the sentence waits for the verdict, as over an answer")
    h.scheduler.advance(RealtimeBargeIn.window)
    #expect(h.audio.clears == 1)
    #expect(h.diagnostics.contains(.speechCancel))
    #expect(h.answers == [.cut])
    h.speechSocket.reply(SpeechSample.audio(stream, Data(count: 9600)))
    #expect(h.audio.queued.isEmpty, "late audio of the cut sentence is dropped")
    h.socket.reply(RealtimeSample.speechStopped)
    h.socket.reply(RealtimeSample.committed())
    h.scheduler.advance(RealtimeTurnGrace.seconds)
    #expect(h.socket.sent("response.create").count == 1, "the utterance's answer is not held for fixes")
    #expect(h.socket.sent("conversation.item.delete").isEmpty, "OpenAI never had the sentence")
    h.socket.reply(RealtimeSample.created("r1"))
    h.speechSocket.reply(SpeechSample.terminated(stream))
    h.say("r1", item: "m1", pcm: Data(count: 4800))
    h.socket.reply(RealtimeSample.done("r1"))
    try h.playOut("m1")
    #expect(h.answers == [.cut, .playedWhole])
    #expect(h.conversation.atThreadBoundary)
  }

  @Test("an engine restart during the sentence: playback cut, the boundary comes back")
  func appSentenceLostPlayback() async throws {
    let h = RealtimeHarness()
    await h.ready()
    #expect(h.conversation.sayByApp(sentence))
    let stream = try #require(h.speechStreamIds.first)
    h.speechSocket.reply(SpeechSample.audio(stream, Data(count: 96_000)))
    h.audio.playedSamples = 12_000
    try #require(h.audio.handlers).restarted("engine configuration change", true)
    #expect(h.conversation.atThreadBoundary)
    #expect(h.conversation.phase == .listening)
    #expect(h.socket.sent("conversation.item.delete").isEmpty)
  }

  @Test("the sentence changes neither the response count nor the OpenAI cost; its Soniox speech counts")
  func appSentenceUsage() async throws {
    let h = RealtimeHarness()
    await h.ready()
    #expect(h.conversation.sayByApp(sentence))
    let stream = try #require(h.speechStreamIds.first)
    try h.playStream(stream)
    h.conversation.end(.closed)
    let line = try #require(h.diagnostics.map(\.traceLine).last)
    #expect(line.contains(": 0 responses (0 without usage), speech 0, mic peak 0.00, ask 0, send 0, $0.0000, "))
    #expect(line.contains("tts chars \(sentence.count) audio 1000 ms"))
    #expect(!h.diagnostics.map(\.traceLine).contains { $0.hasPrefix("voice-agent: response ") })
  }

  @Test("no speech key for the sentence: it is dropped, the conversation goes on, the next answer asks for a key")
  func appSentenceWithoutKey() async throws {
    let speech = SpeechFakeKeys([
      .success(SpeechFakeKeys.config(expiresIn: 60)),
      .failure(.unavailable),
      .success(SpeechFakeKeys.config("snx_temp_conversation_b", expiresIn: 600)),
    ])
    let h = RealtimeHarness(speech: speech)
    await h.ready()
    h.scheduler.advance(40)
    #expect(h.conversation.sayByApp(sentence))
    #expect(await eventually { speech.calls == 2 && h.conversation.atThreadBoundary })
    #expect(h.conversation.phase == .listening, "the conversation goes on")
    #expect(h.speechSockets.count == 1)
    #expect(h.speechStreamIds.isEmpty, "nothing plays")
    #expect(h.audio.queued.isEmpty)
    h.utterance()
    h.socket.reply(RealtimeSample.created("r1"))
    h.say("r1", item: "m1", pcm: Data(count: 4800))
    #expect(await eventually { h.speechSockets.count == 2 })
    #expect(speech.calls == 3)
    h.speechSocket.open()
    let stream = try #require(h.speechStreamIds.first)
    #expect(h.speechText(stream) == "Answer.")
    #expect(h.conversation.phase != .ended(.speechUnavailable))
  }
}
