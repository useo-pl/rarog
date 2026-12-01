import Foundation
@testable import RarogUI
import Testing

// The board of the voice conversation across sessions and its event queue, without the conversation
// (`VoiceAgentSessionsBoard`): which changes of the session list are events, the debounce window, the dialog first,
// the events that lose validity before they are taken, and who gets a report, a dialog sentence or the app's own
// sentence. Time comes in as a parameter. All data is synthetic. Owner: voice agent.

private typealias Board = VoiceAgentSessionsBoard
private typealias Seen = VoiceAgentSessionsBoard.Observation

private let start = Date(timeIntervalSince1970: 1_000_000)
private let window = VoiceAgentSessionsBoard.debounce
private let permission = VoiceAgentSessionRow.Dialog(kind: "permission", line: "Run the build?")
private let question = VoiceAgentSessionRow.Dialog(kind: "question", line: "Which branch?")

private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

private func seen(
  _ id: String, _ state: VoiceAgentListState, asks: Bool = false, dialog: VoiceAgentSessionRow.Dialog? = nil,
  conversation: String = "c1"
) -> Seen {
  Seen(sessionId: id, state: state, asksOwner: asks, dialog: dialog, conversation: conversation)
}

/// A board whose first picture (the baseline) is `picture` at `start`.
private func board(_ picture: [Seen]) -> Board {
  var board = Board()
  board.observe(picture, at: start)
  return board
}

/// The kinds of the queue in order, by session.
private func kinds(_ board: Board) -> [String] {
  board.queue.map { "\($0.sessionId):\(describe($0.kind))" }
}

private func describe(_ kind: VoiceAgentSessionEvent.Kind) -> String {
  switch kind {
  case .turnEnded: "turnEnded"
  case .asksOwner: "asksOwner"
  case .dialog(let dialog): "dialog(\(dialog.kind))"
  case .failed: "failed"
  }
}

@Suite("voice conversation across sessions: the board and its event queue")
struct VoiceAgentSessionsBoardTests {
  // MARK: - Which changes are events

  // Catches: an end of turn missed when another device took the result before the board saw it (`seen`), or when
  // the turn ended with a background task still listed as working.
  @Test(
    "from working or working in the background into finished or seen: an end of turn",
    arguments: [
      (VoiceAgentListState.working, VoiceAgentListState.finished), (.working, .seen),
      (.workingBackground, .finished), (.workingBackground, .seen), (.working, .other),
    ])
  func endOfTurn(from: VoiceAgentListState, to: VoiceAgentListState) {
    var board = board([seen("a", from)])
    board.observe([seen("a", to)], at: at(1))
    board.advance(to: at(1 + window))
    #expect(kinds(board) == ["a:turnEnded"])
    #expect(board.queue.first?.since == at(1), "the event carries the moment of the change")
  }

  // Catches: the voice agent's own pick-up of a result read as news, so the conversation reports what it just said.
  @Test("finished to seen-by-voice is no event")
  func pickUpIsNoEvent() {
    var board = board([seen("a", .finished)])
    board.observe([seen("a", .seenByVoice)], at: at(1))
    board.advance(to: at(1 + window * 2))
    #expect(board.queue.isEmpty)
    #expect(board.lines["a"]?.state == .seenByVoice, "the line follows the list")
  }

  // Catches: a session that already stood still when the conversation began reported as news.
  @Test("the first picture is a baseline: no events")
  func firstPictureIsBaseline() {
    var board = board([seen("a", .finished), seen("b", .dialog, dialog: permission), seen("c", .failed)])
    board.advance(to: at(window * 2))
    #expect(board.queue.isEmpty)
    #expect(board.nextDue == nil)
  }

  // Catches: a session that turns up later in the catalog reported for a change nobody saw.
  @Test("a session that joins the picture later is a baseline too; its later end of turn is an event")
  func newSessionIsBaseline() {
    var board = board([seen("a", .seen)])
    board.observe([seen("a", .seen), seen("b", .finished), seen("c", .working)], at: at(1))
    board.advance(to: at(1 + window))
    #expect(board.queue.isEmpty)
    board.observe([seen("a", .seen), seen("b", .finished), seen("c", .finished)], at: at(10))
    board.advance(to: at(10 + window))
    #expect(kinds(board) == ["c:turnEnded"])
  }

  // Catches: a question to the owner reported as a plain end of turn, or a failed turn reported as finished.
  @Test("an end of turn that asks the owner is an ask; one that fails is an error")
  func asksAndFailed() {
    var board = board([seen("a", .working), seen("b", .working)])
    board.observe([seen("a", .finished, asks: true), seen("b", .failed)], at: at(1))
    board.advance(to: at(1 + window))
    #expect(kinds(board) == ["a:asksOwner", "b:failed"])
  }

  // Catches: the catalog's late `asksOwner` lost, or added as a second event for the same session.
  @Test("asks the owner after the end of turn is queued: the waiting event becomes the ask, still one per session")
  func lateAskReplaces() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    board.advance(to: at(1 + window))
    board.observe([seen("a", .finished, asks: true)], at: at(5))
    board.advance(to: at(5 + window))
    #expect(kinds(board) == ["a:asksOwner"])
  }

  // Catches: a session that waits for the owner's permission while working gives no event, because the turn rule only
  // looks at the end of work.
  @Test("a dialog that appears is an event, also from a session that was not working")
  func dialogIsEvent() {
    var board = board([seen("a", .working), seen("b", .seen)])
    board.observe([seen("a", .dialog, dialog: permission), seen("b", .dialog, dialog: question)], at: at(1))
    board.advance(to: at(1 + window))
    #expect(kinds(board) == ["a:dialog(permission)", "b:dialog(question)"])
    #expect(board.queue.first?.kind == .dialog(permission), "the event carries the kind and the first line")
  }

  // MARK: - Order

  // Catches: a standing session that waits behind older ends of turn while its tool call blocks the work.
  @Test("a session entering a dialog goes before older events")
  func dialogFirst() {
    var board = board([seen("a", .working), seen("b", .working), seen("c", .working)])
    board.observe([seen("a", .finished), seen("b", .working), seen("c", .working)], at: at(1))
    board.observe([seen("a", .finished), seen("b", .failed), seen("c", .working)], at: at(2))
    board.observe([seen("a", .finished), seen("b", .failed), seen("c", .dialog, dialog: permission)], at: at(3))
    board.advance(to: at(3 + window))
    #expect(kinds(board).count == 3)
    board.pointedAt("a")
    board.pointedAt("b")
    #expect(board.next() == .dialog(board.queue.first { $0.sessionId == "c" }!))
    board.delivered(board.next()!)
    #expect(board.next().map(sessionOf) == "a", "then the oldest")
    board.delivered(board.next()!)
    #expect(board.next().map(sessionOf) == "b")
  }

  // MARK: - Validity

  // Catches: a sentence about a dialog the owner already answered at the Mac.
  @Test("the dialog is gone before the event is taken: the event drops")
  func dialogGoneDrops() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .dialog, dialog: permission)], at: at(1))
    board.advance(to: at(1 + window))
    #expect(kinds(board) == ["a:dialog(permission)"])
    board.observe([seen("a", .working)], at: at(10))
    #expect(board.queue.isEmpty)
  }

  // Catches: a stale report about a session that works again, left the voice agent's catalog or started a new
  // conversation (`/clear`), so the model describes a turn that no longer stands.
  @Test(
    "the session works again, left the catalog or has a new conversation: the waiting event drops",
    arguments: ["works", "left", "cleared"])
  func staleEventDrops(change: String) {
    var board = board([seen("a", .working), seen("b", .seen)])
    board.observe([seen("a", .finished), seen("b", .seen)], at: at(1))
    board.advance(to: at(1 + window))
    #expect(kinds(board) == ["a:turnEnded"])
    let picture: [Seen] =
      switch change {
      case "works": [seen("a", .working), seen("b", .seen)]
      case "left": [seen("b", .seen)]
      default: [seen("a", .finished, conversation: "c2"), seen("b", .seen)]
      }
    board.observe(picture, at: at(10))
    #expect(board.queue.isEmpty)
    #expect(board.next() == nil)
    if change == "left" { #expect(board.lines["a"] == nil, "the line leaves with the session") }
  }

  // Catches: a dialog that flickers away for a moment and back is never announced, because the board dropped its
  // event and still counted the dialog as known.
  @Test("a dropped dialog that comes back is announced again, once")
  func droppedDialogComesBack() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .dialog, dialog: permission)], at: at(1))
    board.advance(to: at(1 + window))
    board.observe([seen("a", .working)], at: at(10))
    board.observe([seen("a", .dialog, dialog: permission)], at: at(11))
    board.advance(to: at(11 + window))
    #expect(kinds(board) == ["a:dialog(permission)"])
  }

  // Catches: a dialog whose event drops when it turns into an error or a question to the owner, and the new state is
  // swallowed because the board counted the session from it.
  @Test(
    "a waiting dialog that turns into an error or an ask: the dialog drops, the new state is announced",
    arguments: [("failed", "a:failed"), ("asks", "a:asksOwner")])
  func dialogTurnsInto(change: String, expected: String) {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .dialog, dialog: permission)], at: at(1))
    board.advance(to: at(1 + window))
    let after = change == "failed" ? seen("a", .failed) : seen("a", .finished, asks: true)
    board.observe([after], at: at(10))
    #expect(board.queue.isEmpty)
    board.advance(to: at(10 + window))
    #expect(kinds(board) == [expected])
  }

  // Catches: an ask that follows a delivered dialog or error swallowed, while the same ask after an undelivered one
  // is announced: the result must not depend on whether the queue was emptied.
  @Test(
    "an ask after a dialog or an error, delivered or not: one ask",
    arguments: [("dialog", true), ("dialog", false), ("failed", true)])
  func askAfterDelivered(before: String, delivered: Bool) throws {
    var board = board([seen("a", .working)])
    let first = before == "dialog" ? seen("a", .dialog, dialog: permission) : seen("a", .failed)
    board.observe([first], at: at(1))
    board.advance(to: at(1 + window))
    #expect(board.queue.count == 1)
    if delivered { board.delivered(try #require(board.next())) }
    board.observe([seen("a", .finished, asks: true)], at: at(10))
    board.advance(to: at(10 + window))
    #expect(kinds(board) == ["a:asksOwner"])
    board.observe([seen("a", .finished, asks: true)], at: at(20))
    board.advance(to: at(20 + window))
    #expect(kinds(board) == ["a:asksOwner"], "the same picture again gives no second ask")
  }

  // Catches: an end of turn of the old conversation that settles after a `/clear` and is reported as news.
  @Test("a new conversation while a change is pending: the change gives no event")
  func newConversationClearsPending() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    board.observe([seen("a", .finished, conversation: "c2")], at: at(2))
    board.advance(to: at(20))
    #expect(board.queue.isEmpty)
    #expect(board.nextDue == nil)
  }

  // Catches: a picture without the catalog's token (the catalog not read yet) read as a new conversation, or the
  // old token forgotten so a later real change goes unseen.
  @Test("a picture without a conversation token keeps the event and the old token")
  func unknownTokenKeeps() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    board.advance(to: at(1 + window))
    board.observe([Seen(sessionId: "a", state: .finished)], at: at(5))
    #expect(kinds(board) == ["a:turnEnded"])
    #expect(board.lines["a"]?.conversation == "c1")
    board.observe([seen("a", .finished, conversation: "c2")], at: at(6))
    #expect(board.queue.isEmpty)
  }

  // Catches: a session that works again and stops at once loses its end of turn for good.
  @Test("a dropped end of turn whose session stops again is queued again, once")
  func droppedEndComesBack() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    board.advance(to: at(1 + window))
    board.observe([seen("a", .working)], at: at(10))
    board.observe([seen("a", .finished)], at: at(11))
    board.advance(to: at(11 + window))
    #expect(kinds(board) == ["a:turnEnded"])
  }

  // MARK: - Full picture

  // Catches: a resync of the session stream (the whole list again) that queues a second copy of every waiting event
  // or raises again an event already taken.
  @Test("the same full picture again changes nothing; a taken event does not come back")
  func fullPictureNoRepeats() {
    var board = board([seen("a", .working), seen("b", .working)])
    let after = [seen("a", .finished), seen("b", .working)]
    board.observe(after, at: at(1))
    board.advance(to: at(1 + window))
    board.observe(after, at: at(5))
    board.observe(after, at: at(6))
    #expect(kinds(board) == ["a:turnEnded"])
    board.delivered(board.next()!)
    board.observe(after, at: at(7))
    board.advance(to: at(7 + window * 3))
    #expect(board.queue.isEmpty)
  }

  // Catches: a picture that skips the steps in between (the stream was down) loses the end of turn or gives two.
  @Test("a picture that jumps from working to seen-by-voice gives one end of turn")
  func jumpGivesOne() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .seenByVoice)], at: at(1))
    board.advance(to: at(1 + window))
    #expect(kinds(board) == ["a:turnEnded"])
  }

  // Catches: finished, then seen inside the window, restarting or cancelling a real end of turn.
  @Test("finished then seen inside the window is still one end of turn, due from the first change")
  func finishedThenSeen() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    board.observe([seen("a", .seen)], at: at(2))
    board.advance(to: at(1 + window))
    #expect(kinds(board) == ["a:turnEnded"])
  }

  // MARK: - Debounce

  // Catches: a session that waits for input for a second between two tool calls reported as finished.
  @Test("working, a stop and working again inside the window: no event")
  func flickerStop() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    board.observe([seen("a", .working)], at: at(1 + window - 0.1))
    board.advance(to: at(20))
    #expect(board.queue.isEmpty)
  }

  // Catches: a short working blip after a taken end of turn reported as a second end of turn.
  @Test("a stopped session that works for a moment inside the window and stops again: no event")
  func flickerWork() {
    var board = board([seen("a", .finished)])
    board.observe([seen("a", .working)], at: at(1))
    board.observe([seen("a", .finished)], at: at(1 + window - 0.1))
    board.advance(to: at(20))
    #expect(board.queue.isEmpty)
  }

  // Catches: an event that is due before the window passes, or never once it passed.
  @Test("a change becomes an event when it has held for the window, not before")
  func windowEdge() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    #expect(board.nextDue == at(1 + window))
    board.advance(to: at(1 + window - 0.1))
    #expect(board.queue.isEmpty)
    #expect(board.next() == nil)
    board.advance(to: at(1 + window))
    #expect(kinds(board) == ["a:turnEnded"])
    #expect(board.nextDue == nil)
  }

  // Catches: a picture that arrives after the window treats the change as never settled.
  @Test("a change that held past the window settles before the next picture applies")
  func settlesBeforeNextPicture() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    board.observe([seen("a", .working)], at: at(1 + window + 1))
    #expect(board.queue.isEmpty, "the end of turn settled, then works again dropped it")
    board.observe([seen("a", .finished)], at: at(30))
    board.advance(to: at(30 + window))
    #expect(kinds(board) == ["a:turnEnded"])
  }

  // MARK: - Who gets what

  // Catches: a session the conversation sent a prompt to, or pointed at, getting only the app's fixed sentence.
  @Test("a session of this conversation gets a report: a prompt sent to it, or pointed at as discussed")
  func reportForConversationSessions() {
    var board = board([seen("a", .working), seen("b", .working)])
    board.promptSent(to: "a")
    board.pointedAt("b")
    #expect(board.lines["a"]?.prompts == 1)
    #expect(board.lines["b"]?.discussed == true)
    board.observe([seen("a", .finished), seen("b", .working)], at: at(1))
    board.observe([seen("a", .finished), seen("b", .failed)], at: at(2))
    board.advance(to: at(2 + window))
    let first = board.queue[0]
    #expect(board.next() == .report(first))
    board.delivered(.report(first))
    #expect(board.next() == .report(board.queue[0]))
    #expect(board.queue[0].sessionId == "b")
  }

  // Catches: a session outside the conversation that costs a turn read and a model answer, or several of them that
  // give one sentence each.
  @Test("sessions outside the conversation get the app's sentence; several waiting at once merge into one")
  func appSentenceMerges() {
    var board = board([seen("a", .working), seen("b", .working), seen("c", .working)])
    board.pointedAt("c")
    board.observe([seen("a", .finished), seen("b", .finished, asks: true), seen("c", .working)], at: at(1))
    board.observe([seen("a", .finished), seen("b", .finished, asks: true), seen("c", .finished)], at: at(2))
    board.advance(to: at(2 + window))
    let outside = board.queue.filter { $0.sessionId != "c" }
    #expect(outside.count == 2)
    let merged = board.next()
    #expect(merged == .appSentence(outside))
    board.delivered(merged!)
    #expect(board.next().map(sessionOf) == "c", "the report stays")
    #expect(board.queue.map(\.sessionId) == ["c"])
  }

  // Catches: a dialog of a session outside the conversation reduced to the app's fixed sentence, so the model never
  // says the card stands on the screen.
  @Test("a dialog gets its own event, for a session inside or outside the conversation")
  func dialogOwnEvent() {
    var board = board([seen("a", .working), seen("b", .working), seen("c", .working)])
    board.promptSent(to: "a")
    board.observe(
      [seen("a", .dialog, dialog: permission), seen("b", .dialog, dialog: question), seen("c", .finished)],
      at: at(1))
    board.advance(to: at(1 + window))
    let a = board.queue.first { $0.sessionId == "a" }!
    let b = board.queue.first { $0.sessionId == "b" }!
    #expect(board.next() == .dialog(a))
    board.delivered(.dialog(a))
    #expect(board.next() == .dialog(b))
    board.delivered(.dialog(b))
    #expect(board.next() == .appSentence([board.queue[0]]), "one app sentence alone is still a merged item")
  }

  // Catches: a refused order (the conversation did not stand at a boundary) that loses the event.
  @Test("reading the next delivery does not take it; only a delivery confirmed leaves the queue")
  func peekThenConfirm() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    board.advance(to: at(1 + window))
    let first = board.next()
    #expect(board.next() == first)
    #expect(board.queue.count == 1)
    board.delivered(first!)
    #expect(board.queue.isEmpty)
  }

  // Catches: a session that joins the conversation while its event waits still getting the outsider's sentence.
  @Test("who gets what is decided when the event is read, not when it was queued")
  func routeAtRead() {
    var board = board([seen("a", .working)])
    board.observe([seen("a", .finished)], at: at(1))
    board.advance(to: at(1 + window))
    #expect(board.next() == .appSentence(board.queue))
    board.promptSent(to: "a")
    #expect(board.next() == .report(board.queue[0]))
  }

  // MARK: - Lines taken over from another board

  // Catches: an adopted pending change restarting its window at the hand-over, or lost on the next picture.
  @Test("an adopted pending change keeps its start: it settles once the window from the change itself passed")
  func adoptPending() {
    var other = board([seen("a", .working), seen("b", .working)])
    other.observe([seen("a", .finished), seen("b", .working)], at: at(1))
    var board = Board()
    board.adopt(["a"], from: &other)
    board.observe([seen("a", .finished)], at: at(2))
    board.advance(to: at(1 + window - 0.5))
    #expect(board.queue.isEmpty, "not before the window")
    board.advance(to: at(1 + window))
    #expect(kinds(board) == ["a:turnEnded"])
    #expect(board.queue.first?.since == at(1))
  }

  // Catches: an adopted event kept outside the queue, so it is neither delivered nor dropped when it goes stale.
  @Test("an adopted waiting event stands in the queue: the next delivery gives it and a confirmed delivery takes it")
  func adoptQueued() {
    var other = board([seen("a", .working)])
    other.observe([seen("a", .finished)], at: at(1))
    other.advance(to: at(1 + window))
    var board = Board()
    board.adopt(["a"], from: &other)
    #expect(kinds(board) == ["a:turnEnded"])
    guard let delivery = board.next() else {
      Issue.record("no delivery")
      return
    }
    #expect(delivery == .appSentence(board.queue))
    board.delivered(delivery)
    #expect(board.queue.isEmpty)
  }

  // Catches: an adopted event that survives the session working again.
  @Test("an adopted waiting event drops when the session works again")
  func adoptedEventDropsOnWork() {
    var other = board([seen("a", .working)])
    other.observe([seen("a", .finished)], at: at(1))
    other.advance(to: at(1 + window))
    var board = Board()
    board.adopt(["a"], from: &other)
    board.observe([seen("a", .working)], at: at(1 + window + 1))
    #expect(board.queue.isEmpty)
  }

  // Catches: a hand-over that copies instead of moving, so both boards answer for the session, or takes too much.
  @Test("only the named sessions move; the other board keeps the rest and no longer has the taken ones")
  func adoptMovesOnlyNamed() {
    var other = board([seen("a", .working), seen("b", .working)])
    other.observe([seen("a", .finished), seen("b", .finished)], at: at(1))
    other.advance(to: at(1 + window))
    var board = Board()
    board.adopt(["a", "missing"], from: &other)
    #expect(Set(board.lines.keys) == ["a"])
    #expect(kinds(board) == ["a:turnEnded"])
    #expect(Set(other.lines.keys) == ["b"])
    #expect(kinds(other) == ["b:turnEnded"])
  }

  // Catches: an idle line handed over with a condition the other board could not know (it asks the owner), so its
  // first picture here reads as a change.
  @Test("a line with nothing pending and nothing waiting is not taken over: the next picture is its baseline")
  func adoptIdleIsBaseline() {
    var other = board([seen("a", .finished)])
    var board = Board()
    board.adopt(["a"], from: &other)
    #expect(board.lines["a"] == nil)
    #expect(other.lines["a"] == nil)
    board.observe([seen("a", .finished, asks: true)], at: at(1))
    board.advance(to: at(1 + window))
    #expect(board.queue.isEmpty)
    board.observe([seen("a", .working)], at: at(2 + window))
    board.observe([seen("a", .finished, asks: true)], at: at(3 + 2 * window))
    board.advance(to: at(3 + 3 * window))
    #expect(kinds(board) == ["a:asksOwner"])
  }

  // Catches: a hand-over that overwrites a session this board already follows with the other board's older view.
  @Test("a session this board already has keeps its own line and event")
  func adoptKeepsOwnLine() {
    var other = board([seen("a", .working)])
    other.observe([seen("a", .finished)], at: at(1))
    other.advance(to: at(1 + window))
    var board = board([seen("a", .failed)])
    board.adopt(["a"], from: &other)
    #expect(board.queue.isEmpty)
    #expect(board.lines["a"]?.state == .failed)
    #expect(other.lines["a"] == nil && other.queue.isEmpty)
  }

  // Catches: the line forgets what the model was told, so a later note repeats a state the model already has.
  @Test("what the model heard is the line's state at that moment")
  func heardFollowsLine() {
    var board = board([seen("a", .working)])
    #expect(board.lines["a"]?.heard == nil)
    board.heard("a")
    #expect(board.lines["a"]?.heard == .working)
    board.observe([seen("a", .finished)], at: at(1))
    #expect(board.lines["a"]?.heard == .working, "a change does not count as heard")
    #expect(board.lines["a"]?.state == .finished)
  }
}

private func sessionOf(_ delivery: VoiceAgentSessionsBoard.Delivery) -> String {
  switch delivery {
  case .report(let event), .dialog(let event): event.sessionId
  case .appSentence(let events): events.map(\.sessionId).joined(separator: ",")
  }
}
