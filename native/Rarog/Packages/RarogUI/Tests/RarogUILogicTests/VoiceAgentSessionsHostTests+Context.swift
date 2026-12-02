import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The voice loop's context in the host across sessions (`VoiceAgentSessionsHost+Context.swift`): the items that hold
// sessions' turns leave the conversation as it moves on, and the session at OpenAI has a history limit. The
// conversation is the loop's fake port (`VoiceAgentSessionsHostTests+Loop.swift`); a read goes as the core makes it:
// the call's item, the tool's action and work, then the output's item. All session data is synthetic. Owner: voice
// agent.

private func atlas(_ id: String, _ label: String, _ state: String = "waiting-input") -> SessionSummary {
  session(id, project: "atlas", label: label, state: state)
}

/// What the host deleted through the port, in order.
@MainActor
private func deleted(_ port: LoopPort) -> [String] {
  port.steps.flatMap { step -> [String] in
    if case let .delete(ids) = step { return ids }
    return []
  }
}

@MainActor
@Suite("voice conversation across sessions: the loop's context stays under a limit")
struct VoiceAgentSessionsHostContextTests {
  /// "Release notes" (`first`) and "Docs" finished, "Build" works; every session has a turn to read.
  private func rig(loop: Bool = true, first: String = "waiting-input") async -> LoopRig {
    let sessions = [atlas("id-a", "Release notes", first), atlas("id-b", "Docs"), atlas("id-c", "Build", "running")]
    let rig = LoopRig(sessions, catalog: sessions.map(\.id))
    for session in sessions {
      rig.backend.turns[session.id] = turnsAnswer(
        [("user", "Go on."), ("assistant", "Done.")], readMark: "mark-\(session.id)")
    }
    await rig.start(loop: loop)
    return rig
  }

  /// A `read_sessions` call as the core makes it, as call `n`: the action runs with the call's id, its work returns,
  /// then OpenAI confirms the output `out-<n>` (`confirmed: false`: not yet).
  @discardableResult
  private func read(_ rig: LoopRig, _ arguments: String, call n: Int, confirmed: Bool = true) async -> String {
    let turn = RealtimeToolTurn(response: "r-read-\(n)", utterances: 0, callId: "call-\(n)")
    let output = await call(rig.host, .readSessions, arguments, turn: turn)
    if confirmed { confirm(rig, call: n) }
    return output
  }

  private func confirm(_ rig: LoopRig, call n: Int) {
    rig.host.itemAdded(id: "out-\(n)", kind: .functionOutput, callId: "call-\(n)")
  }

  private func handles(_ rig: LoopRig, _ names: String...) -> String {
    #"{"handles":[\#(names.map { "\"\(rig.handle($0))\"" }.joined(separator: ","))]}"#
  }

  /// "Release notes" ends its turn at the boundary: the loop orders a report on it.
  private func reportOnReleaseNotes(_ rig: LoopRig) async throws -> (text: String, id: String?, name: String?) {
    rig.arrive()
    rig.change([atlas("id-a", "Release notes"), atlas("id-b", "Docs"), atlas("id-c", "Build", "running")])
    rig.pass(VoiceAgentSessionsBoard.debounce)
    for _ in 0..<500 where rig.port.orders.isEmpty { try? await Task.sleep(for: .milliseconds(2)) }
    let report = try #require(rig.port.orders.first)
    #expect(report.name == "Release notes")
    return report
  }

  private func discuss(_ rig: LoopRig, _ name: String) async -> String {
    await call(rig.host, .discussSession, #"{"handle":"\#(rig.handle(name))"}"#)
  }

  @Test("a new read of a session deletes its older read")
  func newReadReplacesOlder() async {
    let rig = await rig()
    await read(rig, handles(rig, "Release notes"), call: 1)
    #expect(deleted(rig.port).isEmpty)
    await read(rig, handles(rig, "Release notes"), call: 2)
    #expect(deleted(rig.port) == ["out-1"])
    #expect(rig.host.reads["id-a"]?.readMark == "mark-id-a")
  }

  @Test("five reads of the same session in a row leave one in the conversation")
  func fiveReadsLeaveOne() async {
    let rig = await rig()
    for n in 1...5 { await read(rig, handles(rig, "Release notes"), call: n) }
    #expect(deleted(rig.port) == ["out-1", "out-2", "out-3", "out-4"])
  }

  @Test("moving to another session deletes the items and the read record of the previous one")
  func moveDeletesPrevious() async {
    let rig = await rig()
    await read(rig, handles(rig, "Release notes"), call: 1)
    await read(rig, handles(rig, "Docs"), call: 2)
    #expect(deleted(rig.port) == ["out-1"])
    #expect(rig.host.reads["id-a"] == nil)
    #expect(rig.host.reads["id-b"] != nil)
    #expect(rig.host.discussed?.sessionId == "id-b")
  }

  @Test("a shown prompt moves the context on to its session like any other pointing")
  func shownPromptMoves() async {
    let rig = await rig()
    await read(rig, handles(rig, "Release notes", "Docs"), call: 1)
    await read(rig, handles(rig, "Release notes"), call: 2)
    #expect(deleted(rig.port).isEmpty)
    let shown = await call(
      rig.host, .showPrompt, #"{"handle":"\#(rig.handle("Docs"))","text":"Run the tests."}"#,
      turn: RealtimeToolTurn(response: "r-show", utterances: 1))
    #expect(!isError(shown))
    #expect(deleted(rig.port) == ["out-2"], "the read of the session the conversation left")
    #expect(rig.host.reads["id-a"] == nil)
    #expect(rig.host.reads["id-b"] != nil)
  }

  @Test("back to the previous session without a read: discuss_session is refused with the order to read it")
  func backWithoutRead() async {
    let rig = await rig()
    await read(rig, handles(rig, "Release notes"), call: 1)
    await read(rig, handles(rig, "Docs"), call: 2)
    let output = await discuss(rig, "Release notes")
    #expect(isError(output))
    #expect(output.contains("Read this session first"))
    #expect(rig.host.discussed?.sessionId == "id-b")
    await read(rig, handles(rig, "Release notes"), call: 3)
    #expect(rig.host.discussed?.sessionId == "id-a", "a new read brings it back")
    #expect(deleted(rig.port) == ["out-1", "out-2"])
  }

  @Test("the previous session's line on the board stays when its items go")
  func boardLineStays() async {
    let rig = await rig()
    await read(rig, handles(rig, "Release notes"), call: 1)
    let line = rig.host.board.lines["id-a"]
    #expect(line != nil)
    await read(rig, handles(rig, "Docs"), call: 2)
    #expect(deleted(rig.port) == ["out-1"])
    #expect(rig.host.board.lines["id-a"] == line)
  }

  @Test("a filter read goes once the conversation left all its sessions")
  func filterReadGoesWhenAllLeft() async {
    let rig = await rig()
    await read(rig, #"{"filter":"finished"}"#, call: 1)
    #expect(rig.host.discussed == nil)
    #expect(!isError(await discuss(rig, "Release notes")))
    #expect(!isError(await discuss(rig, "Docs")))
    #expect(deleted(rig.port).isEmpty, "the read still holds the discussed session")
    #expect(rig.host.reads["id-a"] == nil, "the conversation left the first session")
    await read(rig, handles(rig, "Build"), call: 2)
    #expect(deleted(rig.port) == ["out-1"])
    #expect(rig.host.reads["id-b"] == nil)
  }

  @Test("a read that left the context before OpenAI confirmed its output is deleted at the confirmation")
  func lateOutputDeleted() async {
    let rig = await rig()
    await read(rig, handles(rig, "Release notes"), call: 1, confirmed: false)
    await read(rig, handles(rig, "Docs"), call: 2)
    #expect(deleted(rig.port).isEmpty)
    confirm(rig, call: 1)
    #expect(deleted(rig.port) == ["out-1"])
  }

  @Test("a read without a call id is not tracked: its item and its record stay")
  func readWithoutCallStays() async {
    let rig = await rig()
    _ = await call(rig.host, .readSessions, handles(rig, "Release notes"))
    await read(rig, handles(rig, "Docs"), call: 2)
    #expect(deleted(rig.port).isEmpty)
    #expect(rig.host.reads["id-a"] != nil)
  }

  @Test("a heard report replaces the older read of its session and moves the context on to it")
  func heardReportMoves() async throws {
    let rig = await rig(first: "running")
    await read(rig, handles(rig, "Release notes"), call: 1)
    await read(rig, handles(rig, "Docs"), call: 2)
    #expect(deleted(rig.port) == ["out-1"])
    let report = try await reportOnReleaseNotes(rig)
    rig.answer(.playedWhole, .app, audible: true)
    #expect(deleted(rig.port) == ["out-1", "out-2"], "the conversation left the session it read before")
    #expect(rig.host.reads["id-b"] == nil)
    #expect(rig.host.reads["id-a"] != nil)
    await read(rig, handles(rig, "Release notes"), call: 3)
    #expect(deleted(rig.port) == ["out-1", "out-2", try #require(report.id)], "a newer read replaces the report")
  }

  @Test("a report not heard deletes only its own item; the reads and the context stay")
  func reportNotHeardKeepsContext() async throws {
    let rig = await rig(first: "running")
    await read(rig, handles(rig, "Release notes"), call: 1)
    await read(rig, handles(rig, "Docs"), call: 2)
    let report = try #require(try await reportOnReleaseNotes(rig).id)
    rig.answer(.cut, .app, audible: false)
    #expect(deleted(rig.port) == ["out-1", report])
    #expect(rig.host.reads["id-b"] != nil)
    #expect(rig.host.reads["id-a"] == nil, "the record from before the report comes back")
    #expect(rig.host.discussed?.sessionId == "id-b")
    await read(rig, handles(rig, "Docs"), call: 3)
    #expect(deleted(rig.port) == ["out-1", report, "out-2"], "the read of the discussed session is still tracked")
  }

  @Test("without the loop nothing leaves the conversation and every read record stays")
  func withoutLoop() async {
    let rig = await rig(loop: false)
    await read(rig, handles(rig, "Release notes"), call: 1)
    await read(rig, handles(rig, "Release notes"), call: 2)
    await read(rig, handles(rig, "Docs"), call: 3)
    #expect(rig.port.steps.isEmpty)
    #expect(rig.host.reads["id-a"] != nil)
    #expect(rig.host.content().historyLimit == nil)
  }

  @Test("with the loop the session carries the history limit; without a limit it has no truncation")
  func historyLimit() async throws {
    let rig = await rig()
    let limit = try #require(rig.host.content().historyLimit)
    let session = RealtimeInstructions.session(instructions: "x", tools: [], historyLimit: limit)
    let truncation = try #require(session["truncation"] as? [String: Any])
    #expect(truncation["type"] as? String == "retention_ratio")
    #expect((truncation["token_limits"] as? [String: Any])?["post_instructions"] as? Int == limit)
    #expect(RealtimeInstructions.session(instructions: "x", tools: [])["truncation"] == nil)
    #expect(RealtimeClientEvent.sessionUpdate(instructions: "x", tools: [], historyLimit: limit).contains("truncation"))
  }

  @Test("the session settings of the loop carry no number with more than 16 decimal places, which OpenAI refuses")
  func decimalPlaces() async throws {
    let rig = await rig()
    let content = rig.host.content()
    let update = RealtimeClientEvent.sessionUpdate(
      instructions: "x", tools: content.tools.map(\.schema), historyLimit: content.historyLimit)
    #expect(update.contains(#""retention_ratio":0.8,"#))
    #expect(update.firstMatch(of: /\.[0-9]{17,}/) == nil)
  }

  @Test("through the conversation core: the session carries the limit, a second read deletes the first read's output")
  func throughTheCore() async throws {
    let backend = FakeVoiceAgentBackend()
    let device = VoiceAgentFakeDevice()
    backend.state = appState([atlas("id-a", "Release notes")])
    backend.catalog = .sessions([catalogRow("id-a")])
    backend.turns["id-a"] = turnsAnswer([("user", "Go on."), ("assistant", "Done.")])
    let host = VoiceAgentSessionsHost(backend: backend, sonioxAllowed: true, loop: true, now: { Sample.now })
    #expect(await host.prepare() == nil)
    let session = VoiceAgentSession(host: host, backend: backend, dependencies: { device.dependencies($0) })
    session.start()
    await device.ready(session)
    let update = try #require(device.socket.sent("session.update").first?["session"] as? [String: Any])
    let truncation = try #require(update["truncation"] as? [String: Any])
    let limit = (truncation["token_limits"] as? [String: Any])?["post_instructions"] as? Int
    #expect(limit == host.content().historyLimit)
    var outputIds: [String] = []
    for n in 1...2 {
      device.utterance("in-r\(n)")
      device.socket.reply(RealtimeSample.created("r\(n)"))
      device.socket.reply(
        #"{"type":"response.output_item.added","response_id":"r\#(n)","item":{"id":"fc_c\#(n)","#
          + #""type":"function_call","call_id":"c\#(n)","name":"read_sessions"}}"#)
      device.socket.reply(
        RealtimeSample.call("r\(n)", id: "c\(n)", name: "read_sessions", arguments: #"{"handles":["s1"]}"#))
      device.socket.reply(RealtimeSample.done("r\(n)"))
      var output: [String: Any]?
      for _ in 0..<1000 {
        output = device.socket.sent("conversation.item.create").compactMap { $0["item"] as? [String: Any] }
          .last { $0["type"] as? String == "function_call_output" && $0["call_id"] as? String == "c\(n)" }
        if output != nil { break }
        try? await Task.sleep(for: .milliseconds(2))
      }
      let id = try #require(output?["id"] as? String)
      outputIds.append(id)
      device.socket.reply(
        #"{"type":"conversation.item.added","item":{"id":"\#(id)","type":"function_call_output","call_id":"c\#(n)"}}"#)
      device.socket.reply(RealtimeSample.created("r\(n)f"))
      device.socket.reply(RealtimeSample.done("r\(n)f"))
    }
    let deletes = device.socket.sent("conversation.item.delete").compactMap { $0["item_id"] as? String }
    #expect(deletes == [outputIds[0]])
    session.end()
  }

  // Catches a read that takes the output of another call of its response: OpenAI may add both calls before the
  // arguments of the first are done, and the wrong pairing deletes the turns of the session under discussion.
  @Test("through the conversation core: two reads added before either runs keep their own outputs")
  func interleavedReads() async throws {
    let backend = FakeVoiceAgentBackend()
    let device = VoiceAgentFakeDevice()
    let sessions = [atlas("id-a", "Release notes"), atlas("id-b", "Docs")]
    backend.state = appState(sessions)
    backend.catalog = .sessions(sessions.map { catalogRow($0.id) })
    for session in sessions { backend.turns[session.id] = turnsAnswer([("user", "Go on."), ("assistant", "Done.")]) }
    let host = VoiceAgentSessionsHost(backend: backend, sonioxAllowed: true, loop: true, now: { Sample.now })
    #expect(await host.prepare() == nil)
    let session = VoiceAgentSession(host: host, backend: backend, dependencies: { device.dependencies($0) })
    session.start()
    await device.ready(session)
    device.utterance("in-r1")
    device.socket.reply(RealtimeSample.created("r1"))
    for n in 1...2 {
      device.socket.reply(
        #"{"type":"response.output_item.added","response_id":"r1","item":{"id":"fc_c\#(n)","#
          + #""type":"function_call","call_id":"c\#(n)","name":"read_sessions"}}"#)
    }
    // The first call reads "Release notes" and moves the conversation to it, the second reads "Docs" and moves on.
    for n in 1...2 {
      device.socket.reply(
        RealtimeSample.call("r1", id: "c\(n)", name: "read_sessions", arguments: #"{"handles":["s\#(n)"]}"#))
      for _ in 0..<1000 where host.reads.count < n { try? await Task.sleep(for: .milliseconds(2)) }
    }
    device.socket.reply(RealtimeSample.done("r1"))
    var outputs: [String: String] = [:]
    for _ in 0..<1000 where outputs.count < 2 {
      for item in device.socket.sent("conversation.item.create").compactMap({ $0["item"] as? [String: Any] })
      where item["type"] as? String == "function_call_output" {
        if let call = item["call_id"] as? String, let id = item["id"] as? String { outputs[call] = id }
      }
      try? await Task.sleep(for: .milliseconds(2))
    }
    let first = try #require(outputs["c1"]), second = try #require(outputs["c2"])
    // OpenAI confirms the second output first.
    for (call, id) in [("c2", second), ("c1", first)] {
      device.socket.reply(
        #"{"type":"conversation.item.added","item":{"id":"\#(id)","type":"function_call_output","#
          + #""call_id":"\#(call)"}}"#)
    }
    for _ in 0..<1000 where device.socket.sent("conversation.item.delete").isEmpty {
      try? await Task.sleep(for: .milliseconds(2))
    }
    let deletes = device.socket.sent("conversation.item.delete").compactMap { $0["item_id"] as? String }
    #expect(deletes == [first], "the read of the session the conversation left, not the one it discusses")
    #expect(host.reads["id-b"] != nil && host.reads["id-a"] == nil)
    session.end()
  }
}
