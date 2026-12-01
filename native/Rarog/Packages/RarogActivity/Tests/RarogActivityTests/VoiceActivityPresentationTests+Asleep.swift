import Foundation
@testable import RarogActivity
import Testing

// The asleep voice conversation on its ended tile: its own phase with Resume, the resume value in the button's
// address and nowhere in a printed form, no timer, not dimmed, and a state stored before the phase still decodes.
@Suite("voice Live Activity asleep tile: its phase, Resume with the value's address, no timer")
struct VoiceActivityAsleepTests {
  typealias State = VoiceActivityAttributes.ContentState

  static let started = Date(timeIntervalSince1970: 1000)
  static let key = VoiceActivityResumeKey(text: "0b7e4d2a-5c1f-4e8a-9d3b-6f2a1c0e9b47")!

  static func asleep(resume: VoiceActivityResumeKey? = key, endsAt: Date? = nil) -> State {
    State(
      kind: .conversation, phase: .asleep, scope: .allSessions, startedAt: started, endsAt: endsAt, resume: resume)
  }

  /// Catches an asleep tile that reads as one of the running phases, a Resume missing from it, and a countdown or
  /// dimming carried over from the running conversation: the tile says "Conversation asleep" with Resume, counts
  /// nothing, and stays undimmed also when the system marks it stale or the state still carries an end.
  @Test("the asleep phase says Conversation asleep, offers Resume, has no timer and is never dimmed")
  func asleepTile() {
    for state in [Self.asleep(), Self.asleep(endsAt: Self.started + 3570)] {
      for stale in [false, true] {
        let tile = VoiceActivityPresentation(state, isStale: stale)
        #expect(tile.phaseWord == L("voiceActivity.phase.asleep"))
        #expect(tile.controls == .resume)
        #expect(tile.resumeWord == L("voiceActivity.resume"))
        #expect(tile.timer == nil)
        #expect(!tile.dimmed)
        #expect(tile.lead == tile.kindWord, "no separator before a timer that is not there")
        #expect(tile.tint == LiveActivityPalette.quietPair.dark)
        #expect(
          tile.spoken
            == LiveActivityPresentation.list(
              [tile.kindWord, tile.phaseWord, L("voiceActivity.subject.allSessions")], .comma))
      }
    }
  }

  /// Catches a Resume whose address the app does not read, or one without the tile's value: the button opens
  /// `rarog://resume/<value>`. An asleep state without a value has no button, and no other phase gets an address.
  @Test("Resume opens rarog://resume/<value>; without a value no button and no address")
  func resumeLink() {
    #expect(VoiceActivityPresentation(Self.asleep()).resumeLink?.absoluteString == "rarog://resume/\(Self.key.text)")
    let bare = VoiceActivityPresentation(Self.asleep(resume: nil))
    #expect(bare.controls == .none)
    #expect(bare.resumeLink == nil)
    for phase in State.Phase.allCases where phase != .asleep {
      let state = State(
        kind: .conversation, phase: phase, scope: .allSessions, startedAt: Self.started, resume: Self.key)
      #expect(VoiceActivityPresentation(state).resumeLink == nil, "\(phase)")
    }
  }

  /// Catches the bearer value in a printed form (a log line or a test failure of the state or its presentation would
  /// carry the right to resume): the key, the state and the presentation print and dump without its text.
  @Test("the resume value prints and dumps without its text")
  func redacted() {
    let state = Self.asleep()
    var dumped = ""
    dump(state, to: &dumped)
    for printed in [
      String(describing: Self.key), String(reflecting: Self.key), String(describing: state),
      String(reflecting: state), String(describing: VoiceActivityPresentation(state)), dumped,
    ] {
      #expect(!printed.contains(Self.key.text), "\(printed)")
    }
  }
}

/// The asleep state on the wire of ActivityKit.
@Suite("voice Live Activity asleep state: the new phase and the resume value encode and decode")
struct VoiceActivityAsleepStateTests {
  typealias State = VoiceActivityAttributes.ContentState

  /// Catches an asleep state that does not survive ActivityKit's encoding (the tile would show another phase or lose
  /// its button), and a resume value encoded as anything but its bare text under its own key.
  @Test("the asleep phase with its resume value encodes and decodes back")
  func roundTrip() throws {
    let state = VoiceActivityAsleepTests.asleep()
    let data = try JSONEncoder().encode(state)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(object.keys) == ["kind", "phase", "scope", "startedAt", "resume"])
    #expect(object["phase"] as? String == "asleep")
    #expect(object["resume"] as? String == VoiceActivityAsleepTests.key.text)
    #expect(try JSONDecoder().decode(State.self, from: data) == state)
  }

  /// Catches a state stored before the asleep phase and its value existed (a tile a stopped process left) that no
  /// longer decodes: without the key it decodes with no value.
  @Test("a state stored without the resume key decodes without a value")
  func decodesWithoutResume() throws {
    let json = #"{"kind":"conversation","phase":"standby","scope":"allSessions","startedAt":0,"endsAt":3570}"#
    let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))
    #expect(state.resume == nil)
    #expect(state.phase == .standby && state.endsAt == Date(timeIntervalSinceReferenceDate: 3570))
  }
}
