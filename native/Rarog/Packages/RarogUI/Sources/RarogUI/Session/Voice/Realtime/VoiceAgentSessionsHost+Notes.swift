import Foundation
import RarogContract
import RarogCore

// Notes of the voice loop across sessions: each change of a session reaches the model as one line of a
// `<session-update>` block before the next response the conversation orders. Owner: voice agent. Only with the loop
// (`VoiceAgentSessionsHost.loop`); without it ``VoiceAgentSessionsHost/sessionsChanged(_:)`` only takes out the
// sessions from Google Vertex (`VoiceAgentSessionsHost+Vertex.swift`) and the content's `update` gives `nil`.
//
// - Sources: the owner's app state (``VoiceAgentSessionsHost/sessionsChanged(_:)``) and every successful catalog read
//   (the opening list and the read before each tool). Which sessions are in scope, their `asksOwner` and
//   `conversation` come from the last catalog read; their list state and dialog from the app state.
// - `board` holds the catalog sessions the app has, a picture of the whole set each time (`VoiceAgentSessionsBoard`).
//   The app's sessions outside the last catalog read go to `outside`, never to the model: a change of such a session
//   waits for the next catalog read. A read that lists the session moves its line to `board` with its state (the
//   pending change and the moment it began, the event waiting in the queue), so the board's rules hold for it from
//   then on: the window from the change's real start, one event per session, the event dropped when the session works
//   again, its dialog goes or its conversation changes. A listed session with nothing pending and nothing waiting
//   starts from the catalog picture as its baseline. A read without the session drops its waiting event.
// - `update` (``VoiceAgentSessionsHost/notes()``) first settles what held for the board's window, then gives one line
//   per event not given yet, oldest first: `<handle> <project> · <name>: <change>` under
//   `VoiceAgentLoopText.updateHeader`, as the gate's harness builds it. An event given once does not come back; a
//   later change of the same session is a new event. A session the conversation has no handle for gets the next one
//   (`VoiceAgentHandles`), as a catalog read would give it. Nothing goes while a tool would be refused
//   (``VoiceAgentSessionsHost/blocked()``).
// - A line of a session that is not open to the voice agent now (Google Vertex) waits, the board's and the loop's own.
// - The notes take nothing from the board's queue: a waiting event stays for the delivery of its report.
// - The loop's own deliveries leave lines for the next note (`VoiceAgentSessionsHost+Loop.swift`): a session whose news
//   the app spoke itself gets its line with `VoiceAgentLoopText.appSaid`, and a report that turned into a note gets its
//   plain line. They come first, before the board's events.

/// The lines of the next note and what giving them marks (``VoiceAgentSessionsHost/pendingNotes()``).
struct PendingNotes: Sendable, Equatable {
  /// The lines of the `<session-update>` block, in order.
  let lines: [String]
  /// The board events the note gives.
  let events: [VoiceAgentSessionEvent]
  /// The sessions whose current list state the model hears in it.
  let heard: [String]
  /// The loop's waiting lines it carries.
  let waiting: [VoiceAgentLoopRun.Line]
}

extension VoiceAgentSessionsHost {
  /// The owner's app state changed. With the loop and after a catalog read, the board sees the new picture, and the
  /// queue may deliver (`VoiceAgentSessionsHost+Loop.swift`).
  func sessionsChanged(_ state: AppState) {
    leaveClosedSessions()
    guard loop else { return }
    observe(state, at: now())
    pump()
  }

  /// A catalog read succeeded: the scope is the new catalog. A session that was outside moves to the board with its
  /// line when the catalog lists it; its waiting event is dropped when the catalog does not.
  func catalogRead(_ rows: [CompanionSessions.Row]) {
    guard loop else { return }
    let moment = now()
    outside.advance(to: moment)
    catalog = rows
    unjudged = Set(board.lines.keys).subtracting(rows.map(\.id)).filter { backend.voiceAgentAccess($0) == .unknown }
    board.adopt(Set(rows.map(\.id)), from: &outside)
    let held = outside.queue
    observe(backend.state, at: moment)
    let dropped = outside.queue.filter { held.contains($0) }
    if !dropped.isEmpty { outside.delivered(.appSentence(dropped)) }
  }

  /// The `<session-update>` item with the changes not given yet; `nil` = none, no loop, or the tools are refused.
  func notes() -> String? {
    guard let pending = pendingNotes() else { return nil }
    give(pending)
    return pending.lines.isEmpty ? nil : Self.updateItem(pending.lines)
  }

  /// What the next note gives: the lines of the loop's own deliveries still waiting (``VoiceAgentLoopRun/lines``),
  /// then one line per board event not given yet, oldest first. `nil` = nothing, no loop, or the tools are refused.
  /// Nothing counts as given until ``give(_:)``.
  func pendingNotes() -> PendingNotes? {
    guard loop, blocked() == nil, let catalog else { return nil }
    let moment = now()
    board.advance(to: moment)
    noted.removeAll { !board.queue.contains($0) }
    let fresh = board.queue.filter { !noted.contains($0) && isOpen($0.sessionId) }.sorted { $0.since < $1.since }
    let waiting = loopRun.lines.filter { isOpen($0.sessionId) }
    guard !fresh.isEmpty || !waiting.isEmpty else { return nil }
    var lines = waiting.map(\.text)
    var heard: [String] = []
    if !fresh.isEmpty {
      let rows = VoiceAgentSessionList.rows(catalog: catalog, state: backend.state, handles: &handles, now: moment)
      for event in fresh {
        guard let row = rows.first(where: { $0.sessionId == event.sessionId }) else { continue }
        lines.append(Self.updateLine(event, row: row))
        heard.append(event.sessionId)
      }
    }
    return PendingNotes(lines: lines, events: fresh, heard: heard, waiting: waiting)
  }

  /// The lines of `pending` reached the model: its events count as given, and the waiting lines it carried are gone.
  func give(_ pending: PendingNotes) {
    for sessionId in pending.heard { board.heard(sessionId) }
    noted += pending.events.filter { !noted.contains($0) }
    for line in pending.waiting {
      if let index = loopRun.lines.firstIndex(of: line) { loopRun.lines.remove(at: index) }
    }
  }

  /// One update item: the header, the `<session-update>` block with `lines`, then `rest` (a report's last turn and its
  /// order, or the dialog order), as the gate's harness builds it.
  static func updateItem(_ lines: [String], rest: [String] = []) -> String {
    ([VoiceAgentLoopText.updateHeader, "<session-update>"] + lines + ["</session-update>"] + rest)
      .joined(separator: "\n")
  }

  /// The update line of `event`, with the handle, project and name of its session's `row`.
  static func updateLine(_ event: VoiceAgentSessionEvent, row: VoiceAgentSessionRow) -> String {
    VoiceAgentLoopText.updateLine(
      handle: row.handle, project: row.project, name: row.name, change: change(event.kind, row: row))
  }

  /// A new conversation or its end: nothing of the old scope, lines or notes stays.
  func resetNotes() {
    catalog = nil
    unjudged = []
    board = VoiceAgentSessionsBoard()
    outside = VoiceAgentSessionsBoard()
    noted = []
  }

  // MARK: - Pictures

  /// One picture for each board: the catalog sessions the app has, and the app's sessions outside the catalog. A
  /// session of which it is not known now whether it is from Google Vertex keeps its line and its waiting event, also
  /// when the server left it out of its catalog for that; then until the next read of the catalog.
  private func observe(_ state: AppState, at moment: Date) {
    guard let catalog else { return }
    let listed = Set(catalog.map(\.id))
    let held = listed.union(board.lines.keys).filter { id in
      guard let session = state.sessions[id] else { return false }
      switch state.voiceAgentAccess(session) {
      case .unknown: return true
      case .open: return unjudged.contains(id)
      case .closed: return false
      }
    }
    let rows = VoiceAgentSessionList.rows(catalog: catalog, state: state, handles: &handles, now: moment)
    board.observe(
      rows.map {
        VoiceAgentSessionsBoard.Observation(
          sessionId: $0.sessionId, state: $0.state, asksOwner: $0.asksOwner, dialog: $0.dialog,
          conversation: conversations[$0.sessionId])
      }, held: held, at: moment)
    outside.observe(
      state.listOrder.filter { !listed.contains($0.id) }.map {
        let listState = VoiceAgentListState.of($0, in: state)
        return VoiceAgentSessionsBoard.Observation(
          sessionId: $0.id, state: listState, dialog: listState == .dialog ? VoiceAgentSessionList.dialog($0) : nil)
      }, at: moment)
    noted.removeAll { !board.queue.contains($0) }
  }

  /// The change words of an event; a dialog as the row shows it now, else as the event caught it.
  private static func change(_ kind: VoiceAgentSessionEvent.Kind, row: VoiceAgentSessionRow) -> String {
    switch kind {
    case .turnEnded: return VoiceAgentLoopText.finished
    case .asksOwner: return VoiceAgentLoopText.asksUser
    case .failed: return VoiceAgentLoopText.failed
    case .dialog(let caught):
      let dialog = row.dialog ?? caught
      if let line = dialog.line { return VoiceAgentLoopText.dialogChange(kind: dialog.kind, line: line) }
      // Without its first line the words end at the kind, without the colon that would introduce it.
      return String(VoiceAgentLoopText.dialogChange(kind: dialog.kind, line: "").dropLast(2))
    }
  }
}
