import Foundation
import RarogContract
import RarogCore
import RarogTransport
import Synchronization

/// The branch diff routes of the base fake: every call recorded, the answers the test sets.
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
}
