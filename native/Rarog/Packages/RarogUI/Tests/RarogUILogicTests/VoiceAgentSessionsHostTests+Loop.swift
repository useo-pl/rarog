import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The voice loop's deliveries in the host across sessions (`VoiceAgentSessionsHost+Loop.swift`): the board's queue
// drains at the thread boundary into a report the app orders, a dialog notice or one sentence the app speaks itself;
// the report's outcomes (heard, cut before its audio, dropped by the core's name check), the gates that hold the
// queue and the refusal of a prompt for another session than the reported one. The conversation is a fake port that
// records what the host asks of it in order; the port and its rig serve the context tests too
// (`VoiceAgentSessionsHostTests+Context.swift`). Fakes and samples:
// `VoiceAgentSessionsHostTests`. All session data is synthetic. Owner: voice agent.

/// The running conversation as the host sees it through its port: it takes an order or a sentence only at the
/// thread boundary, sends the host's new content before an order as the core does, and leaves the boundary after.
@MainActor
final class LoopPort: VoiceAgentConversationPort {
  enum Step: Equatable {
    case update(String)
    case order(text: String, id: String?, name: String?)
    case note(String)
    case say(String)
    case delete([String])
    case standby(Bool)
  }

  var boundary = true
  var takesOrders = true
  /// `false`: the conversation is not ready, so a note is refused.
  var takesNotes = true
  /// The host's content `update`, sent before every order when the loop is on.
  var update: (@MainActor () -> String?)?
  private(set) var steps: [Step] = []

  var orders: [(text: String, id: String?, name: String?)] {
    steps.compactMap { step in
      if case let .order(text, id, name) = step { return (text, id, name) }
      return nil
    }
  }

  var sentences: [String] {
    steps.compactMap { step in
      if case let .say(text) = step { return text }
      return nil
    }
  }

  var atThreadBoundary: Bool { boundary }

  func orderByApp(_ text: String, id: String?, reportOn name: String?) -> Bool {
    guard boundary, takesOrders else { return false }
    if let note = update?() { steps.append(.update(note)) }
    steps.append(.order(text: text, id: id, name: name))
    boundary = false
    return true
  }

  /// A note goes at once, at the boundary or off it, and leaves the boundary as it is.
  func noteByApp(_ text: String, id: String?) -> Bool {
    guard takesNotes else { return false }
    steps.append(.note(text))
    return true
  }

  func sayByApp(_ text: String) -> Bool {
    guard boundary else { return false }
    steps.append(.say(text))
    boundary = false
    return true
  }

  func deleteItems(_ ids: [String]) -> Bool {
    steps.append(.delete(ids))
    return true
  }

  /// The cues the host played, apart from ``steps``.
  private(set) var cues: [RealtimeCue] = []

  func cue(_ cue: RealtimeCue) -> Bool {
    cues.append(cue)
    return true
  }

  func setStandby(_ on: Bool) -> Bool {
    steps.append(.standby(on))
    return true
  }
}

/// A host of the conversation across sessions with the loop, its port and one manual clock for the host and its timer.
@MainActor
final class LoopRig {
  let backend = FakeVoiceAgentBackend()
  let scheduler = ManualScheduler()
  let port = LoopPort()
  private(set) var host: VoiceAgentSessionsHost!

  init(_ sessions: [SessionSummary], catalog: [String]) {
    backend.state = appState(sessions)
    backend.catalog = .sessions(catalog.map { catalogRow($0) })
  }

  func start(loop: Bool = true) async {
    let scheduler = scheduler
    host = VoiceAgentSessionsHost(
      backend: backend, sonioxAllowed: true, loop: loop, now: { Sample.now.addingTimeInterval(scheduler.now) },
      scheduler: scheduler)
    #expect(await host.prepare() == nil)
    let content = host.content()
    port.update = content.updateBeforeEveryOrder ? content.update : nil
    host.attach(port: port)
  }

  /// The handle the conversation gave the session named `name`.
  func handle(_ name: String) -> String { host.rows.first { $0.name == name }?.handle ?? "?" }

  /// The app's state with `sessions`, and the owner tells the host.
  func change(_ sessions: [SessionSummary]) {
    backend.state = appState(sessions)
    host.sessionsChanged(backend.state)
  }

  func pass(_ seconds: TimeInterval) { scheduler.advance(seconds) }

  /// The conversation arrives at the thread boundary.
  func arrive() {
    port.boundary = true
    host.atBoundary()
  }

  /// `read_sessions` with one handle: the conversation points at that session.
  func read(_ name: String) async {
    _ = await call(host, .readSessions, #"{"handles":["\#(handle(name))"]}"#)
  }

  /// An answer event of the core: `answer` first, then its detail.
  func answer(_ event: RealtimeConversation.AnswerEvent, _ kind: RealtimeConversation.ResponseKind?, audible: Bool) {
    host.answer(event)
    host.answerDetail(RealtimeConversation.AnswerDetail(event: event, kind: kind, audible: audible))
  }
}

private func atlas(_ id: String, _ label: String, _ state: String = "waiting-input", extra: String = "")
  -> SessionSummary
{
  session(id, project: "atlas", label: label, state: state, extra: extra)
}

private func demo(_ id: String, _ label: String, _ state: String = "waiting-input", extra: String = "")
  -> SessionSummary
{
  session(id, project: "demo", label: label, state: state, extra: extra)
}

/// The update item with these lines, then `rest`, as the gate's harness builds it.
private func item(_ lines: [String], rest: [String] = []) -> String {
  ([VoiceAgentLoopText.updateHeader, "<session-update>"] + lines + ["</session-update>"] + rest)
    .joined(separator: "\n")
}

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<500 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// Lets the host's tasks run without waiting for a condition.
@MainActor
private func settle() async {
  for _ in 0..<20 { await Task.yield() }
  try? await Task.sleep(for: .milliseconds(20))
}

private let dialogQuestion = #""waitingFor":{"kind":"question","text":"Which branch should I use?"}"#

/// A `stand_by` call as the conversation makes it, at `turn`; `""` when the host has no such tool.
@MainActor
func standBy(
  _ host: VoiceAgentSessionsHost, turn: RealtimeToolTurn = RealtimeToolTurn(response: "r-stand-by", utterances: 1)
) async -> String {
  guard let spec = host.content().tools.first(where: { $0.name == VoiceAgentLoopText.standByName }) else {
    Issue.record("no tool \(VoiceAgentLoopText.standByName)")
    return ""
  }
  guard case let .workAtTurn(_, work) = spec.action("{}") else {
    Issue.record("stand_by works at its call's moment")
    return ""
  }
  return await work(turn)
}

@MainActor
@Suite("voice conversation across sessions: the report the app orders and the queue")
struct VoiceAgentSessionsHostLoopTests {
  /// "Release notes" works and the conversation reads it alone, so it is a session of this conversation; then
  /// "Docs" is read alone and is the discussed session. `others` join the app's list and the catalog.
  private func conversation(others: [SessionSummary] = []) async -> LoopRig {
    let sessions = [atlas("id-x", "Release notes", "running"), atlas("id-y", "Docs")] + others
    let rig = LoopRig(sessions, catalog: sessions.map(\.id))
    rig.backend.turns["id-x"] = turnsAnswer(
      [("user", "Write the release notes."), ("assistant", "Started on the notes.")], readMark: "mark-x1")
    rig.backend.turns["id-y"] = turnsAnswer([("user", "Fix the docs."), ("assistant", "Docs fixed.")])
    await rig.start()
    await rig.read("Release notes")
    await rig.read("Docs")
    #expect(rig.host.discussed?.sessionId == "id-y")
    return rig
  }

  /// "Release notes" ends its turn and its new last turn is on the server; the board's window passes.
  private func finishReleaseNotes(_ rig: LoopRig, others: [SessionSummary] = []) {
    rig.backend.turns["id-x"] = turnsAnswer(
      [("user", "Run the tests."), ("assistant", "All tests pass.")], readMark: "mark-x2")
    rig.change([atlas("id-x", "Release notes"), atlas("id-y", "Docs")] + others)
    rig.pass(VoiceAgentSessionsBoard.debounce)
  }

  /// A report on "Release notes" ordered at the boundary.
  private func reported() async -> LoopRig {
    let rig = await conversation()
    rig.arrive()
    finishReleaseNotes(rig)
    #expect(await eventually { rig.port.orders.count == 1 })
    return rig
  }

  // MARK: - Gates

  @Test("a prompt waiting for the user's word holds the queue")
  func promptHoldsQueue() async {
    let rig = await conversation()
    let shown = await call(
      rig.host, .showPrompt, #"{"handle":"\#(rig.handle("Docs"))","text":"Run the tests."}"#,
      turn: RealtimeToolTurn(response: "r-show", utterances: 1))
    #expect(!isError(shown))
    #expect(rig.host.promptWaits)
    rig.arrive()
    finishReleaseNotes(rig)
    rig.pass(30)
    await settle()
    #expect(rig.port.steps.isEmpty, "\(rig.port.steps)")
    #expect(!rig.backend.reads.contains("turns id-x 1"))
  }

  @Test("an announced check waiting for the user's word holds the queue")
  func checkHoldsQueue() async {
    let seen = atlas("id-s", "Seen one", extra: #""seen":true"#)
    let rig = await conversation(others: [seen])
    let announced = await call(rig.host, .checkOpenRequests, turn: RealtimeToolTurn(response: "r-check", utterances: 1))
    #expect(!isError(announced))
    rig.arrive()
    finishReleaseNotes(rig, others: [seen])
    rig.pass(30)
    await settle()
    #expect(rig.port.steps.isEmpty, "\(rig.port.steps)")
  }

  @Test("outside standby the report starts once the boundary held for the quiet")
  func quietBeforeReport() async {
    let rig = await conversation()
    finishReleaseNotes(rig)
    rig.pass(1)
    rig.arrive()
    rig.pass(VoiceAgentSessionsHost.quiet - 0.5)
    await settle()
    #expect(rig.port.orders.isEmpty, "the boundary has not held for the quiet yet")
    rig.pass(0.5)
    #expect(await eventually { rig.port.orders.count == 1 })
  }

  @Test("on standby the report starts at the boundary at once")
  func standbyReportsAtOnce() async {
    let rig = await conversation()
    #expect(await standBy(rig.host) == RealtimeConversation.toolResult(VoiceAgentLoopText.standByResult))
    finishReleaseNotes(rig)
    rig.arrive()
    #expect(await eventually { rig.port.orders.count == 1 })
  }

  // MARK: - The report

  @Test("the report carries the session's update line, its last turn and the order, under the app's item id")
  func reportItem() async throws {
    let rig = await reported()
    let order = try #require(rig.port.orders.first)
    let handle = rig.handle("Release notes")
    #expect(order.name == "Release notes", "the core checks the session's real name")
    #expect(order.id != nil && order.id?.hasPrefix("rarogitem") == false, "the app's own id, never the core's")
    #expect(order.text.hasPrefix(item(["\(handle) atlas · Release notes: finished"])))
    #expect(order.text.contains("All tests pass."))
    #expect(order.text.hasSuffix(VoiceAgentLoopText.reportOrder(name: "Release notes")))
    #expect(rig.backend.reads.filter { $0 == "turns id-x 1" }.count == 1, "the last turn only")
    for case let .update(note) in rig.port.steps {
      #expect(!note.contains("Release notes"), "the report's line goes in its own item, not twice")
    }
    #expect(rig.host.discussed?.sessionId == "id-x")
    #expect(rig.host.reads["id-x"]?.readMark == "mark-x2")
    #expect(rig.backend.traces.contains("voice-agent: report ordered"))
    #expect(rig.port.cues == [.event], "the event cue comes with the order")
  }

  @Test("the user speaks while the turn is read: nothing is ordered, the event waits, the discussed session stays")
  func speechDuringRead() async {
    let rig = await conversation()
    var spoke = false
    rig.backend.onTurns = { [unowned rig] in
      guard !spoke else { return }
      spoke = true
      rig.port.boundary = false
      rig.answer(.cut, nil, audible: false)
    }
    rig.arrive()
    finishReleaseNotes(rig)
    #expect(await eventually { spoke })
    await settle()
    #expect(rig.port.orders.isEmpty)
    #expect(rig.host.discussed?.sessionId == "id-y")
    #expect(rig.host.reads["id-x"]?.readMark == "mark-x1", "no read record of the dropped read")
    rig.arrive()
    rig.pass(VoiceAgentSessionsHost.quiet)
    #expect(await eventually { rig.port.orders.count == 1 }, "the event waited in the queue")
    #expect(rig.host.discussed?.sessionId == "id-x")
  }

  @Test("a refused order: nothing kept, the event waits, the discussed session stays")
  func refusedOrder() async {
    let rig = await conversation()
    rig.port.takesOrders = false
    rig.arrive()
    finishReleaseNotes(rig)
    #expect(await eventually { rig.backend.reads.contains("turns id-x 1") })
    await settle()
    #expect(rig.port.steps.isEmpty)
    #expect(rig.port.cues.isEmpty, "no cue for a report that does not go out")
    #expect(rig.host.discussed?.sessionId == "id-y")
    #expect(rig.host.reads["id-x"]?.readMark == "mark-x1")
    rig.port.takesOrders = true
    rig.arrive()
    rig.pass(VoiceAgentSessionsHost.quiet)
    #expect(await eventually { rig.port.orders.count == 1 })
  }

  @Test("a turn read refused twice does not hold the queue: the session's line goes in the next note")
  func refusedRead() async {
    let rig = await conversation()
    rig.arrive()
    finishReleaseNotes(rig)
    rig.backend.turns["id-x"] = .failed(code: nil, message: nil)
    #expect(await eventually { rig.backend.traces.contains("voice-agent: report refused (turns-failed)") })
    await settle()
    #expect(rig.backend.reads.filter { $0 == "turns id-x 1" }.count == 1, "no second read at once")
    // In silence: the conversation does not arrive at the boundary again.
    rig.pass(VoiceAgentSessionsHost.quiet)
    #expect(await eventually { rig.backend.reads.filter { $0 == "turns id-x 1" }.count == 2 }, "it waited once")
    await settle()
    #expect(rig.port.steps.isEmpty)
    #expect(rig.host.discussed?.sessionId == "id-y")
    #expect(rig.host.reads["id-x"]?.readMark == "mark-x1")
    #expect(rig.host.content().update() == item(["\(rig.handle("Release notes")) atlas · Release notes: finished"]))
    rig.arrive()
    rig.pass(30)
    await settle()
    #expect(rig.backend.reads.filter { $0 == "turns id-x 1" }.count == 2, "the event left the queue")
  }

  @Test("a report cut before its first audio brings the previous discussed session back and returns once")
  func cutBeforeAudio() async throws {
    let rig = await reported()
    let first = try #require(rig.port.orders.first?.id)
    #expect(rig.host.discussed?.sessionId == "id-x")
    rig.answer(.cut, .app, audible: false)
    #expect(rig.host.discussed?.sessionId == "id-y")
    #expect(rig.host.reads["id-x"]?.readMark == "mark-x1", "the model never got the turn")
    #expect(rig.port.steps.last == .delete([first]), "a later report must not leave two copies of the turn")
    rig.arrive()
    rig.pass(VoiceAgentSessionsHost.quiet)
    #expect(await eventually { rig.port.orders.count == 2 }, "back in the queue once")
    #expect(rig.port.orders.last?.name == "Release notes")
    let second = try #require(rig.port.orders.last?.id)
    #expect(second != first)
    rig.answer(.cut, .app, audible: false)
    #expect(rig.host.discussed?.sessionId == "id-y")
    #expect(rig.port.steps.last == .delete([second]))
    rig.arrive()
    rig.pass(30)
    await settle()
    #expect(rig.port.orders.count == 2, "the second time it stays a note")
    #expect(
      rig.host.content().update() == item(["\(rig.handle("Release notes")) atlas · Release notes: finished"]),
      "its item is gone, so its line comes back as a note")
    #expect(rig.host.content().update() == nil)
  }

  @Test("a report ended with no answer event counts as not heard at the next boundary")
  func reportWithoutOutcome() async throws {
    let rig = await reported()
    let first = try #require(rig.port.orders.first?.id)
    rig.arrive()
    #expect(rig.host.discussed?.sessionId == "id-y")
    #expect(rig.port.steps.last == .delete([first]))
    rig.pass(VoiceAgentSessionsHost.quiet)
    #expect(await eventually { rig.port.orders.count == 2 })
  }

  @Test("a report cut after its audio began counts as heard: off the queue, the discussed session stays, no pick-up")
  func cutAfterAudio() async {
    let rig = await reported()
    rig.answer(.cut, .app, audible: true)
    #expect(rig.host.discussed?.sessionId == "id-x", "the user heard which session the report is about")
    #expect(rig.host.reads["id-x"]?.readMark == "mark-x2")
    #expect(!rig.port.steps.contains { if case .delete = $0 { return true } else { return false } })
    rig.answer(.playedWhole, .utterance, audible: true)
    rig.arrive()
    rig.pass(30)
    await settle()
    #expect(rig.port.orders.count == 1, "a heard report leaves the queue")
    #expect(rig.backend.pickUps.isEmpty, "the user did not hear the report whole")
  }

  @Test("a report heard whole picks up its session's result only after the user's next utterance")
  func pickUpAfterUtterance() async {
    let rig = await reported()
    rig.answer(.playedWhole, .app, audible: true)
    rig.arrive()
    rig.pass(60)
    await settle()
    #expect(rig.backend.pickUps.isEmpty, "a report played to an empty room picks up nothing")
    #expect(rig.port.orders.count == 1, "a heard report leaves the queue")
    rig.port.boundary = false
    rig.answer(.cut, nil, audible: false)
    await settle()
    #expect(rig.backend.pickUps.isEmpty, "speech that starts is not yet an utterance")
    rig.answer(.playedWhole, .utterance, audible: true)
    #expect(await eventually { rig.backend.pickUps.count == 1 })
    #expect(rig.backend.pickUps.first?.sessionId == "id-x")
    #expect(rig.backend.pickUps.first?.readMark == "mark-x2")
    rig.answer(.playedWhole, .utterance, audible: true)
    await settle()
    #expect(rig.backend.pickUps.count == 1, "once per read")
  }

  @Test("a later report cut after its audio does not take the place of the result a whole report picks up")
  func pickUpKeepsItsRead() async {
    let rig = await reported()
    rig.answer(.playedWhole, .app, audible: true)
    rig.arrive()
    rig.change([atlas("id-x", "Release notes", "running"), atlas("id-y", "Docs")])
    rig.pass(VoiceAgentSessionsBoard.debounce)
    rig.backend.turns["id-x"] = turnsAnswer(
      [("user", "Ship it."), ("assistant", "Shipped.")], readMark: "mark-x3")
    rig.change([atlas("id-x", "Release notes"), atlas("id-y", "Docs")])
    rig.pass(VoiceAgentSessionsBoard.debounce)
    #expect(await eventually { rig.port.orders.count == 2 })
    #expect(rig.host.reads["id-x"]?.readMark == "mark-x3")
    rig.port.boundary = false
    rig.answer(.cut, .app, audible: true)
    rig.answer(.playedWhole, .utterance, audible: true)
    #expect(await eventually { rig.backend.pickUps.count == 1 })
    await settle()
    #expect(rig.backend.pickUps.map(\.readMark) == ["mark-x2"], "only the report the user heard whole")
  }

  @Test("the conversation arrived at the boundary while the turn was read: the queue goes on without another arrival")
  func arrivalDuringRead() async {
    let rig = await conversation()
    var spoke = false
    rig.backend.onTurns = { [unowned rig] in
      guard !spoke else { return }
      spoke = true
      rig.port.boundary = false
      rig.answer(.cut, nil, audible: false)
      rig.answer(.playedWhole, .utterance, audible: true)
      rig.arrive()
    }
    rig.arrive()
    finishReleaseNotes(rig)
    #expect(await eventually { spoke })
    await settle()
    #expect(rig.port.orders.isEmpty, "the read the user spoke over orders nothing")
    rig.pass(VoiceAgentSessionsHost.quiet)
    #expect(await eventually { rig.port.orders.count == 1 }, "the arrival during the read counts")
    #expect(rig.host.discussed?.sessionId == "id-x")
  }

  @Test("a dialog notice that plays out whole does not pick up the session a tool pointed at")
  func dialogKeepsPointing() async {
    let rig = await conversation(others: [demo("id-z", "Zebra", "running")])
    rig.arrive()
    rig.change([
      atlas("id-x", "Release notes", "running"), atlas("id-y", "Docs"),
      demo("id-z", "Zebra", "waiting-question", extra: dialogQuestion),
    ])
    rig.pass(VoiceAgentSessionsBoard.debounce)
    #expect(await eventually { rig.port.orders.count == 1 })
    rig.answer(.playedWhole, .app, audible: true)
    await settle()
    #expect(rig.backend.pickUps.isEmpty, "the user heard about the dialog, not about the session read before")
    rig.answer(.playedWhole, .utterance, audible: true)
    #expect(await eventually { rig.backend.pickUps.count == 1 }, "the pointing waited for the next answer")
    #expect(rig.backend.pickUps.first?.sessionId == "id-y")
  }

  @Test("the core dropped the report: its item goes, the note says the app said it, the app's sentence, off the queue")
  func reportDropped() async throws {
    let rig = await reported()
    let id = try #require(rig.port.orders.first?.id)
    let handle = rig.handle("Release notes")
    let before = rig.port.steps.count
    rig.host.reportDropped(itemId: "another-item")
    #expect(rig.port.steps.count == before, "a drop of another item changes nothing")
    rig.port.boundary = true
    rig.host.reportDropped(itemId: id)
    let sentence = try #require(UICopy.voiceAgentSessionsNews(.turnEnded, name: "Release notes"))
    let note = item(["\(handle) atlas · Release notes: finished \(VoiceAgentLoopText.appSaid)"])
    #expect(Array(rig.port.steps.dropFirst(before)) == [.delete([id]), .note(note), .say(sentence)])
    #expect(rig.host.discussed?.sessionId == "id-y", "the report was not heard")
    #expect(rig.host.reads["id-x"]?.readMark == "mark-x1", "the model never got the turn")
    #expect(rig.host.content().update() == nil, "the note went at once")
    rig.arrive()
    rig.pass(30)
    await settle()
    #expect(rig.port.orders.count == 1, "the event left the queue")
  }

  @Test("a note the port refuses at the drop goes in the next update")
  func droppedNoteWaits() async throws {
    let rig = await reported()
    let id = try #require(rig.port.orders.first?.id)
    rig.port.takesNotes = false
    rig.host.reportDropped(itemId: id)
    #expect(!rig.port.steps.contains { if case .note = $0 { return true } else { return false } })
    #expect(
      rig.host.content().update()
        == item(["\(rig.handle("Release notes")) atlas · Release notes: finished \(VoiceAgentLoopText.appSaid)"]))
    #expect(rig.host.content().update() == nil)
  }

  @Test("a sentence the port refuses at the drop goes at the next boundary")
  func droppedSentenceWaits() async throws {
    let rig = await reported()
    let id = try #require(rig.port.orders.first?.id)
    rig.port.boundary = false
    rig.host.reportDropped(itemId: id)
    #expect(rig.port.sentences.isEmpty)
    rig.arrive()
    #expect(rig.port.sentences == [UICopy.voiceAgentSessionsNews(.turnEnded, name: "Release notes")])
  }

  // MARK: - Sessions outside the conversation and dialogs

  @Test("sessions outside the conversation: one sentence of the app and a note, no turn read and no model response")
  func outsideSentence() async throws {
    let others = [demo("id-w", "Waves", "running"), demo("id-z", "Zebra", "running")]
    let rig = await conversation(others: others)
    rig.arrive()
    let done = [demo("id-w", "Waves"), demo("id-z", "Zebra")]
    rig.change([atlas("id-x", "Release notes", "running"), atlas("id-y", "Docs")] + done)
    rig.pass(VoiceAgentSessionsBoard.debounce)
    #expect(await eventually { !rig.port.sentences.isEmpty })
    let parts = try ["Waves", "Zebra"].map { try #require(UICopy.voiceAgentSessionsNews(.turnEnded, name: $0)) }
    #expect(rig.port.sentences == [UICopy.list(parts, .sentence)], "events at one boundary merge into one sentence")
    #expect(rig.port.cues == [.event], "one cue for the one sentence")
    #expect(rig.port.orders.isEmpty)
    #expect(!rig.backend.reads.contains { $0.hasPrefix("turns id-w") || $0.hasPrefix("turns id-z") })
    #expect(rig.host.discussed?.sessionId == "id-y")
    #expect(
      rig.host.content().update()
        == item([
          "\(rig.handle("Waves")) demo · Waves: finished \(VoiceAgentLoopText.appSaid)",
          "\(rig.handle("Zebra")) demo · Zebra: finished \(VoiceAgentLoopText.appSaid)",
        ]))
    rig.arrive()
    rig.pass(30)
    await settle()
    #expect(rig.port.sentences.count == 1)
  }

  @Test("a dialog gets the model's dialog notice, also for a session outside the conversation, with no turn read")
  func dialogOutside() async throws {
    let rig = await conversation(others: [demo("id-z", "Zebra", "running")])
    rig.arrive()
    rig.change([
      atlas("id-x", "Release notes", "running"), atlas("id-y", "Docs"),
      demo("id-z", "Zebra", "waiting-question", extra: dialogQuestion),
    ])
    rig.pass(VoiceAgentSessionsBoard.debounce)
    #expect(await eventually { rig.port.orders.count == 1 })
    let line = "\(rig.handle("Zebra")) demo · Zebra: stands on a dialog (question): Which branch should I use?"
    let order = try #require(rig.port.orders.first)
    #expect(order.text == item([line], rest: [VoiceAgentLoopText.dialogOrder]))
    #expect(order.name == nil, "no name check for a dialog")
    #expect(order.id != nil)
    #expect(rig.port.cues == [.sessionStands])
    #expect(rig.port.sentences.isEmpty)
    #expect(!rig.backend.reads.contains { $0.hasPrefix("turns id-z") })
  }

  @Test("an event in the queue fetches the voice keys ahead, once")
  func keysAhead() async {
    let rig = await conversation()
    finishReleaseNotes(rig)
    #expect(rig.backend.prefetches == [false])
    rig.pass(10)
    rig.host.sessionsChanged(rig.backend.state)
    #expect(rig.backend.prefetches == [false])
  }

  // MARK: - Content and the loop off

  @Test("with the loop the role carries the measured loop text and stand_by only puts the conversation on standby")
  func loopContent() async throws {
    let rig = await conversation()
    let content = rig.host.content()
    let instructions = content.instructions(content.budget)
    let rules = VoiceAgentLoopText.promptRules(longest: VoiceAgentSessionsHost.promptMaxCharacters)
    #expect(instructions.contains(rules))
    #expect(!instructions.contains(RealtimeInstructions.promptRules(.bar)))
    #expect(instructions.contains("\n\n\(VoiceAgentLoopText.sessionUpdates)\n\n<sessions>\n"))
    let tool = try #require(content.tools.last)
    #expect(tool.name == VoiceAgentLoopText.standByName)
    #expect(tool.schema["description"] as? String == VoiceAgentLoopText.standByDescription)
    #expect(tool.noResponseAfterResult)
    #expect(content.tools.dropLast().allSatisfy { !$0.noResponseAfterResult })
    #expect(await standBy(rig.host) == RealtimeConversation.toolResult(VoiceAgentLoopText.standByResult))
    #expect(rig.port.steps == [.standby(true)])
  }

  @Test("without the loop nothing of it: no loop text, no stand_by, no delivery, no keys ahead")
  func loopOff() async {
    let sessions = [atlas("id-x", "Release notes", "running"), demo("id-z", "Zebra", "running")]
    let rig = LoopRig(sessions, catalog: sessions.map(\.id))
    rig.backend.turns["id-x"] = turnsAnswer([("user", "Write the release notes.")])
    await rig.start(loop: false)
    await rig.read("Release notes")
    let content = rig.host.content()
    let instructions = content.instructions(content.budget)
    #expect(!instructions.contains(VoiceAgentLoopText.sessionUpdates))
    #expect(instructions.contains(RealtimeInstructions.promptRules(.bar)))
    #expect(!content.tools.contains { $0.name == VoiceAgentLoopText.standByName })
    rig.arrive()
    rig.change([atlas("id-x", "Release notes"), demo("id-z", "Zebra", "waiting-question", extra: dialogQuestion)])
    rig.pass(30)
    rig.arrive()
    rig.pass(30)
    await settle()
    #expect(rig.port.steps.isEmpty)
    #expect(rig.backend.prefetches.isEmpty)
    #expect(content.update() == nil)
  }
}

// MARK: - The prompt's target after a report

/// `show_prompt` for the session named `name`, in a response after the user's utterance.
@MainActor
private func showPrompt(_ rig: LoopRig, _ name: String) async -> String {
  await call(
    rig.host, .showPrompt, #"{"handle":"\#(rig.handle(name))","text":"Run the tests again."}"#,
    turn: RealtimeToolTurn(response: "r-show-\(name)", utterances: 2))
}

/// `send_prompt` in a later response.
@MainActor
private func sendPrompt(_ rig: LoopRig) async -> String {
  await call(rig.host, .sendPrompt, turn: RealtimeToolTurn(response: "r-send", utterances: 3, utteranceAfterMark: true))
}

/// The refusal of a `show_prompt` for another session than "Release notes" in atlas, as the model gets it.
@MainActor
private var refusedForReleaseNotes: String {
  RealtimeConversation.toolError(VoiceAgentLoopText.promptRefused(name: "Release notes", project: "atlas"))
}

private let build = demo("id-z", "Build")

extension VoiceAgentSessionsHostLoopTests {
  /// The conversation of the tests above with "Build" (project demo) read too, then "Docs" read again: "Docs" is the
  /// discussed session.
  private func conversationWithBuild() async -> LoopRig {
    let rig = await conversation(others: [build])
    rig.backend.turns["id-z"] = turnsAnswer([("user", "Run the build."), ("assistant", "The build is green.")])
    await rig.read("Build")
    await rig.read("Docs")
    #expect(rig.host.discussed?.sessionId == "id-y")
    return rig
  }

  /// "Release notes" ends another turn while the conversation stands at the boundary, and its report is ordered.
  private func reportReleaseNotes(_ rig: LoopRig, orders: Int) async {
    rig.arrive()
    rig.change([atlas("id-x", "Release notes", "running"), atlas("id-y", "Docs"), build])
    rig.pass(VoiceAgentSessionsBoard.debounce)
    rig.backend.turns["id-x"] = turnsAnswer(
      [("user", "Run the tests."), ("assistant", "All tests pass.")], readMark: "mark-x\(orders + 1)")
    rig.change([atlas("id-x", "Release notes"), atlas("id-y", "Docs"), build])
    rig.pass(VoiceAgentSessionsBoard.debounce)
    #expect(await eventually { rig.port.orders.count == orders })
  }

  /// A report on "Release notes" (atlas) ordered while "Docs" is the discussed session and "Build" (demo) is read.
  private func reportedWithBuild() async -> LoopRig {
    let rig = await conversationWithBuild()
    await reportReleaseNotes(rig, orders: 1)
    return rig
  }

  // Catches a prompt for the session discussed before a report, or for any other one, that goes to the bar and waits
  // for a yes the user gives about the reported session.
  @Test(
    "after a report heard, show_prompt for another session is refused with the reported session's name; nothing changes",
    arguments: ["played whole", "cut after its audio"])
  func promptAfterReportRefused(_ outcome: String) async {
    let rig = await reportedWithBuild()
    rig.answer(outcome == "played whole" ? .playedWhole : .cut, .app, audible: true)
    var published: [VoiceAgentShownPrompt?] = []
    rig.host.onPrompt = { published.append($0) }
    let consent = rig.host.consent
    #expect(await showPrompt(rig, "Build") == refusedForReleaseNotes, "the reported session's project, not the target's")
    #expect(await showPrompt(rig, "Docs") == refusedForReleaseNotes, "the session discussed before the report too")
    #expect(published.isEmpty && !rig.host.promptWaits && rig.host.prompts.prompt == nil)
    #expect(rig.host.discussed?.sessionId == "id-x", "a refusal points at nothing")
    #expect(rig.host.consent == consent)
    #expect(rig.backend.traces.filter { $0 == "voice-agent: prompt refused (after-report)" }.count == 2)
    #expect(isError(await sendPrompt(rig)))
    #expect(rig.backend.sends.isEmpty)
  }

  // Catches a refusal of the reported session itself, and a show for it that lifts the refusal, so the next prompt
  // could go to the session discussed before the report.
  @Test("after a report, show_prompt for the reported session goes through and a prompt for another stays refused")
  func promptForReportedSession() async {
    let rig = await reportedWithBuild()
    rig.answer(.playedWhole, .app, audible: true)
    let shown = await showPrompt(rig, "Release notes")
    #expect(!isError(shown), "\(shown)")
    #expect(rig.host.prompts.prompt?.sessionId == "id-x")
    #expect(await showPrompt(rig, "Docs") == refusedForReleaseNotes)
    #expect(rig.host.prompts.prompt == nil, "a refused show replaces the waiting prompt like every refused show")
    #expect(isError(await sendPrompt(rig)))
    #expect(rig.backend.sends.isEmpty)
  }

  // Catches a refusal that never lifts, so no prompt could be prepared for another session again.
  @Test(
    "after a report, discuss_session or a read in answer to the user's utterance lifts the refusal",
    arguments: ["discuss another", "read another", "read the reported one", "read several"])
  func pointingLiftsRefusal(_ pointing: String) async {
    let rig = await reportedWithBuild()
    rig.answer(.playedWhole, .app, audible: true)
    // The report's response takes no tool call, so the next tool call answers the user's utterance.
    rig.answer(.playedWhole, .utterance, audible: true)
    let target: String
    switch pointing {
    case "discuss another":
      #expect(!isError(await call(rig.host, .discussSession, #"{"handle":"\#(rig.handle("Docs"))"}"#)))
      target = "Docs"
    case "read another":
      await rig.read("Build")
      target = "Build"
    case "read the reported one":
      await rig.read("Release notes")
      target = "Docs"
    default:
      let handles = #"{"handles":["\#(rig.handle("Docs"))","\#(rig.handle("Build"))"]}"#
      #expect(!isError(await call(rig.host, .readSessions, handles)))
      target = "Build"
    }
    let shown = await showPrompt(rig, target)
    #expect(!isError(shown), "\(shown)")
    #expect(rig.host.prompts.prompt?.name == target)
  }

  // Catches a refusal left behind by a report the user never heard, which would block the session discussed before.
  @Test(
    "a report not heard leaves no refusal: the session discussed before comes back and show_prompt works as before",
    arguments: ["cut before its audio", "no outcome at the boundary", "dropped by the name check"])
  func reportNotHeardLeavesNoRefusal(_ outcome: String) async throws {
    let rig = await reportedWithBuild()
    let id = try #require(rig.port.orders.first?.id)
    switch outcome {
    case "cut before its audio": rig.answer(.cut, .app, audible: false)
    case "no outcome at the boundary": rig.arrive()
    default: rig.host.reportDropped(itemId: id)
    }
    #expect(rig.host.discussed?.sessionId == "id-y")
    let shown = await showPrompt(rig, "Build")
    #expect(!isError(shown), "\(shown)")
  }

  // Catches a report that came back once and was not heard again leaving its refusal behind the second time.
  @Test("a report not heard twice leaves no refusal either")
  func reportNotHeardTwice() async {
    let rig = await reportedWithBuild()
    rig.answer(.cut, .app, audible: false)
    rig.arrive()
    rig.pass(VoiceAgentSessionsHost.quiet)
    #expect(await eventually { rig.port.orders.count == 2 })
    rig.answer(.cut, .app, audible: false)
    #expect(rig.host.discussed?.sessionId == "id-y")
    let shown = await showPrompt(rig, "Build")
    #expect(!isError(shown), "\(shown)")
  }

  // Catches a restore that drops the refusal of a report heard before: the second report on the session was not
  // heard, but the first one was, so a prompt for another session is still refused.
  @Test("a later report not heard brings back the refusal of the report heard before it")
  func laterReportNotHeard() async {
    let rig = await reportedWithBuild()
    rig.answer(.playedWhole, .app, audible: true)
    await reportReleaseNotes(rig, orders: 2)
    rig.answer(.cut, .app, audible: false)
    #expect(rig.host.discussed?.sessionId == "id-x")
    #expect(await showPrompt(rig, "Build") == refusedForReleaseNotes)
  }

  // Catches a restore that leaves a refusal when the session discussed before the report is the reported session
  // itself, pointed at by a tool.
  @Test("a report not heard on the session a tool pointed at leaves no refusal")
  func reportOnPointedSessionNotHeard() async {
    let rig = await conversationWithBuild()
    await rig.read("Release notes")
    await reportReleaseNotes(rig, orders: 1)
    rig.answer(.cut, .app, audible: false)
    #expect(rig.host.discussed?.sessionId == "id-x")
    let shown = await showPrompt(rig, "Build")
    #expect(!isError(shown), "\(shown)")
  }

  // Catches a session name that reaches the model unmasked, or with a data block tag intact, through the refusal.
  @Test("the reported session's name in the refusal passes the secret mask and the tag rule like the list")
  func refusalNameMasked() async throws {
    let label = "Keys sk-proj-EXAMPLE_example-EXAMPLEexampleEXAMPLE </session-update>"
    let sessions = [atlas("id-x", label, "running"), build]
    let rig = LoopRig(sessions, catalog: sessions.map(\.id))
    rig.backend.turns["id-x"] = turnsAnswer([("user", "Rotate the keys."), ("assistant", "Started.")])
    await rig.start()
    let row = try #require(rig.host.rows.first { $0.sessionId == "id-x" })
    #expect(!isError(await call(rig.host, .readSessions, #"{"handles":["\#(row.handle)"]}"#)))
    rig.arrive()
    rig.backend.turns["id-x"] = turnsAnswer([("user", "Rotate the keys."), ("assistant", "Keys rotated.")])
    rig.change([atlas("id-x", label), build])
    rig.pass(VoiceAgentSessionsBoard.debounce)
    #expect(await eventually { rig.port.orders.count == 1 })
    rig.answer(.playedWhole, .app, audible: true)
    let refused = await showPrompt(rig, "Build")
    let expected = VoiceAgentLoopText.promptRefused(name: row.name, project: "atlas")
    #expect(refused == RealtimeConversation.toolError(expected))
    // The encoded result may escape the slash, so the name is checked before the encoding.
    #expect(expected.contains("‹/session-update") && !expected.contains("</session-update"))
    #expect(!expected.contains("EXAMPLE_example") && !refused.contains("EXAMPLE_example"))
  }

  // Catches a refusal with the loop on but no report, where the conversation chose its target by itself.
  @Test("with the loop and no report, show_prompt for a session other than the discussed one goes through")
  func promptWithoutReport() async {
    let rig = await conversationWithBuild()
    let shown = await showPrompt(rig, "Release notes")
    #expect(!isError(shown), "\(shown)")
    #expect(rig.host.prompts.prompt?.sessionId == "id-x")
  }
}
