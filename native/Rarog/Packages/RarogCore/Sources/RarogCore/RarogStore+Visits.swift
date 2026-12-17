import Foundation
import RarogContract
import RarogTransport

// A person opened a session or a terminal: the visit goes to the server, which stamps its time for every device
// (`SessionSummary.visitedAt`, `TerminalListEntry.visitedAt`). The order the session search reads: `SessionVisitOrder.swift`. Owner: shortcuts.

extension RarogStore {
  /// One `POST …/visit` for one opening of a session; the caller decides what counts as an opening
  /// (`RarogNavigation.takeServerVisit`). No queue and no retry: a visit retried later would get a newer time than a
  /// visit made meanwhile on another device, so an opening without a connection is lost. While the request is on its
  /// way the session stands first in the order (``AppState/serverVisitOrder``); every answer of this attempt ends that,
  /// a later attempt replaces it. A 401 logs out within the login the visit went out in; other errors are silent.
  ///
  /// It goes also before the version probe has answered, so the first opening after a cold start is not lost; it
  /// stays home only when the server is known to keep no visits. An older server answers 404, which is silent.
  public func reportSessionVisit(_ sessionId: String) {
    guard state.auth == .loggedIn, state.capabilities?.sessionVisits != false else { return }
    let attempt = SessionVisitAttempt(.session(sessionId))
    dispatch(.visits(.started(attempt)))
    let login = currentLogin
    Task {
      // The login may change before this task first runs; `tracked` would then take the next server's transport.
      guard isCurrentLogin(login), state.auth == .loggedIn else { return }
      // `nil`: the login changed meanwhile, and the change already dropped the attempt.
      guard let result = await tracked({ try await $0.visitSession(sessionId: sessionId) }) else { return }
      dispatch(.visits(.settled(attempt)))
      if case .failure(.unauthorized) = result { handleUnauthorized(since: login) }
    }
  }

  /// One `POST …/visit` for one opening of a terminal (`RarogNavigation.takeTerminalVisit`), under the rules of
  /// ``reportSessionVisit(_:)``. The answer carries the time, because no stream brings it: the entry takes it at once,
  /// and list reads sent before it lose their worth (one of them would bring the old time back for a poll). The attempt
  /// ends after the fresh list, since a terminal just created has no entry to take the time before it.
  public func reportTerminalVisit(_ terminalId: String) {
    guard state.auth == .loggedIn, state.capabilities?.terminalVisits != false else { return }
    let attempt = SessionVisitAttempt(.terminal(terminalId))
    dispatch(.visits(.started(attempt)))
    let login = currentLogin
    Task {
      guard isCurrentLogin(login), state.auth == .loggedIn else { return }
      guard let result = await tracked({ try await $0.visitTerminal(id: terminalId) }) else { return }
      if case let .success(visit) = result {
        dispatch(.terminals(.visited(id: terminalId, at: visit.visitedAt)))
        invalidateTerminalList()
        await fetchTerminals()
      }
      dispatch(.visits(.settled(attempt)))
      if case .failure(.unauthorized) = result { handleUnauthorized(since: login) }
    }
  }
}
