import Foundation
import RarogContract
import RarogTransport

// The closed threads of a coordinator's project: the read of `GET /api/sessions/<id>/closed-threads` and the triggers
// the store sees itself while the coordinator's inspector stands: the global stream coming back online, a change of
// the coordinator's threads (a thread's merge state, a thread gone from the list or a new one), and the role or the
// capability appearing. The return to the foreground and logout are wired in the store's life cycle
// (`setScenePhase`, `retire`). Owner: coordination.

extension RarogStore {
  /// The closed threads of coordinator `sessionId`'s project. `nil` = the server lacks `closed-threads` or the session
  /// is no coordinator (``AppState/closedThreadsAvailable(_:)``), nothing went out. A read, so no gates. A result or
  /// failure from an ended login is `.loggedOut`, and a late 401 does not log out a newer login.
  public func readClosedThreads(_ sessionId: String) async -> DiffFetchOutcome<ClosedThreadsResponse>? {
    guard state.closedThreadsAvailable(sessionId) else { return nil }
    let login = currentLogin
    let result: Result<ClosedThreadsResponse, TransportError>
    do {
      result = .success(try await transport.closedThreads(sessionId: sessionId))
    } catch {
      result = .failure(error)
    }
    guard isCurrentLogin(login), state.auth == .loggedIn else { return .loggedOut }
    switch result {
    case let .success(answer): return .loaded(answer)
    case let .failure(error): return diffOutcome(error, login: login)
    }
  }

  /// What the archive compares before and after an event.
  struct ClosedThreadsProbe: Equatable {
    struct Thread: Equatable {
      let id: String
      let merge: ThreadMergeState?
    }

    let sessionId: String
    let online: Bool
    let available: Bool
    let coordination: SessionCoordination?
    let threads: [Thread]
  }

  /// `nil` while no panel shows a coordinator's threads: then events cost nothing.
  func closedThreadsProbe() -> ClosedThreadsProbe? {
    guard closedThreads.panelOpen, let sessionId = closedThreads.openSessionId else { return nil }
    return ClosedThreadsProbe(
      sessionId: sessionId, online: state.global == .online, available: state.closedThreadsAvailable(sessionId),
      coordination: state.sessions[sessionId]?.coordination,
      threads: state.openThreads(ofCoordinator: sessionId).map { .init(id: $0.id, merge: $0.threadMerge) })
  }

  /// One trigger for any of: the global stream back online, the route becoming available (the capability or the
  /// role arrived after the panel opened), the coordinator's thread count or its threads' merge states changed.
  func noteClosedThreadsEvent(before: ClosedThreadsProbe?) {
    guard let before, let after = closedThreadsProbe(), after.sessionId == before.sessionId, after != before else {
      return
    }
    let backOnline = !before.online && after.online
    let appeared = !before.available && after.available
    let threadsChanged = after.coordination != before.coordination || after.threads != before.threads
    if backOnline || appeared || threadsChanged { closedThreads.requestRefresh() }
  }
}
