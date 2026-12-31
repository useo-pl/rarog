import Foundation
import RarogContract
import RarogCore

// Google Vertex in the voice conversation across sessions: a session whose conversation is from Vertex drops out and
// the rest goes on. Owner: voice agent. The rule itself is `AppState.voiceAgentAccess(_:)`.
//
// - Every text about a session goes to the model through its row (`VoiceAgentSessionList.rows`), and only an open
//   session has one. What waited for an answer (`read_sessions`, `ask_session`, `check_open_requests`, a report's
//   turn) looks again when the answer came (``VoiceAgentSessionsHost/isOpen(_:)``).
// - Not known for a moment: the session has no row and its news waits on the board and in the loop
//   (`VoiceAgentSessionsBoard`, `VoiceAgentSessionsHost+Loop.swift`). Its read, the discussed session and a waiting
//   prompt stay, so an ordinary session loses nothing.
// - From Vertex: all of it goes (``VoiceAgentSessionsHost/leaveClosedSessions()``), and with the loop the items that
//   hold its turns leave the conversation at OpenAI.

extension VoiceAgentSessionsHost {
  /// Content of the session may go to the voice agent now.
  func isOpen(_ sessionId: String) -> Bool { backend.voiceAgentAccess(sessionId) == .open }

  private func isClosed(_ sessionId: String) -> Bool { backend.voiceAgentAccess(sessionId) == .closed }

  /// The app state changed: sessions known to be from Google Vertex leave this conversation. Its board loses them with
  /// the next picture (`VoiceAgentSessionsHost+Notes.swift`).
  func leaveClosedSessions() {
    if let report = loopRun.report, isClosed(report.event.sessionId) {
      loopRun.report = nil
      port?.deleteItems([report.itemId])
      restore(report)
    }
    var known = Set(reads.keys)
    let named = [
      discussion.session?.sessionId, discussion.reported?.sessionId, prompts.prompt?.sessionId,
      loopRun.sentence?.sessionId,
    ]
    known.formUnion(named.compactMap(\.self))
    known.formUnion(context.entries.flatMap(\.content))
    known.formUnion(loopRun.lines.map(\.sessionId))
    known.formUnion(loopRun.pickUps.map(\.sessionId))
    let closed = known.filter { isClosed($0) }
    guard !closed.isEmpty else { return }
    for sessionId in closed {
      reads[sessionId] = nil
      discussion.leave(sessionId)
    }
    if let prompt = prompts.prompt, closed.contains(prompt.sessionId) {
      prompts.drop()
      trace("voice-agent: prompt dropped (vertex)")
    }
    loopRun.lines.removeAll { closed.contains($0.sessionId) }
    loopRun.pickUps.removeAll { closed.contains($0.sessionId) }
    if let sentence = loopRun.sentence, closed.contains(sentence.sessionId) { loopRun.sentence = nil }
    let gone = context.leave(closed)
    deleteFromContext(gone.deleted)
    for sessionId in gone.left { reads[sessionId] = nil }
    trace("voice-agent: \(count(closed.count, "session")) left (vertex)")
  }
}
