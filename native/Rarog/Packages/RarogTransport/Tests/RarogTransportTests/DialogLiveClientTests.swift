import Foundation
import RarogContract
import RarogContractFixtures
import RarogTransport
import Testing

// The key route of the live dialog card on the `URLProtocol` stub: path, body, the server's golden answers, and the
// strict answer next to the tolerant stream. Owner: dialog cards.

@Suite("REST client: live dialog card key")
struct DialogLiveClientTests {
  private static func json(_ data: Data?) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: data ?? Data()) as? NSDictionary)
  }

  /// The `herdrDialogLive` object of a golden frame, as the server would put it in the route's answer.
  private static func liveCard(fromFrame name: String) throws -> Data {
    let frame = try #require(try JSONSerialization.jsonObject(with: GoldenFrames.shared.dataField(name)) as? [String: Any])
    let session = try #require(frame["session"] as? [String: Any])
    let live = try #require(session["herdrDialogLive"])
    return try JSONSerialization.data(withJSONObject: ["live": live])
  }

  @Test("POST …/dialog-key: segment, Origin, the golden body; golden 200 with a card and with the dialog closed")
  func pressKey() async throws {
    let card = try goldenRest("dialog-key.json")
    let closed = try goldenRest("dialog-key.closed.json")
    let harness = MockHarness { request in .json(200, request.path.contains("closed") ? closed : card) }
    let body = DialogKeyBody(id: "lv:3f9a0c2e7b41", rev: 3, key: .enter)
    let reply = try await harness.client.pressDialogKey(sessionId: "w0:d4", body)
    let live = try #require(reply.live)
    #expect(live.id == "lv:3f9a0c2e7b41" && live.rev == 4 && live.cursorLabel == "Yes")
    let keys = live.keys
    #expect(keys == [.escape, .up, .down, .enter])
    #expect(live.hiddenAbove == .unknown)
    let gone = try await harness.client.pressDialogKey(sessionId: "closed", body)
    #expect(gone.live == nil)

    let request = try #require(harness.requests.first)
    #expect(request.method == "POST" && request.path == "/api/sessions/w0%3Ad4/dialog-key")
    #expect(request.header("Origin") == "http://127.0.0.1:\(harness.port)")
    let golden = try Data(contentsOf: GoldenFrames.repoRoot().appending(path: "shared/fixtures/requests/dialog-key.json"))
    #expect(try Self.json(request.body) == (try Self.json(golden)))
  }

  @Test("a side key goes out under the route's names `left` and `right`; the golden 200 keeps the side keys")
  func pressSideKey() async throws {
    let card = try goldenRest("dialog-key.side-keys.json")
    let harness = MockHarness { _ in .json(200, card) }
    let reply = try await harness.client.pressDialogKey(
      sessionId: "w0:d4", DialogKeyBody(id: "lv:5c1e9a7d2b40", rev: 1, key: .left))
    #expect(reply.live?.extraKeys == [.left, .right])
    _ = try await harness.client.pressDialogKey(
      sessionId: "w0:d4", DialogKeyBody(id: "lv:5c1e9a7d2b40", rev: 2, key: .right))
    let bodies = try harness.requests.map { try Self.json($0.body) }
    #expect(bodies == [
      ["id": "lv:5c1e9a7d2b40", "rev": 1, "key": "left"], ["id": "lv:5c1e9a7d2b40", "rev": 2, "key": "right"],
    ])
  }

  /// The key already went out when the answer comes; a card the app cannot read must not pass as a known state, while
  /// the same card in a stream frame only drops the field (the card without buttons stays).
  @Test("a card with an unknown key or refusal reason: the answer is invalidResponse after one request; the frame degrades")
  func unknownValueInAnswer() async throws {
    let unknownKey = try Self.liveCard(fromFrame: "session-changed.live-dialog-unknown-key.json")
    let card = try goldenRest("dialog-key.json")
    let unknownRefuse = card.replacing(#""cursorLabel": "Yes","#, with: #""cursorLabel": null, "refuse": "from-the-future","#)
    #expect(unknownRefuse != card, "the variant replaced the cursor label")
    for (name, answer) in [("key", String(decoding: unknownKey, as: UTF8.self)), ("refuse", unknownRefuse)] {
      let harness = MockHarness { _ in .json(200, answer) }
      do {
        _ = try await harness.client.pressDialogKey(sessionId: "s1", DialogKeyBody(id: "lv:3f9a0c2e7b41", rev: 3, key: .down))
        Issue.record("unknown \(name): the answer must not decode")
      } catch {
        guard case .invalidResponse = error else { Issue.record("unknown \(name): wrong error \(error)"); continue }
      }
      #expect(harness.requests.count == 1, "unknown \(name): no second request")
    }

    let frame = try GoldenFrames.shared.dataField("session-changed.live-dialog-unknown-key.json")
    let decoded = try EventDecoder.decode(frame).get()
    guard case let .sessionChanged(changed) = decoded.event else { Issue.record("not session-changed"); return }
    #expect(changed.session.herdrDialogLive == nil)
    #expect(changed.session.herdrDialogScreen?.isEmpty == false, "the card without buttons stays")
    #expect(!decoded.degradations.isEmpty)
  }
}
