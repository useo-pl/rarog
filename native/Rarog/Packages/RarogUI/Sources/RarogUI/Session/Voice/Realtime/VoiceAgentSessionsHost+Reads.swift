import Foundation
import RarogContract
import RarogCore

// Reading sessions' turns in the voice conversation across sessions: `read_sessions` and the one function that reads
// sessions and keeps their read records. Owner: voice agent. The text of a result and the filter stand in
// `VoiceAgentSessionReads.swift`; the pointing that follows a read in `VoiceAgentSessionsHost+Discussion.swift`.
//
// - ``VoiceAgentSessionsHost/fetchTurns(of:count:)`` reads the given rows one after another through the turns route
//   (`GET /api/sessions/<id>/companion/turns`) and keeps nothing. It checks ``VoiceAgentSessionsHost/blocked()``
//   before every request and at every answer, and ends the conversation when a session read in it answers with a new
//   `conversation`. Any refused session refuses the whole read, and so does one that is not open to the voice agent
//   when the answers are in (Google Vertex, `VoiceAgentSessionsHost+Vertex.swift`).
// - ``VoiceAgentSessionsHost/readTurns(of:count:since:)`` is the read of a tool: a read that a cut overtook since the
//   call's start is dropped: no read record (its mark would let the agent pick up a result it did not see) and nothing
//   for the discussed session. Otherwise every session gets its record (``VoiceAgentSessionRead``) at once, after the
//   last answer, and counts toward the conversation's reads. The voice loop's report fetches its turn the same way and
//   keeps its record only once its order went out (`VoiceAgentSessionsHost+Loop.swift`).
// - `read_sessions` takes handles or a filter on the list the catalog read before the tool gave; a read of exactly one
//   handle points at that session, every other read clears the discussed session. With the loop a kept read holds its
//   sessions in the conversation's context, and a read that points at another session moves the context on
//   (`VoiceAgentSessionsHost+Context.swift`).
// - `client.log`: `voice-agent: read <n> sessions, <m> reads in this conversation`, `voice-agent: read dropped (cut)`
//   and `voice-agent: read refused (<code>)`, without the sessions.

extension VoiceAgentSessionsHost {
  /// One session's answer of the turns route, next to its row of the list.
  typealias SessionTurns = (row: VoiceAgentSessionRow, turns: CompanionTurns)

  /// The outcome of ``readTurns(of:count:since:)``.
  enum TurnsRead {
    /// Every session answered and no cut came: the records are kept.
    case kept([SessionTurns])
    /// Every session answered, but a cut came since the call's start: nothing is kept.
    case dropped([SessionTurns])
    /// A session was refused or the conversation may not ask Rarog: the fixed sentence with its `client.log` code.
    case refused(output: String, code: String)
  }

  /// The outcome of ``fetchTurns(of:count:)``.
  enum TurnsFetch {
    /// Every session answered.
    case answers([SessionTurns])
    /// A session was refused or the conversation may not ask Rarog: the fixed sentence with its `client.log` code.
    case refused(output: String, code: String)
  }

  /// Reads the last `count` turns of each of `rows`, in order, and keeps nothing.
  func fetchTurns(of rows: [VoiceAgentSessionRow], count: Int) async -> TurnsFetch {
    var answers: [SessionTurns] = []
    for row in rows {
      if let refusal = blocked() { return .refused(output: refusal.output, code: refusal.code) }
      switch await backend.loadCompanionTurns(sessionId: row.sessionId, count: count) {
      case let .turns(turns):
        // Checked at each answer: a failed read of a later session must not keep a conversation that holds the
        // left conversation's turns.
        if let refusal = blocked() { return .refused(output: refusal.output, code: refusal.code) }
        if let earlier = reads[row.sessionId], earlier.conversation != turns.conversation {
          return .refused(output: endForNewConversation(), code: Refusal.newConversation.code)
        }
        guard isOpen(row.sessionId) else { return Self.closedRead }
        answers.append((row, turns))
      case .outsideCatalog: return .refused(output: Self.unknownHandles([row.handle]), code: "unknown-handle")
      case .disabled: return .refused(output: Refusal.off.output, code: Refusal.off.code)
      case .loggedOut, .cancelled: return .refused(output: Refusal.unreachable.output, code: Refusal.unreachable.code)
      case .failed: return .refused(output: Refusal.turnsFailed.output, code: Refusal.turnsFailed.code)
      }
    }
    // A session read first can close while a later one is read.
    guard answers.allSatisfy({ isOpen($0.row.sessionId) }) else { return Self.closedRead }
    return .answers(answers)
  }

  /// A session of the read is not open to the voice agent any more (Google Vertex).
  private static var closedRead: TurnsFetch {
    .refused(output: RealtimeConversation.toolError(VoiceAgentToolText.sessionClosedSentence), code: "session-closed")
  }

  /// The read record of one session's turns answer.
  static func record(of answer: SessionTurns) -> VoiceAgentSessionRead {
    VoiceAgentSessionRead(
      sessionId: answer.row.sessionId, handle: answer.row.handle, conversation: answer.turns.conversation,
      readMark: answer.turns.readMark, hadMessages: !answer.turns.messages.isEmpty)
  }

  /// Reads the last `count` turns of each of `rows`, in order, for a call that started at cut count `since`, and keeps
  /// a read record of each session when every answer came and no cut overtook the call.
  func readTurns(of rows: [VoiceAgentSessionRow], count: Int, since start: Int) async -> TurnsRead {
    let answers: [SessionTurns]
    switch await fetchTurns(of: rows, count: count) {
    case let .refused(output, code): return .refused(output: output, code: code)
    case let .answers(fetched): answers = fetched
    }
    // Speech cut in while the turns were read: the conversation drops this result, so the model never gets these
    // turns. No read record (its mark would let the agent pick up a result it did not see).
    guard !discussion.overtaken(since: start) else { return .dropped(answers) }
    for answer in answers { reads[answer.row.sessionId] = Self.record(of: answer) }
    sessionReads += answers.count
    discussion.read(answers.map(\.row.sessionId))
    return .kept(answers)
  }

  /// `read_sessions`: the sessions behind the given handles or the filter, read with ``readTurns(of:count:since:)``.
  /// `callId`: the call the action claimed (`nil`: none, the read's item is not tracked).
  func readSessions(_ request: VoiceAgentReadRequest, callId: String? = nil) async -> String {
    let start = discussion.cuts
    if case let .refused(output, code) = await refresh() { return refusedRead(output, code) }
    let picked: [VoiceAgentSessionRow]
    switch request.target {
    case let .handles(given)?:
      let unknown = given.filter { handle in !rows.contains { $0.handle == handle } }
      guard unknown.isEmpty else { return refusedRead(Self.unknownHandles(unknown), "unknown-handle") }
      picked = given.compactMap { handle in rows.first { $0.handle == handle } }
    case let .filter(filter)?:
      picked = VoiceAgentSessionReads.pick(filter, from: rows)
      guard !picked.isEmpty else {
        let output = RealtimeConversation.toolError("No session matches the filter \(filter.rawValue).")
        return refusedRead(output, "no-match")
      }
    case nil:
      let output = RealtimeConversation.toolError("Give handles or a filter (finished, asks_owner).")
      return refusedRead(output, "arguments")
    }
    switch await readTurns(of: picked, count: request.turns, since: start) {
    case let .refused(output, code):
      return refusedRead(output, code)
    case let .dropped(answers):
      // No pointing either: the model never gets these turns.
      trace("voice-agent: read dropped (cut)")
      return VoiceAgentSessionReads.text(answers, count: request.turns)
    case let .kept(answers):
      keepInContext(answers.map(\.row.sessionId), callId: callId, itemId: nil)
      if case let .handles(given)? = request.target, given.count == 1, let only = answers.first, answers.count == 1 {
        point(at: only.row, since: start)
        if discussion.session?.sessionId == only.row.sessionId { focusContext(on: only.row.sessionId) }
      } else {
        point(at: nil, since: start)
      }
      trace("voice-agent: read \(count(answers.count, "session")), \(sessionReads) reads in this conversation")
      return VoiceAgentSessionReads.text(answers, count: request.turns)
    }
  }

  private func refusedRead(_ output: String, _ code: String) -> String {
    if code != Refusal.newConversation.code { trace("voice-agent: read refused (\(code))") }
    return output
  }

  private static func unknownHandles(_ handles: [String]) -> String {
    RealtimeConversation.toolError(
      "Unknown handle: \(handles.joined(separator: ", ")). Use handles from the session list.")
  }
}
