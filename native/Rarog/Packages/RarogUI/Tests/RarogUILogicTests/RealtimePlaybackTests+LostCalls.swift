import Foundation
@testable import RarogUI
import Testing

// A lost playback (the engine restarted) during an answer that called a tool (`RealtimeConversation+Playback.swift`):
// the interrupted response's results never go out, so its calls must leave the conversation's waiting state, or the
// thread boundary never holds again and every order and sentence of the app is refused for the rest of the
// conversation. Fakes and samples: `RealtimeConversationTests.swift`. Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

extension RealtimePlaybackTests {
  @Test("a lost playback while the answer's tool work runs: the boundary comes back after its response.done")
  func lostPlaybackWithWorkInFlight() async throws {
    let h = RealtimeHarness()
    var release: CheckedContinuation<Void, Never>?
    h.askReply = {
      await withCheckedContinuation { release = $0 }
      return #"{"answer":"late"}"#
    }
    await h.ready()
    h.utterance()
    h.socket.reply(RealtimeSample.created("r1"))
    h.say("r1", item: "m1", pcm: Data(count: 48_000))
    h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "ask_session", arguments: #"{"question":"q"}"#))
    #expect(await eventually { release != nil })
    h.audio.playedSamples = 12_000
    try #require(h.audio.handlers).restarted("engine configuration change", true)
    h.socket.reply(RealtimeSample.done("r1"))
    release?.resume()
    #expect(await eventually { h.conversation.atThreadBoundary })
    #expect(h.conversation.phase == .listening)
    let outputs = h.socket.sent("conversation.item.create").compactMap { $0["item"] as? [String: Any] }
      .filter { $0["type"] as? String == "function_call_output" }
    #expect(outputs.isEmpty, "the interrupted response's result does not go out")
  }

  @Test("a lost playback after the tool's result came, before its response.done: the boundary comes back")
  func lostPlaybackWithResultWaiting() async throws {
    let h = RealtimeHarness()
    h.askReply = { #"{"answer":"early"}"# }
    await h.ready()
    h.utterance()
    h.socket.reply(RealtimeSample.created("r1"))
    h.say("r1", item: "m1", pcm: Data(count: 48_000))
    h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "ask_session", arguments: #"{"question":"q"}"#))
    #expect(await eventually { h.conversation.asking.isEmpty && !h.conversation.results.isEmpty })
    h.audio.playedSamples = 12_000
    try #require(h.audio.handlers).restarted("engine configuration change", true)
    h.socket.reply(RealtimeSample.done("r1"))
    #expect(h.conversation.atThreadBoundary)
    #expect(h.socket.sent("response.create").count == 1, "only the utterance's answer was ordered")
  }
}
