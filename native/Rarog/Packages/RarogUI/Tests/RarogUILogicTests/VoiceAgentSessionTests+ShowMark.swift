import Foundation
@testable import RarogUI
import Testing

// The show's mark through the session (`VoiceAgentSession`): the session wraps each tool of its host for the login
// check, and the wrapped tool keeps `RealtimeToolSpec.marksShow`, so a host tool that shows a prompt places the mark
// that the yes to it must begin after (`RealtimePromptConsent`). Fakes: `FakeVoiceAgentBackend`,
// `VoiceAgentFakeDevice`. Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// A host with two probe tools: `mark_probe` places the show's mark and answers at once, `turn_probe` records the
/// moment of its call.
@MainActor
private final class ShowMarkHost: VoiceAgentHost {
  private(set) var turns: [RealtimeToolTurn] = []

  func content() -> RealtimeConversation.Content {
    var mark = RealtimeToolSpec(
      name: "mark_probe", schema: ["type": "function", "name": "mark_probe"], tally: nil,
      action: { _ in .answer("shown") })
    mark.marksShow = true
    let turn = RealtimeToolSpec(
      name: "turn_probe", schema: ["type": "function", "name": "turn_probe"], tally: nil,
      action: { [unowned self] _ in
        .workAtTurn(checking: false) { turn in
          self.turns.append(turn)
          return "probe"
        }
      })
    return RealtimeConversation.Content(
      budget: 1000, instructions: { _ in "Probe." }, update: { nil }, tools: [mark, turn])
  }

  func startRefusal() -> VoiceAgentWatch.Reason? { nil }
  func endReason() -> VoiceAgentWatch.Reason? { nil }
}

extension VoiceAgentSessionTests {
  // Catches a session that rebuilds its host's tools without `marksShow`: no mark stands, so no yes to a prompt the
  // host showed ever counts as begun after it.
  @Test("a host tool with marksShow places the show's mark through the session: a yes begun after it counts")
  func hostToolMarksShow() async throws {
    let backend = FakeVoiceAgentBackend()
    let device = VoiceAgentFakeDevice()
    let host = ShowMarkHost()
    let session = VoiceAgentSession(host: host, backend: backend, dependencies: { device.dependencies($0) })
    session.start()
    await device.ready(session)
    device.utterance("in1", startMs: 100)
    device.socket.reply(RealtimeSample.created("r1"))
    device.socket.reply(RealtimeSample.call("r1", id: "c1", name: "mark_probe"))
    device.socket.reply(RealtimeSample.done("r1"))
    #expect(await eventually { device.outputs.count == 1 })
    #expect(backend.traces.contains("voice-agent: show mark pending"), "\(backend.traces)")
    // Audio captured after the call places the mark behind it: 200 ms on the input axis.
    device.scheduler.advance(0.2)
    try device.input(milliseconds: 200)
    #expect(backend.traces.contains("voice-agent: show mark 200 ms"), "\(backend.traces)")
    device.socket.reply(RealtimeSample.created("r1f"))
    device.socket.reply(RealtimeSample.done("r1f"))
    device.utterance("in2", startMs: 300)
    device.socket.reply(RealtimeSample.created("r2"))
    device.socket.reply(RealtimeSample.call("r2", id: "c2", name: "turn_probe"))
    device.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { host.turns.count == 1 })
    #expect(host.turns.first?.utteranceAfterMark == true)
  }
}
