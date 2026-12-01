import Foundation
@testable import RarogUI
import Testing

// The ids of conversation items (`RealtimeConversation+Items.swift`): the client's id on every tool output and
// system item the conversation sends, `Handlers.itemAdded` for system items, tool calls and tool outputs as OpenAI
// confirms them, with the call id that pairs an output with its call, and `deleteItems` on the ids the host learned.
// Fakes: `RealtimeHarness` (sockets, audio, clock); the rig builds its own conversation from the harness's
// dependencies, with a read tool whose results the test releases one by one. Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// An item the conversation reported through `Handlers.itemAdded`.
private struct Added: Equatable {
  let id: String
  let kind: RealtimeConversation.ItemKind
  let callId: String?
}

/// What the rig's handlers and read tool saw.
@MainActor
private final class ItemsLog {
  var added: [Added] = []
  /// The host's new content for the next order, taken once.
  var update: String?
  /// The held reads by their `session` argument.
  var reads: [String: CheckedContinuation<String, Never>] = [:]
  /// Each call item reported (`item <call id>`) and each action asked (`action <session>`), in order.
  var sequence: [String] = []
}

/// A conversation on the harness's fakes, with `read_probe`: work that waits until the test releases its result.
@MainActor
private final class ItemsRig {
  let h: RealtimeHarness
  let log = ItemsLog()
  let conversation: RealtimeConversation

  init() {
    let log = log
    let read = RealtimeToolSpec(
      name: "read_probe", schema: ["type": "function", "name": "read_probe"], tally: nil,
      action: { arguments in
        let session = RealtimeConversation.argument(arguments, "session") ?? ""
        log.sequence.append("action \(session)")
        return .work(checking: true) { await withCheckedContinuation { log.reads[session] = $0 } }
      })
    h = RealtimeHarness(speech: SpeechFakeKeys(), tools: [read])
    var handlers = h.conversation.handlers
    handlers.itemAdded = { id, kind, callId in
      log.added.append(Added(id: id, kind: kind, callId: callId))
      if kind == .functionCall { log.sequence.append("item \(callId ?? "")") }
    }
    var content = h.conversation.content
    content.update = {
      defer { log.update = nil }
      return log.update
    }
    conversation = RealtimeConversation(dependencies: h.conversation.dependencies, content: content, handlers: handlers)
  }

  func ready() async {
    conversation.start()
    #expect(await eventually { h.sockets.count == 1 })
    h.speechSocket.open()
    h.socket.open()
    h.socket.reply(#"{"type":"session.updated","session":{}}"#)
    #expect(await eventually { conversation.phase == .listening })
  }

  /// A kept utterance, and its answer ordered after the turn grace (with the host's update first, when it has one).
  func utterance(_ item: String = "in1") {
    h.socket.reply(RealtimeSample.speechStarted)
    h.socket.reply(RealtimeSample.speechStopped)
    h.socket.reply(RealtimeSample.committed(item))
    h.scheduler.advance(RealtimeTurnGrace.seconds)
  }

  /// Response `response` calls `read_probe` for `session` as call `callId`: the call item, then its arguments.
  func read(_ response: String, callId: String, session: String) {
    h.socket.reply(Items.callItem(response, id: "fc_\(callId)", callId: callId, name: "read_probe"))
    h.socket.reply(
      RealtimeSample.call(response, id: callId, name: "read_probe", arguments: #"{"session":"\#(session)"}"#))
  }

  /// Releases the held read of `session` with `result`.
  func release(_ session: String, _ result: String) async {
    #expect(await eventually { log.reads[session] != nil })
    log.reads.removeValue(forKey: session)?.resume(returning: result)
  }

  /// The items of every `conversation.item.create` sent, in order.
  var createdItems: [[String: Any]] {
    h.socket.sent("conversation.item.create").compactMap { $0["item"] as? [String: Any] }
  }

  var outputs: [[String: Any]] { createdItems.filter { $0["type"] as? String == "function_call_output" } }
  var systemItems: [[String: Any]] { createdItems.filter { $0["role"] as? String == "system" } }
}

/// Server events about conversation items.
private enum Items {
  static func encoded(_ object: [String: Any]) -> String { SpeechSample.encoded(object) }

  /// A tool call item of a response begins.
  static func callItem(_ response: String, id: String, callId: String, name: String) -> String {
    encoded([
      "type": "response.output_item.added", "response_id": response, "output_index": 0,
      "item": ["id": id, "type": "function_call", "call_id": callId, "name": name, "arguments": ""] as [String: Any],
    ])
  }

  /// OpenAI confirms an item joined the conversation (`type`: `conversation.item.added` or `conversation.item.done`).
  static func confirmed(_ item: [String: Any], type: String = "conversation.item.added") -> String {
    encoded(["type": type, "previous_item_id": NSNull(), "item": item])
  }

  static func system(_ id: String, _ text: String) -> [String: Any] {
    ["id": id, "type": "message", "status": "completed", "role": "system",
     "content": [["type": "input_text", "text": text]]]
  }

  /// The echo of a tool output; `callId` `nil`: an echo that names no call.
  static func output(_ id: String, callId: String?, _ output: String) -> [String: Any] {
    var item: [String: Any] = ["id": id, "type": "function_call_output", "output": output]
    if let callId { item["call_id"] = callId }
    return item
  }
}

@Suite("voice conversation: ids of conversation items")
@MainActor
struct RealtimeConversationItemsTests {
  @Test("every tool output and every system item the conversation sends carries a client id, unique in the run")
  func clientIds() async throws {
    let r = ItemsRig()
    await r.ready()
    r.log.update = "Session atlas finished."
    r.utterance()
    let system = try #require(r.systemItems.last)
    let systemId = try #require(system["id"] as? String)
    #expect(!systemId.isEmpty)
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.read("r1", callId: "c1", session: "a")
    r.read("r1", callId: "c2", session: "b")
    r.h.socket.reply(RealtimeSample.done("r1"))
    await r.release("a", "result a")
    await r.release("b", "result b")
    #expect(await eventually { r.outputs.count == 2 })
    let outputIds = r.outputs.compactMap { $0["id"] as? String }
    #expect(outputIds.count == 2)
    #expect(Set(outputIds + [systemId]).count == 3, "each item has its own id")
    // The host's own id on an app order stays as given.
    r.h.socket.reply(RealtimeSample.created("r2"))
    r.h.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { r.conversation.atThreadBoundary })
    #expect(r.conversation.orderByApp("Report.", id: "rarogsys1"))
    #expect(r.systemItems.last?["id"] as? String == "rarogsys1")
  }

  @Test("itemAdded carries the call id for a tool call and for its output, none for a system item")
  func itemAddedKinds() async throws {
    let r = ItemsRig()
    await r.ready()
    r.log.update = "Session atlas finished."
    r.utterance()
    let systemId = try #require(r.systemItems.last?["id"] as? String)
    // A user's audio message and an assistant message are not items the host deletes.
    r.h.socket.reply(Items.confirmed(["id": "in1", "type": "message", "role": "user", "content": [] as [Any]]))
    r.h.socket.reply(Items.confirmed(Items.system(systemId, "Session atlas finished.")))
    #expect(r.log.added == [Added(id: systemId, kind: .system, callId: nil)])
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.read("r1", callId: "c1", session: "a")
    #expect(r.log.added.last == Added(id: "fc_c1", kind: .functionCall, callId: "c1"))
    r.h.socket.reply(RealtimeSample.done("r1"))
    await r.release("a", "result a")
    #expect(await eventually { r.outputs.count == 1 })
    let outputId = try #require(r.outputs.first?["id"] as? String)
    r.h.socket.reply(Items.confirmed(Items.output(outputId, callId: "c1", "result a")))
    // The item's done event repeats nothing.
    r.h.socket.reply(Items.confirmed(Items.system(systemId, "Session atlas finished."), type: "conversation.item.done"))
    r.h.socket.reply(Items.confirmed(Items.output(outputId, callId: "c1", "result a"), type: "conversation.item.done"))
    #expect(
      r.log.added == [
        Added(id: systemId, kind: .system, callId: nil),
        Added(id: "fc_c1", kind: .functionCall, callId: "c1"),
        Added(id: outputId, kind: .functionOutput, callId: "c1"),
      ])
  }

  @Test("two reads that end in the reverse order: each output pairs with its own call")
  func reverseOrderPairs() async throws {
    let r = ItemsRig()
    await r.ready()
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.read("r1", callId: "c1", session: "a")
    r.read("r1", callId: "c2", session: "b")
    r.h.socket.reply(RealtimeSample.done("r1"))
    await r.release("b", "result b")
    await r.release("a", "result a")
    #expect(await eventually { r.outputs.count == 2 })
    var sentOutput: [String: (id: String, output: String)] = [:]
    for item in r.outputs {
      let callId = try #require(item["call_id"] as? String)
      sentOutput[callId] = (try #require(item["id"] as? String), item["output"] as? String ?? "")
    }
    #expect(sentOutput["c1"]?.output == "result a")
    #expect(sentOutput["c2"]?.output == "result b")
    let first = try #require(sentOutput["c1"]?.id)
    let second = try #require(sentOutput["c2"]?.id)
    // OpenAI confirms the second output first, and one echo names no call: the pairs still hold.
    r.h.socket.reply(Items.confirmed(Items.output(second, callId: "c2", "result b")))
    r.h.socket.reply(Items.confirmed(Items.output(first, callId: nil, "result a")))
    let outputs = r.log.added.filter { $0.kind == .functionOutput }
    #expect(
      outputs == [
        Added(id: second, kind: .functionOutput, callId: "c2"),
        Added(id: first, kind: .functionOutput, callId: "c1"),
      ])
    #expect(r.log.added.filter { $0.kind == .functionCall }.map(\.callId) == ["c1", "c2"])
    // A host learns of each call before its action is asked, so it can tie the action to the call.
    #expect(r.log.sequence == ["item c1", "action a", "item c2", "action b"])
  }

  @Test("deleteItems sends conversation.item.delete for each id the host learned from itemAdded")
  func deleteLearnedIds() async throws {
    let r = ItemsRig()
    await r.ready()
    r.log.update = "Session atlas finished."
    r.utterance()
    let systemId = try #require(r.systemItems.last?["id"] as? String)
    r.h.socket.reply(Items.confirmed(Items.system(systemId, "Session atlas finished.")))
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.read("r1", callId: "c1", session: "a")
    r.h.socket.reply(RealtimeSample.done("r1"))
    await r.release("a", "result a")
    #expect(await eventually { r.outputs.count == 1 })
    let outputId = try #require(r.outputs.first?["id"] as? String)
    r.h.socket.reply(Items.confirmed(Items.output(outputId, callId: "c1", "result a")))
    let learned = r.log.added.filter { $0.kind != .functionCall }.map(\.id)
    #expect(learned == [systemId, outputId])
    r.conversation.deleteItems(learned)
    let deleted = r.h.socket.sent("conversation.item.delete").compactMap { $0["item_id"] as? String }
    #expect(deleted == learned)
  }
}
