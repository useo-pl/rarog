import Foundation
import RarogContract
import RarogCore
import RarogTransport
import Synchronization

/// The key route of the live dialog card in the base fake: every key recorded, the answers in order as JSON decoded
/// by the contract's strict decoder (an answer the app cannot read is `.invalidResponse`, as in `RarogClient`), and a
/// hold that keeps a key in flight. Owner: dialog cards.
final class FakeDialogLiveBackend: @unchecked Sendable {
  struct Call: Sendable, Equatable {
    let sessionId: String
    let body: DialogKeyBody
  }

  struct State {
    var calls: [Call] = []
    /// Answers in order, the first taken by each key: the 200 body as JSON, or an error. Empty = 200 `{"live":null}`.
    var replies: [Result<String, TransportError>] = []
    /// Holds a key after it is recorded, before its answer.
    var onKey: (@Sendable () async -> Void)?
  }

  let lock = Mutex(State())

  func set(_ change: (inout State) -> Void) { lock.withLock { change(&$0) } }

  func read<T>(_ value: (State) -> T) -> T { lock.withLock { value($0) } }

  var calls: [Call] { read(\.calls) }

  /// The next answer: 200 with this body.
  func reply(_ json: String) { set { $0.replies.append(.success(json)) } }

  /// The next answer: this error.
  func fail(_ error: TransportError) { set { $0.replies.append(.failure(error)) } }

  fileprivate func press(_ call: Call) async throws(TransportError) -> DialogKeyResponse {
    let (reply, hook) = lock.withLock { state in
      state.calls.append(call)
      return (state.replies.isEmpty ? .success(#"{"live":null}"#) : state.replies.removeFirst(), state.onKey)
    }
    await hook?()
    switch reply {
    case let .failure(error): throw error
    case let .success(json):
      do {
        return try JSONDecoder().decode(DialogKeyResponse.self, from: Data(json.utf8))
      } catch {
        throw .invalidResponse("fake dialog key: \(error)")
      }
    }
  }
}

extension FakeTransport {
  func pressDialogKey(sessionId: String, _ body: DialogKeyBody) async throws(TransportError) -> DialogKeyResponse {
    try await check("POST", "/api/sessions/\(sessionId)/dialog-key")
    return try await dialogLive.press(FakeDialogLiveBackend.Call(sessionId: sessionId, body: body))
  }
}
