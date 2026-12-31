import Foundation
import RarogContract
@testable import RarogCore
import Testing

// The Inbox rules about the voice agent, and the rule they stand on: what the voice agent may get of a session on a
// server with the Google Vertex protection and on one without it (`AppState.voiceAgentAccess(_:)`). Owner: Inbox.

/// What the server says of a session (`SessionSummary.vertex`).
enum VertexFact: String, CaseIterable, Sendable {
  case vertex = "from Vertex"
  case notVertex = "not from Vertex"
  case unknown = "not known"

  /// Wire fields after the summary's own.
  var extra: String {
    switch self {
    case .vertex: #","vertex":true"#
    case .notVertex: #","vertex":false"#
    case .unknown: ""
    }
  }
}

@Suite("Inbox rules: the voice agent and Google Vertex")
struct InboxRulesTests {
  private let now = Date(timeIntervalSince1970: 1_790_000_000)

  /// One result card "A"; `protected`: the server has the capability `vertex-sessions`, `nil`: it has not said yet.
  private func inbox(_ fact: VertexFact, protected: Bool?, kind: String = "result") throws -> AppState {
    var state = AppState(clientBuild: 7)
    let waiting = kind == "decision" ? "waiting-permission" : "waiting-input"
    state.apply(
      .frame(try Frames.snapshot([Frames.summary("A", state: waiting, extra: fact.extra)]), source: .global, cursor: nil),
      now: now)
    let head = InboxWire.head("A", kind: kind, state: waiting, at: "2026-10-03T09:00:00.000Z")
    state.apply(.frame(try InboxWire.heads([head]), source: .global, cursor: nil), now: now)
    if let protected {
      state.capabilities = Capabilities(
        try InboxWire.version(capabilities: protected ? ["inbox", "vertex-sessions"] : ["inbox"]))
    }
    return state
  }

  @Test("with the protection a card offers the voice agent only on the proof that it is not from Vertex",
    arguments: VertexFact.allCases, ["result", "decision"])
  func buttonWithProtection(fact: VertexFact, kind: String) throws {
    let state = try inbox(fact, protected: true, kind: kind)
    let item = try #require(state.inboxItems.first)
    #expect(state.inboxTakesVoice(item) == (fact == .notVertex))
  }

  @Test("without the protection the card offers the voice agent as before", arguments: VertexFact.allCases)
  func buttonWithoutProtection(fact: VertexFact) throws {
    let state = try inbox(fact, protected: false)
    #expect(state.inboxTakesVoice(try #require(state.inboxItems.first)))
  }

  @Test("the card itself stands and takes a reply whatever is known of Vertex; a running conversation keeps its card",
    arguments: VertexFact.allCases)
  func cardStays(fact: VertexFact) throws {
    let state = try inbox(fact, protected: true)
    let item = try #require(state.inboxItems.first)
    #expect(state.inboxTakesReply(item))
    #expect(state.inboxVoiceTarget("A") != nil)
  }

  @Test("access: only `vertex: false` opens a session on a protected server; every session is open on another one")
  func access() throws {
    #expect(try inbox(.notVertex, protected: true).voiceAgentAccess(of: "A") == .open)
    #expect(try inbox(.unknown, protected: true).voiceAgentAccess(of: "A") == .unknown)
    #expect(try inbox(.vertex, protected: true).voiceAgentAccess(of: "A") == .closed)
    #expect(try inbox(.notVertex, protected: true).voiceAgentAccess(of: "gone") == .unknown)
    for fact in VertexFact.allCases {
      #expect(try inbox(fact, protected: false).voiceAgentAccess(of: "A") == .open)
      #expect(try inbox(fact, protected: nil).voiceAgentAccess(of: "A") == .unknown, "the server has not said yet")
    }
  }

  @Test("a list from the cache proves nothing about now: `vertex: false` of the last visit does not open a session")
  func cachedList() throws {
    var state = try inbox(.notVertex, protected: true)
    state.listCache.staleSince = now
    #expect(state.voiceAgentAccess(of: "A") == .unknown)
    var closed = try inbox(.vertex, protected: true)
    closed.listCache.staleSince = now
    #expect(closed.voiceAgentAccess(of: "A") == .closed)
    var open = try inbox(.unknown, protected: false)
    open.listCache.staleSince = now
    #expect(open.voiceAgentAccess(of: "A") == .open)
  }
}
