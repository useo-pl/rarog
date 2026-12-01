import Foundation
@testable import RarogActivity
import Testing

// The countdown of a voice conversation on its tile: the state carries the conversation's end, the tile counts down
// to it with the system timer and stops at zero, a dictation counts up in every phase, and a tile whose end passed
// without the app taking it off reads as stale.
@Suite("voice Live Activity countdown: a conversation counts down to its end, a dictation counts up")
struct VoiceActivityCountdownTests {
  typealias State = VoiceActivityAttributes.ContentState

  static let started = Date(timeIntervalSince1970: 1000)
  static let end = Date(timeIntervalSince1970: 1000 + 3570)

  /// Catches a conversation tile that keeps counting up although its state knows the end, and a countdown that
  /// would run past the end (the range ends at it, where the system timer stops).
  @Test("a conversation with an end counts down from its start to that end")
  func conversationCountsDown() {
    for phase: State.Phase in [.working, .listening, .answering, .reading, .prompt, .muted, .standby] {
      let state = State(
        kind: .conversation, phase: phase, scope: .allSessions, startedAt: Self.started, endsAt: Self.end)
      #expect(VoiceActivityPresentation(state).timer == .down(from: Self.started, to: Self.end), "\(phase)")
    }
  }

  /// Catches a countdown whose range starts after its end (a trap in SwiftUI) when the tile appeared after the
  /// conversation's end, which a late update can do.
  @Test("a tile that appeared after the end counts down over an empty range at the end")
  func lateTileStaysAtZero() {
    let state = State(
      kind: .conversation, phase: .listening, scope: .allSessions, startedAt: Self.end.addingTimeInterval(5),
      endsAt: Self.end)
    #expect(VoiceActivityPresentation(state).timer == .down(from: Self.end, to: Self.end))
  }

  /// Catches a dictation that starts counting down: it counts up as before, also while it is sent and after a failed
  /// send, where the timer stops at the state's stop; a conversation without an end counts up too.
  @Test("a dictation counts up in every phase, stopped where its state stops; a conversation without an end too")
  func dictationCountsUp() {
    let stop = Date(timeIntervalSince1970: 1042)
    for phase: State.Phase in [.dictating, .sending, .notSent, .unconfirmed] {
      let stopped: Date? = phase == .dictating ? nil : stop
      let state = State(
        kind: .dictation, phase: phase, scope: .session, project: "atlas", name: "demo", startedAt: Self.started,
        stoppedAt: stopped, endsAt: Self.end)
      #expect(VoiceActivityPresentation(state).timer == .up(from: Self.started, stop: stopped), "\(phase)")
    }
    let open = State(kind: .conversation, phase: .listening, scope: .allSessions, startedAt: Self.started)
    #expect(VoiceActivityPresentation(open).timer == .up(from: Self.started, stop: nil))
  }

  /// Catches a VoiceOver label that reads the countdown's figure as the time the recording runs: a conversation that
  /// counts down says that the figure is the time left, a dictation does not.
  @Test("VoiceOver hears that a conversation's figure is the time left")
  func spokenTimeLeft() {
    let conversation = VoiceActivityPresentation(
      State(kind: .conversation, phase: .listening, scope: .allSessions, startedAt: Self.started, endsAt: Self.end))
    #expect(conversation.spoken.hasSuffix(L("voiceActivity.timeLeft")), "\(conversation.spoken)")
    let dictation = VoiceActivityPresentation(
      State(kind: .dictation, phase: .dictating, scope: .allSessions, startedAt: Self.started))
    #expect(!dictation.spoken.contains(L("voiceActivity.timeLeft")), "\(dictation.spoken)")
  }

  /// Catches a tile left on the Lock Screen past the conversation's end (the app's process stopped before it took it
  /// off) that still offers End and looks live: stale, it is dimmed and has no button; before that it is not.
  @Test("a stale conversation tile is dimmed and has no End; a fresh one has End")
  func staleConversation() {
    let state = State(
      kind: .conversation, phase: .listening, scope: .allSessions, startedAt: Self.started, endsAt: Self.end)
    let stale = VoiceActivityPresentation(state, isStale: true)
    #expect(stale.dimmed && stale.controls == .none)
    let fresh = VoiceActivityPresentation(state)
    #expect(!fresh.dimmed && fresh.controls == .end)
    let dictation = VoiceActivityPresentation(
      State(kind: .dictation, phase: .dictating, scope: .allSessions, startedAt: Self.started), isStale: true)
    #expect(!dictation.dimmed && dictation.controls == .stopAndSend, "a dictation's stale flag changes nothing")
  }
}
