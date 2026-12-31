// Złote ramki SSE, strona klienta Swift — lustro `shared/test/sse-fixtures.test.ts` na tych
// samych plikach. `pnpm run check` odpala ten test krokiem `swift-contract`, więc zmiana
// kontraktu w TS bez zmiany typów Swift przewraca bramkę repo, a nie dopiero build apki.
import Foundation
import RarogContract
import RarogContractFixtures
import Testing

@Suite("złote ramki SSE: manifest → dekoder Swift")
struct GoldenFramesTests {
  let frames = GoldenFrames.shared

  @Test("manifest ↔ katalog w obie strony")
  func manifestMatchesDirectory() throws {
    #expect(try frames.frameFiles() == frames.names)
  }

  @Test("każdy z 22 typów ramki ma `<type>.max.json` oczekiwany jako ok i dekoduje się do swojego przypadku")
  func everyWireTypeHasMaxFrame() throws {
    #expect(ServerEvent.WireType.allCases.count == 22)
    for type in ServerEvent.WireType.allCases {
      let name = "\(type.rawValue).max.json"
      #expect(frames.entries[name]?.expect == .ok, "brak \(name)")
      let decoded = EventDecoder.decodeEvent(try frames.dataField(name))
      #expect(decoded?.event.wireType == type, "\(name)")
    }
  }

  @Test("ramka", arguments: GoldenFrames.shared.names)
  func frame(_ name: String) throws {
    let entry = try #require(frames.entries[name])
    let stored = try frames.document(name)
    if let base = entry.base {
      // Strażnik dryfu: pochodna musi być DOKŁADNIE bazą z nałożonym `patch`.
      let expected = try frames.document(base).applying(entry.patch ?? [])
      #expect(JSONValue.differences(expected: expected, actual: stored) == [], "\(name) ≠ \(base) + patch")
    }

    let outcome = EventDecoder.decode(try frames.dataField(name))
    switch entry.expect {
    case .ignored:
      #expect(throws: EventRejection.self, "\(name): ramka miała wypaść") { try outcome.get() }

    case .ok:
      let decoded = try outcome.get()
      #expect(decoded.degradations == [], "\(name): degradacje w ramce ok")
      // Round-trip: pole, którego typy Swift nie znają, znika przy kodowaniu — test podaje jego ścieżkę.
      let strip = (entry.strip ?? []).map { JSONPatchOp(path: $0, value: nil, remove: true) }
      let expected = try stored.applying(strip)
      let actual = try encode(decoded.event)
      #expect(JSONValue.differences(expected: expected, actual: actual) == [], "\(name): round-trip")

    case .degraded:
      let decoded = try outcome.get()
      let patch = try (entry.patch ?? []).map { op in
        guard case let .string(value)? = op.value else {
          throw FixtureError("\(name): degradacja niesie nieznany ŁAŃCUCH (\(op.path))")
        }
        return Degradation(path: op.path, value: value)
      }
      #expect(Set(decoded.degradations) == Set(patch), "\(name): lista degradacji")
      #expect(decoded.degradations.count == patch.count, "\(name): zdublowana degradacja")
      let expected = try stored.applying(entry.result ?? [])
      let actual = try encode(decoded.event)
      #expect(JSONValue.differences(expected: expected, actual: actual) == [], "\(name): wynik po degradacji")
    }
  }

  @Test("`markedUnseen`: the card marked unread by hand carries it, an ordinary card does not")
  func markedUnseen() throws {
    let marked = try EventDecoder.decode(try frames.dataField("session-changed.marked-unseen.json")).get()
    guard case let .sessionChanged(changed) = marked.event else { throw FixtureError("not session-changed") }
    #expect(changed.session.markedUnseen == true)
    let plain = try EventDecoder.decode(try frames.dataField("session-changed.idle.json")).get()
    guard case let .sessionChanged(idle) = plain.event else { throw FixtureError("not session-changed") }
    #expect(idle.session.markedUnseen == nil)
  }

  @Test("`ownerTurn`: absent and `true` decode, `false`, `null` and a wrong type reject the frame")
  func ownerTurn() throws {
    let base = try frames.document("session-changed.owner-turn.json")
    func decode(_ value: JSONValue?) throws -> Result<DecodedEvent, EventRejection> {
      let patched = try base.applying([JSONPatchOp(path: "/session/ownerTurn", value: value, remove: value == nil)])
      return EventDecoder.decode(try JSONEncoder().encode(patched))
    }
    guard case let .sessionChanged(marked) = try decode(.bool(true)).get().event else {
      throw FixtureError("not session-changed")
    }
    #expect(marked.session.ownerTurn == true)
    guard case let .sessionChanged(plain) = try decode(nil).get().event else { throw FixtureError("not session-changed") }
    #expect(plain.session.ownerTurn == nil)
    for value in [JSONValue.bool(false), .null, .string("true")] {
      #expect(throws: EventRejection.self, "\(value)") { try decode(value).get() }
    }
  }

  @Test("`seenBy`: a result the voice agent picked up carries it in both frame types, a human's result does not")
  func seenBy() throws {
    let picked = try EventDecoder.decode(try frames.dataField("session-changed.seen-by-voice-agent.json")).get()
    guard case let .sessionChanged(changed) = picked.event else { throw FixtureError("not session-changed") }
    #expect(changed.session.seen == true && changed.session.seenBy == .voiceAgent)
    let snapshot = try EventDecoder.decode(try frames.dataField("sessions-snapshot.seen-by-voice-agent.json")).get()
    guard case let .sessionsSnapshot(list) = snapshot.event else { throw FixtureError("not sessions-snapshot") }
    #expect(Set(list.sessions.map(\.seenBy)) == [nil, .voiceAgent])
    let plain = try EventDecoder.decode(try frames.dataField("session-changed.idle.json")).get()
    guard case let .sessionChanged(idle) = plain.event else { throw FixtureError("not session-changed") }
    #expect(idle.session.seenBy == nil)
  }

  @Test("`coordination`: a ready thread and a coordinator keep their values, a frame without the field is `nil`")
  func coordination() throws {
    let ready = try EventDecoder.decode(try frames.dataField("session-changed.thread-ready.json")).get()
    guard case let .sessionChanged(changed) = ready.event else { throw FixtureError("not session-changed") }
    guard case let .thread(thread)? = changed.session.coordination else { throw FixtureError("not a thread") }
    #expect(thread.name.count == 24 && thread.coordinatorId == "herdr-w3-p4")
    #expect(thread.merge?.state == .ready && thread.merge?.commits == 3 && thread.merge?.files == 6)
    #expect(thread.merge?.outcome == .notMerged)
    #expect(changed.session.projectRoot == "/Users/demo/Projects/atlas")
    let lead = try EventDecoder.decode(try frames.dataField("session-changed.coordinator.json")).get()
    guard case let .sessionChanged(coordinator) = lead.event else { throw FixtureError("not session-changed") }
    #expect(coordinator.session.coordination == .coordinator(threads: 3) && coordinator.session.projectRoot == nil)
    let plain = try EventDecoder.decode(try frames.dataField("session-changed.idle.json")).get()
    guard case let .sessionChanged(idle) = plain.event else { throw FixtureError("not session-changed") }
    #expect(idle.session.coordination == nil && idle.session.projectRoot == nil)
  }

  @Test("`vertex` and `vertexProcess`: both values and a missing field stay apart, `null` and a wrong type reject")
  func vertex() throws {
    let snapshot = try EventDecoder.decode(try frames.dataField("sessions-snapshot.vertex.json")).get()
    guard case let .sessionsSnapshot(list) = snapshot.event else { throw FixtureError("not sessions-snapshot") }
    #expect(list.sessions.map(\.vertex) == [true, true, false, nil])
    #expect(list.sessions.map(\.vertexProcess) == [true, false, false, nil])
    let base = try frames.document("session-changed.vertex.json")
    for field in ["/session/vertex", "/session/vertexProcess"] {
      for value in [JSONValue.null, .string("true")] {
        let broken = try base.applying([JSONPatchOp(path: field, value: value, remove: false)])
        #expect(throws: EventRejection.self, "\(field) \(value)") {
          try EventDecoder.decode(JSONEncoder().encode(broken)).get()
        }
      }
    }
  }

  @Test("`inbox-heads`: two unreadable heads drop, a broken head still rejects the frame next to an unknown value")
  func inboxHeadsLossy() throws {
    let base = try frames.document("inbox-heads.max.json")
    func decode(_ ops: [(String, JSONValue?)]) throws -> Result<DecodedEvent, EventRejection> {
      let patched = try base.applying(ops.map { JSONPatchOp(path: $0.0, value: $0.1, remove: $0.1 == nil) })
      return EventDecoder.decode(try JSONEncoder().encode(patched))
    }
    let two = try decode([("/heads/0/kind", .string("summary")), ("/heads/2/state", .string("paused"))]).get()
    guard case let .inboxHeads(heads) = two.event else { throw FixtureError("not inbox-heads") }
    #expect(heads.heads.map(\.sessionId) == ["herdr-w1-p1"])
    #expect(Set(two.degradations) == [
      Degradation(path: "/heads/0/kind", value: "summary"), Degradation(path: "/heads/2/state", value: "paused"),
    ])
    for ops in [
      [("/heads/1/kind", JSONValue.string("summary")), ("/heads/1/version", .string(""))],
      [("/heads/1/kind", .null)],
      [("/heads/1/at", nil)],
    ] as [[(String, JSONValue?)]] {
      #expect(throws: EventRejection.self, "\(ops.map(\.0))") { try decode(ops).get() }
    }
  }

  @Test("`folder-access`: blocks with an unknown state drop, a broken block still rejects the frame next to one")
  func folderAccessLossy() throws {
    let base = try frames.document("folder-access.max.json")
    func decode(_ ops: [(String, JSONValue?)]) throws -> Result<DecodedEvent, EventRejection> {
      let patched = try base.applying(ops.map { JSONPatchOp(path: $0.0, value: $0.1, remove: $0.1 == nil) })
      return EventDecoder.decode(try JSONEncoder().encode(patched))
    }
    let two = try decode([("/blocked/0/state", .string("paused")), ("/blocked/2/state", .string("asking"))]).get()
    guard case let .folderAccess(access) = two.event else { throw FixtureError("not folder-access") }
    #expect(access.blocked.map(\.name) == ["Documents"])
    #expect(Set(two.degradations) == [
      Degradation(path: "/blocked/0/state", value: "paused"), Degradation(path: "/blocked/2/state", value: "asking"),
    ])
    for ops in [
      [("/blocked/1/state", JSONValue.string("paused")), ("/blocked/1/path", nil)],
      [("/blocked/1/state", .null)],
      [("/blocked/1/name", .string(""))],
    ] as [[(String, JSONValue?)]] {
      #expect(throws: EventRejection.self, "\(ops.map(\.0))") { try decode(ops).get() }
    }
  }

  @Test("live dialog card: an unknown refusal reason drops the card, a broken field next to an unknown key rejects")
  func liveDialogLossy() throws {
    let base = try frames.document("session-changed.live-dialog.json")
    func decode(_ ops: [(String, JSONValue?)]) throws -> Result<DecodedEvent, EventRejection> {
      let patched = try base.applying(ops.map { JSONPatchOp(path: $0.0, value: $0.1, remove: $0.1 == nil) })
      return EventDecoder.decode(try JSONEncoder().encode(patched))
    }
    let reason = try decode([("/session/herdrDialogLive/refuse", .string("blurred"))]).get()
    guard case let .sessionChanged(changed) = reason.event else { throw FixtureError("not session-changed") }
    #expect(changed.session.herdrDialogLive == nil && changed.session.herdrDialogScreen != nil)
    #expect(reason.degradations == [Degradation(path: "/session/herdrDialogLive/refuse", value: "blurred")])
    let known = try decode([]).get()
    guard case let .sessionChanged(plain) = known.event else { throw FixtureError("not session-changed") }
    #expect(plain.session.herdrDialogLive?.hiddenAbove == .unknown)
    // A local name: the source guard bans comparing a member named like the answer channel (`keys`).
    let liveKeys = plain.session.herdrDialogLive?.keys ?? []
    #expect(liveKeys == [.escape, .up, .down, .enter])
    for ops in [
      [("/session/herdrDialogLive/keys/0", JSONValue.string("tab")), ("/session/herdrDialogLive/id", .string(""))],
      [("/session/herdrDialogLive/keys/0", .null)],
      [("/session/herdrDialogLive/cursorLabel", nil)],
      [("/session/herdrDialogLive/hiddenAbove", .number(0))],
      [("/session/herdrDialogLive", .null)],
    ] as [[(String, JSONValue?)]] {
      #expect(throws: EventRejection.self, "\(ops.map(\.0))") { try decode(ops).get() }
    }
  }

  @Test("live dialog card side keys: next to an unknown key the card drops, a broken list rejects the frame")
  func liveDialogSideKeys() throws {
    let base = try frames.document("session-changed.live-dialog-side-keys.json")
    func decode(_ ops: [(String, JSONValue?)]) throws -> Result<DecodedEvent, EventRejection> {
      let patched = try base.applying(ops.map { JSONPatchOp(path: $0.0, value: $0.1, remove: $0.1 == nil) })
      return EventDecoder.decode(try JSONEncoder().encode(patched))
    }
    let plain = try decode([]).get()
    guard case let .sessionChanged(tab) = plain.event else { throw FixtureError("not session-changed") }
    #expect(tab.session.herdrDialogLive?.extraKeys == [.left, .right])
    let both = try decode([
      ("/session/herdrDialogLive/keys/1", .string("tab")), ("/session/herdrDialogLive/extraKeys/1", .string("home")),
    ]).get()
    guard case let .sessionChanged(dropped) = both.event else { throw FixtureError("not session-changed") }
    #expect(dropped.session.herdrDialogLive == nil && dropped.session.herdrDialogScreen != nil)
    #expect(Set(both.degradations) == [
      Degradation(path: "/session/herdrDialogLive/keys/1", value: "tab"),
      Degradation(path: "/session/herdrDialogLive/extraKeys/1", value: "home"),
    ])
    for ops in [
      [("/session/herdrDialogLive/extraKeys", JSONValue.null)],
      [("/session/herdrDialogLive/extraKeys", .string("left"))],
      [("/session/herdrDialogLive/extraKeys/0", .null)],
    ] as [[(String, JSONValue?)]] {
      #expect(throws: EventRejection.self, "\(ops.map(\.0))") { try decode(ops).get() }
    }
  }

  @Test("the key route's answer: an unknown side key drops out of the list, the card stays")
  func dialogKeyAnswerSideKeys() throws {
    let golden = try JSONValue.parse(RestFixturesTests.body("dialog-key.side-keys.json"))
    let patched = try golden.applying([JSONPatchOp(path: "/live/extraKeys/0", value: .string("home"), remove: false)])
    let answer = try JSONDecoder().decode(DialogKeyResponse.self, from: JSONEncoder().encode(patched))
    #expect(answer.live?.extraKeys == [.right])
    #expect(answer.live?.cursorLabel == "Small")
  }

  private func encode(_ event: ServerEvent) throws -> JSONValue {
    try JSONValue.parse(JSONEncoder().encode(event))
  }
}

struct FixtureError: Error, CustomStringConvertible {
  let description: String
  init(_ description: String) { self.description = description }
}
