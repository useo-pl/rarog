// `GET /api/inbox` with a card this app cannot read: the card drops, the rest of the list stays. The server never
// sends an unknown kind, state or dialog kind, so the sample is the golden `inbox.list.json` with one value replaced.
// The Merge of a thread's `result` card comes through the list and the single card answer.
// Owner: Inbox (native app).
import Foundation
import RarogContract
import Testing

extension RestFixturesTests {
  /// The golden list with `value` at `field` of card `index` (`dialog` sets the dialog's own `kind`).
  static func inboxList(card index: Int, field: String, value: Any?) throws -> Data {
    var body = try #require(try JSONSerialization.jsonObject(with: body("inbox.list.json")) as? [String: Any])
    var cards = try #require(body["cards"] as? [[String: Any]])
    if field == "dialog" {
      var dialog = try #require(cards[index]["dialog"] as? [String: Any])
      dialog["kind"] = value ?? NSNull()
      cards[index]["dialog"] = dialog
    } else if let value {
      cards[index][field] = value
    } else {
      cards[index].removeValue(forKey: field)
    }
    body["cards"] = cards
    return try JSONSerialization.data(withJSONObject: body)
  }

  @Test(
    "Inbox list: an unknown kind, state or dialog kind drops only that card",
    arguments: [("kind", "summary"), ("state", "paused"), ("dialog", "browser"), ("state", "unsupported")])
  func inboxListDropsUnreadableCard(field: String, value: String) throws {
    let golden = try Self.decode(InboxList.self, "inbox.list.json")
    #expect(golden.cards.count >= 3)
    let decoded = try JSONDecoder().decode(InboxList.self, from: Self.inboxList(card: 0, field: field, value: value))
    #expect(decoded.cards == Array(golden.cards.dropFirst()))
  }

  @Test("Inbox list: a broken card still rejects the whole list")
  func inboxListRejectsBrokenCard() throws {
    for (field, value) in [("kind", nil), ("version", ""), ("kind", 3), ("text", nil)] as [(String, Any?)] {
      let body = try Self.inboxList(card: 1, field: field, value: value)
      #expect(throws: (any Error).self, "\(field)") { _ = try JSONDecoder().decode(InboxList.self, from: body) }
    }
    // An unknown kind does not excuse a broken field next to it.
    let unknownKind = try Self.inboxList(card: 1, field: "kind", value: "summary")
    var body = try #require(try JSONSerialization.jsonObject(with: unknownKind) as? [String: Any])
    var cards = try #require(body["cards"] as? [[String: Any]])
    cards[1]["version"] = ""
    body["cards"] = cards
    let data = try JSONSerialization.data(withJSONObject: body)
    #expect(throws: (any Error).self) { _ = try JSONDecoder().decode(InboxList.self, from: data) }
  }

  /// The golden Merge list or card answer with `checked` replaced in the Merge of its first card.
  static func mergeBody(_ name: String, checked: Any, kind: String? = nil) throws -> Data {
    var body = try #require(try JSONSerialization.jsonObject(with: body(name)) as? [String: Any])
    let single = body["card"] as? [String: Any]
    var cards = try #require(body["cards"] as? [[String: Any]] ?? single.map { [$0] })
    var merge = try #require(cards[0]["merge"] as? [String: Any])
    merge["checked"] = checked
    cards[0]["merge"] = merge
    if let kind { cards[0]["kind"] = kind }
    if body["cards"] != nil { body["cards"] = cards } else { body["card"] = cards[0] }
    return try JSONSerialization.data(withJSONObject: body)
  }

  @Test("Inbox Merge: the result card of a thread ready to merge carries its Merge in the list and alone")
  func inboxMergeCarried() throws {
    let list = try Self.decode(InboxList.self, "inbox.list.merge.json")
    #expect(list.cards.map { $0.merge == nil } == [false, true])
    let merge = try #require(list.cards.first?.merge)
    #expect(merge.name == "Export invoice CSV files" && merge.coordinatorId == "demo-inbox-coordinator")
    #expect(merge.checked == "4b8e1d6a3f9c2e7b5a0d8f1c6e3b9a2d7f4c0e5b")
    #expect(list.cards.first?.kind == .result)
    let one = try Self.decode(InboxCardResponse.self, "inbox.card.merge.json")
    #expect(one.card?.merge == merge)
  }

  @Test("Inbox Merge: a `checked` that is not a full lowercase SHA rejects the list, also next to an unknown kind")
  func inboxMergeRejectsBadChecked() throws {
    let sha = "4b8e1d6a3f9c2e7b5a0d8f1c6e3b9a2d7f4c0e5b"
    for checked in [String(sha.prefix(7)), sha + "0", sha.uppercased(), 7] as [Any] {
      for kind in [nil, "summary"] as [String?] {
        let list = try Self.mergeBody("inbox.list.merge.json", checked: checked, kind: kind)
        #expect(throws: (any Error).self, "\(checked) \(kind ?? "result")") {
          _ = try JSONDecoder().decode(InboxList.self, from: list)
        }
      }
      let one = try Self.mergeBody("inbox.card.merge.json", checked: checked)
      #expect(throws: (any Error).self, "\(checked)") {
        _ = try JSONDecoder().decode(InboxCardResponse.self, from: one)
      }
    }
  }

  @Test("Inbox card: an unknown kind in `GET /api/inbox/:id` still rejects the answer (one item, nothing to keep)")
  func inboxCardResponseStaysStrict() throws {
    var card = try #require(try JSONSerialization.jsonObject(with: Self.body("inbox.card.json")) as? [String: Any])
    var inner = try #require(card["card"] as? [String: Any])
    inner["kind"] = "summary"
    card["card"] = inner
    let data = try JSONSerialization.data(withJSONObject: card)
    #expect(throws: (any Error).self) { _ = try JSONDecoder().decode(InboxCardResponse.self, from: data) }
  }
}
