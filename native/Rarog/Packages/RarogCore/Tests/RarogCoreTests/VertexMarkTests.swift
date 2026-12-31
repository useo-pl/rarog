import Foundation
import RarogContract
@testable import RarogCore
import Testing

/// Which Google Vertex mark a session carries, and what it closes: the message field of a conversation whose process
/// is not on Vertex, never an answer to a decision, Stop or a change of effort.
@Suite("Google Vertex mark")
struct VertexMarkTests {
  private static func session(vertex: Bool?, process: Bool?, state: String = "waiting-input") throws -> SessionSummary {
    let fields = [vertex.map { #","vertex":\#($0)"# }, process.map { #","vertexProcess":\#($0)"# }]
      .compactMap { $0 }.joined()
    let json = #"""
      {"id":"s1","cwd":"/tmp/atlas","title":"atlas","state":"\#(state)","stateSince":"2026-10-03T07:00:00.000Z",
       "createdAt":"2026-10-03T07:00:00.000Z","lastActivityAt":"2026-10-03T07:00:00.000Z"\#(fields)}
      """#
    return try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
  }

  private static func state(_ session: SessionSummary) -> AppState {
    var state = AppState(clientBuild: 1)
    state.sessions["s1"] = session
    state.sessionsLoaded = true
    state.global = .online
    return state
  }

  @Test(
    "the mark by the two facts of the session; a missing fact is never a warning",
    arguments: [
      (true, true, .vertex), (true, false, .notRunning), (true, nil, .vertex),
      (false, true, nil), (false, false, nil), (false, nil, nil),
      (nil, true, nil), (nil, false, nil), (nil, nil, nil),
    ] as [(Bool?, Bool?, VertexMark?)])
  func mark(vertex: Bool?, process: Bool?, expected: VertexMark?) throws {
    #expect(try Self.session(vertex: vertex, process: process).vertexMark == expected)
  }

  @Test("only a conversation whose process left Vertex takes no message")
  func sendBlock() throws {
    for state in ["waiting-input", "running", "starting"] {
      let stopped = Self.state(try Self.session(vertex: true, process: false, state: state))
      #expect(stopped.sendBlock(for: "s1") == .vertexNotRunning, "\(state)")
    }
    for (vertex, process) in [(true, true), (true, nil), (false, false), (nil, nil)] as [(Bool?, Bool?)] {
      let open = Self.state(try Self.session(vertex: vertex, process: process))
      #expect(open.sendBlock(for: "s1") == nil, "\(String(describing: vertex)), \(String(describing: process))")
    }
  }

  @Test("a decision and a state card keep their own reason, and Stop works in a turn")
  func otherActionsStay() throws {
    for state in ["waiting-permission", "waiting-question"] {
      let decision = Self.state(try Self.session(vertex: true, process: false, state: state))
      #expect(decision.sendBlock(for: "s1") == .decisionPending, "\(state)")
    }
    let resumable = Self.state(try Self.session(vertex: true, process: false, state: "resumable"))
    #expect(resumable.sendBlock(for: "s1") == .stateCard(.resumable))
    let running = Self.state(try Self.session(vertex: true, process: false, state: "running"))
    #expect(running.interruptAvailability(for: "s1") == .enabled)
  }

  @Test("a Vertex conversation keeps its model, while the sheet stays open for effort")
  func modelLocked() throws {
    for (vertex, locked) in [(true, true), (false, false), (nil, false)] as [(Bool?, Bool)] {
      for process in [true, false, nil] as [Bool?] {
        let session = try Self.session(vertex: vertex, process: process)
        #expect(session.vertexKeepsModel == locked, "\(String(describing: vertex)), \(String(describing: process))")
        #expect(Self.state(session).modelChangeBlock(for: "s1") == nil)
      }
    }
  }
}
