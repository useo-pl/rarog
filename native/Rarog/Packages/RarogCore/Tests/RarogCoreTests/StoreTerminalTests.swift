import Foundation
import RarogContract
@testable import RarogCore
import RarogTransport
import Testing

// Terminale w magazynie: sesje a faza sceny, wylogowanie i zgodność; zamknięcie przed `DELETE`;
// lista terminali co ≤ 5 s tylko na ekranie projektu.

private let cwd = "/Users/demo/Projects/rarog"
private let termId = "0123456789abcdef"

@MainActor
private func loggedInStore(
  terminal: Bool = true, renderer: SentenceRenderer? = nil, capabilities: String = ""
) async throws
  -> (RarogStore, FakeTransport, VirtualClock)
{
  let (store, transport) = makeStore(renderer: renderer)
  let clock = VirtualClock()
  store.terminalArea.sleep = { await clock.sleep($0) }
  await store.start()
  await until("połączenie") { store.state.global == .online }
  transport.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s1"}"#)
  await until("zgodność") { store.state.compat == .ok }
  let version = #"{"version":"1","protocolVersion":3,"serverStartId":"s1","termEnabled":\#(terminal),"capabilities":[\#(capabilities)]}"#
  store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
  return (store, transport, clock)
}

/// Sesja połączona i żywa — gniazdo otwarte.
@MainActor
private func liveSession(_ store: RarogStore, _ transport: FakeTransport, _ target: TerminalTarget) async throws
  -> (TerminalSession, FakeTerminalSocket)
{
  let session = try #require(store.terminalSession(target))
  let before = transport.terminal.sockets.count
  session.start()
  await until("gniazdo") { transport.terminal.sockets.count == before + 1 }
  let socket = try #require(transport.terminal.lastSocket)
  socket.emit(.opened)
  await until("żywe") { session.phase == .live }
  return (session, socket)
}

@MainActor
@Suite("magazyn: terminale")
struct StoreTerminalTests {
  @Test("bez zalogowania nie ma sesji terminala")
  func noSessionWhenLoggedOut() async throws {
    let (store, _) = makeStore(transport: FakeTransport(credential: false))
    await store.start()
    let target = try #require(TerminalTarget.shell(cwd: cwd))
    #expect(store.terminalSession(target) == nil)
  }

  @Test("sesja terminala z magazynu tłumaczy ramkę `err` rendererem magazynu, nie domyślnym")
  func terminalUsesStoreRenderer() async throws {
    let marker: SentenceRenderer = { text, ref in ref.map { "R:\($0.code)" } ?? text }
    let (store, transport, _) = try await loggedInStore(renderer: marker)
    let (session, socket) = try await liveSession(store, transport, try #require(TerminalTarget.shell(cwd: cwd)))
    socket.emit(.frame(.error(message: "The terminal was taken over. Open it again.", ref: SentenceRef(code: "term.taken-over"))))
    await until("zatrzymanie") { session.phase.isHalted }
    #expect(session.phase == .failed(.server("R:term.taken-over")))
    session.stop()
  }

  @Test("tło usypia sesję (gniazdo zamknięte), powrót budzi ją gniazdem `fresh=1` — bez POST, bo id jest znane")
  func scenePhase() async throws {
    let (store, transport, _) = try await loggedInStore()
    let (session, socket) = try await liveSession(store, transport, try #require(TerminalTarget.shell(cwd: cwd)))
    store.setScenePhase(.inactive)
    #expect(session.phase == .live)
    store.setScenePhase(.background)
    #expect(session.phase == .suspended)
    #expect(socket.closedByClient)
    store.setScenePhase(.active)
    await until("nowe gniazdo") { transport.terminal.sockets.count == 2 }
    #expect(transport.terminal.opens.count == 1, "powrót bez `POST`")
    #expect(transport.terminal.socketCalls.map(\.fresh) == [true, true])
    #expect(transport.terminal.socketCalls.map(\.direct) == [false, true])
  }

  @Test("401 przy POST po odmowie gniazda bez POST wylogowuje, jak każdy 401 terminala")
  func unauthorizedAfterDirectRefusalLogsOut() async throws {
    let (store, transport, _) = try await loggedInStore()
    let (session, _) = try await liveSession(store, transport, try #require(TerminalTarget.shell(cwd: cwd)))
    store.setScenePhase(.background)
    // Klucz odrzucony w tle: serwer odmawia upgrade'u (zamknięcie bez `opened`), a `POST` po odmowie dostaje 401.
    transport.terminal.set { $0.openReplies = [.failure(.unauthorized(APIFailure(status: 401)))] }
    store.setScenePhase(.active)
    await until("gniazdo bez POST") { transport.terminal.sockets.count == 2 }
    let refused = try #require(transport.terminal.lastSocket)
    #expect(refused.direct)
    refused.drop()
    await until("wylogowanie") { store.state.auth == .loggedOut(.deviceUnknown) }
    #expect(transport.terminal.opens.count == 2, "jeden `POST` po odmowie")
    #expect(session.phase == .idle)
    #expect(transport.terminal.sockets.count == 2, "po wylogowaniu bez kolejnego gniazda")
  }

  @Test("401 strumienia: wylogowanie kończy sesje terminala, nic po nim nie wraca")
  func logoutStopsSessions() async throws {
    let (store, transport, _) = try await loggedInStore()
    let (session, socket) = try await liveSession(store, transport, try #require(TerminalTarget.shell(cwd: cwd)))
    transport.end(.global, error: .unauthorized(APIFailure(status: 401)))
    await until("wylogowanie") { store.state.auth == .loggedOut(.deviceUnknown) }
    #expect(session.phase == .idle)
    #expect(socket.closedByClient)
    #expect(store.state.terminals == TerminalListState())
  }

  @Test("401 przy POST terminala wylogowuje (ta sama droga co reszta akcji)")
  func unauthorizedOpenLogsOut() async throws {
    let (store, transport, _) = try await loggedInStore()
    transport.terminal.set { $0.openReplies = [.failure(.unauthorized(APIFailure(status: 401)))] }
    let target = try #require(TerminalTarget.shell(cwd: cwd))
    let session = try #require(store.terminalSession(target))
    session.start()
    await until("wylogowanie") { store.state.auth == .loggedOut(.deviceUnknown) }
    #expect(session.phase == .idle)
  }

  @Test("niezgodność trwała po `hello`: żywe terminale stają ze zdaniem bramki")
  func incompatibleBlocks() async throws {
    let (store, transport, _) = try await loggedInStore()
    let (session, socket) = try await liveSession(store, transport, try #require(TerminalTarget.popup(cwd: cwd, role: .popup)))
    transport.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s1","minClientBuild":99}"#)
    await until("blokada") { session.phase.isHalted }
    #expect(session.phase == .failed(.incompatible(CoreCopy.updateApp)))
    #expect(socket.closedByClient)
  }

  @Test("zamknięcie: sesja tego terminala staje PRZED `DELETE` (bez POST, który by go wskrzesił), wpis znika")
  func closeStopsSessionFirst() async throws {
    let (store, transport, clock) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell), ("fedcba9876543210", cwd, 2, .shell)]) }
    store.refreshTerminalsNow()
    await until("lista") { store.state.terminals.entries.count == 2 }
    let entry = try #require(store.state.terminals.entry(id: termId))
    let (session, socket) = try await liveSession(store, transport, .existing(entry))
    // Serwer po `DELETE` już go nie zna — świeża lista po zamknięciu to potwierdza.
    transport.terminal.set { $0.list = .make([("fedcba9876543210", cwd, 2, .shell)]) }
    #expect(await store.closeTerminal(id: termId) == .closed)
    #expect(session.phase == .idle)
    #expect(socket.closedByClient)
    #expect(transport.terminal.read(\.closes) == [termId])
    #expect(store.state.terminals.shells(in: cwd).map(\.slot) == [2])
    // Zamknięte gniazdo z serwera i czas nie dają nowego POST ani gniazda (wpis z listy łączył się bez POST).
    socket.drop()
    clock.advance(by: .seconds(30))
    try? await Task.sleep(for: .milliseconds(30))
    #expect(transport.terminal.opens.isEmpty)
    #expect(transport.terminal.sockets.count == 1)
    // Serwer już go nie zna: 404 = „nie ma", wpis i tak znika.
    transport.terminal.set {
      $0.closeResult = .http(APIFailure(status: 404, code: "not-found"))
      $0.list = .empty
    }
    #expect(await store.closeTerminal(id: "fedcba9876543210") == .gone)
    #expect(store.state.terminals.entries.isEmpty)
    await until("świeża lista po zamknięciu") { transport.terminal.read(\.listCalls) >= 3 }
    try? await Task.sleep(for: .milliseconds(30))
    #expect(store.state.terminals.entries.isEmpty)
  }

  @Test("lista wysłana PRZED zamknięciem terminala nie przywraca go po nim; po zamknięciu idzie świeża")
  func staleListAfterClose() async throws {
    let (store, transport, _) = try await loggedInStore()
    let other = "fedcba9876543210"
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell), (other, cwd, 2, .shell)]) }
    store.refreshTerminalsNow()
    await until("lista") { store.state.terminals.entries.count == 2 }
    // Odczyt w drodze ze starym stanem serwera (jeszcze z terminalem A).
    transport.terminal.hold("list")
    store.refreshTerminalsNow()
    await until("odczyt w drodze") { transport.terminal.heldCount("list") == 1 }
    transport.terminal.set { $0.list = .make([(other, cwd, 2, .shell)]) }
    #expect(await store.closeTerminal(id: termId) == .closed)
    await until("świeży odczyt po zamknięciu") { transport.terminal.heldCount("list") == 2 }
    transport.terminal.release("list")
    await until("świeża lista") { transport.terminal.read(\.listCalls) == 3 && store.state.terminals.loadedAt != nil }
    try? await Task.sleep(for: .milliseconds(30))
    #expect(store.state.terminals.entries.map(\.id) == [other])
  }

  @Test("a close in flight: the terminal opened again connects neither before nor after the answer; a second close sends no second `DELETE`")
  func reopenDuringClose() async throws {
    let (store, transport, clock) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)]) }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entry(id: termId) != nil }
    let entry = try #require(store.state.terminals.entry(id: termId))
    let (session, _) = try await liveSession(store, transport, .existing(entry))
    transport.terminal.hold("close")
    transport.terminal.set { $0.list = .empty }
    let first = Task { await store.closeTerminal(id: termId) }
    await until("DELETE in flight") { transport.terminal.heldCount("close") == 1 }
    #expect(session.phase == .idle)
    // The entry is still listed, so a tap on its row or its tab builds a new screen of the same terminal.
    let again = try #require(store.terminalSession(.existing(entry)))
    again.start()
    again.restart()
    let second = Task { await store.closeTerminal(id: termId) }
    try? await Task.sleep(for: .milliseconds(30))
    #expect(again.phase == .idle)
    #expect(transport.terminal.socketCalls.count == 1, "no socket to the terminal being closed")
    transport.terminal.release("close")
    #expect(await first.value == .closed)
    #expect(await second.value == .closed)
    #expect(transport.terminal.read(\.closes) == [termId], "one DELETE")
    clock.advance(by: .seconds(30))
    try? await Task.sleep(for: .milliseconds(30))
    #expect(again.phase == .idle)
    #expect(transport.terminal.opens.isEmpty, "no POST re-creates the closed shell")
    #expect(transport.terminal.socketCalls.count == 1)
  }

  @Test("a start held by a close in flight connects when the server refuses the close: the shell lives")
  func heldStartAfterRefusedClose() async throws {
    let (store, transport, _) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)]) }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entry(id: termId) != nil }
    let entry = try #require(store.state.terminals.entry(id: termId))
    _ = try await liveSession(store, transport, .existing(entry))
    transport.terminal.hold("close")
    transport.terminal.set { $0.closeResult = .http(APIFailure(status: 409, code: "busy", message: "Busy.")) }
    let close = Task { await store.closeTerminal(id: termId) }
    await until("DELETE in flight") { transport.terminal.heldCount("close") == 1 }
    let again = try #require(store.terminalSession(.existing(entry)))
    again.start()
    try? await Task.sleep(for: .milliseconds(30))
    #expect(transport.terminal.socketCalls.count == 1, "held while the close is in flight")
    transport.terminal.release("close")
    #expect(await close.value == .failed("Busy."))
    await until("the held start connects") { transport.terminal.socketCalls.count == 2 }
    #expect(again.phase == .connecting)
    again.stop()
  }

  @Test("a held start: the scene's trip to the background and back does not start it during the close; a close that fails in the background starts it on the return")
  func heldStartAcrossBackground() async throws {
    let (store, transport, _) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)]) }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entry(id: termId) != nil }
    let entry = try #require(store.state.terminals.entry(id: termId))
    _ = try await liveSession(store, transport, .existing(entry))
    transport.terminal.hold("close")
    transport.terminal.set { $0.closeResult = .http(APIFailure(status: 409, code: "busy", message: "Busy.")) }
    let close = Task { await store.closeTerminal(id: termId) }
    await until("DELETE in flight") { transport.terminal.heldCount("close") == 1 }
    let again = try #require(store.terminalSession(.existing(entry)))
    again.start()
    store.setScenePhase(.background)
    store.setScenePhase(.active)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(transport.terminal.socketCalls.count == 1, "still held: the close is in flight")
    store.setScenePhase(.background)
    transport.terminal.release("close")
    #expect(await close.value == .failed("Busy."))
    try? await Task.sleep(for: .milliseconds(30))
    #expect(transport.terminal.socketCalls.count == 1, "no socket in the background")
    store.setScenePhase(.active)
    await until("the held start connects on the return") { transport.terminal.socketCalls.count == 2 }
    try? await Task.sleep(for: .milliseconds(30))
    #expect(transport.terminal.socketCalls.count == 2)
    again.stop()
  }

  @Test("a start held by a close that gets no answer does not go by itself, not at the answer and not on the scene's return: the view hears the close is unknown")
  func heldStartAfterUnansweredClose() async throws {
    let (store, transport, _) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)]) }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entry(id: termId) != nil }
    let entry = try #require(store.state.terminals.entry(id: termId))
    _ = try await liveSession(store, transport, .existing(entry))
    // The server ends the shell, but its answer is lost.
    transport.terminal.hold("close")
    transport.terminal.set {
      $0.closeResult = .timedOut
      $0.list = .empty
    }
    let close = Task { await store.closeTerminal(id: termId) }
    await until("DELETE in flight") { transport.terminal.heldCount("close") == 1 }
    let again = try #require(store.terminalSession(.existing(entry)))
    var events: [TerminalSessionEvent] = []
    again.onEvent = { events.append($0) }
    again.start()
    transport.terminal.release("close")
    #expect(await close.value == .failed(nil))
    try? await Task.sleep(for: .milliseconds(30))
    #expect(events == [.closeUnknown])
    store.setScenePhase(.background)
    store.setScenePhase(.active)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(again.phase == .idle)
    #expect(transport.terminal.opens.isEmpty, "no POST re-creates the shell the close may have ended")
    #expect(transport.terminal.socketCalls.count == 1)
  }

  @Test("a close answered after a logout and a new login acts on nothing: the new login's close and its held start stay")
  func staleCloseAnswerAfterRelogin() async throws {
    let (store, transport, _) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)]) }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entry(id: termId) != nil }
    let entry = try #require(store.state.terminals.entry(id: termId))
    _ = try await liveSession(store, transport, .existing(entry))
    transport.terminal.hold("close")
    let early = Task { await store.closeTerminal(id: termId) }
    await until("the first DELETE in flight") { transport.terminal.heldCount("close") == 1 }
    store.handleUnauthorized()
    store.enterLoggedIn()
    let late = Task { await store.closeTerminal(id: termId) }
    await until("the new login's DELETE in flight") { transport.terminal.heldCount("close") == 2 }
    let again = try #require(store.terminalSession(.existing(entry)))
    again.start()
    #expect(again.heldStart)
    transport.terminal.releaseOldest("close")
    #expect(await early.value == .loggedOut)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(again.heldStart, "the new login's held start stays held")
    #expect(store.isClosingTerminal(termId), "the new login's close is still in flight")
    #expect(transport.terminal.socketCalls.count == 1)
    transport.terminal.release("close")
    #expect(await late.value == .closed)
  }

  @Test("rename: the stored name goes into the entry at once; a list sent before it does not bring the old one back")
  func renameAppliesAtOnce() async throws {
    let (store, transport, _) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)]) }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entries.count == 1 }
    #expect(store.state.terminals.entry(id: termId)?.name == nil)
    // A read in flight with the server's state from before the rename.
    transport.terminal.hold("list")
    store.refreshTerminalsNow()
    await until("read in flight") { transport.terminal.heldCount("list") == 1 }
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)], names: [termId: "bench-logs"]) }
    #expect(await store.renameTerminal(id: termId, name: " bench-logs ") == .renamed("bench-logs"))
    #expect(store.state.terminals.entry(id: termId)?.name == "bench-logs")
    #expect(transport.terminal.read(\.renames).map(\.name) == [" bench-logs "])
    transport.terminal.release("list")
    await until("fresh list") { transport.terminal.read(\.listCalls) == 3 }
    try? await Task.sleep(for: .milliseconds(30))
    #expect(store.state.terminals.entry(id: termId)?.name == "bench-logs")
    // An empty name clears it.
    #expect(await store.renameTerminal(id: termId, name: "") == .renamed(nil))
    #expect(store.state.terminals.entry(id: termId)?.name == nil)
  }

  @Test("visit: the terminal stands first on its way and by the answer's time, which an older list does not take back")
  func visitAppliesAtOnce() async throws {
    let (store, transport, _) = try await loggedInStore(capabilities: #""session-visits","terminal-visits""#)
    let other = "00000000000000b2"
    let entries = [(termId, cwd, 1, TerminalRole.shell), (other, cwd, 2, .shell)]
    let before = TerminalList.make(entries, visits: [other: "2026-12-17T10:00:00.020Z"])
    transport.terminal.set { $0.list = before }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entries.count == 2 }
    #expect(store.state.serverVisitOrder == [.terminal(other)])

    transport.terminal.hold("visit")
    store.reportTerminalVisit(termId)
    #expect(store.state.serverVisitOrder == [.terminal(termId), .terminal(other)], "first while on its way")
    await until("the visit went out") { transport.terminal.heldCount("visit") == 1 }
    // A read in flight with the server's state from before the visit, then no list at all.
    transport.terminal.hold("list")
    store.refreshTerminalsNow()
    await until("read in flight") { transport.terminal.heldCount("list") == 1 }
    transport.terminal.set { $0.listResult = .offline(.notConnectedToInternet) }
    transport.terminal.release("visit")
    await until("the answer's time") {
      store.state.terminals.entry(id: termId)?.visitedAt == "2026-12-17T10:00:00.050Z"
    }
    transport.terminal.release("list")
    await until("failed list read") { store.state.terminals.refreshFailed }
    await until("the attempt ended") { store.state.visitInFlight == nil }
    #expect(store.state.serverVisitOrder == [.terminal(termId), .terminal(other)])
    #expect(transport.terminal.read(\.visits) == [termId], "one request, no retry")
  }

  @Test("a terminal the list does not know yet stays first until the list brings it")
  func visitOfANewTerminal() async throws {
    let (store, transport, _) = try await loggedInStore(capabilities: #""session-visits","terminal-visits""#)
    let time = transport.terminal.read(\.visitTime)
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)], visits: [termId: time]) }
    transport.terminal.hold("list")
    store.reportTerminalVisit(termId)
    await until("the list read after the answer") { transport.terminal.heldCount("list") == 1 }
    #expect(store.state.serverVisitOrder == [.terminal(termId)] && store.state.terminals.entries.isEmpty)
    transport.terminal.release("list")
    await until("the attempt ended") { store.state.visitInFlight == nil }
    #expect(store.state.serverVisitOrder == [.terminal(termId)])
  }

  @Test("the answers of two visits of one terminal in reverse order: the newer time stays")
  func swappedVisitAnswers() async throws {
    let (store, transport, _) = try await loggedInStore(capabilities: #""session-visits","terminal-visits""#)
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)]) }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entries.count == 1 }
    store.dispatch(.terminals(.visited(id: termId, at: "2026-12-17T10:00:00.030Z")))
    store.dispatch(.terminals(.visited(id: termId, at: "2026-12-17T10:00:00.010Z")))
    #expect(store.state.terminals.entry(id: termId)?.visitedAt == "2026-12-17T10:00:00.030Z")
  }

  @Test("a server known to keep no terminal visits gets none, and a failed visit is silent")
  func visitGateAndFailure() async throws {
    let (old, oldTransport, _) = try await loggedInStore(capabilities: #""session-visits""#)
    old.reportTerminalVisit(termId)
    try await Task.sleep(for: .milliseconds(50))
    #expect(oldTransport.terminal.read(\.visits).isEmpty && old.state.visitInFlight == nil)

    let (store, transport, _) = try await loggedInStore(capabilities: #""session-visits","terminal-visits""#)
    transport.terminal.set { $0.visitResult = .http(APIFailure(status: 404, code: "not-found")) }
    store.reportTerminalVisit(termId)
    await until("the attempt ended") { transport.terminal.read(\.visits) == [termId] && store.state.visitInFlight == nil }
    #expect(store.state.auth == .loggedIn && store.state.notices.isEmpty)
    #expect(store.state.serverVisitOrder == [])
  }

  @Test("two renames of one terminal answered in reverse order: the later one stays, a failed list read keeps it")
  func overlappingRenamesKeepLatest() async throws {
    let (store, transport, _) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)]) }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entries.count == 1 }
    transport.terminal.hold("rename")
    let build = Task { await store.renameTerminal(id: termId, name: "build") }
    await until("build in flight") { transport.terminal.heldCount("rename") == 1 }
    let logs = Task { await store.renameTerminal(id: termId, name: "logs") }
    await until("logs in flight") { transport.terminal.heldCount("rename") == 2 }
    // Every list read after the renames fails: only the rename answers can set the name.
    transport.terminal.set { $0.listResult = .offline(.notConnectedToInternet) }
    transport.terminal.releaseNewest("rename")
    #expect(await logs.value == .renamed("logs"))
    #expect(store.state.terminals.entry(id: termId)?.name == "logs")
    transport.terminal.release("rename")
    #expect(await build.value == .renamed("build"))
    await until("failed list read") { store.state.terminals.refreshFailed }
    try? await Task.sleep(for: .milliseconds(30))
    #expect(store.state.terminals.entry(id: termId)?.name == "logs")
  }

  @Test("rename refused: the old name stays; 404 says the terminal is gone")
  func renameFailureKeepsName() async throws {
    let (store, transport, _) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell)], names: [termId: "logs"]) }
    store.refreshTerminalsNow()
    await until("list") { store.state.terminals.entry(id: termId)?.name == "logs" }
    transport.terminal.set { $0.renameResult = .http(APIFailure(status: 400, code: "bad-request", message: "Too long.")) }
    #expect(await store.renameTerminal(id: termId, name: "new") == .failed("Too long."))
    #expect(store.state.terminals.entry(id: termId)?.name == "logs")
    transport.terminal.set { $0.renameResult = .offline(.notConnectedToInternet) }
    #expect(await store.renameTerminal(id: termId, name: "new") == .failed(nil))
    transport.terminal.set { $0.renameResult = .http(APIFailure(status: 404, code: "not-found")) }
    #expect(await store.renameTerminal(id: termId, name: "new") == .gone)
    #expect(store.state.terminals.entry(id: termId)?.name == "logs")
  }

  @Test("historia, która wraca po wylogowaniu, nie trafia na ekran")
  func historyAfterLogout() async throws {
    let (store, transport, _) = try await loggedInStore()
    transport.terminal.hold("history")
    let pending = Task { await store.terminalHistory(id: termId) }
    await until("historia w drodze") { transport.terminal.heldCount("history") == 1 }
    transport.end(.global, error: .unauthorized(APIFailure(status: 401)))
    await until("wylogowanie") { store.state.auth == .loggedOut(.deviceUnknown) }
    transport.terminal.release("history")
    #expect(await pending.value == .failed(nil))
  }

  @Test("lista: co 5 s tylko na ekranie projektu, na wierzchu i przy włączonym terminalu serwera")
  func listPolling() async throws {
    let (store, transport, clock) = try await loggedInStore()
    transport.terminal.set { $0.list = .make([(termId, cwd, 1, .shell), ("00000000000000ff", cwd, 0, .lazygit)]) }
    store.watchTerminals(true)
    await until("pierwsza lista") { store.state.terminals.loadedAt != nil }
    #expect(store.state.terminals.shells(in: cwd).map(\.id) == [termId])
    #expect(store.state.terminals.popup(in: cwd, role: .lazygit)?.slot == 0)
    await until("sen pętli") { clock.sleeping == [.seconds(5)] }
    clock.advance(by: .seconds(5))
    await until("druga lista") { transport.terminal.read(\.listCalls) == 2 }
    store.watchTerminals(false)
    await until("pętla stoi") { clock.sleeping.isEmpty }
    clock.advance(by: .seconds(30))
    try? await Task.sleep(for: .milliseconds(30))
    #expect(transport.terminal.read(\.listCalls) == 2)
    // Porażka odczytu zostawia ostatnią listę.
    transport.terminal.set { $0.listResult = .offline(.notConnectedToInternet) }
    await store.fetchTerminals()
    #expect(store.state.terminals.refreshFailed && store.state.terminals.entries.count == 2)
  }

  @Test("serwer bez terminala (`termEnabled: false`): lista nie pyta wcale")
  func listNeedsCapability() async throws {
    let (store, transport, _) = try await loggedInStore(terminal: false)
    store.watchTerminals(true)
    await store.fetchTerminals()
    #expect(transport.terminal.read(\.listCalls) == 0)
    store.watchTerminals(false)
  }

  @Test("historia wraca do wołającego i nie zostaje w stanie magazynu")
  func historyNotStored() async throws {
    let (store, transport, _) = try await loggedInStore()
    let before = store.state
    guard case let .loaded(history) = await store.terminalHistory(id: termId) else {
      Issue.record("historia nie przyszła")
      return
    }
    #expect(history.text == "$ ls\n")
    #expect(transport.terminal.read(\.historyCalls).map(\.lines) == [1000])
    #expect(store.state == before)
  }
}
