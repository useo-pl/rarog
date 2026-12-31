import Foundation

// Which session the voice conversation across sessions discusses, and when the voice agent picks up its result.
// Owner: voice agent. The host (`VoiceAgentSessionsHost+Discussion.swift`) keeps one value per conversation and feeds
// it its tool calls and the answer events of the conversation core (`RealtimeConversation+Answer.swift`); the rule
// stands here, apart from the conversation, so its tests need no conversation.
//
// Rules:
// - A tool call that returns points at a session or clears the discussed session (which calls do which: the host).
// - A call that a cut overtook (a cut between its start and its return) changes nothing: the conversation drops its
//   result, so the session it read or named is not the discussed one, and a pointing made after the cut stays.
// - The first answer that plays out whole after an armed pointing uses it: it names the session to pick up, unless
//   the newest read of that session already had its pick-up. A cut uses the pointing up without a pick-up; the session
//   stays the discussed one.
// - A new read of a session gives it a pick-up again.
// - The voice loop's report shows its session as the discussed one without arming it, and a report that was not heard
//   shows the previous one again the same way (``VoiceAgentDiscussion/show(_:)``); the host picks up a heard report's
//   result itself, at most once per read (``VoiceAgentDiscussion/pickUp(_:)``).
// - The report also makes its session the reported one (``VoiceAgentDiscussion/reported``): `show_prompt` refuses
//   another session while it stands (`VoiceAgentSessionsHost+Prompt.swift`). The loop calls ``show(_:)`` both when the
//   order goes out and, with the session from before it, when the report was not heard or was dropped; between the two
//   the report waits for its outcome. A heard report reads its session (``read(_:)``), which ends the wait and keeps
//   the reported session. A ``show(_:)`` during the wait is the restore: the reported session from before the report
//   comes back, itself a report's or none.
// - A tool's read lifts the reported session, and so does a tool's pointing at another session or at none; a pointing
//   at the reported session itself (the show of its prompt, or `discuss_session` of it) keeps it, and a cut or an
//   overtaken call changes nothing.
//   The report's response takes no tool call and the loop orders it only where no tool runs, so the first tool call
//   after it answers the user's utterance. A pointing at another session during the wait also ends the wait: the
//   loop restores only while its session is the discussed one.

/// The session the voice agent discusses: the masked project and name the list gave the model.
struct VoiceAgentDiscussed: Sendable, Equatable {
  let sessionId: String
  let handle: String
  let project: String
  let name: String
}

/// The discussed session and its pick-up in one conversation.
struct VoiceAgentDiscussion: Sendable, Equatable {
  /// A report shown and waiting for its outcome, with what it replaced.
  struct ReportWait: Sendable, Equatable {
    let session: VoiceAgentDiscussed
    let previous: VoiceAgentDiscussed?
    let previousReported: VoiceAgentDiscussed?
  }

  /// The discussed session; `nil` = none.
  private(set) var session: VoiceAgentDiscussed?
  /// The next answer that plays out whole picks up ``session``.
  private(set) var armed = false
  /// Cuts so far: a call takes the count at its start and gives it back at its return (``point(_:since:)``).
  private(set) var cuts = 0
  /// Sessions whose newest read used its pick-up: it went out, or the host could not send it.
  private(set) var pickedUp: Set<String> = []
  /// The session of the voice loop's last report while no tool pointed elsewhere or read since; `nil` = none.
  private(set) var reported: VoiceAgentDiscussed?
  /// The report shown last, until its outcome is known.
  private(set) var reportWait: ReportWait?

  /// Speech over the answer or a lost playback: the pointing is used up.
  mutating func cut() {
    cuts += 1
    armed = false
  }

  /// Sessions read again: each has a pick-up again. The read of a report waiting for its outcome is the loop's: the
  /// report was heard. Any other read is a tool's, and it lifts the reported session.
  mutating func read(_ sessionIds: [String]) {
    pickedUp.subtract(sessionIds)
    if let wait = reportWait, sessionIds.contains(wait.session.sessionId) {
      reportWait = nil
    } else {
      reported = nil
    }
  }

  /// A cut came since the count `since`, taken at a call's start: the conversation drops that call's result.
  func overtaken(since: Int) -> Bool { since != cuts }

  /// A call that started at cut count `since` returned and points at `session`; `nil` clears the discussed session.
  /// A call a cut overtook changes nothing. A pointing at another session than the reported one lifts it.
  mutating func point(_ session: VoiceAgentDiscussed?, since: Int) {
    guard !overtaken(since: since) else { return }
    self.session = session
    armed = session != nil
    if session?.sessionId != reported?.sessionId { reported = nil }
    if session?.sessionId != reportWait?.session.sessionId { reportWait = nil }
  }

  /// The voice loop shows `session` as the discussed one (`nil`: none) without arming a pick-up and whatever the cuts:
  /// the app, not a tool call, chose it. While a report waits for its outcome this is the restore of the session from
  /// before it, with the reported session from before it; otherwise a report on `session` went out.
  mutating func show(_ session: VoiceAgentDiscussed?) {
    if let wait = reportWait, wait.previous == session {
      reported = wait.previousReported
      reportWait = nil
    } else {
      reportWait = session.map { ReportWait(session: $0, previous: self.session, previousReported: reported) }
      reported = session
    }
    self.session = session
    armed = false
  }

  /// The session left the conversation (Google Vertex): it is neither the discussed one nor the reported one.
  mutating func leave(_ sessionId: String) {
    if session?.sessionId == sessionId {
      session = nil
      armed = false
    }
    if reported?.sessionId == sessionId { reported = nil }
    if reportWait?.session.sessionId == sessionId { reportWait = nil }
  }

  /// The host picks up the result of `sessionId` outside an armed pointing: true the first time for its newest read.
  mutating func pickUp(_ sessionId: String) -> Bool {
    pickedUp.insert(sessionId).inserted
  }

  /// An answer played out whole: the session to pick up at this answer, at most once per read. The pointing is used.
  mutating func playedWhole() -> VoiceAgentDiscussed? {
    defer { armed = false }
    guard armed, let session, pickedUp.insert(session.sessionId).inserted else { return nil }
    return session
  }
}
