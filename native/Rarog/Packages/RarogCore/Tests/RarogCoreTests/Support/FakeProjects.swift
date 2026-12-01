import Foundation
import RarogContract
import RarogCore
import RarogTransport
import Synchronization

/// The project close route in the base fake: every key recorded, the answers in order as JSON decoded by the
/// contract's decoder, and a hold that keeps a close in flight. Owner: open projects.
final class FakeProjectsBackend: @unchecked Sendable {
  struct State {
    var closes: [String] = []
    /// Answers in order, the first taken by each close: the 200 body as JSON, or an error. Empty = a full close of
    /// nothing.
    var replies: [Result<String, TransportError>] = []
    /// Holds a close after it is recorded, before its answer.
    var onClose: (@Sendable () async -> Void)?
  }

  let lock = Mutex(State())

  func set(_ change: (inout State) -> Void) { lock.withLock { change(&$0) } }

  func read<T>(_ value: (State) -> T) -> T { lock.withLock { value($0) } }

  var closes: [String] { read(\.closes) }

  /// The next answer: 200 with this body.
  func reply(_ json: String) { set { $0.replies.append(.success(json)) } }

  /// The next answer: this error.
  func fail(_ error: TransportError) { set { $0.replies.append(.failure(error)) } }

  fileprivate func close(_ key: String) async throws(TransportError) -> ProjectCloseResponse {
    let (reply, hook) = lock.withLock { state in
      state.closes.append(key)
      let empty = #"{"closed":{"sessions":0,"terminals":0},"left":[]}"#
      return (state.replies.isEmpty ? .success(empty) : state.replies.removeFirst(), state.onClose)
    }
    await hook?()
    switch reply {
    case let .failure(error): throw error
    case let .success(json):
      do {
        return try JSONDecoder().decode(ProjectCloseResponse.self, from: Data(json.utf8))
      } catch {
        throw .invalidResponse("fake project close: \(error)")
      }
    }
  }
}

extension FakeTransport {
  func closeProject(key: String) async throws(TransportError) -> ProjectCloseResponse {
    try await check("POST", "/api/projects/close")
    return try await projects.close(key)
  }
}
