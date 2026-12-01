import Foundation
@testable import RarogActivity
import Testing

// The voice Live Activity stands on the Lock Screen for anyone who holds the phone, so its state carries what
// records, what it does, since when (and until when, after a send from the tile), and of text only the session's
// project and name, each cut to a ceiling (`docs/security-model.md`, "Push notifications").
@Suite("voice Live Activity state: kind, phase, scope, the session's project and name, start and stop time")
struct VoiceActivityAttributesTests {
  typealias State = VoiceActivityAttributes.ContentState

  /// Catches a field added to the state or the attributes that could carry a prompt, dictated text, a question or
  /// an end sentence, and names kept for all sessions: the encoded JSON has exactly these keys, and the attributes
  /// have none.
  @Test("the encoded state has only kind, phase, scope, startedAt, stoppedAt, endsAt and the session's project and name")
  func encodedKeys() throws {
    for kind in State.Kind.allCases {
      for phase in State.Phase.allCases {
        for scope in State.Scope.allCases {
          let state = State(
            kind: kind, phase: phase, scope: scope, project: "atlas", name: "demo",
            startedAt: Date(timeIntervalSince1970: 0), stoppedAt: Date(timeIntervalSince1970: 42),
            endsAt: Date(timeIntervalSince1970: 3570))
          let object = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
          let names: Set<String> = scope == .session ? ["project", "name"] : []
          let keys = Set(["kind", "phase", "scope", "startedAt", "stoppedAt", "endsAt"]).union(names)
          #expect(Set(object.keys) == keys, "\(kind) \(phase)")
        }
      }
    }
    let attributes = try JSONSerialization.jsonObject(with: JSONEncoder().encode(VoiceActivityAttributes()))
    #expect((attributes as? [String: Any])?.isEmpty == true)
  }

  /// Catches a conversation's end that never reaches the encoded state (the tile could not count down), and an end
  /// encoded for a state without one.
  @Test("a state with an end encodes it as endsAt and decodes it back; one without has no such key")
  func endsAtRoundTrip() throws {
    let state = State(
      kind: .conversation, phase: .listening, scope: .allSessions, startedAt: Date(timeIntervalSince1970: 0),
      endsAt: Date(timeIntervalSince1970: 3570))
    let data = try JSONEncoder().encode(state)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(object.keys) == ["kind", "phase", "scope", "startedAt", "endsAt"])
    #expect(try JSONDecoder().decode(State.self, from: data) == state)
  }

  /// Catches a state the system stored before the end existed (an activity a stopped process left) that no longer
  /// decodes: without the key it decodes with no end and counts up.
  @Test("a state stored without endsAt decodes with no end")
  func decodesWithoutEndsAt() throws {
    let json = #"{"kind":"conversation","phase":"listening","scope":"allSessions","startedAt":0}"#
    let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))
    #expect(state.endsAt == nil)
    #expect(state.kind == .conversation && state.startedAt == Date(timeIntervalSinceReferenceDate: 0))
  }

  /// Catches a project or a session name that reaches the state whole however long it is: up to the ceiling it
  /// stays as it is, one character more is cut to the ceiling.
  @Test("a project and a name keep the ceiling's length and lose what goes past it")
  func nameCeiling() {
    let ceiling = State.nameCeiling
    let fits = String(repeating: "a", count: ceiling)
    let long = String(repeating: "d", count: ceiling) + "e"
    let state = State(
      kind: .conversation, phase: .listening, scope: .session, project: fits, name: long,
      startedAt: Date(timeIntervalSince1970: 0))
    #expect(state.project == fits)
    #expect(state.name == String(repeating: "d", count: ceiling))
    let empty = State(
      kind: .dictation, phase: .dictating, scope: .session, project: "", name: "",
      startedAt: Date(timeIntervalSince1970: 0))
    #expect(empty.project == nil && empty.name == nil, "an empty name counts as none")
  }
}
