import Foundation
import RarogContract
@testable import RarogCore
import RarogTransport
import Testing

// The closed threads of the coordinator in the right panel: who asks, when (the panel opening, the return to the
// foreground, the stream back online, a change of the coordinator's threads, folded per gap), the retries while a
// pull request waits for GitHub, and the answers dropped after a session change, a logout or a failure. Owner:
// coordination.

@MainActor
@Suite("closed threads store: when the coordinator's archive is asked and which answers count")
struct ClosedThreadsStoreTests {
  private static let coordinator = #","coordination":{"role":"coordinator","threads":1}"#

  private static func thread(merge: String? = nil) -> String {
    let mergeField = merge.map { #","merge":{"state":"\#($0)","commits":1,"files":2,"since":"2026-11-21T08:00:00.000Z"}"# }
    return #","coordination":{"role":"thread","name":"Report layout","coordinatorId":"C"\#(mergeField ?? "")}"#
  }

  private static func version(_ capabilities: [String]) throws -> VersionInfo {
    let list = capabilities.map { #""\#($0)""# }.joined(separator: ",")
    let json = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"s","capabilities":[\#(list)]}"#
    return try JSONDecoder().decode(VersionInfo.self, from: Data(json.utf8))
  }

  /// One closed thread named `name`; `pending` = a pull request waits for GitHub.
  private static func answer(_ name: String = "Widget mockups", pending: Bool = false)
    -> Result<ClosedThreadsResponse, TransportError>
  {
    let json = #"""
      {"threads":[{"name":"\#(name)","state":"merged","closedAt":"2026-11-20T11:00:00.000Z","history":"full",
        "artifacts":[{"url":"https://claude.ai/artifact/Atlas01","title":"Atlas","publishedAt":"2026-11-20T10:00:00.000Z"}],
        "pullRequests":[]}]\#(pending ? #","pullRequestsPending":true"# : "")}
      """#
    return Result { try JSONDecoder().decode(ClosedThreadsResponse.self, from: Data(json.utf8)) }
      .mapError { _ in TransportError.invalidResponse("fixture") }
  }

  /// A logged-in store with coordinator `C`, its thread `R` and an ordinary session `S`, online, and by default the
  /// capability `closed-threads`.
  private func store(capability: Bool = true) async throws -> (RarogStore, FakeTransport) {
    let (store, transport) = makeStore()
    await store.start()
    await until("online") { store.state.auth == .loggedIn && store.state.global == .online }
    store.dispatch(.frame(
      try Frames.snapshot([
        Frames.summary("C", state: "waiting-input", title: "atlas", extra: Self.coordinator),
        Frames.summary("R", state: "running", title: "atlas", extra: Self.thread()),
        Frames.summary("S", state: "waiting-input", title: "demo"),
      ]),
      source: .global, cursor: nil))
    store.dispatch(.versionProbed(try Self.version(capability ? ["coordination", "closed-threads"] : ["coordination"])))
    return (store, transport)
  }

  private func calls(_ transport: FakeTransport) -> [String] { transport.coordination.read(\.closedCalls) }

  private func settle(_ store: RarogStore) async {
    await until("archive idle") { store.closedThreads.idle }
  }

  @Test("no request without `closed-threads` or for a session that is not a coordinator; no threads either")
  func onlyForCoordinatorWithCapability() async throws {
    let (plain, plainTransport) = try await store(capability: false)
    plainTransport.coordination.set { $0.closedResults = [Self.answer()] }
    #expect(await plain.readClosedThreads("C") == nil)
    plain.closedThreads.panelOpened("C")
    try await Task.sleep(for: .milliseconds(50))
    #expect(calls(plainTransport).isEmpty && plain.closedThreads.threads("C").isEmpty)

    let (store, transport) = try await store()
    transport.coordination.set { $0.closedResults = [Self.answer()] }
    #expect(await store.readClosedThreads("S") == nil, "an ordinary session")
    #expect(await store.readClosedThreads("R") == nil, "a thread is no coordinator")
    store.closedThreads.panelOpened("S")
    try await Task.sleep(for: .milliseconds(50))
    #expect(calls(transport).isEmpty)
  }

  @Test("the panel opening asks once; the answer belongs to its session")
  func openingAsks() async throws {
    let (store, transport) = try await store()
    transport.coordination.set { $0.closedResults = [Self.answer()] }
    store.closedThreads.panelOpened("C")
    await settle(store)
    #expect(calls(transport) == ["C"])
    #expect(store.closedThreads.threads("C").map(\.name) == ["Widget mockups"])
    #expect(store.closedThreads.threads("S").isEmpty)
  }

  /// Catches an answer for the previous session replacing the answer of the next one after it arrived.
  @Test("an answer that arrives after the panel's session changed is dropped")
  func lateAnswerAfterSessionChange() async throws {
    let (store, transport) = try await store()
    store.dispatch(.frame(
      try Frames.sessionChanged(Frames.summary("D", state: "waiting-input", title: "demo", extra: Self.coordinator)),
      source: .global, cursor: nil))
    let valve = Valve()
    transport.coordination.set {
      $0.closedResults = [Self.answer("Old thread"), Self.answer("New thread")]
      $0.closedValve = valve
    }
    store.closedThreads.panelOpened("C")
    await until("C asked") { calls(transport) == ["C"] }
    // Only the request of C waits: D answers at once.
    transport.coordination.set { $0.closedValve = nil }
    store.closedThreads.panelOpened("D")
    await until("D answered") { store.closedThreads.threads("D").map(\.name) == ["New thread"] }
    await valve.release()
    try await Task.sleep(for: .milliseconds(100))
    await settle(store)
    #expect(store.closedThreads.threads("D").map(\.name) == ["New thread"], "the late answer of C is dropped")
    #expect(store.closedThreads.threads("C").isEmpty)
    #expect(calls(transport) == ["C", "D"], "the late answer schedules nothing")
  }

  /// Catches an answer read under the previous login (another server) shown after the new one.
  @Test("an answer that arrives after the login ended is dropped; a 401 logs out")
  func lateAnswerAfterLogout() async throws {
    let (store, transport) = try await store()
    let valve = Valve()
    transport.coordination.set {
      $0.closedResults = [Self.answer()]
      $0.closedValve = valve
    }
    let read = Task { await store.readClosedThreads("C") }
    await until("asked") { calls(transport) == ["C"] }
    store.handleUnauthorized()
    await valve.release()
    #expect(await read.value == .loggedOut)

    let (other, otherTransport) = try await self.store()
    otherTransport.coordination.set { $0.closedResults = [.failure(.unauthorized(APIFailure(status: 401)))] }
    #expect(await other.readClosedThreads("C") == .loggedOut)
    #expect(other.state.auth != .loggedIn, "the 401 went through the logout path")
  }

  @Test("a failed request leaves no closed threads, without a retry")
  func failureDropsTheClosedPart() async throws {
    let (store, transport) = try await store()
    transport.coordination.set {
      $0.closedResults = [Self.answer(), .failure(.http(APIFailure(status: 503, code: "git-failed")))]
    }
    store.closedThreads.panelOpened("C")
    await settle(store)
    #expect(store.closedThreads.threads("C").count == 1)
    store.setScenePhase(.background)
    store.setScenePhase(.active)
    await until("asked again") { calls(transport).count == 2 }
    await settle(store)
    #expect(store.closedThreads.threads("C").isEmpty)
    #expect(calls(transport).count == 2)
  }

  /// Catches an endless poll of the route while GitHub never answers about a pull request.
  @Test("`pullRequestsPending` asks again at most 6 times in a row; a trigger starts the count again")
  func retryLimit() async throws {
    let (store, transport) = try await store()
    transport.coordination.set { $0.closedResults = [Self.answer(pending: true)] }
    store.closedThreads.panelOpened("C")
    await until("1 + 6 requests", timeout: .seconds(10)) { calls(transport).count == 1 + ClosedThreadsStore.maxRetries }
    await settle(store)
    try await Task.sleep(for: .milliseconds(300))
    #expect(calls(transport).count == 7, "no seventh retry")

    store.setScenePhase(.background)
    store.setScenePhase(.active)
    await until("a trigger asks and retries again") { calls(transport).count == 14 }
    await settle(store)
    #expect(calls(transport).count == 14)
  }

  @Test("the panel closing stops the retries")
  func closingStopsRetries() async throws {
    let (store, transport) = try await store()
    transport.coordination.set { $0.closedResults = [Self.answer(pending: true)] }
    store.closedThreads.panelOpened("C")
    await until("first answer") { calls(transport).count == 1 && store.closedThreads.threads("C").count == 1 }
    store.closedThreads.panelClosed()
    try await Task.sleep(for: .milliseconds(300))
    #expect(calls(transport).count == 1)
  }

  /// Catches one request per frame while the coordinator merges a thread (ready, merging, merged, gone).
  @Test("a burst of thread changes inside the gap folds into one request after it, with the final state")
  func threadChangesFold() async throws {
    let (store, transport) = try await store()
    transport.coordination.set { $0.closedResults = [Self.answer()] }
    store.closedThreads.panelOpened("C")
    await until("opened") { calls(transport).count == 1 }
    for merge in ["ready", "merging", "merged"] {
      store.dispatch(.frame(
        try Frames.sessionChanged(Frames.summary("R", state: "waiting-input", title: "atlas", extra: Self.thread(merge: merge))),
        source: .global, cursor: nil))
    }
    store.dispatch(.frame(
      try Frames.sessionChanged(Frames.summary(
        "C", state: "waiting-input", title: "atlas", extra: #","coordination":{"role":"coordinator","threads":0}"#)),
      source: .global, cursor: nil))
    await until("one more") { calls(transport).count == 2 }
    await settle(store)
    try await Task.sleep(for: .milliseconds(200))
    #expect(calls(transport).count == 2)
  }

  @Test("the stream back online and the return to the foreground ask again; an unrelated frame does not")
  func reconnectAndForeground() async throws {
    let (store, transport) = try await store()
    transport.coordination.set { $0.closedResults = [Self.answer()] }
    store.closedThreads.panelOpened("C")
    await settle(store)
    store.dispatch(.frame(
      try Frames.sessionChanged(Frames.summary("S", state: "running", title: "demo")), source: .global, cursor: nil))
    try await Task.sleep(for: .milliseconds(150))
    #expect(calls(transport).count == 1, "another session's frame")
    store.dispatch(.streamDropped(.global))
    store.dispatch(.streamOpened(.global, resumedWithCursor: true))
    await until("back online") { calls(transport).count == 2 }
    await settle(store)
    store.setScenePhase(.background)
    store.setScenePhase(.active)
    await until("foreground") { calls(transport).count == 3 }
  }
}
