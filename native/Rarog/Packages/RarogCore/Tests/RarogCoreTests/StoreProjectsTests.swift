import Foundation
import RarogContract
@testable import RarogCore
import RarogTransport
import Testing

// Closing an open project from the store: the outcomes of the route, the counts read after a fresh terminal list, and
// the terminal sessions of a project that leaves the visible list stopping so no retry re-creates their shells.

private let atlas = "/Users/demo/atlas"
private let birch = "/Users/demo/birch"
private let atlasTerm = "00000000000000a1"
private let worktreeTerm = "00000000000000a2"
private let birchTerm = "00000000000000b1"

@MainActor
private func loggedInStore(capability: Bool = true) async throws -> (RarogStore, FakeTransport) {
  let (store, transport) = makeStore()
  store.terminalArea.sleep = { _ in }
  await store.start()
  await until("connection") { store.state.global == .online }
  transport.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s1"}"#)
  await until("compatibility") { store.state.compat == .ok }
  let list = capability ? #""open-projects""# : ""
  let version = #"{"version":"1","protocolVersion":3,"serverStartId":"s1","termEnabled":true,"capabilities":[\#(list)]}"#
  store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
  let sessions = [
    Frames.summary("s1", title: "atlas"),
    Frames.worktreeSummary("s2", project: "atlas", worktree: "fix"),
    Frames.summary("s3", title: "birch"),
  ]
  transport.push(.global, json: #"{"type":"sessions-snapshot","sessions":[\#(sessions.joined(separator: ","))]}"#)
  await until("list") { store.state.sessions.count == 3 }
  return (store, transport)
}

private func terminalList(_ ids: [String]) -> TerminalList {
  let entries = ids.enumerated().map { index, id in
    #"{"id":"\#(id)","cwd":"\#(atlas)","live":true,"slot":\#(index + 1),"proc":"zsh","role":"shell"}"#
  }
  return try! JSONDecoder().decode(TerminalList.self, from: Data(#"{"terminals":[\#(entries.joined(separator: ","))]}"#.utf8))
}

@MainActor
private func push(_ transport: FakeTransport, open keys: [String], closing: Set<String> = []) {
  let items = keys.map { closing.contains($0) ? #"{"key":"\#($0)","closing":true}"# : #"{"key":"\#($0)"}"# }
  transport.push(.global, json: #"{"type":"open-projects","projects":[\#(items.joined(separator: ","))]}"#)
}

/// A terminal session connected and live.
@MainActor
private func liveTerminal(_ store: RarogStore, _ transport: FakeTransport, id: String, cwd: String) async throws
  -> TerminalSession
{
  let entry = try JSONDecoder().decode(
    TerminalListEntry.self,
    from: Data(#"{"id":"\#(id)","cwd":"\#(cwd)","live":true,"slot":1,"proc":"zsh","role":"shell"}"#.utf8))
  let session = try #require(store.terminalSession(.existing(entry)))
  let before = transport.terminal.sockets.count
  session.start()
  await until("socket") { transport.terminal.sockets.count == before + 1 }
  try #require(transport.terminal.lastSocket).emit(.opened)
  await until("live") { session.phase == .live }
  return session
}

@MainActor
@Suite("store: closing an open project")
struct StoreProjectsTests {
  @Test("without the capability nothing goes out")
  func notAllowed() async throws {
    let (store, transport) = try await loggedInStore(capability: false)
    #expect(await store.closeProject(atlas) == .notAllowed)
    #expect(transport.projects.closes.isEmpty)
  }

  @Test("a full close, a partial one, a refusal, the network and a 401 each give their outcome")
  func outcomes() async throws {
    let (store, transport) = try await loggedInStore()
    transport.projects.reply(#"{"closed":{"sessions":2,"terminals":1},"left":[]}"#)
    #expect(await store.closeProject("\(atlas)/") == .closed(sessions: 2, terminals: 1))
    #expect(transport.projects.closes == [atlas], "the key without a trailing slash")
    transport.projects.reply(#"{"closed":{"sessions":1,"terminals":0},"left":[{"id":"herdr-w2-p3","reason":"failed"}]}"#)
    #expect(await store.closeProject(atlas) == .partial(sessions: 1, terminals: 0, left: ["herdr-w2-p3"]))
    transport.projects.fail(.http(APIFailure(status: 409, code: "project-closing", message: "Already closing.")))
    #expect(await store.closeProject(atlas) == .refused("Already closing."))
    transport.projects.fail(.offline(.notConnectedToInternet))
    #expect(await store.closeProject(atlas) == .offline)
    transport.projects.fail(.timedOut)
    #expect(await store.closeProject(atlas) == .timedOut)
    transport.projects.fail(.unauthorized(APIFailure(status: 401)))
    #expect(await store.closeProject(atlas) == .loggedOut)
    await until("logout") { store.state.auth == .loggedOut(.deviceUnknown) }
  }

  @Test("the close counts read the terminal list first, so a terminal opened elsewhere counts")
  func impactReadsTerminals() async throws {
    let (store, transport) = try await loggedInStore()
    push(transport, open: [atlas, birch])
    let json = #"{"terminals":[{"id":"\#(atlasTerm)","cwd":"\#(atlas)","live":true,"slot":1,"proc":"zsh","role":"shell"}]}"#
    transport.terminal.set { $0.list = try! JSONDecoder().decode(TerminalList.self, from: Data(json.utf8)) }
    let impact = await store.projectCloseImpact(atlas)
    #expect(transport.terminal.read(\.listCalls) >= 1)
    #expect(impact == ProjectCloseImpact(agents: 2, working: 2, terminals: 1))
    #expect(impact.terminalsConfirmed)
    #expect(!impact.closesAtOnce)
  }

  @Test("a failed terminal list read leaves the counts unconfirmed: an empty-looking project does not close at once")
  func impactAfterFailedRead() async throws {
    let (store, transport) = try await loggedInStore()
    push(transport, open: [atlas, birch, "/Users/demo/oak"])
    transport.terminal.set { $0.listResult = .offline(.notConnectedToInternet) }
    let impact = await store.projectCloseImpact("/Users/demo/oak")
    #expect(impact.isEmpty)
    #expect(!impact.terminalsConfirmed)
    #expect(!impact.closesAtOnce)
    transport.terminal.set { $0.listResult = nil }
    let confirmed = await store.projectCloseImpact("/Users/demo/oak")
    #expect(confirmed.terminalsConfirmed)
    #expect(confirmed.closesAtOnce)
  }

  @Test("a server without terminals confirms zero terminals without a read")
  func impactWithoutTerminalFeature() async throws {
    let (store, transport) = try await loggedInStore()
    let version = #"{"version":"1","protocolVersion":3,"serverStartId":"s1","termEnabled":false,"capabilities":["open-projects"]}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    push(transport, open: [atlas, birch, "/Users/demo/oak"])
    let calls = transport.terminal.read(\.listCalls)
    let impact = await store.projectCloseImpact("/Users/demo/oak")
    #expect(impact.closesAtOnce)
    #expect(transport.terminal.read(\.listCalls) == calls)
  }

  @Test("a project marked closing stops its terminal sessions, also in a worktree of its sessions; others stay live")
  func closingStopsTerminals() async throws {
    let (store, transport) = try await loggedInStore()
    push(transport, open: [atlas, birch])
    await until("open list") { store.state.openProjects?.count == 2 }
    let main = try await liveTerminal(store, transport, id: atlasTerm, cwd: atlas)
    let worktree = try await liveTerminal(store, transport, id: worktreeTerm, cwd: "\(atlas)/.claude/worktrees/fix")
    let other = try await liveTerminal(store, transport, id: birchTerm, cwd: birch)
    push(transport, open: [atlas, birch], closing: [atlas])
    await until("stopped") { main.phase == .idle && worktree.phase == .idle }
    #expect(other.phase == .live)
    other.stop()
  }

  @Test("a closing project stops a terminal in its worktree with no listed session; a sibling directory stays live")
  func closingStopsTerminalUnderKey() async throws {
    let (store, transport) = try await loggedInStore()
    push(transport, open: [atlas, birch])
    await until("open list") { store.state.openProjects?.count == 2 }
    let spare = try await liveTerminal(store, transport, id: worktreeTerm, cwd: "\(atlas)/.claude/worktrees/spare")
    let sibling = try await liveTerminal(store, transport, id: birchTerm, cwd: "\(atlas)-2")
    push(transport, open: [atlas, birch], closing: [atlas])
    await until("stopped") { spare.phase == .idle }
    #expect(sibling.phase == .live)
    sibling.stop()
  }

  @Test(
    "back from the background a refused terminal re-creates no shell before the open list: gone stops it, open lets it",
    arguments: [false, true])
  func resumeWaitsForOpenList(stillOpen: Bool) async throws {
    let (store, transport) = try await loggedInStore()
    push(transport, open: [atlas, birch])
    await until("open list") { store.state.openProjects?.count == 2 }
    let main = try await liveTerminal(store, transport, id: atlasTerm, cwd: atlas)
    let opensBefore = transport.terminal.opens.count
    store.setScenePhase(.background)
    store.setScenePhase(.active)
    await until("new global stream") { transport.streamCalls.count { $0.scope == .global } == 2 }
    await until("socket without POST") { transport.terminal.sockets.count == 2 }
    // The project was closed on another device while the app slept: the server refuses the socket.
    try #require(transport.terminal.lastSocket).drop()
    transport.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s1"}"#)
    transport.push(.global, json: #"{"type":"sessions-snapshot","sessions":[\#(Frames.summary("s3", title: "birch"))]}"#)
    await until("snapshot") { store.state.sessions.count == 1 }
    #expect(transport.terminal.opens.count == opensBefore, "no POST before the open list")
    push(transport, open: stillOpen ? [atlas, birch] : [birch])
    if stillOpen {
      await until("POST after the list") { transport.terminal.opens.count == opensBefore + 1 }
      main.stop()
    } else {
      await until("stopped") { main.phase == .idle }
      #expect(transport.terminal.opens.count == opensBefore)
    }
  }

  @Test("a server without open projects: back from the background a refused terminal re-creates its shell at once")
  func resumeWithoutCapability() async throws {
    let (store, transport) = try await loggedInStore(capability: false)
    let main = try await liveTerminal(store, transport, id: atlasTerm, cwd: atlas)
    store.setScenePhase(.background)
    store.setScenePhase(.active)
    await until("socket without POST") { transport.terminal.sockets.count == 2 }
    try #require(transport.terminal.lastSocket).drop()
    await until("POST") { transport.terminal.opens.count == 1 }
    main.stop()
  }

  @Test("a partial close: the project back without closing resumes the stopped terminals still listed, not the closed")
  func partialCloseResumesSurvivors() async throws {
    let (store, transport) = try await loggedInStore()
    push(transport, open: [atlas, birch])
    await until("open list") { store.state.openProjects?.count == 2 }
    let (closedTerm, viewTerm) = ("00000000000000a3", "00000000000000a4")
    let survivor = try await liveTerminal(store, transport, id: atlasTerm, cwd: atlas)
    let closed = try await liveTerminal(store, transport, id: closedTerm, cwd: atlas)
    let viewStopped = try await liveTerminal(store, transport, id: viewTerm, cwd: atlas)
    transport.terminal.set { $0.list = terminalList([atlasTerm, closedTerm, viewTerm]) }
    await store.fetchTerminals()
    #expect(store.state.terminals.entries.count == 3)
    push(transport, open: [atlas, birch], closing: [atlas])
    await until("stopped") { [survivor, closed, viewStopped].allSatisfy { $0.phase == .idle } }
    // The screen holding this session shut down meanwhile: its own stop stays.
    viewStopped.stop()
    transport.terminal.set { $0.list = terminalList([atlasTerm, viewTerm]) }
    let (sockets, opens) = (transport.terminal.sockets.count, transport.terminal.opens.count)
    // The panel of one terminal outlived the close: the server leaves the project open.
    push(transport, open: [atlas, birch])
    await until("survivor resumed") { transport.terminal.sockets.count == sockets + 1 }
    #expect(transport.terminal.socketCalls.last?.id == atlasTerm)
    #expect(survivor.phase != .idle)
    #expect(closed.phase == .idle, "a closed terminal is never re-created")
    #expect(viewStopped.phase == .idle)
    #expect(transport.terminal.opens.count == opens)
    survivor.stop()
  }

  @Test("a partial close survives a trip to the background and a second closing before the list; a halted terminal stays")
  func partialCloseKeepsItsRecord() async throws {
    let (store, transport) = try await loggedInStore()
    push(transport, open: [atlas, birch])
    await until("open list") { store.state.openProjects?.count == 2 }
    let haltedTerm = "00000000000000a5"
    let survivor = try await liveTerminal(store, transport, id: atlasTerm, cwd: atlas)
    let halted = try await liveTerminal(store, transport, id: haltedTerm, cwd: atlas)
    try #require(transport.terminal.lastSocket).emit(
      .frame(.error(message: "The terminal was taken over. Open it again.", ref: SentenceRef(code: "term.taken-over"))))
    await until("halted") { halted.phase.isHalted }
    transport.terminal.set { $0.list = terminalList([atlasTerm, haltedTerm]) }
    await store.fetchTerminals()
    push(transport, open: [atlas, birch], closing: [atlas])
    await until("stopped") { survivor.phase == .idle }
    // The scene's own suspend and resume change nothing on a stopped session.
    store.setScenePhase(.background)
    store.setScenePhase(.active)
    // Back without closing, then closing again before the terminal list answered.
    transport.terminal.set { $0.list = terminalList([atlasTerm, haltedTerm]) }
    push(transport, open: [atlas, birch])
    push(transport, open: [atlas, birch], closing: [atlas])
    await store.fetchTerminals()
    #expect(survivor.phase == .idle, "no start while the project is closing")
    let sockets = transport.terminal.sockets.count
    push(transport, open: [atlas, birch])
    await until("survivor resumed") { transport.terminal.sockets.count == sockets + 1 }
    #expect(transport.terminal.socketCalls.last?.id == atlasTerm)
    #expect(halted.phase.isHalted, "a halted terminal waits for a human restart")
    survivor.stop()
    halted.stop()
  }

  @Test("a dropped global stream in front: a refused terminal sends no POST until the new connection's open list")
  func droppedStreamWaitsForOpenList() async throws {
    let (store, transport) = try await loggedInStore()
    push(transport, open: [atlas, birch])
    await until("open list") { store.state.openProjects?.count == 2 }
    let main = try await liveTerminal(store, transport, id: atlasTerm, cwd: atlas)
    transport.end(.global)
    await until("dropped") { store.state.global != .online }
    try #require(transport.terminal.lastSocket).drop()
    await until("retry due") {
      if case .reconnecting = main.phase { return true }
      return false
    }
    await until("new global stream") { transport.streamCalls.count { $0.scope == .global } == 2 }
    transport.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s1"}"#)
    transport.push(.global, json: #"{"type":"sessions-snapshot","sessions":[]}"#)
    await until("snapshot") { store.state.sessions.isEmpty }
    #expect(transport.terminal.opens.isEmpty, "no POST before the open list")
    push(transport, open: [birch])
    await until("stopped") { main.phase == .idle }
    #expect(transport.terminal.opens.isEmpty)
  }

  @Test("a project that leaves the list without a closing mark stops its terminals; a refused close stops nothing")
  func leavingStopsTerminals() async throws {
    let (store, transport) = try await loggedInStore()
    push(transport, open: [atlas, birch])
    await until("open list") { store.state.openProjects?.count == 2 }
    let main = try await liveTerminal(store, transport, id: atlasTerm, cwd: atlas)
    transport.projects.fail(.http(APIFailure(status: 400, code: "herdr-send-off", message: "Sending is off.")))
    #expect(await store.closeProject(atlas) == .refused("Sending is off."))
    #expect(main.phase == .live, "a refusal before any change keeps the terminal")
    push(transport, open: [birch])
    await until("stopped") { main.phase == .idle }
  }
}
