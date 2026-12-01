import Foundation
import RarogContract
import RarogCore

// A conversation across sessions that resumes an asleep one: what the new host gets of the old conversation. Owner:
// voice agent. Only with the loop (`VoiceAgentSessionsHost.loop`). The owner remembers the asleep conversation
// (`VoiceAgentSessionsConversation+Asleep.swift`) and hands it to the new host after its opening list, because a new
// host starts with an empty board and its first picture is a baseline without events.
//
// - At the sleep the owner takes the sessions of the conversation (``VoiceAgentSessionsHost/members()``: a prompt
//   went to them, the conversation pointed at them, or they came from the conversation it resumed) with their
//   `conversation` token, before the host's end clears its board.
// - At the resume (``VoiceAgentSessionsHost/resume(_:listFresh:)``) every remembered session with a line joins this
//   conversation (`VoiceAgentSessionsBoard.join`), so its later events get a report.
// - The events of what changed while it slept: a session that worked at the sleep and now stands without work under
//   the same token (`VoiceAgentSessionsBoard.resumeEvent`), only when both the picture of the sleep and the app's list
//   now came from the live stream. They wait in the board's queue, oldest change first (the session's `stateSince`,
//   then its id); the first is the lead (`VoiceAgentLoopRun.lead`), the rest go by the queue's rules, once each.
// - A resume from a session's notification makes that session the lead with the event its condition stands for now
//   (`VoiceAgentSessionsBoard.standingEvent`), also on a dialog and whatever the pictures' freshness; it does not wait
//   a second time in the queue. A session that works again, or has no line, gives no lead.
// - `client.log`: `voice-agent: resume with <n> events`, without the sessions.

/// One session of an asleep conversation as its owner remembers it.
struct VoiceAgentAsleepMember: Sendable, Equatable {
  let sessionId: String
  /// The catalog's `conversation` token at the sleep; `nil` = unknown.
  let conversation: String?
  /// The session's list state at the sleep.
  let state: VoiceAgentListState

  /// The session worked at the sleep.
  var worked: Bool { state == .working || state == .workingBackground }
}

/// What a resumed conversation's host gets of the asleep one.
struct VoiceAgentResume: Sendable, Equatable {
  let members: [VoiceAgentAsleepMember]
  /// The app's session list at the sleep came from the live stream (online, not stale).
  let freshAtSleep: Bool
  /// The session whose notification resumed the conversation: its report goes first; `nil` = no notification.
  let lead: String?
}

extension VoiceAgentSessionsHost {
  /// The sessions of this conversation and their `conversation` token, by session id; empty without the loop.
  func members() -> [(sessionId: String, conversation: String?)] {
    board.lines.filter { $0.value.inConversation }.map { ($0.key, $0.value.conversation) }
      .sorted { $0.sessionId < $1.sessionId }
  }

  /// After the opening list: the remembered sessions join this conversation, and what changed while it slept waits in
  /// the queue with its lead (the rules above). `listFresh`: the app's session list comes from the live stream now.
  func resume(_ resume: VoiceAgentResume, listFresh: Bool) {
    guard loop, let catalog else { return }
    let moment = now()
    board.join(Set(resume.members.map(\.sessionId)))
    let rows = VoiceAgentSessionList.rows(catalog: catalog, state: backend.state, handles: &handles, now: moment)
    func observation(_ id: String) -> (VoiceAgentSessionsBoard.Observation, Date)? {
      guard let row = rows.first(where: { $0.sessionId == id }) else { return nil }
      let observed = VoiceAgentSessionsBoard.Observation(
        sessionId: id, state: row.state, asksOwner: row.asksOwner, dialog: row.dialog, conversation: conversations[id])
      return (observed, row.since ?? moment)
    }
    var events: [VoiceAgentSessionEvent] = []
    if resume.freshAtSleep, listFresh {
      for member in resume.members {
        guard let (observed, since) = observation(member.sessionId),
          let event = VoiceAgentSessionsBoard.resumeEvent(
            workedAtSleep: member.worked, conversationAtSleep: member.conversation, now: observed, since: since)
        else { continue }
        events.append(event)
      }
    }
    events.sort { ($0.since, $0.sessionId) < ($1.since, $1.sessionId) }
    var lead = events.first
    if let asked = resume.lead {
      events.removeAll { $0.sessionId == asked }
      lead = observation(asked).flatMap { VoiceAgentSessionsBoard.standingEvent($0.0, since: $0.1) }
      if let lead { events.insert(lead, at: 0) }
    }
    board.seed(events)
    loopRun.lead = lead.flatMap { board.queue.contains($0) ? $0 : nil }
    trace("voice-agent: resume with \(count(board.queue.count, "event"))")
    pump()
  }
}
