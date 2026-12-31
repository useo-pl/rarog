import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The conversation across sessions and Google Vertex (`VoiceAgentSessionsHost+Vertex.swift`): a session from Vertex
// drops out and the rest goes on; while that is not known, nothing of the session goes and its news waits. Rig:
// `VoiceAgentSessionsHostTests+Loop.swift`; samples: `VoiceAgentSessionsHostTests`, `VoiceAgentVertexTests`. All
// session data is synthetic. Owner: voice agent.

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

/// "Release notes" (`id-x`) with this fact and state, and "Docs" (`id-y`), which is never from Vertex.
private func sessions(_ fact: VertexFact, _ state: String = "waiting-input") -> [SessionSummary] {
  [
    session("id-x", project: "atlas", label: "Release notes", state: state, extra: fact.field),
    session("id-y", project: "atlas", label: "Docs", extra: VertexFact.notVertex.field),
  ]
}

extension LoopRig {
  /// The server says `fact` of "Release notes" in `state`, and the owner tells the host.
  fileprivate func say(_ fact: VertexFact, _ state: String = "waiting-input") {
    backend.state = vertexState(sessions(fact, state))
    host.sessionsChanged(backend.state)
  }

  /// Everything that reached the model through the port so far.
  fileprivate var given: String { port.steps.map { "\($0)" }.joined(separator: "\n") }
}

/// A started conversation over "Release notes" and "Docs", both open; "Release notes" stands in `state`.
@MainActor
private func conversation(_ state: String = "waiting-input", loop: Bool = true) async -> LoopRig {
  let rig = LoopRig(sessions(.notVertex, state), catalog: ["id-x", "id-y"])
  rig.backend.state = vertexState(sessions(.notVertex, state))
  rig.backend.turns["id-x"] = turnsAnswer([("user", "Write the notes."), ("assistant", "Notes written.")])
  rig.backend.turns["id-y"] = turnsAnswer([("user", "Fix the docs."), ("assistant", "Docs fixed.")])
  await rig.start(loop: loop)
  return rig
}

@MainActor
private func shown(_ rig: LoopRig, _ name: String) async -> String {
  await call(
    rig.host, .showPrompt, #"{"handle":"\#(rig.handle(name))","text":"Run the tests."}"#,
    turn: RealtimeToolTurn(response: "r-show", utterances: 1))
}

@MainActor
private func sendPrompt(_ rig: LoopRig, response: String) async -> String {
  await call(
    rig.host, .sendPrompt, turn: RealtimeToolTurn(response: response, utterances: 2, utteranceAfterMark: true))
}

@MainActor
@Suite("voice conversation across sessions: Google Vertex")
struct VoiceAgentSessionsHostVertexTests {
  // MARK: - The list

  // Catches a list that names a Vertex session or one nobody has judged, and a server without the protection that
  // loses sessions.
  @Test("the list and the instructions name only the sessions open to the voice agent", arguments: [true, false])
  func list(protected: Bool) async throws {
    let all = VertexFact.allCases.map { session("id-\($0)", label: "Session \($0)", extra: $0.field) }
    let backend = FakeVoiceAgentBackend()
    backend.state = vertexState(all, protected: protected)
    backend.catalog = .sessions(all.map { catalogRow($0.id) })
    let host = VoiceAgentSessionsHost(backend: backend, sonioxAllowed: true, now: { Sample.now })
    #expect(await host.prepare() == nil)
    let expected: Set = protected ? ["Session notVertex"] : ["Session notVertex", "Session vertex", "Session unknown"]
    #expect(Set(rows(await call(host, .listSessions)).compactMap { $0["name"] as? String }) == expected)
    let instructions = host.content().instructions(RealtimeProjector.budget)
    for fact in VertexFact.allCases {
      #expect(instructions.contains("Session \(fact)") == expected.contains("Session \(fact)"))
    }
  }

  // Catches a `#2` that tells the model a namesake exists.
  @Test("a namesake from Vertex gives the open session no ordinal")
  func namesake() async {
    let all = [
      session("id-a", label: "Alpha", extra: VertexFact.notVertex.field),
      session("id-b", label: "Alpha", extra: VertexFact.vertex.field),
    ]
    let backend = FakeVoiceAgentBackend()
    backend.state = vertexState(all)
    backend.catalog = .sessions(all.map { catalogRow($0.id) })
    let host = VoiceAgentSessionsHost(backend: backend, sonioxAllowed: true, now: { Sample.now })
    #expect(await host.prepare() == nil)
    #expect(host.rows.map(\.name) == ["Alpha"])
  }

  @Test("the instructions are read after the keys came: a session closed since the opening list is left out",
    arguments: [VertexFact.vertex, .unknown])
  func instructionsAfterTheKeys(fact: VertexFact) async {
    let rig = await conversation()
    rig.say(fact)
    let instructions = rig.host.content().instructions(RealtimeProjector.budget)
    #expect(!instructions.contains("Release notes") && instructions.contains("Docs"))
  }

  // MARK: - Tools

  @Test("a handle of a session no longer open answers as an unknown one, with no request; the others are read",
    arguments: [VertexFact.vertex, .unknown])
  func readClosed(fact: VertexFact) async {
    let rig = await conversation()
    let handle = rig.handle("Release notes")
    rig.say(fact)
    for (tool, arguments) in [
      (VoiceAgentSessionsTool.readSessions, #"{"handles":["\#(handle)"]}"#),
      (.askSession, #"{"handle":"\#(handle)","question":"Which key?"}"#),
    ] {
      let output = await call(rig.host, tool, arguments)
      #expect(isError(output) && !output.contains("Release notes"), "\(output)")
    }
    #expect(!rig.backend.reads.contains { $0.contains("id-x") }, "\(rig.backend.reads)")
    let docs = await call(rig.host, .readSessions, #"{"handles":["\#(rig.handle("Docs"))"]}"#)
    #expect(docs.contains("Docs fixed."))
  }

  // Catches an answer passed on although the session closed while it was on its way.
  @Test("a session that closes while its turns or its answer are on the way: nothing of it is passed on",
    arguments: [VertexFact.vertex, .unknown])
  func closesInFlight(fact: VertexFact) async {
    let rig = await conversation()
    let handle = rig.handle("Release notes")
    rig.backend.onTurns = { [unowned rig] in rig.say(fact) }
    let read = await call(rig.host, .readSessions, #"{"handles":["\#(handle)"]}"#)
    #expect(isError(read) && !read.contains("Notes written."), "\(read)")
    #expect(rig.host.reads["id-x"] == nil && rig.host.discussed == nil)
    rig.backend.onTurns = nil
    rig.say(.notVertex)
    rig.backend.holdAsk = true
    let asking = Task { await call(rig.host, .askSession, #"{"handle":"\#(handle)","question":"Which key?"}"#) }
    #expect(await eventually { rig.backend.askPending })
    rig.say(fact)
    rig.backend.releaseAsk()
    let answer = await asking.value
    #expect(isError(answer) && !answer.contains("It was fixed in turn 2."), "\(answer)")
  }

  // Catches a read of several sessions that hands over the first one, which closed while the second was read.
  @Test("a read of several sessions gives nothing when one of them closed before the read was whole")
  func readOfSeveral() async {
    let rig = await conversation()
    let handles = #"{"handles":["\#(rig.handle("Release notes"))","\#(rig.handle("Docs"))"]}"#
    rig.backend.onTurns = { [unowned rig] in
      if rig.backend.reads.last?.contains("id-y") == true { rig.say(.unknown) }
    }
    let read = await call(rig.host, .readSessions, handles)
    #expect(rig.backend.reads.filter { $0.hasPrefix("turns") }.count == 2)
    #expect(isError(read) && !read.contains("Notes written."), "\(read)")
  }

  @Test("a check leaves out the session that closed and still asks the others", arguments: ["before", "in flight", "server", "after its answer"])
  func check(_ when: String) async {
    func seen(_ fact: VertexFact) -> AppState {
      vertexState([
        session("id-1", label: "First", extra: #""seen":true,"# + VertexFact.notVertex.field, stateAgo: 60),
        session(
          "id-2", label: "Second", extra: #""seen":true"# + (fact == .unknown ? "" : ",\(fact.field)"), stateAgo: 120),
        session("id-3", label: "Third", extra: #""seen":true,"# + VertexFact.notVertex.field, stateAgo: 180),
      ])
    }
    let backend = FakeVoiceAgentBackend()
    backend.state = seen(.notVertex)
    backend.catalog = .sessions(["id-1", "id-2", "id-3"].map { catalogRow($0) })
    if when == "server" { backend.answers = [backend.answer, .sessionClosed(message: "From Google Vertex.")] }
    let host = VoiceAgentSessionsHost(backend: backend, sonioxAllowed: true, now: { Sample.now })
    #expect(await host.prepare() == nil)
    _ = await call(host, .checkOpenRequests, turn: RealtimeToolTurn(response: "r1", utterances: 1))
    host.answer(.playedWhole)
    host.answer(.cut)
    backend.holdAsk = true
    var output: String?
    let run = Task {
      output = await call(host, .checkOpenRequests, turn: RealtimeToolTurn(response: "r2", utterances: 2))
    }
    var asked = 0
    while await eventually({ backend.askPending || output != nil }), output == nil {
      asked += 1
      if when == "before", asked == 1 { backend.state = seen(.unknown) }
      if when == "after its answer", asked == 3 { backend.state = seen(.unknown) }
      if when == "in flight", asked == 2 { backend.state = seen(.unknown) }
      backend.releaseAsk()
    }
    await run.value
    let answers = output ?? ""
    let expected = when == "before" ? ["ask id-1", "ask id-3"] : ["ask id-1", "ask id-2", "ask id-3"]
    #expect(backend.reads.filter { $0.hasPrefix("ask") } == expected)
    #expect(answers.contains("First") && answers.contains("Third") && !answers.contains("Second"), "\(answers)")
    #expect(!answers.contains("The check stopped"), "\(answers)")
  }

  // MARK: - News

  // Catches a turn that ended while the fact was missing for a moment and is then never reported, and one reported
  // before the fact came back.
  @Test("a turn that ends while it is not known waits, and is reported once the session is open again")
  func turnEndsWhileUnknown() async {
    let rig = await conversation("running")
    await rig.read("Release notes")
    rig.arrive()
    rig.say(.unknown)
    rig.pass(30)
    rig.say(.unknown)
    rig.pass(30)
    await settle()
    #expect(rig.port.orders.isEmpty && !rig.given.contains("Release notes"), "\(rig.port.steps)")
    #expect(rig.host.reads["id-x"] != nil && rig.host.discussed?.sessionId == "id-x", "an open session loses nothing")
    rig.say(.notVertex)
    rig.pass(VoiceAgentSessionsBoard.debounce)
    #expect(await eventually { rig.port.orders.count == 1 })
    #expect(rig.port.orders.first?.name == "Release notes")
  }

  // Catches an event that settled before the fact went missing and goes out meanwhile.
  @Test("a waiting event of a session not known for a moment stays in the queue; another session's news goes on")
  func otherNewsGoesOn() async {
    let rig = await conversation("running")
    await rig.read("Release notes")
    rig.port.boundary = false
    rig.say(.notVertex)
    rig.pass(VoiceAgentSessionsBoard.debounce)
    #expect(rig.host.board.queue.map(\.sessionId) == ["id-x"])
    rig.backend.state = vertexState([
      sessions(.unknown)[0],
      session("id-y", project: "atlas", label: "Docs", state: "error", extra: VertexFact.notVertex.field),
    ])
    rig.host.sessionsChanged(rig.backend.state)
    rig.arrive()
    rig.pass(VoiceAgentSessionsBoard.debounce + VoiceAgentSessionsHost.quiet)
    #expect(await eventually { !rig.port.steps.isEmpty })
    #expect(rig.given.contains("Docs") && !rig.given.contains("Release notes"), "\(rig.port.steps)")
    #expect(rig.host.board.queue.map(\.sessionId) == ["id-x"])
    let note = rig.host.notes() ?? ""
    #expect(!note.contains("Release notes"), "\(note)")
  }

  // Catches a session from Vertex that leaves its turns, its read record or its news in the conversation.
  @Test("known to be from Vertex: its turns leave the conversation, its read, the pointing, the prompt and its news go")
  func leaves() async {
    let rig = await conversation("running")
    let output = await call(
      rig.host, .readSessions, #"{"handles":["\#(rig.handle("Release notes"))"]}"#,
      turn: RealtimeToolTurn(response: "r-read", utterances: 0, callId: "call-1"))
    #expect(!isError(output))
    rig.host.itemAdded(id: "out-1", kind: .functionOutput, callId: "call-1")
    #expect(!isError(await shown(rig, "Release notes")))
    #expect(rig.host.promptWaits)
    rig.say(.vertex)
    #expect(rig.port.steps.contains(.delete(["out-1"])), "\(rig.port.steps)")
    #expect(rig.host.reads["id-x"] == nil && rig.host.discussed == nil && !rig.host.promptWaits)
    rig.arrive()
    rig.pass(30)
    await settle()
    #expect(rig.port.orders.isEmpty && !rig.given.contains("Release notes"), "\(rig.port.steps)")
    #expect(isError(await sendPrompt(rig, response: "r-send")) && rig.backend.sends.isEmpty)
    #expect(rig.host.endReason() == nil, "the conversation goes on with the other sessions")
  }

  // Catches a shared read that stays at OpenAI because it still holds the other session, confirmed or not, and one
  // whose Vertex turns a newer read replaced on paper only.
  @Test("an item with several sessions goes whole when one of them is from Vertex; the others are read again",
    arguments: ["confirmed", "not confirmed yet", "read again since"])
  func leavesSharedRead(_ when: String) async {
    let rig = await conversation()
    let handles = "\"\(rig.handle("Release notes"))\",\"\(rig.handle("Docs"))\""
    _ = await call(
      rig.host, .readSessions, #"{"handles":[\#(handles)]}"#,
      turn: RealtimeToolTurn(response: "r-1", utterances: 0, callId: "call-1"))
    if when != "not confirmed yet" { rig.host.itemAdded(id: "out-1", kind: .functionOutput, callId: "call-1") }
    if when == "read again since" {
      _ = await call(
        rig.host, .readSessions, #"{"handles":["\#(rig.handle("Release notes"))"]}"#,
        turn: RealtimeToolTurn(response: "r-2", utterances: 0, callId: "call-2"))
      rig.host.itemAdded(id: "out-2", kind: .functionOutput, callId: "call-2")
    }
    #expect(rig.host.reads["id-y"] != nil)
    rig.say(.vertex)
    if when == "not confirmed yet" { rig.host.itemAdded(id: "out-1", kind: .functionOutput, callId: "call-1") }
    let deleted = rig.port.steps.flatMap { step in if case let .delete(ids) = step { ids } else { [String]() } }
    #expect(Set(deleted) == (when == "read again since" ? ["out-1", "out-2"] : ["out-1"]), "\(rig.port.steps)")
    #expect(rig.host.reads["id-x"] == nil && rig.host.reads["id-y"] == nil)
  }

  // Catches news lost when the fact comes back before the catalog that left the session out is read again.
  @Test("the catalog leaves out a session not known for a moment: its waiting event survives until the next catalog")
  func catalogWithoutTheSession() async {
    let rig = await conversation("running")
    rig.port.boundary = false
    rig.say(.notVertex)
    rig.pass(VoiceAgentSessionsBoard.debounce)
    #expect(rig.host.board.queue.map(\.sessionId) == ["id-x"])
    rig.say(.unknown)
    rig.host.catalogRead([catalogRow("id-y")])
    rig.say(.notVertex)
    #expect(rig.host.board.queue.map(\.sessionId) == ["id-x"])
    rig.host.catalogRead([catalogRow("id-x"), catalogRow("id-y")])
    #expect(rig.host.board.queue.map(\.sessionId) == ["id-x"])
    rig.host.catalogRead([catalogRow("id-y")])
    #expect(rig.host.board.queue.isEmpty, "a catalog of a known moment leaves it out for good")
  }

  // Catches a drop that only the loop does.
  @Test("without the loop a session from Vertex leaves the conversation too")
  func leavesWithoutLoop() async {
    let rig = await conversation(loop: false)
    await rig.read("Release notes")
    #expect(rig.host.reads["id-x"] != nil)
    rig.say(.vertex)
    #expect(rig.host.reads["id-x"] == nil && rig.host.discussed == nil)
    #expect(rig.host.endReason() == nil)
  }

  // MARK: - The prompt

  // Catches a prompt sent to a session nobody can judge now, and one lost for it.
  @Test("send_prompt while it is not known: nothing is sent and the prompt waits; then the word sends it")
  func promptWaits() async {
    let rig = await conversation()
    #expect(!isError(await shown(rig, "Release notes")))
    rig.say(.unknown)
    #expect(isError(await sendPrompt(rig, response: "r-send-1")))
    #expect(rig.backend.sends.isEmpty && rig.host.promptWaits)
    rig.say(.notVertex)
    _ = await sendPrompt(rig, response: "r-send-2")
    #expect(rig.backend.sends.map(\.text) == ["Run the tests."])
  }
}

extension VoiceAgentSessionsConversationResumeTests {
  // Catches a notification of a session that became one from Vertex starting the conversation on it.
  @Test("a notification's session that is not open resumes nothing and leaves the asleep conversation as it was",
    arguments: [VertexFact.vertex, .unknown])
  func resumeFromClosedSession(fact: VertexFact) async throws {
    let rig = AsleepRig()
    try await rig.discussingDemo()
    try await rig.interrupt()
    let sockets = rig.device.sockets.count
    rig.backend.state = vertexState([
      session("id-a", project: "project", label: "atlas", extra: VertexFact.notVertex.field),
      session("id-b", project: "project", label: "demo", extra: fact.field),
    ])
    rig.owner.observe()
    #expect(await rig.owner.resume(fromSession: "id-b") == .unknown)
    #expect(rig.owner.asleepConversation != nil && rig.device.sockets.count == sockets)
  }
}
