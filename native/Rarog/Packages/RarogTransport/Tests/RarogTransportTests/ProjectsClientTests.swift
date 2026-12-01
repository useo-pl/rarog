import Foundation
import RarogContract
import RarogContractFixtures
import RarogTransport
import Testing

// The project close route on the `URLProtocol` stub: path, the golden body, a full and a partial answer, a refusal.
// The server has no golden answer for the route here, so the answers stand as JSON. Owner: open projects.

@Suite("REST client: project close")
struct ProjectsClientTests {
  private static func json(_ data: Data?) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: data ?? Data()) as? NSDictionary)
  }

  @Test("POST /api/projects/close: the golden body; a full close and a partial one decode")
  func closeProject() async throws {
    let full = #"{"closed":{"sessions":3,"terminals":2},"left":[]}"#
    let partial = #"{"closed":{"sessions":1,"terminals":0},"left":[{"id":"herdr-w2-p3","reason":"failed"}]}"#
    let harness = MockHarness { request in
      let body = (try? Self.json(request.body))?["key"] as? String
      return .json(200, body == "/Users/demo/Projects/atlas" ? full : partial)
    }
    let closed = try await harness.client.closeProject(key: "/Users/demo/Projects/atlas")
    #expect(closed.closed.sessions == 3 && closed.closed.terminals == 2 && closed.left.isEmpty)
    let rest = try await harness.client.closeProject(key: "/Users/demo/Projects/birch")
    #expect(rest.left.map(\.id) == ["herdr-w2-p3"])

    let request = try #require(harness.requests.first)
    #expect(request.method == "POST" && request.path == "/api/projects/close")
    let golden = try Data(contentsOf: GoldenFrames.repoRoot().appending(path: "shared/fixtures/requests/projects.close.json"))
    #expect(try Self.json(request.body) == (try Self.json(golden)))
  }

  @Test("a refusal before any change comes as http with the server's sentence")
  func refusal() async throws {
    let harness = MockHarness { _ in
      .json(409, #"{"error":"project-closing","message":"This project is already closing."}"#)
    }
    do {
      _ = try await harness.client.closeProject(key: "/Users/demo/Projects/atlas")
      Issue.record("a refusal throws")
    } catch {
      guard case let .http(failure) = error else { Issue.record("wrong error: \(error)"); return }
      #expect(failure.status == 409 && failure.code == "project-closing")
    }
  }
}
