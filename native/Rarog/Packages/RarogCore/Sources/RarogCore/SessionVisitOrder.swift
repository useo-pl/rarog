import Foundation
import RarogContract

// The visit order of the sessions and the terminals, shared by every device of one server: the one whose visit is on
// its way to the server, then the server's `visitedAt`, newest first. The session search reads it for its empty query
// (`RarogNavigation.searchEntries`); a server without the capability `session-visits` has no such order and the
// search uses this device's history. The action that sends a visit: `RarogStore+Visits`. Owner: shortcuts.

/// A visit sent and not answered yet. Its `id` tells one attempt from the next, also across a logout, so a late
/// answer of an earlier attempt never clears a later one.
public struct SessionVisitAttempt: Sendable, Equatable {
  public let target: ProjectTabRef
  let id: UUID

  /// A new attempt for `target`, unlike every attempt before it.
  public init(_ target: ProjectTabRef) {
    self.target = target
    id = UUID()
  }
}

/// The events of a visit (`CoreEvent.visits`).
public enum SessionVisitEvent: Sendable, Equatable {
  /// The visit went out: it stands first in the order until its answer.
  case started(SessionVisitAttempt)
  /// The answer of an attempt came, whatever it was; it matters only while that attempt is still the one in flight.
  case settled(SessionVisitAttempt)
}

public enum SessionVisitOrder {
  /// The sessions and terminals newest visit first: `inFlight`, then those with a readable `visitedAt`, the later time
  /// first; on equal times a session before a terminal, then the smaller id. One without a time is not in the order.
  /// The times are compared as instants, not as text: the server writes milliseconds, and `…:00.500Z` sorts before
  /// `…:00Z` as text.
  public static func order(inFlight: ProjectTabRef?, visitedAt: [ProjectTabRef: String]) -> [ProjectTabRef] {
    var times: [(tab: ProjectTabRef, at: Date)] = []
    for (tab, text) in visitedAt where tab != inFlight {
      if let at = ISOTime.parse(text) { times.append((tab, at)) }
    }
    times.sort { a, b in a.at != b.at ? a.at > b.at : tieKey(a.tab) < tieKey(b.tab) }
    let visited: [ProjectTabRef] = times.map(\.tab)
    guard let inFlight else { return visited }
    return [inFlight] + visited
  }

  private static func tieKey(_ tab: ProjectTabRef) -> (Int, String) {
    switch tab {
    case let .session(id): (0, id)
    case let .terminal(id): (1, id)
    }
  }
}

extension AppState {
  /// The visit order the server keeps (``SessionVisitOrder/order(inFlight:visitedAt:)``), or `nil` while the server
  /// keeps none: no capability `session-visits`, or the version probe has not answered yet. The times come from the
  /// list of the global stream (``globalList``): a session's stream carries `session-changed` in its own order and
  /// would put an older summary over a newer one in ``sessions``. Until the global stream brings its first frame, the
  /// list restored from the cache gives them. A terminal's time comes with the terminal list (``terminals``), which
  /// the app polls, so a visit made on another device shows with the next read.
  public var serverVisitOrder: [ProjectTabRef]? {
    guard capabilities?.sessionVisits == true else { return nil }
    let list = globalList.isEmpty ? sessions : globalList
    var times: [ProjectTabRef: String] = [:]
    for (id, session) in list { times[.session(id)] = session.visitedAt }
    for terminal in terminals.entries { times[.terminal(terminal.id)] = terminal.visitedAt }
    return SessionVisitOrder.order(inFlight: visitInFlight?.target, visitedAt: times)
  }

  /// Changed only here; login, logout and a server switch drop the attempt with the rest of the connection's picture
  /// (`resetView`), so a late answer finds nothing to clear.
  mutating func applyVisits(_ event: SessionVisitEvent) {
    switch event {
    case let .started(attempt):
      visitInFlight = attempt
    case let .settled(attempt):
      if visitInFlight == attempt { visitInFlight = nil }
    }
  }
}
