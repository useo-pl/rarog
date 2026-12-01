import Foundation
import RarogContract
import RarogCore
import RarogTransport
import Synchronization

/// The branch diff and closed threads routes of the base fake: every call recorded, the answers the test sets.
/// Owner: coordination (native app).
final class FakeCoordinationBackend: @unchecked Sendable {
  struct FileCall: Sendable, Equatable {
    let sessionId: String
    let path: String
  }

  struct State {
    /// Session ids of the list calls, in order.
    var listCalls: [String] = []
    var fileCalls: [FileCall] = []
    /// `nil` = the list answers `.invalidResponse`.
    var listResult: Result<BranchDiffFileList, TransportError>?
    /// `nil` = the patch answers `.invalidResponse`.
    var fileResult: Result<DiffFilePatch, TransportError>?
    /// Session ids of the closed threads calls, in order.
    var closedCalls: [String] = []
    /// The closed threads answers in order, one per call; the last one repeats. Empty = `.invalidResponse`.
    var closedResults: [Result<ClosedThreadsResponse, TransportError>] = []
    /// While set, a closed threads call waits for it to open before it answers.
    var closedValve: Valve?
  }

  let lock = Mutex(State())

  func set(_ change: (inout State) -> Void) { lock.withLock { change(&$0) } }

  func read<T>(_ value: (State) -> T) -> T { lock.withLock { value($0) } }
}

extension FakeTransport {
  func branchDiffFiles(sessionId: String) async throws(TransportError) -> BranchDiffFileList {
    let result = coordination.lock.withLock { state in
      state.listCalls.append(sessionId)
      return state.listResult
    }
    guard let result else { throw .invalidResponse("no branch diff list in this test") }
    return try result.get()
  }

  func branchDiffFile(sessionId: String, path: String) async throws(TransportError) -> DiffFilePatch {
    let result = coordination.lock.withLock { state in
      state.fileCalls.append(FakeCoordinationBackend.FileCall(sessionId: sessionId, path: path))
      return state.fileResult
    }
    guard let result else { throw .invalidResponse("no branch diff patch in this test") }
    return try result.get()
  }

  func closedThreads(sessionId: String) async throws(TransportError) -> ClosedThreadsResponse {
    let (result, valve) = coordination.lock.withLock { state in
      state.closedCalls.append(sessionId)
      let result = state.closedResults.count > 1 ? state.closedResults.removeFirst() : state.closedResults.first
      return (result, state.closedValve)
    }
    await valve?.wait()
    guard let result else { throw .invalidResponse("no closed threads in this test") }
    return try result.get()
  }
}
