import Foundation
import RarogContract
import RarogTransport
import Testing

// The branch diff routes of a coordinator's thread on the `URLProtocol` fake. Headers, the gate and refusals shared
// by every route stand in `RarogClientTests`. Owner: coordination (native app).

@Suite("REST client: the branch diff of a thread")
struct CoordinationClientTests {
  @Test("GET …/branch-diff/files and …/branch-diff/file: reads without Origin, the golden list and a patch")
  func branchDiff() async throws {
    let list = try goldenRest("branch-diff.files.json")
    let harness = MockHarness { request in
      request.path.hasSuffix("/branch-diff/files")
        ? .json(200, list)
        : .json(200, #"{"path":"src/notes.ts","patch":"diff --git a/src/notes.ts b/src/notes.ts\n","truncated":false}"#)
    }
    let files = try await harness.client.branchDiffFiles(sessionId: "w0:d4")
    #expect(files.files.map(\.path) == ["src/notes.ts", "src/notes.test.ts", "src/notes-legacy.ts"])
    #expect(files.commits.map(\.hash) == ["4b8e1d6", "9c2f7a1"], "newest first")
    #expect(files.base.branch == "main" && files.head == "4b8e1d6a3f9c2e7b5a0d8f1c6e3b9a2d7f4c0e5b")
    let patch = try await harness.client.branchDiffFile(sessionId: "w0:d4", path: "src/a+b.ts")
    #expect(patch.path == "src/notes.ts" && !patch.truncated)
    #expect(harness.requests.map { "\($0.method) \($0.path)" } == [
      "GET /api/sessions/w0%3Ad4/branch-diff/files",
      "GET /api/sessions/w0%3Ad4/branch-diff/file?path=src%2Fa%2Bb.ts",
    ])
    #expect(harness.requests.allSatisfy { $0.header("Origin") == nil })
  }

  @Test("a refusal keeps its status and code: 404 on a server without the route, `diff-file-not-found` off the list")
  func refusals() async throws {
    let harness = MockHarness { request in
      request.path.hasSuffix("/branch-diff/files")
        ? .json(404, #"{"error":"not-found","message":"Not found."}"#)
        : .json(404, #"{"error":"diff-file-not-found","message":"This file is not on the change list."}"#)
    }
    func failure<T>(_ call: () async throws -> T) async -> APIFailure? {
      do {
        _ = try await call()
        return nil
      } catch {
        guard case let .http(failure)? = error as? TransportError else { return nil }
        return failure
      }
    }
    let old = await failure { try await harness.client.branchDiffFiles(sessionId: "s1") }
    #expect(old?.status == 404 && old?.code == "not-found")
    let outside = await failure { try await harness.client.branchDiffFile(sessionId: "s1", path: "x.ts") }
    #expect(outside?.status == 404 && outside?.code == "diff-file-not-found")
  }

  @Test("GET …/closed-threads: a read without Origin on the session's encoded id, the golden answer decoded")
  func closedThreads() async throws {
    let golden = try goldenRest("closed-threads.json")
    let harness = MockHarness { _ in .json(200, golden) }
    let answer = try await harness.client.closedThreads(sessionId: "w0:d4")
    #expect(answer.threads.map(\.name) == ["Atlas mockups", "Demo spike", "Old cleanup"])
    #expect(harness.requests.map { "\($0.method) \($0.path)" } == ["GET /api/sessions/w0%3Ad4/closed-threads"])
    #expect(harness.requests.allSatisfy { $0.header("Origin") == nil })
  }

  @Test("an answer without a full `head` SHA is outside the contract")
  func badHead() async throws {
    let harness = MockHarness { _ in
      .json(200, #"{"files":[],"truncated":false,"commits":[],"base":{"branch":"main"},"head":"4b8e1d6"}"#)
    }
    let error = await #expect(throws: TransportError.self) { try await harness.client.branchDiffFiles(sessionId: "s1") }
    guard case .invalidResponse? = error else {
      Issue.record("expected an answer outside the contract, got \(String(describing: error))")
      return
    }
  }
}
