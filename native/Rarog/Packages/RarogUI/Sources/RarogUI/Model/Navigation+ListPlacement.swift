import Foundation

// Where the list stands (`ListPlacement`) and the drawer's state, and the two answers every reader takes from them:
// whether the list takes width beside the screen (``RarogNavigation/listBeside``) and whether it is on screen at all
// (``RarogNavigation/listOnScreen``). The drawer opens only from the owner's toggle (the header, Cmd+B, the menu) and
// a swipe from the left edge, and closes from the toggle, from a tap or a leftward swipe on the session beside it, and
// from a screen picked or opened; it never writes the column's stored visibility. Owner: app shell.

/// The path that opened or closed the drawer.
public enum DrawerCause: String, Sendable, Equatable {
  /// The header's list toggle, Cmd+B and the menu command (`toggleList`).
  case toggle
  /// A swipe from the left edge of the window over the session (`ListDrawer`).
  case edge
  /// A tap or a leftward swipe on the session beside the open drawer.
  case outside
  /// Another screen opened, or the open one went away.
  case route
  /// The window stopped giving the list a drawer (a rotation, a fold).
  case placement
  /// The right panel's drawer opened over the session.
  case panel
}

extension RarogNavigation {
  /// The root view's word on where the list stands for the window. Writes only on a change; leaving the drawer closes
  /// it, so the next drawer starts closed.
  public func noteListPlacement(_ placement: ListPlacement) {
    guard listPlacement != placement else { return }
    if placement != .drawer, drawerOpen { setDrawerOpen(false, cause: .placement) }
    listPlacement = placement
  }

  /// Opens or closes the drawer; only over an open screen and only while the list is a drawer.
  public func setDrawerOpen(_ open: Bool, cause: DrawerCause) {
    let open = open && listPlacement == .drawer && detail != nil
    guard open != drawerOpen else { return }
    drawerOpen = open
    // One drawer at a time: the list's drawer takes the right panel's down.
    if open { closeInspectorSheet() }
    // A terminal's rename field in the closing drawer ends as Esc ends it; an agent's ends in `SessionListView`.
    if !open { terminalMenu?.endRename() }
    changeTrace?(.drawer(open, cause: cause))
  }

  /// A tap or a leftward swipe on the session beside the open drawer.
  public func closeDrawerFromOutside() {
    setDrawerOpen(false, cause: .outside)
  }

  /// The list's column stands beside the open screen and takes its width from it: the panel's room and the screen's
  /// banners read this. The drawer covers the screen without narrowing it.
  public var listBeside: Bool {
    listPlacement == .column && detail != nil && !listHidden
  }

  /// The list is on screen: alone (no screen open, or the stack's top), beside the screen, or as the open drawer.
  /// Keys that act on the list, the terminal list poll and the voice agent's circle read this.
  public var listOnScreen: Bool {
    switch listPlacement {
    case .stack: detail == nil
    case .column, .drawer: !listHidden
    }
  }

  /// The list looks like the column beside a screen (the box, the open session's row highlighted) rather than the
  /// stack's list (the phone's ground, the last visited row highlighted): in a column, and as a drawer over a screen.
  /// A drawer with no screen fills the window as the stack does.
  public var listLooksBeside: Bool {
    switch listPlacement {
    case .stack: false
    case .column: true
    case .drawer: detail != nil
    }
  }
}
