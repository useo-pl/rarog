import Foundation
@testable import RarogUI
import Testing

// The board's part of a resumed conversation (`VoiceAgentSessionsBoard`): which remembered session gives an event at
// the resume, the event a notification's session stands for, and the remembered sessions as sessions of the
// conversation. Pure logic, synthetic ids. Owner: voice agent.

@Suite("voice conversation across sessions: the board of a resumed conversation")
struct VoiceAgentSessionsBoardResumeTests {
  private let moment = Date(timeIntervalSince1970: 1_800_000_000)
  private let question = VoiceAgentSessionRow.Dialog(kind: "question", line: "Which branch?")

  private func now(_ state: VoiceAgentListState, conversation: String? = "conv-1", dialog: Bool = false)
    -> VoiceAgentSessionsBoard.Observation
  {
    .init(sessionId: "id-a", state: state, dialog: dialog ? question : nil, conversation: conversation)
  }

  // Catches a report for a session that did not finish while the conversation slept (it finished before, works
  // again, or started a new conversation), and a lost report for one that did.
  @Test(
    "a remembered session gives an event only when it worked at the sleep and now stands without work, same conversation",
    arguments: [
      (true, "conv-1", VoiceAgentListState.finished, false, VoiceAgentSessionEvent.Kind?.some(.turnEnded)),
      (true, "conv-1", .seen, false, .turnEnded),
      (true, "conv-1", .dialog, true, .dialog(VoiceAgentSessionRow.Dialog(kind: "question", line: "Which branch?"))),
      (true, "conv-1", .failed, false, .failed),
      (false, "conv-1", .finished, false, nil),
      (true, "conv-1", .working, false, nil),
      (true, "conv-1", .workingBackground, false, nil),
      (true, "conv-0", .finished, false, nil),
      (true, nil, .finished, false, nil),
    ] as [(Bool, String?, VoiceAgentListState, Bool, VoiceAgentSessionEvent.Kind?)])
  func resumeEvent(
    worked: Bool, atSleep: String?, state: VoiceAgentListState, dialog: Bool, expected: VoiceAgentSessionEvent.Kind?
  ) {
    let event = VoiceAgentSessionsBoard.resumeEvent(
      workedAtSleep: worked, conversationAtSleep: atSleep, now: now(state, dialog: dialog), since: moment)
    #expect(event == expected.map { VoiceAgentSessionEvent(sessionId: "id-a", kind: $0, since: moment) })
  }

  // Catches a notification's session that gives no report on a dialog, or one that gives a report while it works.
  @Test("a notification's session stands for its condition now, also a dialog; none while it works")
  func standingEvent() {
    #expect(
      VoiceAgentSessionsBoard.standingEvent(now(.dialog, dialog: true), since: moment)?.kind == .dialog(question))
    #expect(VoiceAgentSessionsBoard.standingEvent(now(.finished), since: moment)?.kind == .turnEnded)
    #expect(VoiceAgentSessionsBoard.standingEvent(now(.working), since: moment) == nil)
  }

  // Catches a remembered session whose events go to the app's sentence instead of a report, and a seeded event of a
  // session the board does not have.
  @Test("a joined session's event is a report; a seeded event waits once and only for a session with a line")
  func joinAndSeed() {
    var board = VoiceAgentSessionsBoard()
    board.observe([.init(sessionId: "id-a", state: .finished), .init(sessionId: "id-b", state: .finished)], at: moment)
    let event = VoiceAgentSessionEvent(sessionId: "id-a", kind: .turnEnded, since: moment)
    board.seed([event, VoiceAgentSessionEvent(sessionId: "id-z", kind: .turnEnded, since: moment), event])
    #expect(board.queue == [event])
    #expect(board.next() == .appSentence([event]), "not a session of the conversation yet")
    board.join(["id-a", "id-z"])
    #expect(board.next() == .report(event))
    #expect(board.lines["id-z"] == nil && board.lines["id-b"]?.inConversation == false)
    board.observe([.init(sessionId: "id-a", state: .finished), .init(sessionId: "id-b", state: .finished)], at: moment)
    #expect(board.queue == [event], "the same picture keeps the event and adds none")
  }
}
