import Foundation
import RarogContract
@testable import RarogCore
import RarogTransport
import Testing

// A session visit sent to the server (`RarogStore.reportSessionVisit`) and the visit order it feeds
// (`AppState.serverVisitOrder`): one attempt per opening, the session first while its visit is on its way, a 401
// logging out only its own login. Owner: shortcuts.

private func version(_ capabilities: [String]) throws -> VersionInfo {
  let list = capabilities.map { #""\#($0)""# }.joined(separator: ",")
  let json = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"s","capabilities":[\#(list)]}"#
  return try JSONDecoder().decode(VersionInfo.self, from: Data(json.utf8))
}

private func visited(_ id: String, at time: String) -> String {
  Frames.summary(id, state: "waiting-input", extra: #","seen":true,"visitedAt":"\#(time)""#)
}

@MainActor
@Suite("session visits: sending and the shared order")
struct StoreSessionVisitsTests {
  @Test("a visit goes out once; while it is on its way its session stands first, its answer ends that")
  func visitInFlightStandsFirst() async throws {
    let valve = Valve()
    let (store, probe) = try await turnStore([
      visited("a", at: "2026-12-17T10:00:00.010Z"), visited("b", at: "2026-12-17T10:00:00.020Z"),
    ])
    defer { store.setScenePhase(.background) }
    store.dispatch(.versionProbed(try version(["session-visits"])))
    probe.set { $0.onVisit = { _ in await valve.wait() } }
    #expect(store.state.serverVisitOrder == [.session("b"), .session("a")])

    store.reportSessionVisit("a")
    #expect(store.state.serverVisitOrder == [.session("a"), .session("b")], "the visit on its way puts its session first at once")
    await until("the visit went out") { probe.read(\.visits) == ["a"] }
    await valve.release()
    await until("the answer ends the attempt") { store.state.visitInFlight == nil }
    #expect(store.state.serverVisitOrder == [.session("b"), .session("a")], "until the server's time comes, its own order stands")
    probe.base.push(.global, json: #"{"type":"session-changed","session":\#(visited("a", at: "2026-12-17T10:00:00.030Z"))}"#)
    await until("the new time") { store.state.serverVisitOrder == [.session("a"), .session("b")] }
    try await Task.sleep(for: .milliseconds(50))
    #expect(probe.read(\.visits) == ["a"], "one request, no retry")
  }

  @Test("a failed visit is not retried and says nothing; the order drops it")
  func failedVisitIsSilent() async throws {
    let (store, probe) = try await turnStore([visited("a", at: "2026-12-17T10:00:00.010Z"), Frames.summary("b")])
    defer { store.setScenePhase(.background) }
    store.dispatch(.versionProbed(try version(["session-visits"])))
    probe.set { $0.visitResults = [.offline(.notConnectedToInternet)] }
    store.reportSessionVisit("b")
    await until("the attempt ended") { store.state.visitInFlight == nil }
    try await Task.sleep(for: .milliseconds(50))
    #expect(probe.read(\.visits) == ["b"])
    #expect(store.state.auth == .loggedIn && store.state.notices.isEmpty)
    #expect(store.state.serverVisitOrder == [.session("a")])
  }

  @Test("a 401 on a visit logs out")
  func unauthorizedLogsOut() async throws {
    let (store, probe) = try await turnStore([Frames.summary("a")])
    defer { store.setScenePhase(.background) }
    probe.set { $0.visitResults = [.unauthorized(APIFailure(status: 401))] }
    store.reportSessionVisit("a")
    await until("logged out") { store.state.auth != .loggedIn }
    #expect(probe.read(\.visits) == ["a"])
  }

  @Test("an answer from before a logout changes nothing: not the next login's visit, and its 401 logs nobody out")
  func lateAnswerAfterLogout() async throws {
    let early = Valve()
    let late = Valve()
    let (store, probe) = try await turnStore([Frames.summary("a"), Frames.summary("b")])
    defer { store.setScenePhase(.background) }
    probe.set {
      $0.visitResults = [.unauthorized(APIFailure(status: 401)), nil]
      $0.onVisit = { id in await (id == "a" ? early : late).wait() }
    }
    store.reportSessionVisit("a")
    await until("the first visit went out") { probe.read(\.visits) == ["a"] }
    store.handleUnauthorized()
    #expect(store.state.visitInFlight == nil, "the logout drops the attempt")
    store.enterLoggedIn()
    await until("the new stream") { store.state.global == .online }
    probe.base.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s2"}"#)
    probe.base.push(.global, json: #"{"type":"sessions-snapshot","sessions":[\#(Frames.summary("a")),\#(Frames.summary("b"))]}"#)
    await until("the fresh list") { store.state.sessionsLoaded && !store.state.listStale }
    store.reportSessionVisit("b")
    #expect(store.state.visitInFlight?.target == .session("b"))
    await until("the second visit went out") { probe.read(\.visits) == ["a", "b"] }

    await early.release()
    try await Task.sleep(for: .milliseconds(100))
    #expect(store.state.auth == .loggedIn, "the late 401 belongs to the earlier login")
    #expect(store.state.visitInFlight?.target == .session("b"), "the late answer leaves the new attempt standing")
    await late.release()
    await until("the second answer") { store.state.visitInFlight == nil }
  }

  @Test("a login change before the request starts: the next server never gets the visit")
  func loginChangeBeforeTheRequest() async throws {
    let (store, probe) = try await turnStore([Frames.summary("a"), Frames.summary("b")])
    defer { store.setScenePhase(.background) }
    store.reportSessionVisit("a")
    // No suspension since the report, so its task has not run yet.
    store.handleUnauthorized()
    store.enterLoggedIn()
    await until("the new stream") { store.state.global == .online }
    probe.base.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s2"}"#)
    probe.base.push(.global, json: #"{"type":"sessions-snapshot","sessions":[\#(Frames.summary("a")),\#(Frames.summary("b"))]}"#)
    await until("the fresh list") { store.state.sessionsLoaded && !store.state.listStale }
    store.reportSessionVisit("b")
    await until("a visit of the new login") { probe.read(\.visits).contains("b") }
    try await Task.sleep(for: .milliseconds(50))
    #expect(probe.read(\.visits) == ["b"])
  }

  @Test("the answer of an earlier attempt leaves the later attempt standing first")
  func earlierAnswerKeepsLaterAttempt() async throws {
    let first = Valve()
    let second = Valve()
    let (store, probe) = try await turnStore([Frames.summary("a"), Frames.summary("b")])
    defer { store.setScenePhase(.background) }
    store.dispatch(.versionProbed(try version(["session-visits"])))
    probe.set { $0.onVisit = { id in await (id == "a" ? first : second).wait() } }
    store.reportSessionVisit("a")
    store.reportSessionVisit("b")
    await until("both went out") { Set(probe.read(\.visits)) == ["a", "b"] }
    await first.release()
    try await Task.sleep(for: .milliseconds(50))
    #expect(store.state.serverVisitOrder?.first == .session("b"))
    await second.release()
    await until("the later answer ends it") { store.state.visitInFlight == nil }
  }

  @Test("a server known to keep no visits gets none; before the version probe answers the visit goes")
  func capabilityGatesTheRequest() async throws {
    let (store, probe) = try await turnStore([Frames.summary("a")])
    defer { store.setScenePhase(.background) }
    #expect(store.state.capabilities == nil)
    store.reportSessionVisit("a")
    await until("sent before the probe") { probe.read(\.visits) == ["a"] }
    #expect(store.state.serverVisitOrder == nil, "no order before the server says it keeps one")

    store.dispatch(.versionProbed(try version([])))
    store.reportSessionVisit("a")
    try await Task.sleep(for: .milliseconds(50))
    #expect(probe.read(\.visits) == ["a"])
    #expect(store.state.visitInFlight == nil)
  }

  @Test("the order reads the list restored from the cache until the global stream brings its list")
  func cachedListGivesTheTimesUntilTheStream() async throws {
    let directory = temporaryOutbox()
    let cached = try [
      visited("a", at: "2026-12-17T10:00:00.020Z"), visited("b", at: "2026-12-17T10:00:00.010Z"),
    ].map { try JSONDecoder().decode(SessionSummary.self, from: Data($0.utf8)) }
    #expect(await SnapshotCache(directory: directory).save(cached, at: Date()))
    let probe = TurnProbe()
    let rules = MutationRules(timing: fastTiming)
    probe.base.gate = MutationGate(policy: rules)
    let store = RarogStore(
      transport: probe, rules: rules, outboxDirectory: temporaryOutbox(), clientBuild: 7, timing: fastTiming,
      listCacheDirectory: directory)
    await store.start()
    defer { store.setScenePhase(.background) }
    await until("the cached list") { store.state.sessions.count == 2 }
    store.dispatch(.versionProbed(try version(["session-visits"])))
    #expect(store.state.listStale)
    #expect(store.state.serverVisitOrder == [.session("a"), .session("b")])

    await until("online") { store.state.global == .online }
    probe.base.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s"}"#)
    probe.base.push(.global, json: #"""
      {"type":"sessions-snapshot","sessions":[\#(visited("a", at: "2026-12-17T10:00:00.020Z")),\#(
        visited("b", at: "2026-12-17T10:00:00.030Z"))]}
      """#)
    await until("the fresh list") { !store.state.listStale }
    #expect(store.state.serverVisitOrder == [.session("b"), .session("a")])
  }

  @Test("a session's own stream cannot move the order: the times come from the global stream")
  func sessionStreamDoesNotMoveTheOrder() async throws {
    let (store, probe) = try await turnStore([
      visited("a", at: "2026-12-17T10:00:00.020Z"), visited("b", at: "2026-12-17T10:00:00.010Z"),
    ])
    defer { store.setScenePhase(.background) }
    store.dispatch(.versionProbed(try version(["session-visits"])))
    store.openSession("b")
    await until("the session stream") { probe.base.streamCalls.contains { $0.scope == .session(id: "b") } }
    probe.base.push(.session(id: "b"), json: #"{"type":"session-changed","session":\#(visited("b", at: "2026-12-17T10:00:00.090Z"))}"#)
    await until("the session's summary") { store.state.sessions["b"]?.visitedAt == "2026-12-17T10:00:00.090Z" }
    #expect(store.state.serverVisitOrder == [.session("a"), .session("b")])
  }
}

@Suite("session visit order")
struct SessionVisitOrderTests {
  @Test("instants, not text: milliseconds, a time without them, a 1 ms gap; sessions and terminals in one order")
  func timesAreInstants() {
    let order = SessionVisitOrder.order(inFlight: nil, visitedAt: [
      .session("whole"): "2026-12-17T10:00:00Z",
      .terminal("half"): "2026-12-17T10:00:00.500Z",
      .session("next"): "2026-12-17T10:00:00.501Z",
      .terminal("tie-a"): "2026-12-17T09:00:00.000Z",
      .session("tie-b"): "2026-12-17T09:00:00.000Z",
      .session("tie-a"): "2026-12-17T09:00:00.000Z",
      .session("broken"): "yesterday",
    ])
    #expect(order == [
      .session("next"), .terminal("half"), .session("whole"), .session("tie-a"), .session("tie-b"), .terminal("tie-a"),
    ])
  }

  @Test("the visit on its way first, also over its own older time and when it has none")
  func inFlightFirst() {
    let times: [ProjectTabRef: String] = [
      .session("a"): "2026-12-17T10:00:00.010Z", .terminal("b"): "2026-12-17T10:00:00.020Z",
    ]
    #expect(SessionVisitOrder.order(inFlight: .session("a"), visitedAt: times) == [.session("a"), .terminal("b")])
    #expect(
      SessionVisitOrder.order(inFlight: .terminal("c"), visitedAt: times)
        == [.terminal("c"), .terminal("b"), .session("a")])
  }
}
