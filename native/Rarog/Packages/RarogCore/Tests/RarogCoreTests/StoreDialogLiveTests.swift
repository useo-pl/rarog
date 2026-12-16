import Foundation
import RarogContract
import RarogContractFixtures
@testable import RarogCore
import RarogTransport
import Testing

// The live dialog card in the store: the wait for the route's 200, the card the answer brings, refusals that return
// the user to choosing, uncertain keys that are never resent, and the card withdrawn while a key waits. Owner: dialog
// cards.

/// The session of the golden live card frames, and the occurrence its card names.
private let sid = "herdr-w9-p21"
private let occurrence = "lv:3f9a0c2e7b41"

/// The golden 200 of the key route (`shared/fixtures/rest/dialog-key.json`, `rev` 4) with another revision.
private func answer(rev: Int = 4) throws -> String {
  let url = try GoldenFrames.repoRoot().appending(path: "shared/fixtures/rest/dialog-key.json")
  let golden = String(decoding: try Data(contentsOf: url), as: UTF8.self)
  let changed = golden.replacing(#""rev": 4"#, with: #""rev": \#(rev)"#)
  #expect(rev == 4 || changed != golden, "the golden answer carries rev 4")
  return changed
}

/// The session of the golden live card frame (`session-changed.live-dialog.json`, `rev` 3) as JSON, changed by
/// `change`.
private func session(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> String {
  let data = try GoldenFramesData.data("session-changed.live-dialog.json")
  let event = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  var session = try #require(event["session"] as? [String: Any])
  change(&session)
  return String(decoding: try JSONSerialization.data(withJSONObject: session), as: UTF8.self)
}

/// The golden live card frame with the session changed by `change`.
private func frame(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> String {
  #"{"type":"session-changed","session":\#(try session(change))}"#
}

/// A frame of the same occurrence with another revision.
private func revision(_ rev: Int) throws -> String {
  try frame { session in
    var live = session["herdrDialogLive"] as? [String: Any] ?? [:]
    live["rev"] = rev
    session["herdrDialogLive"] = live
  }
}

/// The `herdrDialogLive` object of a golden frame as a 200 answer of the key route.
private func answerFromFrame(_ name: String) throws -> String {
  let data = try GoldenFramesData.data(name)
  let event = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  let session = try #require(event["session"] as? [String: Any])
  let live = try #require(session["herdrDialogLive"])
  return String(decoding: try JSONSerialization.data(withJSONObject: ["live": live]), as: UTF8.self)
}

/// A store with the golden list: the session waits on a permission dialog and its live card stands at `rev` 3.
@MainActor
private func liveStore() async throws -> (RarogStore, FakeTransport) {
  let (store, transport) = makeStore()
  await store.start()
  await until("online") { store.state.global == .online }
  transport.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s"}"#)
  try transport.pushGolden(.global, "sessions-snapshot.live-dialog.json")
  await until("live card") { store.state.liveDialog(for: sid) != nil }
  return (store, transport)
}

@MainActor
@Suite("store: live dialog card")
struct StoreDialogLiveTests {
  private func card(_ store: RarogStore) throws -> HerdrDialogLive {
    try #require(store.state.liveDialog(for: sid))
  }

  @Test("a key waits for its 200 with the card's keys off; the card from the answer replaces the model")
  func answerReplacesCard() async throws {
    let (store, transport) = try await liveStore()
    let valve = Valve()
    transport.dialogLive.set { $0.onKey = { await valve.wait() } }
    transport.dialogLive.reply(try answer())
    let seen = try card(store)
    let press = Task { await store.pressDialogKey(.down, sessionId: sid, card: seen) }
    await until("waiting") { store.state.liveDialogWait(for: sid) != nil }
    #expect(store.state.liveDialogKeys(for: sid).isEmpty, "no key while one waits for its answer")
    #expect(await store.pressDialogKey(.enter, sessionId: sid, card: seen) == .inFlight)
    await valve.release()
    #expect(await press.value == .sent)
    let now = try card(store)
    #expect(now.id == occurrence && now.rev == 4 && now.cursorLabel == "Yes")
    #expect(store.state.liveDialogWait(for: sid) == nil)
    let keys = store.state.liveDialogKeys(for: sid)
    #expect(keys == [.escape, .up, .down, .enter])
    #expect(transport.dialogLive.calls == [.init(sessionId: sid, body: DialogKeyBody(id: occurrence, rev: 3, key: .down))])
  }

  @Test("a 200 with the screen unchanged ends the wait; a 200 with `live: null` takes the card down")
  func answerWithoutChangeAndClosed() async throws {
    let (store, transport) = try await liveStore()
    let seen = try card(store)
    transport.dialogLive.reply(try answerFromFrame("session-changed.live-dialog.json"))
    #expect(await store.pressDialogKey(.up, sessionId: sid, card: seen) == .sent)
    #expect(try card(store) == seen)
    #expect(store.state.liveDialogWait(for: sid) == nil)
    #expect(!store.state.liveDialogKeys(for: sid).isEmpty)

    transport.dialogLive.reply(#"{"live":null}"#)
    #expect(await store.pressDialogKey(.enter, sessionId: sid, card: seen) == .sent)
    #expect(store.state.liveDialog(for: sid) == nil)
    #expect(store.state.sessions[sid]?.herdrDialogScreen?.isEmpty == false, "the rest of the session stays")
  }

  @Test("a late 200 does not put back a view older than the one the stream already brought")
  func lateAnswerKeepsNewerView() async throws {
    let (store, transport) = try await liveStore()
    let valve = Valve()
    transport.dialogLive.set { $0.onKey = { await valve.wait() } }
    transport.dialogLive.reply(try answer(rev: 4))
    let press = Task { await store.pressDialogKey(.down, sessionId: sid, card: try card(store)) }
    await until("waiting") { store.state.liveDialogWait(for: sid) != nil }
    transport.push(.global, json: try revision(5))
    await until("rev 5") { store.state.liveDialog(for: sid)?.rev == 5 }
    #expect(store.state.liveDialogWait(for: sid) != nil, "a new view of the same card keeps the wait")
    await valve.release()
    #expect(try await press.value == .sent)
    #expect(try card(store).rev == 5)
    #expect(store.state.liveDialogWait(for: sid) == nil)
  }

  @Test("422 screen-changed and a view other than the gesture saw: back to choosing on the current card")
  func screenChanged() async throws {
    let (store, transport) = try await liveStore()
    let seen = try card(store)
    transport.dialogLive.fail(.http(APIFailure(status: 422, code: "refused", reason: "screen-changed")))
    #expect(await store.pressDialogKey(.enter, sessionId: sid, card: seen) == .screenChanged)
    #expect(store.state.liveDialogWait(for: sid) == nil)
    #expect(!store.state.liveDialogUncertain(for: sid))
    #expect(try card(store) == seen, "the card stays as the stream shows it")
    #expect(!store.state.liveDialogKeys(for: sid).isEmpty)

    transport.push(.global, json: try revision(4))
    await until("rev 4") { store.state.liveDialog(for: sid)?.rev == 4 }
    #expect(await store.pressDialogKey(.enter, sessionId: sid, card: seen) == .screenChanged)
    #expect(transport.dialogLive.calls.count == 1, "the stale view sent nothing")
  }

  @Test("422 send-failed: uncertain, never resent, marked until the stream shows another view")
  func sendFailedNoRetry() async throws {
    let (store, transport) = try await liveStore()
    let seen = try card(store)
    transport.dialogLive.fail(.http(APIFailure(status: 422, code: "refused", reason: "send-failed")))
    #expect(await store.pressDialogKey(.enter, sessionId: sid, card: seen) == .uncertain)
    try await Task.sleep(for: .milliseconds(100))
    #expect(transport.dialogLive.calls.count == 1)
    #expect(store.state.liveDialogUncertain(for: sid))
    #expect(store.state.liveDialogWait(for: sid) == nil)
    transport.push(.global, json: try revision(4))
    await until("another view") { !store.state.liveDialogUncertain(for: sid) }
    #expect(transport.dialogLive.calls.count == 1)
  }

  /// The strict answer and the tolerant stream disagree on purpose: the stream only drops a card it cannot read, the
  /// answer comes after the key went out, so it is no proof of any state.
  @Test("an unknown key or refusal in the 200: uncertain after one request; the same card in a frame is dropped")
  func unknownValueInAnswer() async throws {
    let golden = try answer()
    let unknownRefuse = golden.replacing(#""cursorLabel": "Yes","#, with: #""cursorLabel": null, "refuse": "from-the-future","#)
    #expect(unknownRefuse != golden)
    for reply in [try answerFromFrame("session-changed.live-dialog-unknown-key.json"), unknownRefuse] {
      let (store, transport) = try await liveStore()
      transport.dialogLive.reply(reply)
      #expect(await store.pressDialogKey(.down, sessionId: sid, card: try card(store)) == .uncertain)
      try await Task.sleep(for: .milliseconds(100))
      #expect(transport.dialogLive.calls.count == 1, "no second key")
      #expect(store.state.liveDialogUncertain(for: sid))
      #expect(try card(store).rev == 3, "the answer did not replace the card")
    }

    let (store, transport) = try await liveStore()
    try transport.pushGolden(.global, "session-changed.live-dialog-unknown-key.json")
    await until("dropped") { store.state.liveDialog(for: sid) == nil }
    #expect(store.state.sessions[sid]?.herdrDialogScreen?.isEmpty == false, "the card without buttons stays")
  }

  @Test("the card withdrawn while a key waits ends the wait, and the late 200 does not bring it back", arguments: [
    "channel card", "another occurrence", "full state",
  ])
  func withdrawalEndsWait(_ how: String) async throws {
    let (store, transport) = try await liveStore()
    let valve = Valve()
    transport.dialogLive.set { $0.onKey = { await valve.wait() } }
    transport.dialogLive.reply(try answer())
    let press = Task { await store.pressDialogKey(.enter, sessionId: sid, card: try card(store)) }
    await until("waiting") { store.state.liveDialogWait(for: sid) != nil }
    switch how {
    case "channel card":
      transport.push(.global, json: try frame { $0["herdrDialogLive"] = nil })
    case "another occurrence":
      transport.push(.global, json: try frame { session in
        var live = session["herdrDialogLive"] as? [String: Any] ?? [:]
        live["id"] = "lv:0123456789ab"
        session["herdrDialogLive"] = live
      })
    default:
      let bare = try session { $0["herdrDialogLive"] = nil }
      transport.push(.global, json: #"{"type":"sessions-snapshot","sessions":[\#(bare)]}"#)
    }
    await until("wait ended") { store.state.liveDialogWait(for: sid) == nil }
    await valve.release()
    #expect(try await press.value == .sent)
    #expect(store.state.liveDialog(for: sid)?.id != occurrence, "the late answer does not bring the old card back")
  }

  @Test("a key outside the card's keys and a session without a card send nothing")
  func gates() async throws {
    let (store, transport) = try await liveStore()
    // The second session of the golden list: a card without a cursor, so without Enter.
    let noCursor = "herdr-w9-p22"
    let seen = try #require(store.state.liveDialog(for: noCursor))
    #expect(seen.cursorLabel == nil)
    #expect(await store.pressDialogKey(.enter, sessionId: noCursor, card: seen) == .notAllowed)
    #expect(await store.pressDialogKey(.down, sessionId: "herdr-w9-p99", card: seen) == .notShown)
    #expect(transport.dialogLive.calls.isEmpty)
  }

  @Test("a side key goes only to a card that lists it, aimed at the card's occurrence and view like any key")
  func sideKeys() async throws {
    let (store, transport) = try await liveStore()
    #expect(await store.pressDialogKey(.left, sessionId: sid, card: try card(store)) == .notAllowed)
    #expect(transport.dialogLive.calls.isEmpty, "a card without side keys sends none")

    // The third session of the golden list: a question form with the side keys ← →; the golden 200 after a side
    // key brings its next view (`rev` 2).
    let form = "herdr-w9-p23"
    let url = try GoldenFrames.repoRoot().appending(path: "shared/fixtures/rest/dialog-key.side-keys.json")
    transport.dialogLive.reply(String(decoding: try Data(contentsOf: url), as: UTF8.self))
    #expect(await store.pressDialogKey(.left, sessionId: form, card: try #require(store.state.liveDialog(for: form)))
      == .sent)
    #expect(await store.pressDialogKey(.right, sessionId: form, card: try #require(store.state.liveDialog(for: form)))
      == .sent)
    #expect(transport.dialogLive.calls.map(\.body) == [
      DialogKeyBody(id: "lv:5c1e9a7d2b40", rev: 1, key: .left), DialogKeyBody(id: "lv:5c1e9a7d2b40", rev: 2, key: .right),
    ])
  }

  @Test("refusals: nothing sent and back to choosing; a lost answer is uncertain", arguments: [
    (TransportError.http(APIFailure(status: 409, code: "conflict")), DialogKeyOutcome.expired),
    (.http(APIFailure(status: 410, code: "gone", reason: "stale-card")), .expired),
    (.http(APIFailure(status: 422, code: "refused", message: "Busy", reason: "in-flight")),
     .refused(reason: .inFlight, message: "Busy")),
    (.http(APIFailure(status: 422, code: "refused", reason: "terminal-only")), .refused(reason: .terminalOnly, message: nil)),
    (.http(APIFailure(status: 422, code: "refused", reason: "consent-dialog")), .refused(reason: .consentDialog, message: nil)),
    (.http(APIFailure(status: 503, code: "herdr-send-disabled")), .refused(reason: nil, message: nil)),
    (.http(APIFailure(status: 500)), .uncertain),
    (.timedOut, .uncertain),
    (.offline(.networkConnectionLost), .uncertain),
  ])
  func outcomes(_ error: TransportError, _ expected: DialogKeyOutcome) async throws {
    let (store, transport) = try await liveStore()
    transport.dialogLive.fail(error)
    #expect(await store.pressDialogKey(.escape, sessionId: sid, card: try card(store)) == expected)
    #expect(transport.dialogLive.calls.count == 1)
    #expect(store.state.liveDialogWait(for: sid) == nil)
    #expect(store.state.liveDialogUncertain(for: sid) == (expected == .uncertain))
  }
}

/// The golden list of live cards, applied to a bare state.
private func liveState() throws -> AppState {
  var state = AppState(clientBuild: 1)
  let snapshot = try #require(EventDecoder.decodeEvent(try GoldenFramesData.data("sessions-snapshot.live-dialog.json")))
  state.apply(.frame(snapshot.event, source: .global, cursor: nil), now: Date())
  return state
}

/// A frame of the session as the stream delivers it.
private func apply(_ json: String, to state: inout AppState) throws {
  let decoded = try #require(EventDecoder.decodeEvent(Data(json.utf8)))
  state.apply(.frame(decoded.event, source: .global, cursor: nil), now: Date())
}

/// A key aimed at the card standing now, answered with `live`.
private func answerKey(_ live: HerdrDialogLive?, in state: inout AppState) throws {
  let current = try #require(state.liveDialog(for: sid))
  let wait = DialogLiveWait(view: DialogLiveView(current), key: .enter)
  state.apply(.dialogLive(.keyStarted(sessionId: sid, wait: wait)), now: Date())
  state.apply(.dialogLive(.keyAnswered(sessionId: sid, attempt: wait.attempt, live: live)), now: Date())
}

@Suite("selectors and reducer: live dialog card")
struct DialogLiveSelectorTests {
  /// The stream and the route travel different paths (the relay among them): a frame sent before the key can arrive
  /// after its 200. Taken as is, it would put the card back on a view the server no longer takes.
  @Test("a frame older than the 200 does not undo it; a newer view or another occurrence is taken as is")
  func lateFrameAfterAnswer() throws {
    var state = try liveState()
    let card = try #require(try JSONDecoder().decode(DialogKeyResponse.self, from: Data(answer().utf8)).live)
    try answerKey(card, in: &state)
    #expect(state.liveDialog(for: sid)?.rev == 4)
    try apply(try revision(3), to: &state)
    #expect(state.liveDialog(for: sid) == card, "the late frame with rev 3 does not replace the answer's rev 4")
    try apply(try revision(5), to: &state)
    #expect(state.liveDialog(for: sid)?.rev == 5)

    var other = try liveState()
    try answerKey(card, in: &other)
    try apply(try frame { session in
      var live = session["herdrDialogLive"] as? [String: Any] ?? [:]
      live["id"] = "lv:0123456789ab"
      session["herdrDialogLive"] = live
    }, to: &other)
    #expect(other.liveDialog(for: sid)?.id == "lv:0123456789ab", "another occurrence is taken as is")
  }

  @Test("a frame older than a 200 that closed the dialog does not bring the card back; a new occurrence does")
  func lateFrameAfterClose() throws {
    var state = try liveState()
    try answerKey(nil, in: &state)
    #expect(state.liveDialog(for: sid) == nil)
    try apply(try revision(3), to: &state)
    #expect(state.liveDialog(for: sid) == nil, "the closed occurrence stays closed")
    #expect(state.liveDialogKeys(for: sid).isEmpty)
    try apply(try frame { session in
      var live = session["herdrDialogLive"] as? [String: Any] ?? [:]
      live["id"] = "lv:0123456789ab"
      live["rev"] = 0
      session["herdrDialogLive"] = live
    }, to: &state)
    #expect(state.liveDialog(for: sid)?.id == "lv:0123456789ab")
    #expect(!state.liveDialogKeys(for: sid).isEmpty)
  }

  @Test("keys: the server's keys; none while a key waits, on a stale session or with a dead channel to the pane")
  func keys() throws {
    var state = try liveState()
    let live = try #require(state.liveDialog(for: sid))
    let all = state.liveDialogKeys(for: sid)
    #expect(all == [.escape, .up, .down, .enter])

    let wait = DialogLiveWait(view: DialogLiveView(live), key: .down)
    state.apply(.dialogLive(.keyStarted(sessionId: sid, wait: wait)), now: Date())
    #expect(state.liveDialogKeys(for: sid).isEmpty)
    state.apply(.dialogLive(.keySettled(sessionId: sid, attempt: wait.attempt, uncertain: false)), now: Date())
    #expect(state.liveDialogKeys(for: sid) == all)

    state.herdr = HerdrStatus(available: true, agentCount: 1, readOnly: true, canLaunch: false)
    #expect(state.liveDialogKeys(for: sid).isEmpty, "read-only: a key would not arrive")
    state.herdr = HerdrStatus(available: false, agentCount: 0, readOnly: false, canLaunch: false)
    #expect(state.liveDialogKeys(for: sid).isEmpty, "herdr unavailable")
    state.herdr = HerdrStatus(available: true, agentCount: 1, readOnly: false, canLaunch: false)
    #expect(state.liveDialogKeys(for: sid) == all)
    state.sessions[sid]?.stale = true
    #expect(state.liveDialogKeys(for: sid).isEmpty, "a session without contact with its source")
  }

  @Test("side keys: the server's side keys under the same conditions; none on a card without them")
  func sideKeys() throws {
    var state = try liveState()
    let form = "herdr-w9-p23"
    #expect(state.liveDialogSideKeys(for: sid).isEmpty)
    #expect(state.liveDialogSideKeys(for: form) == [.left, .right])

    let live = try #require(state.liveDialog(for: form))
    let wait = DialogLiveWait(view: DialogLiveView(live), key: .left)
    state.apply(.dialogLive(.keyStarted(sessionId: form, wait: wait)), now: Date())
    #expect(state.liveDialogSideKeys(for: form).isEmpty, "none while a key waits")
    state.apply(.dialogLive(.keySettled(sessionId: form, attempt: wait.attempt, uncertain: false)), now: Date())
    state.herdr = HerdrStatus(available: true, agentCount: 1, readOnly: true, canLaunch: false)
    #expect(state.liveDialogSideKeys(for: form).isEmpty, "read-only: a key would not arrive")
    state.herdr = HerdrStatus(available: true, agentCount: 1, readOnly: false, canLaunch: false)
    #expect(state.liveDialogSideKeys(for: form) == [.left, .right])
    state.sessions[form]?.stale = true
    #expect(state.liveDialogSideKeys(for: form).isEmpty, "a session without contact with its source")
  }

  @Test("an unknown refusal reason in a frame drops the card; the card without buttons stays")
  func unknownRefuseInFrame() throws {
    var state = try liveState()
    let json = try frame { session in
      var live = session["herdrDialogLive"] as? [String: Any] ?? [:]
      live["refuse"] = "from-the-future"
      session["herdrDialogLive"] = live
    }
    let decoded = try #require(EventDecoder.decodeEvent(Data(json.utf8)))
    #expect(!decoded.degradations.isEmpty)
    state.apply(.frame(decoded.event, source: .global, cursor: nil), now: Date())
    #expect(state.liveDialog(for: sid) == nil)
    #expect(state.sessions[sid]?.herdrDialogScreen?.isEmpty == false)
  }
}
