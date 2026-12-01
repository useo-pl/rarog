import Foundation

// The ids of the voice conversation's items that a host may delete later (`deleteItems`). Owner: voice agent.
// Conversation rules: `RealtimeConversation.swift`; the item kinds: `ItemKind`.
//
// Rules:
// - Every tool output (`flush`) and every system item with the host's new content (`syncContent`) goes out with a
//   client id, which OpenAI keeps on the item: `rarogitem` and a number counted in the run. The app's order
//   (`orderByApp`) carries the host's id; without one OpenAI picks it.
// - `Handlers.itemAdded` reports each item once, when OpenAI confirms it: a system item and a tool output on
//   `conversation.item.added` (never on `conversation.item.done`, which repeats it), a tool call on
//   `response.output_item.added`, the start of the call's item. A call and its output carry the call id. The
//   output's call id comes from the record of the client id it went out with, and the echo's `call_id` only when
//   the record has none, so each output pairs with its own call whatever order the results and the confirmations
//   come in.
// - Items of every response are reported, also of one a cut dropped and of an app response whose call did not run:
//   they stand in the conversation at OpenAI until deleted.

extension RealtimeConversation {
  /// The client ids minted in this run and the call of each tool output sent with one.
  struct ItemIds {
    private(set) var minted = 0
    private var outputCalls: [String: String] = [:]

    /// A new client id for a system item.
    mutating func next() -> String {
      minted += 1
      return "rarogitem\(minted)"
    }

    /// A new client id for the output of call `callId`, recorded with it.
    mutating func output(callId: String) -> String {
      let id = next()
      outputCalls[id] = callId
      return id
    }

    /// The call of the tool output that went out with client id `id`.
    func callId(ofOutput id: String) -> String? { outputCalls[id] }
  }

  /// OpenAI confirmed an item the host may delete: `Handlers.itemAdded` with the call id of a call or an output.
  func itemConfirmed(id: String, kind: ItemKind, callId: String?) {
    let call = kind == .functionOutput ? itemIds.callId(ofOutput: id) ?? callId : callId
    handlers.itemAdded(id, kind, call)
  }
}
