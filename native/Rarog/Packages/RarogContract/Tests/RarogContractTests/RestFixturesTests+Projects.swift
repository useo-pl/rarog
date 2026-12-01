// `POST /api/projects/close`: the answer decodes with its counts and the items that outlived the close, and a negative
// count, a missing field, an empty id or an unknown reason rejects it, as the TypeScript schema does
// (`projectCloseResponseSchema`). The server produces no golden answer before the route exists, so the shapes stand
// here as JSON.
// Owner: open projects (contract).
import Foundation
import RarogContract
import Testing

extension RestFixturesTests {
  @Test("project close: a full close and a partial one with the item that outlived it")
  func projectCloseDecodes() throws {
    let full = #"{"closed":{"sessions":3,"terminals":2},"left":[]}"#
    let answer = try JSONDecoder().decode(ProjectCloseResponse.self, from: Data(full.utf8))
    #expect(answer.closed.sessions == 3 && answer.closed.terminals == 2 && answer.left.isEmpty)
    let partial = #"{"closed":{"sessions":1,"terminals":0},"left":[{"id":"herdr-w2-p3","reason":"failed"}]}"#
    let rest = try JSONDecoder().decode(ProjectCloseResponse.self, from: Data(partial.utf8))
    #expect(rest.left.map(\.id) == ["herdr-w2-p3"])
    #expect(rest.left.map(\.reason) == [.failed])
  }

  @Test(
    "project close: a negative count, a missing field, an empty id or an unknown reason rejects the answer",
    arguments: [
      #"{"closed":{"sessions":-1,"terminals":0},"left":[]}"#,
      #"{"closed":{"sessions":0},"left":[]}"#,
      #"{"closed":{"sessions":0,"terminals":0}}"#,
      #"{"closed":{"sessions":0,"terminals":0},"left":[{"id":"","reason":"failed"}]}"#,
      #"{"closed":{"sessions":0,"terminals":0},"left":[{"id":"t1","reason":"lost"}]}"#,
    ])
  func projectCloseRejects(_ json: String) {
    #expect(throws: (any Error).self, "\(json)") {
      _ = try JSONDecoder().decode(ProjectCloseResponse.self, from: Data(json.utf8))
    }
  }
}
