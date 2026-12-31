import Foundation
import RarogContract
import RarogCore

// The voice loop's deliveries in the conversation across sessions: the board's queue (`VoiceAgentSessionsBoard`)
// drains at the thread boundary of the running conversation, through the port the core gives
// (`VoiceAgentConversationPort`). Owner: voice agent. Only with the loop (`VoiceAgentSessionsHost.loop`); without it
// nothing here runs and `stand_by` is not a tool (`VoiceAgentSessionsHost+Standby.swift`).
//
// - When: the queue is looked at when the conversation arrives at the thread boundary (`atBoundary()`), when the owner
//   reports a change of the sessions (`sessionsChanged(_:)`), after every answer event, and on the loop's own timer,
//   which wakes it when the board's window or the quiet ends. Nothing goes while a tool would be refused
//   (`blocked()`), before the first catalog read, or without the port.
// - A new event in the queue fetches both voice keys ahead, once per event (`prefetchCompanionKeys(forStart: false)`).
// - A delivery goes only when nothing of the loop is in flight (a report's turn read, or a report ordered and still
//   without its outcome), the conversation stands at the thread boundary, no prompt of `show_prompt` waits for the
//   user's word and no check is announced or running. Outside standby the boundary must have held for
//   ``VoiceAgentSessionsHost/quiet`` since the conversation arrived at it; on standby it goes at once.
// - What goes (`VoiceAgentSessionsBoard.next()`):
//   - A dialog, of any session: the model tells it. One update item with the session's line and
//     `VoiceAgentLoopText.dialogOrder`, ordered under the app's item id with no name check; ordered, it leaves the
//     queue. While it has no outcome, an answer that plays out whole is the notice itself, so it does not use a tool's
//     pointing at a session (`VoiceAgentSessionsHost+Discussion.swift`).
//   - Another event of a session of this conversation: a report. The app reads the session's last turn and keeps
//     nothing yet; after the read it checks again that the end rules allow it, that the user did not speak, that the
//     conversation still stands at the boundary with nothing else waiting and that the event still waits. Then one
//     update item with the session's line, the turn as `read_sessions` gives it and
//     `VoiceAgentLoopText.reportOrder(name:)` goes with the session's name for the core's name check. Only once the
//     order went out does the app keep the read record, show the session as the discussed one without arming a
//     pick-up and log `voice-agent: report ordered`. The report's line goes in its own item, so the note before the
//     order leaves it out.
//   - Events of sessions outside the conversation: one sentence of the app, the sentences of
//     `UICopy.voiceAgentSessionsNews` joined, spoken without the model; their lines with `VoiceAgentLoopText.appSaid`
//     go in the next note. Spoken, they leave the queue.
// - A report's outcome:
//   - Heard: played out whole, or cut after its audio began. It leaves the queue and the session stays the discussed
//     one; its item holds the session's turn in the conversation's context, so older items of the session go and the
//     context moves on to it (`VoiceAgentSessionsHost+Context.swift`). A report played out whole picks up the
//     session's result only when the answer to the user's next utterance played out whole, once per read and with the
//     read record of that report, whatever was read since; a report played to an empty room picks up nothing.
//   - Not heard: cut before its first audio, or the conversation came back to the boundary with no outcome at all (a
//     failed or incomplete response). Its item is deleted, the previous read record and the previous discussed session
//     come back. The first time the event waits in the queue again; the second time it leaves the queue and its plain
//     line goes in the next note.
//   - Dropped by the core's name check (`reportDropped(itemId:)`), in the order of the gate's harness: its item is
//     deleted; the line with `appSaid` goes in at once as a system item with no response (`noteByApp`; refused, in the
//     next note); the previous read record and discussed session come back; the app speaks the session's sentence
//     (refused: at the next delivery, before the queue and without the quiet); the event leaves the queue.
// - A failed attempt (the turn's read refused, speech while it was read, the order or the sentence refused) waits for
//   the next arrival at the boundary; nothing retries on its own. When the conversation arrived at the boundary while
//   the turn was read, that arrival counts and the queue goes on at once. A refused read counts as a report not heard
//   and needs no arrival: the queue goes on after the quiet, so a session whose turns cannot be read does not hold the
//   queue in silence either: the second time its line goes in the next note.
// - Standby (`VoiceAgentSessionsHost+Standby.swift`): on standby a delivery goes at once, with no quiet.
// - Google Vertex (`VoiceAgentSessionsHost+Vertex.swift`): what a session that is not open to the voice agent now has
//   in the queue, in a waiting line or in a waiting sentence stays there and the other sessions' news goes on; once the
//   session is open again it goes by the same rules, and a session from Vertex takes it all away.
// - A resumed conversation (`VoiceAgentSessionsHost+Resume.swift`) may have a lead event: while it waits in the queue
//   it goes first, as a report even when another session or itself stands on a dialog, and without the quiet,
//   because nothing was said before it. Once its report is ordered or its turn's read is refused, the queue's own
//   order holds.
// - `client.log`: `voice-agent: report ordered` and `voice-agent: report refused (<code>)`, without the session.

/// The loop's deliveries in one conversation.
struct VoiceAgentLoopRun: Sendable, Equatable {
  /// A report ordered and still without its outcome, with what its outcome needs.
  struct Report: Sendable, Equatable {
    let event: VoiceAgentSessionEvent
    /// The client id of its system item.
    let itemId: String
    /// The session's name, as the core checks it and the app's sentence says it.
    let name: String
    /// The session's update line in the item.
    let line: String
    /// The event was given in a note before the order.
    let wasNoted: Bool
    /// The read record and the discussed session before the order, for a report that was not heard.
    let previousRead: VoiceAgentSessionRead?
    let previousDiscussed: VoiceAgentDiscussed?
  }

  /// Words about one session on their way to the model or the voice.
  struct Line: Sendable, Equatable {
    let sessionId: String
    let text: String
  }

  /// The loop clock's time of the last arrival at the thread boundary; `nil` = none yet.
  var arrival: TimeInterval?
  /// Arrivals at the thread boundary so far.
  var arrivals = 0
  /// An attempt failed: nothing goes before the next arrival at the boundary.
  var waitsForArrival = false
  /// The loop clock's time before which nothing goes: a refused turn read tries again after the quiet.
  var notBefore: TimeInterval?
  /// The conversation stands by (`VoiceAgentSessionsHost+Standby.swift`): a delivery does not wait for the quiet.
  var standby = false
  /// The events whose arrival in the queue fetched the voice keys ahead.
  var prefetched: [VoiceAgentSessionEvent] = []
  /// The app's item ids given so far.
  var items = 0
  /// The event of a resumed conversation that goes first, as a report (`VoiceAgentSessionsHost+Resume.swift`).
  var lead: VoiceAgentSessionEvent?
  /// The event whose report reads its turn now.
  var reading: VoiceAgentSessionEvent?
  var report: Report?
  /// A dialog notice ordered and still without its outcome.
  var dialogOrdered = false
  /// Events whose report was not heard once.
  var returned: [VoiceAgentSessionEvent] = []
  /// Lines for the next note (`VoiceAgentSessionsHost+Notes.swift`).
  var lines: [Line] = []
  /// The sentence of a dropped report that the port refused: it goes at the next delivery.
  var sentence: Line?
  /// The read records of reports played out whole whose pick-up waits for the user's next utterance.
  var pickUps: [VoiceAgentSessionRead] = []
}

extension VoiceAgentSessionsHost {
  /// How long the thread boundary holds before a delivery outside standby.
  static let quiet: TimeInterval = 3

  func attach(port: any VoiceAgentConversationPort) { self.port = port }

  func atBoundary() {
    guard loop else { return }
    loopRun.arrival = scheduler.now
    loopRun.arrivals += 1
    loopRun.waitsForArrival = false
    loopRun.dialogOrdered = false
    // Back at the boundary with no outcome of the report: nothing of it was heard.
    if let report = loopRun.report { reportNotHeard(report) }
    standbyArrival()
    pump()
  }

  func answerDetail(_ detail: RealtimeConversation.AnswerDetail) {
    guard loop else { return }
    let appOrder = loopOrderInFlight
    switch (detail.event, detail.kind) {
    case (.playedWhole, .app?):
      if let report = loopRun.report { reportHeard(report, pickUp: true) }
    case (.playedWhole, .utterance?), (.playedWhole, .tools?):
      pickUpReported()
    case (.cut, .app?):
      guard let report = loopRun.report else { break }
      if detail.audible { reportHeard(report, pickUp: false) } else { reportNotHeard(report) }
    default:
      break
    }
    loopRun.dialogOrdered = false
    standbyAnswer(detail, appOrder: appOrder)
    pump()
  }

  /// An order of the loop went out and has no outcome yet: the next answer that plays out whole is that order.
  var loopOrderInFlight: Bool { loop && (loopRun.report != nil || loopRun.dialogOrdered) }

  func reportDropped(itemId: String?) {
    guard loop, let report = loopRun.report, let itemId, itemId == report.itemId else { return }
    loopRun.report = nil
    loopRun.returned.removeAll { $0 == report.event }
    port?.deleteItems([itemId])
    let sessionId = report.event.sessionId
    loopRun.lines.append(.init(sessionId: sessionId, text: "\(report.line) \(VoiceAgentLoopText.appSaid)"))
    if let pending = pendingNotes(), let port, port.noteByApp(Self.updateItem(pending.lines), id: nextItemId()) {
      give(pending)
    }
    restore(report)
    if let sentence = UICopy.voiceAgentSessionsNews(report.event.kind, name: report.name),
      !isOpen(sessionId) || port?.sayByApp(sentence) != true
    {
      loopRun.sentence = .init(sessionId: sessionId, text: sentence)
    }
    board.delivered(.report(report.event))
  }

  /// A new conversation or its end: nothing of the loop's deliveries, standby and context stays, and its timers stop.
  func resetLoop() {
    loopTimer?.cancel()
    loopTimer = nil
    cancelStandbyQuiet()
    loopRun = VoiceAgentLoopRun()
    standby = VoiceAgentStandby()
    context = VoiceAgentContext()
  }

  // MARK: - The queue

  /// Delivers the next waiting event when the rules above allow it, or arms the timer for the moment they may.
  func pump() {
    guard loop, let port, blocked() == nil, catalog != nil else { return }
    board.advance(to: now())
    fetchKeysAhead()
    loopTimer?.cancel()
    loopTimer = nil
    var wake = board.nextDue.map { $0.timeIntervalSince(now()) }
    defer { arm(after: wake) }
    guard loopRun.reading == nil, loopRun.report == nil, !loopRun.waitsForArrival else { return }
    guard port.atThreadBoundary, !promptWaits, check == VoiceAgentCheck(), checkRun == nil else { return }
    if let notBefore = loopRun.notBefore {
      let left = notBefore - scheduler.now
      if left > 0 {
        wake = min(wake ?? left, left)
        return
      }
      loopRun.notBefore = nil
    }
    if let sentence = loopRun.sentence, isOpen(sentence.sessionId) {
      if port.sayByApp(sentence.text) { loopRun.sentence = nil } else { loopRun.waitsForArrival = true }
      return
    }
    // An event of a session that is not open to the voice agent now (Google Vertex) waits in the queue.
    let held = Set(board.queue.map(\.sessionId).filter { !isOpen($0) })
    let lead = loopRun.lead.flatMap { board.queue.contains($0) && !held.contains($0.sessionId) ? $0 : nil }
    guard let delivery = lead.map(VoiceAgentSessionsBoard.Delivery.report) ?? board.next(holding: held) else { return }
    if !loopRun.standby, lead == nil {
      guard let arrival = loopRun.arrival else { return }
      let left = arrival + Self.quiet - scheduler.now
      if left > 0 {
        wake = min(wake ?? left, left)
        return
      }
    }
    switch delivery {
    case let .dialog(event): orderDialog(event, port: port)
    case let .report(event): readReport(event)
    case let .appSentence(events): sayNews(events, port: port)
    }
  }

  /// One prefetch of the voice keys for the events new in the queue.
  private func fetchKeysAhead() {
    let fresh = board.queue.contains { !loopRun.prefetched.contains($0) }
    loopRun.prefetched = board.queue
    if fresh { backend.prefetchCompanionKeys(forStart: false) }
  }

  /// The timer for `delay` seconds from now; none for no delay or one already over, so it never fires at once again.
  private func arm(after delay: TimeInterval?) {
    guard let delay, delay > 0 else { return }
    loopTimer?.cancel()
    loopTimer = scheduler.schedule(after: delay) { [weak self] in
      self?.loopTimer = nil
      self?.pump()
    }
  }

  /// The rows of the last catalog read with the app's current state.
  private func loopRows() -> [VoiceAgentSessionRow] {
    guard let catalog else { return [] }
    return VoiceAgentSessionList.rows(catalog: catalog, state: backend.state, handles: &handles, now: now())
  }

  private func nextItemId() -> String {
    loopRun.items += 1
    return "rarogapp\(loopRun.items)"
  }

  // MARK: - Dialogs and the app's sentence

  private func orderDialog(_ event: VoiceAgentSessionEvent, port: any VoiceAgentConversationPort) {
    guard let row = loopRows().first(where: { $0.sessionId == event.sessionId }) else {
      board.delivered(.dialog(event))
      return
    }
    // The dialog's line goes in its own item: the note the core sends before the order leaves it out.
    let wasNoted = noted.contains(event)
    if !wasNoted { noted.append(event) }
    let text = Self.updateItem([Self.updateLine(event, row: row)], rest: [VoiceAgentLoopText.dialogOrder])
    guard port.orderByApp(text, id: nextItemId()) else {
      if !wasNoted { noted.removeAll { $0 == event } }
      loopRun.waitsForArrival = true
      return
    }
    // The cue comes from the second player at once, so it is heard before the notice's first audio.
    port.cue(.sessionStands)
    loopRun.dialogOrdered = true
    board.heard(row.sessionId)
    board.delivered(.dialog(event))
  }

  private func sayNews(_ events: [VoiceAgentSessionEvent], port: any VoiceAgentConversationPort) {
    let rows = loopRows()
    var sentences: [String] = []
    var lines: [VoiceAgentLoopRun.Line] = []
    for event in events {
      guard let row = rows.first(where: { $0.sessionId == event.sessionId }),
        let sentence = UICopy.voiceAgentSessionsNews(event.kind, name: row.name)
      else { continue }
      sentences.append(sentence)
      let text = "\(Self.updateLine(event, row: row)) \(VoiceAgentLoopText.appSaid)"
      lines.append(.init(sessionId: event.sessionId, text: text))
    }
    guard sentences.isEmpty || port.sayByApp(UICopy.list(sentences, .sentence)) else {
      loopRun.waitsForArrival = true
      return
    }
    if !sentences.isEmpty { port.cue(.event) }
    loopRun.lines += lines
    for event in events { board.heard(event.sessionId) }
    board.delivered(.appSentence(events))
  }

  // MARK: - The report

  private func readReport(_ event: VoiceAgentSessionEvent) {
    guard let row = loopRows().first(where: { $0.sessionId == event.sessionId }) else {
      board.delivered(.report(event))
      return
    }
    loopRun.reading = event
    let start = discussion.cuts
    let arrivals = loopRun.arrivals
    Task { [weak self] in await self?.orderReport(event, row: row, since: start, arrivals: arrivals) }
  }

  /// The read's result came to a conversation that moved on: nothing goes before the next arrival at the boundary. An
  /// arrival that came while the turn was read (`arrivals` is the count from before the read) is that arrival, so the
  /// queue goes on.
  private func waitForArrival(since arrivals: Int) {
    guard loopRun.arrivals == arrivals else { return pump() }
    loopRun.waitsForArrival = true
  }

  /// Reads the report's turn and orders it when nothing changed meanwhile.
  private func orderReport(
    _ event: VoiceAgentSessionEvent, row: VoiceAgentSessionRow, since start: Int, arrivals: Int
  ) async {
    let fetched = await fetchTurns(of: [row], count: 1)
    // The conversation ended or started over while the turn was read.
    guard loopRun.reading == event else { return }
    loopRun.reading = nil
    let answer: SessionTurns
    switch fetched {
    case let .refused(_, code):
      trace("voice-agent: report refused (\(code))")
      if loopRun.lead == event { loopRun.lead = nil }
      returnOnce(event, line: Self.updateLine(event, row: row), noted: noted.contains(event))
      // Nothing changed in the conversation, so no arrival is owed: the queue goes on after the quiet.
      loopRun.notBefore = scheduler.now + Self.quiet
      pump()
      return
    case let .answers(answers):
      guard let first = answers.first else { return }
      answer = first
    }
    // The session started another conversation since the board last saw it: the event stands for the old one, so it
    // goes without a report. A session read before is compared in the read itself (`fetchTurns`).
    if let known = board.lines[event.sessionId]?.conversation, known != answer.turns.conversation {
      trace("voice-agent: report refused (\(Refusal.newConversation.code))")
      if loopRun.lead == event { loopRun.lead = nil }
      board.delivered(.report(event))
      pump()
      return
    }
    guard blocked() == nil, !discussion.overtaken(since: start), let port, port.atThreadBoundary, !promptWaits,
      check == VoiceAgentCheck(), checkRun == nil
    else {
      waitForArrival(since: arrivals)
      return
    }
    guard board.queue.contains(event) else {
      // The event left the queue or a newer one of the session took its place: the queue decides again.
      pump()
      return
    }
    let line = Self.updateLine(event, row: row)
    let text = Self.updateItem(
      [line], rest: [VoiceAgentSessionReads.text([answer], count: 1), VoiceAgentLoopText.reportOrder(name: row.name)])
    let id = nextItemId()
    let wasNoted = noted.contains(event)
    if !wasNoted { noted.append(event) }
    guard port.orderByApp(text, id: id, reportOn: row.name) else {
      if !wasNoted { noted.removeAll { $0 == event } }
      loopRun.waitsForArrival = true
      return
    }
    port.cue(.event)
    if loopRun.lead == event { loopRun.lead = nil }
    loopRun.report = VoiceAgentLoopRun.Report(
      event: event, itemId: id, name: row.name, line: line, wasNoted: wasNoted, previousRead: reads[row.sessionId],
      previousDiscussed: discussion.session)
    board.heard(row.sessionId)
    reads[row.sessionId] = Self.record(of: answer)
    discussion.show(
      VoiceAgentDiscussed(sessionId: row.sessionId, handle: row.handle, project: row.project, name: row.name))
    board.pointedAt(row.sessionId)
    trace("voice-agent: report ordered")
  }

  /// The report was heard: it leaves the queue and its read is new for the pick-up.
  private func reportHeard(_ report: VoiceAgentLoopRun.Report, pickUp: Bool) {
    loopRun.report = nil
    loopRun.returned.removeAll { $0 == report.event }
    board.delivered(.report(report.event))
    discussion.read([report.event.sessionId])
    keepInContext([report.event.sessionId], callId: nil, itemId: report.itemId)
    if discussion.session?.sessionId == report.event.sessionId { focusContext(on: report.event.sessionId) }
    // The record of this report: a later read of the session must not take its place at the pick-up.
    guard pickUp, let read = reads[report.event.sessionId] else { return }
    loopRun.pickUps.removeAll { $0.sessionId == read.sessionId }
    loopRun.pickUps.append(read)
  }

  /// Nothing of the report was heard: its item goes and what it changed comes back; it waits once more, then it is a
  /// note.
  private func reportNotHeard(_ report: VoiceAgentLoopRun.Report) {
    loopRun.report = nil
    port?.deleteItems([report.itemId])
    restore(report)
    if !report.wasNoted { noted.removeAll { $0 == report.event } }
    returnOnce(report.event, line: report.line, noted: report.wasNoted)
  }

  /// A report that did not reach the user: the first time its event waits in the queue again; the second time it
  /// leaves the queue and its line goes in the next note, unless a note already gave it (`noted`).
  private func returnOnce(_ event: VoiceAgentSessionEvent, line: String, noted: Bool) {
    guard loopRun.returned.contains(event) else {
      loopRun.returned.append(event)
      return
    }
    loopRun.returned.removeAll { $0 == event }
    board.delivered(.report(event))
    if !noted { loopRun.lines.append(.init(sessionId: event.sessionId, text: line)) }
  }

  /// The read record and the discussed session from before the report.
  func restore(_ report: VoiceAgentLoopRun.Report) {
    reads[report.event.sessionId] = report.previousRead
    if discussion.session?.sessionId == report.event.sessionId { discussion.show(report.previousDiscussed) }
  }

  /// The answer to the user's utterance after reports played out whole: each report picks up the result it read, once
  /// per read.
  private func pickUpReported() {
    let records = loopRun.pickUps
    loopRun.pickUps = []
    for read in records where discussion.pickUp(read.sessionId) {
      guard blocked() == nil, read.hadMessages else { continue }
      pickUp(read)
    }
  }
}
