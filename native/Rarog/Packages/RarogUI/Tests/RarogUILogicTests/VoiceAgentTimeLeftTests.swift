import Foundation
@testable import RarogUI
import Testing

// The time left of a voice conversation in the app (`VoiceAgentTimeLeft`): it shows only in the last
// `VoiceAgentSession.endWarning` seconds, appears at the microphone's one report at that threshold although nothing
// else changed, and goes with the conversation's end. Fakes: a recording place of the test's own on a microphone
// center of the test's own, and a clock the test moves. Owner: voice agent.

/// A place that records with the use the test sets; it reports a change to the center that claimed it.
@MainActor
private final class Place: DictationHost {
  var microphoneUse: MicrophoneUse?
  private weak var center: DictationCenter?

  init(_ kind: MicrophoneUse.Kind, endsAt: Date?) {
    microphoneUse = MicrophoneUse(
      kind: kind, audio: true, openAI: kind == .conversation, soniox: false,
      phase: kind == .conversation ? .listening : .dictating, subject: .allSessions, endsAt: endsAt)
  }

  func handOff() {}
  func claimed(by center: DictationCenter) { self.center = center }
  func report() { center?.changed(self) }
}

/// The model's clock; the test moves it.
@MainActor
private final class Clock {
  var now = Date(timeIntervalSince1970: 10_000)
}

@MainActor
@Suite("time left of a voice conversation in the app: the last 300 s, from the threshold's report to the end")
struct VoiceAgentTimeLeftTests {
  /// Catches a time that shows too early (the whole hour) or too late (after the threshold), and a time that stays
  /// after the end.
  @Test("the time shows from 300 s before the end until the end, not at 301 s")
  func window() {
    let end = Date(timeIntervalSince1970: 10_000)
    #expect(!VoiceAgentTimeLeft.shows(endsAt: end, now: end.addingTimeInterval(-301)))
    #expect(VoiceAgentTimeLeft.shows(endsAt: end, now: end.addingTimeInterval(-300)))
    #expect(VoiceAgentTimeLeft.shows(endsAt: end, now: end.addingTimeInterval(-1)))
    #expect(!VoiceAgentTimeLeft.shows(endsAt: end, now: end))
    #expect(!VoiceAgentTimeLeft.shows(endsAt: nil, now: end))
  }

  /// Catches a time that needs another change (a phase, a level) to appear: the conversation stays silent from 301 s
  /// to 300 s before its end, and the microphone's one report at the threshold shows the time; the end takes it away.
  @Test("from 301 s to 300 s in silence the threshold's report shows the time; the end removes it")
  func thresholdInSilence() {
    let clock = Clock()
    let center = DictationCenter()
    let model = VoiceAgentTimeLeft(center: center, now: { clock.now })
    let end = clock.now.addingTimeInterval(301)
    let place = Place(.conversation, endsAt: end)
    center.claim(place)
    #expect(model.endsAt == nil)
    clock.now += 1
    #expect(model.endsAt == nil, "nothing changed yet: no report, no time")
    place.report()
    #expect(model.endsAt == end)
    clock.now += 10
    place.microphoneUse?.phase = .answering
    place.report()
    #expect(model.endsAt == end, "a new phase keeps the time")
    place.microphoneUse = nil
    place.report()
    #expect(model.endsAt == nil)
  }

  /// Catches a report that comes a moment early on the wall clock: the conversation's threshold runs on its own
  /// monotonic clock, so its report can reach the model a fraction of a second before the date says 300 s, and the
  /// time must still show then, since no other report may follow before the end.
  @Test("the threshold's report a fraction of a second early on the wall clock still shows the time")
  func earlyReport() {
    let clock = Clock()
    let center = DictationCenter()
    let model = VoiceAgentTimeLeft(center: center, now: { clock.now })
    let end = clock.now.addingTimeInterval(300.4)
    let place = Place(.conversation, endsAt: end)
    center.claim(place)
    #expect(model.endsAt == end)
  }

  /// Catches a time shown for a dictation or a conversation without a deadline, and a time that stays when a
  /// dictation takes the microphone from the conversation.
  @Test("a dictation, a conversation without an end and a dictation that takes over show no time")
  func onlyConversations() {
    let clock = Clock()
    let center = DictationCenter()
    let model = VoiceAgentTimeLeft(center: center, now: { clock.now })
    let end = clock.now.addingTimeInterval(100)
    center.claim(Place(.dictation, endsAt: end))
    #expect(model.endsAt == nil)
    center.claim(Place(.conversation, endsAt: nil))
    #expect(model.endsAt == nil)
    let conversation = Place(.conversation, endsAt: end)
    center.claim(conversation)
    #expect(model.endsAt == end)
    let dictation = Place(.dictation, endsAt: nil)
    center.claim(dictation)
    #expect(model.endsAt == nil)
    _ = conversation
  }
}
