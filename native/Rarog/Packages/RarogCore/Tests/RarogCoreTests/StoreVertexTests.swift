import Foundation
import RarogContract
@testable import RarogCore
import RarogTransport
import Testing

/// Google Vertex in the store: when a session can start there, a start that never falls back to the ordinary route,
/// and the way back to Vertex for a conversation whose process left it.
@Suite("Google Vertex: start and return")
struct StoreVertexTests {
  private static let cwd = "/Users/demo/Projects/atlas"
  private static let both = ["vertex-sessions", "vertex"]
  private static let left = #","vertex":true,"vertexProcess":false"#

  private static func version(_ capabilities: [String]) throws -> VersionInfo {
    let names = capabilities.map { "\"\($0)\"" }.joined(separator: ",")
    let json = #"{"version":"1","protocolVersion":3,"serverStartId":"s","capabilities":[\#(names)]}"#
    return try JSONDecoder().decode(VersionInfo.self, from: Data(json.utf8))
  }

  @MainActor
  private static func store(_ capabilities: [String], session: String) async throws -> (RarogStore, SessionProbe) {
    let probe = SessionProbe()
    let rules = MutationRules(timing: fastTiming)
    probe.base.gate = MutationGate(policy: rules)
    let store = RarogStore(
      transport: probe, rules: rules, outboxDirectory: temporaryOutbox(), clientBuild: 7, timing: fastTiming)
    await store.start()
    await until("online") { store.state.global == .online }
    probe.base.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s"}"#)
    probe.base.push(.global, json: #"{"type":"sessions-snapshot","sessions":[\#(session)]}"#)
    await until("list") { store.state.sessionsLoaded }
    store.dispatch(.versionProbed(try version(capabilities)))
    return (store, probe)
  }

  @Test(
    "a session can start through Vertex only with both capabilities",
    arguments: [([], false), (["vertex-sessions"], false), (["vertex"], false), (both, true)] as [([String], Bool)])
  func capability(names: [String], available: Bool) throws {
    var state = AppState(clientBuild: 1)
    #expect(!state.vertexStartAvailable, "a server that has not answered yet")
    state.capabilities = Capabilities(try Self.version(names))
    #expect(state.vertexStartAvailable == available)
  }

  @Test("a start goes to the Vertex route; the ordinary start right after it sends the body it always sent")
  @MainActor
  func start() async throws {
    let (store, probe) = try await Self.store(Self.both, session: Frames.summary("s1"))
    defer { store.setScenePhase(.background) }
    let vertex = CreateVertexSessionBody(cwd: Self.cwd, permissionMode: .auto, effort: .high)
    #expect(await store.launchVertexSession(vertex) == .created(sessionId: "vertex-1", trustPrompt: false))
    #expect(probe.base.read { $0.createdVertex } == [vertex])
    #expect(probe.base.read { $0.created.isEmpty })

    let ordinary = CreateSessionBody(cwd: Self.cwd, permissionMode: .auto, model: "opus[1m]", effort: .xhigh)
    #expect(await store.launchSession(ordinary) == .created(sessionId: "new-1", trustPrompt: false))
    _ = await store.createSession(in: Self.cwd, defaults: NewSessionDefaults(model: "opus[1m]", effort: .xhigh))
    #expect(probe.base.read { $0.created }
      == [ordinary, CreateSessionBody(cwd: Self.cwd, model: "opus[1m]", effort: .xhigh)])
    #expect(probe.base.read { $0.createdVertex.count } == 1)
  }

  @Test("no failure of a Vertex start, also repeated, sends an ordinary one")
  @MainActor
  func noFallback() async throws {
    let (store, probe) = try await Self.store(Self.both, session: Frames.summary("s1"))
    defer { store.setScenePhase(.background) }
    let sentence = "Uruchom `rarog vertex check` w terminalu."
    let cases: [(TransportError, LaunchOutcome)] = [
      (.http(APIFailure(status: 404)), .refused(nil)),
      (.http(APIFailure(status: 409, code: "bad-state", message: sentence)), .refused(sentence)),
      (.http(APIFailure(status: 400, code: "cwd-not-allowed", message: "Poza listą.")), .cwdRefused("Poza listą.")),
      (.offline(.notConnectedToInternet), .offline), (.timedOut, .timedOut), (.invalidResponse("x"), .failed),
    ]
    for (error, outcome) in cases {
      probe.base.set { $0.createVertexErrors = [error, error] }
      for _ in 0..<2 {
        #expect(await store.launchVertexSession(CreateVertexSessionBody(cwd: Self.cwd)) == outcome, "\(error)")
      }
    }
    #expect(probe.base.read { $0.createdVertex.count } == 2 * cases.count)
    #expect(probe.base.read { $0.created.isEmpty })
  }

  @Test("once the capability is gone, a Vertex start sends nothing at all")
  @MainActor
  func capabilityLost() async throws {
    let (store, probe) = try await Self.store(Self.both, session: Frames.summary("s1"))
    defer { store.setScenePhase(.background) }
    store.dispatch(.versionProbed(try Self.version(["vertex-sessions"])))
    #expect(await store.launchVertexSession(CreateVertexSessionBody(cwd: Self.cwd)) == .vertexUnavailable)
    #expect(probe.base.read { $0.createdVertex.isEmpty && $0.created.isEmpty })
  }

  @Test("a new Vertex session is marked from the first frame of the list, before its process is known")
  func markedFromTheStart() throws {
    for process in ["", #","vertexProcess":true"#] {
      let json = Frames.summary("s1", state: "starting", extra: #","vertex":true\#(process)"#)
      #expect(try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8)).vertexMark == .vertex)
    }
  }

  @Test("the way back: a live session restarts, one without a process resumes, any other has none")
  func wayBack() throws {
    func way(_ state: String, _ extra: String = Self.left) throws -> VertexReturn? {
      var app = AppState(clientBuild: 1)
      app.sessions["s1"] = try JSONDecoder().decode(
        SessionSummary.self, from: Data(Frames.summary("s1", state: state, extra: extra).utf8))
      app.sessionsLoaded = true
      app.global = .online
      return app.vertexReturn(for: "s1")
    }
    #expect(try way("waiting-input") == .restart)
    #expect(try way("running") == .restart)
    #expect(try way("resumable") == .resume)
    #expect(try way("done") == nil)
    #expect(try way("waiting-input", #","vertex":true,"vertexProcess":true"#) == nil)
    #expect(try way("waiting-input", "") == nil)
  }

  @Test("live: one restart without a body although there is no newer Claude Code, held until the list shows its end")
  @MainActor
  func restartsLive() async throws {
    let (store, probe) = try await Self.store(
      Self.both, session: Frames.summary("s1", state: "waiting-input", extra: Self.left))
    defer { store.setScenePhase(.background) }
    #expect(await store.resumeThroughVertex("s1") == .accepted)
    #expect(await store.resumeThroughVertex("s1") == .inFlight)
    #expect(probe.read(\.restarts) == ["s1"])
    #expect(probe.read(\.resends) == [nil])
    #expect(probe.base.read { $0.resumes.isEmpty })
  }

  @Test("a refusal comes back as the server's sentence and the next attempt goes out")
  @MainActor
  func restartRefused() async throws {
    let (store, probe) = try await Self.store(
      Self.both, session: Frames.summary("s1", state: "waiting-input", extra: Self.left))
    defer { store.setScenePhase(.background) }
    probe.set { $0.mutationError = .http(APIFailure(status: 409, code: "bad-state", message: "Sesja pracuje.")) }
    #expect(await store.resumeThroughVertex("s1") == .refused("Sesja pracuje."))
    #expect(!store.state.restartInProgress("s1"))
    probe.set { $0.mutationError = nil }
    #expect(await store.resumeThroughVertex("s1") == .accepted)
  }

  @Test("without a process: a resume of the same session, no restart")
  @MainActor
  func resumesFinished() async throws {
    let (store, probe) = try await Self.store(
      Self.both, session: Frames.summary("s1", state: "resumable", extra: Self.left))
    defer { store.setScenePhase(.background) }
    _ = await store.resumeThroughVertex("s1")
    #expect(probe.base.read { $0.resumes } == ["s1"])
    #expect(probe.read(\.restarts).isEmpty)
  }

  @Test("without the capability the way back sends nothing; the ordinary restart keeps its own condition")
  @MainActor
  func returnNeedsTheCapability() async throws {
    let (store, probe) = try await Self.store(
      ["vertex-sessions"], session: Frames.summary("s1", state: "waiting-input", extra: Self.left))
    defer { store.setScenePhase(.background) }
    #expect(await store.resumeThroughVertex("s1") == .notAllowed)
    #expect(await store.restartCli("s1") == .notAllowed, "no newer Claude Code")
    #expect(probe.read(\.restarts).isEmpty)
  }

  @Test("Retry in a conversation whose process left Vertex sends nothing and keeps the entry; back on Vertex it sends")
  @MainActor
  func retryWaitsForVertex() async throws {
    let (store, transport) = try await readyStore()
    transport.set { $0.sendResult = .offline(.networkConnectionLost) }
    guard case let .unconfirmed(id) = await store.send(text: "hello", to: "s1") else {
      Issue.record("not unconfirmed")
      return
    }
    transport.set { $0.sendResult = nil }
    func list(_ process: Bool) async {
      let extra = #","vertex":true,"vertexProcess":\#(process)"#
      let summary = Frames.summary("s1", state: "waiting-input", extra: extra)
      transport.push(.global, json: #"{"type":"sessions-snapshot","sessions":[\#(summary)]}"#)
      await until("list") { store.state.sessions["s1"]?.vertexProcess == process }
    }
    await list(false)
    #expect(await store.retry(id) == .blocked(.vertexNotRunning))
    #expect(transport.read { $0.messages.count } == 1)
    #expect(store.state.outbox.first?.isRetryable == true)
    await list(true)
    #expect(await store.retry(id) == .accepted(id))
    #expect(transport.read { $0.messages.count } == 2)
  }
}

/// What the phone holds of a session for a voice conversation at it (`AppState.voiceAgentTranscript(of:)`).
@Suite("Google Vertex: the phone's transcript and the voice agent")
struct VertexTranscriptTests {
  private var state = AppState(clientBuild: 7)

  init() throws {
    try frame(#"{"type":"hello","protocolVersion":3,"serverStartId":"s"}"#)
    try capabilities(["vertex-sessions"], server: "s")
  }

  private mutating func frame(_ json: String) throws {
    state.apply(.frame(try Frames.decode(json), source: .global, cursor: nil), now: Date(timeIntervalSince1970: 1_790_000_000))
  }

  private mutating func capabilities(_ names: [String], server: String) throws {
    let list = names.map { "\"\($0)\"" }.joined(separator: ",")
    let json = #"{"version":"1","protocolVersion":3,"serverStartId":"\#(server)","capabilities":[\#(list)]}"#
    state.apply(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(json.utf8))), now: Date())
  }

  private mutating func list(_ vertex: Bool?) throws {
    let extra = vertex.map { #","vertex":\#($0)"# } ?? ""
    try frame(#"{"type":"sessions-snapshot","sessions":[\#(Frames.summary("s1", state: "waiting-input", extra: extra))]}"#)
  }

  private static func message(_ seq: Int, _ text: String) -> String {
    #"{"seq":\#(seq),"role":"user","blocks":[{"type":"text","text":"\#(text)"}],"at":"2026-11-10T10:00:00.000Z"}"#
  }

  private static func boundary(_ seq: Int) -> String {
    #"{"seq":\#(seq),"role":"system","blocks":[{"type":"text","text":"New conversation.","ref":{"code":"transcript.repoint-resume"}}],"at":"2026-11-10T10:00:00.000Z"}"#
  }

  private mutating func transcript(_ messages: [String]) throws {
    try frame(
      #"{"type":"transcript-snapshot","sessionId":"s1","messages":[\#(messages.joined(separator: ","))],"pendingPermissions":[],"pendingQuestions":[]}"#
    )
  }

  private var seqs: [Int]? { state.voiceAgentTranscript(of: "s1")?.map(\.seq) }

  // Catches a start on the saved transcript of the Vertex conversation the pane has left.
  @Test("the list moves on to an ordinary conversation first: nothing of the old transcript goes until a full state")
  mutating func staleTranscript() throws {
    try list(true)
    try transcript([Self.message(1, "secret")])
    try list(nil)
    try list(false)
    #expect(state.voiceAgentAccess(of: "s1") == .open)
    #expect(seqs == nil && state.voiceAgentTranscriptAccess(of: "s1") == .unknown)
    try transcript([Self.message(1, "secret"), Self.boundary(2), Self.message(3, "ordinary")])
    #expect(seqs == [2, 3] && state.voiceAgentTranscriptAccess(of: "s1") == .open)
  }

  @Test("a conversation boundary that arrives live opens the transcript from it on")
  mutating func liveBoundary() throws {
    try list(true)
    try transcript([Self.message(1, "secret")])
    try frame(#"{"type":"message","sessionId":"s1","message":\#(Self.boundary(2))}"#)
    try list(false)
    #expect(seqs == [2])
  }

  @Test("an ordinary session keeps its transcript, and without the protection also the conversations before /clear")
  mutating func ordinary() throws {
    try list(false)
    try transcript([Self.message(1, "one")])
    #expect(seqs == [1])
    try transcript([Self.message(1, "one"), Self.boundary(2), Self.message(3, "two")])
    #expect(seqs == [2, 3])
    try capabilities([], server: "s")
    #expect(seqs == [1, 2, 3])
  }

  // Catches the capabilities of the process before the restart that turned the protection on.
  @Test("after a server restart nothing opens on the old process's capabilities")
  mutating func restartedServer() throws {
    try capabilities([], server: "s")
    try list(nil)
    #expect(state.voiceAgentAccess(of: "s1") == .open)
    try frame(#"{"type":"hello","protocolVersion":3,"serverStartId":"s2"}"#)
    #expect(state.voiceAgentAccess(of: "s1") == .unknown && state.voiceAgentAccess(of: "gone") == .unknown)
    try list(true)
    #expect(state.voiceAgentAccess(of: "s1") == .closed)
    try list(false)
    #expect(state.voiceAgentAccess(of: "s1") == .unknown)
    try capabilities([], server: "s")
    #expect(state.voiceAgentAccess(of: "s1") == .unknown, "a late answer of the old process")
    try capabilities(["vertex-sessions"], server: "s2")
    #expect(state.voiceAgentAccess(of: "s1") == .open)
  }
}
