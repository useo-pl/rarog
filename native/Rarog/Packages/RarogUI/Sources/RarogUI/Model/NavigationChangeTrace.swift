import Foundation

// The navigation's line in `client.log` for a list that shows again by itself: the right column emptied and the
// list's visibility written, each with the path that did it, the window's size classes and the app state at that
// moment. A route line without a named cause points at a writer that does not name itself. The root view sets the
// sink (`NavigationChangeTraceHost`) and writes on the foreground budget; nothing is written without it (tests).
// Short session ids only, no paths and no titles. Owner: app shell.

/// One change of the navigation worth a line.
public enum NavigationChange: Sendable, Equatable {
  /// The right column went from a route to none, so the list shows whatever its flag says.
  case routeEmptied(from: RarogNavigation.Detail, cause: RouteCause)
  /// The list's stored visibility changed (`RarogNavigation.listCollapsed`).
  case listCollapsed(Bool, cause: ListCause)
  /// The split view wrote a visibility with no route on screen, so it was not stored (`canToggleList`).
  case splitVisibilityIgnored(String)
  /// A split view's write with a route on screen that was not taken (`Navigation+SplitWrites.swift`): what it wrote
  /// and why.
  case splitWriteIgnored(String, SplitWriteIgnore)
  /// The window's size classes changed.
  case sizeClasses
  /// The drawer over the open screen opened or closed (`Navigation+ListPlacement.swift`).
  case drawer(Bool, cause: DrawerCause)
}

/// Why a split view's write with a route on screen was not taken.
public enum SplitWriteIgnore: Sendable, Equatable {
  /// A visibility write at a compact width: the split view collapsed.
  case compactWidth
  /// The app was not active: the background snapshot flips the size classes.
  case appNotActive
  /// The list is a drawer: the split view stands at the screen alone.
  case drawer
  /// A write of the collapsed split view to its list column: it never takes the route, whatever the placement.
  case routeStays
}

/// The path that wrote the right column: the trace names the one that emptied it, and the list's reveal scroll skips
/// the routes the list itself picked (`ListRevealScroll`).
public enum RouteCause: String, Sendable, Equatable {
  /// A row of the list picked by the human (an agent, a terminal, a header that enters its project).
  case listPick = "list pick"
  /// The Live Activity link or a tally with no session of its kind (`openList`).
  case link
  /// The list's selection written to none.
  case listDeselect = "list deselect"
  /// The session on screen was closed and no sibling took its place.
  case sessionClosed = "session closed"
  /// The project on screen was closed.
  case projectClosed = "project closed"
  /// A terminal ended and no session of its project took its place.
  case terminalExit = "terminal exit"
  /// "Back to the list" under an unknown session or a missing terminal.
  case unknownRoute = "unknown route"
  /// A writer that does not name itself.
  case unnamed
}

/// The path that wrote the list's visibility.
public enum ListCause: Sendable, Equatable {
  /// The header's list toggle, Cmd+B and the menu command (`toggleList`).
  case toggle
  /// The Live Activity link or a tally with no session of its kind (`openList`).
  case link
  /// A rightward swipe on the session beside the hidden column (`PanelSwipe`).
  case swipe
  /// The split view's own write (the edge gesture, a collapse or expansion), with the visibility it wrote.
  case splitVisibility(String)
  /// A writer that does not name itself.
  case unnamed
}

extension RarogNavigation {
  /// "Back to the list" under an unknown session or a missing terminal (`UnknownSessionView`).
  public func leaveUnknownRoute() {
    routeCause = .unknownRoute
    detail = nil
  }
}

extension DiagnosticsTrace {
  /// "navigation: route session …8b1746 → none (session closed); h=regular v=regular, app inactive".
  static func navigation(
    _ change: NavigationChange, horizontal: LayoutTrace.SizeClass, vertical: LayoutTrace.SizeClass, app: String
  ) -> String {
    let what: String =
      switch change {
      case let .routeEmptied(from, cause): "route \(routeName(from)) → none (\(cause.rawValue))"
      case let .listCollapsed(collapsed, cause): "list \(collapsed ? "hidden" : "shown") (\(listCauseName(cause)))"
      case let .splitVisibilityIgnored(visibility): "split visibility \(visibility) ignored, no route"
      case let .splitWriteIgnored(write, .compactWidth): "\(write) ignored at a compact width"
      case let .splitWriteIgnored(write, .appNotActive): "\(write) ignored, app not active"
      case let .splitWriteIgnored(write, .drawer): "\(write) ignored, the list is a drawer"
      case let .splitWriteIgnored(write, .routeStays): "\(write) ignored, the route stays"
      case .sizeClasses: "size classes changed"
      case let .drawer(open, cause): "drawer \(open ? "open" : "closed") (\(cause.rawValue))"
      }
    return "navigation: \(what); h=\(horizontal.rawValue) v=\(vertical.rawValue), app \(app)"
  }

  private static func routeName(_ detail: RarogNavigation.Detail) -> String {
    switch detail {
    case let .session(id): "session \(shortSessionId(id))"
    case .project: "project"
    case .terminal: "terminal"
    case .openingTerminal: "new terminal"
    case .inbox: "inbox"
    }
  }

  private static func listCauseName(_ cause: ListCause) -> String {
    switch cause {
    case .toggle: "toggle"
    case .link: "link"
    case .swipe: "swipe"
    case let .splitVisibility(visibility): "split visibility \(visibility)"
    case .unnamed: "unnamed"
    }
  }
}
