import Foundation

// What the voice loop keeps of sessions' turns in the conversation at OpenAI: the items that carry turns, which
// sessions each one holds, and their deletion through the port (`VoiceAgentConversationPort.deleteItems`). Owner:
// voice agent. Only with the loop (`VoiceAgentSessionsHost.loop`); without it nothing here runs, every item stays and
// every read record stays. The rule stands in ``VoiceAgentContext``, apart from the host, so its tests need no host.
//
// - Items: the output of a kept `read_sessions` call holds the sessions it read; the system item of a heard report
//   (`rarogapp<n>`, `VoiceAgentSessionsHost+Loop.swift`) holds its session. A read knows its own call id from
//   the call's moment (`RealtimeToolTurn.callId`), so two reads of one response never swap outputs. The output's id
//   comes with the core's `itemAdded` of the output, which carries its call id. A read without a call id is not
//   tracked: its item stays, and the history limit of the session (`RealtimeInstructions.historyLimit`) bounds what
//   stays.
// - A newer read of a session, or a heard report about it, holds its newest turns: older items let go of that session.
// - The conversation moves on: when it discusses another session than the one it discussed last (a `discuss_session`,
//   a read of exactly one handle, a heard report), every item lets go of the previous session, and the previous
//   session's read record goes when an item held it. `discuss_session` of that session then asks for a new read. A
//   session the conversation never discussed stays in its items; the line of every session on the board stays.
// - An item that holds no session any more is deleted; an output OpenAI has not confirmed yet is deleted when it is.
//   Only the output goes, its call stays (the model no longer knows the result).
// - Standby (`VoiceAgentSessionsHost+Standby.swift`): when the conversation goes on standby, every item lets go of the
//   sessions other than the discussed one, and their read records go.
// - A report not heard or dropped by the name check changes nothing here: it deletes its own item and restores the
//   previous read record and discussed session (`VoiceAgentSessionsHost+Loop.swift`).

/// The items of one conversation that hold sessions' turns, and the session the conversation discusses.
struct VoiceAgentContext: Sendable, Equatable {
  /// One item that holds turns of `sessions`.
  struct Entry: Sendable, Equatable {
    var sessions: Set<String>
    /// Every session whose turns stand in the item's text, also one it let go of for a newer read.
    let content: Set<String>
    /// The tool call of a read; `nil` for a report.
    let callId: String?
    /// The item's id at OpenAI; `nil` until OpenAI confirms a read's output.
    var itemId: String?
  }

  private(set) var entries: [Entry] = []
  /// The session the conversation discussed last; `nil` before the first.
  private(set) var focus: String?
  /// Reads that let go of every session before OpenAI confirmed their output: the output goes once it is confirmed.
  private var retired: Set<String> = []

  /// OpenAI confirmed the output of `callId` as item `itemId`: the ids to delete now.
  mutating func outputAdded(_ itemId: String, callId: String?) -> [String] {
    guard let callId else { return [] }
    if retired.remove(callId) != nil { return [itemId] }
    if let index = entries.firstIndex(where: { $0.callId == callId && $0.itemId == nil }) {
      entries[index].itemId = itemId
    }
    return []
  }

  /// A kept read (`callId`) or a heard report (`itemId`) holds the newest turns of `sessions`: older items let go of
  /// them. Without a call id and an item id the new item is not tracked. The ids to delete now.
  mutating func add(_ sessions: Set<String>, callId: String?, itemId: String?) -> [String] {
    let gone = release(sessions)
    if callId != nil || itemId != nil { entries.append(Entry(sessions: sessions, content: sessions, callId: callId, itemId: itemId)) }
    return gone
  }

  /// The conversation discusses `session`. When it discussed another one last, every item lets go of that one: the
  /// ids to delete now, and the previous session when an item held it (its read record goes).
  mutating func focus(on session: String) -> (deleted: [String], left: String?) {
    defer { focus = session }
    guard let previous = focus, previous != session else { return ([], nil) }
    let held = entries.contains { $0.sessions.contains(previous) }
    return (release([previous]), held ? previous : nil)
  }

  /// `sessions` left the conversation (Google Vertex): every item with their text goes whole, also with other sessions
  /// in it, because OpenAI deletes only whole items. The ids to delete now, and the other sessions whose newest turns
  /// went with them (their read records go, so the model reads them again).
  mutating func leave(_ sessions: Set<String>) -> (deleted: [String], left: Set<String>) {
    if let last = focus, sessions.contains(last) { focus = nil }
    let left = entries.filter { !$0.content.isDisjoint(with: sessions) }.reduce(into: Set()) { $0.formUnion($1.sessions) }
    return (remove { !$0.content.isDisjoint(with: sessions) }, left.subtracting(sessions))
  }

  /// The conversation goes on standby: every item lets go of the sessions other than `kept`. The ids to delete now,
  /// and the sessions an item held (their read records go).
  mutating func keepOnly(_ kept: String?) -> (deleted: [String], left: Set<String>) {
    var others = Set(entries.flatMap(\.sessions))
    if let kept { others.remove(kept) }
    return (release(others), others)
  }

  /// Every item lets go of `sessions`; an item left with none goes: its id when OpenAI confirmed it, otherwise its call
  /// waits in ``retired``.
  private mutating func release(_ sessions: Set<String>) -> [String] {
    for index in entries.indices { entries[index].sessions.subtract(sessions) }
    return remove { $0.sessions.isEmpty }
  }

  /// The items that match leave the conversation: the ids OpenAI confirmed; the call of another waits in ``retired``.
  private mutating func remove(_ matches: (Entry) -> Bool) -> [String] {
    let gone = entries.filter(matches)
    entries.removeAll(where: matches)
    retired.formUnion(gone.filter { $0.itemId == nil }.compactMap(\.callId))
    return gone.compactMap(\.itemId)
  }
}

extension VoiceAgentSessionsHost {
  func itemAdded(id: String, kind: RealtimeConversation.ItemKind, callId: String?) {
    guard loop else { return }
    standbyItemAdded(id: id, kind: kind, callId: callId)
    switch kind {
    case .functionOutput:
      deleteFromContext(context.outputAdded(id, callId: callId))
    case .functionCall, .system:
      break
    }
  }

  /// A kept read (`callId`) or a heard report (`itemId`) holds the newest turns of `sessionIds`.
  func keepInContext(_ sessionIds: [String], callId: String?, itemId: String?) {
    guard loop else { return }
    deleteFromContext(context.add(Set(sessionIds), callId: callId, itemId: itemId))
  }

  /// The conversation discusses `sessionId` now: the session it discussed before leaves the context with its read
  /// record.
  func focusContext(on sessionId: String) {
    guard loop else { return }
    let moved = context.focus(on: sessionId)
    deleteFromContext(moved.deleted)
    if let left = moved.left { reads[left] = nil }
  }

  /// The conversation goes on standby: only the discussed session's turns stay, the read records of the others go.
  func trimContextForStandby() {
    guard loop else { return }
    let trimmed = context.keepOnly(discussion.session?.sessionId)
    deleteFromContext(trimmed.deleted)
    for left in trimmed.left { reads[left] = nil }
  }

  func deleteFromContext(_ ids: [String]) {
    guard !ids.isEmpty else { return }
    port?.deleteItems(ids)
  }
}
