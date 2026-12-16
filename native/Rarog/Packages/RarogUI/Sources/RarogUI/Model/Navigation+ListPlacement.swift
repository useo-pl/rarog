import Foundation
import RarogCore

// Where the list stands (`ListPlacement`) and the drawer's state, and the two answers every reader takes from them:
// whether the list takes width beside the screen (``RarogNavigation/listBeside``) and whether it is on screen at all
// (``RarogNavigation/listOnScreen``). The drawer opens only from the owner's toggle (the header, Cmd+B, the menu) and
// a rightward swipe on the screen, and closes from the toggle, from a tap or a leftward drag on the session beside
// it or on the drawer outside its rows, and from a screen picked or opened; it never writes the column's stored
// visibility. Owner: app shell.

/// The path that opened or closed the drawer.
public enum DrawerCause: String, Sendable, Equatable {
  /// The header's list toggle, Cmd+B and the menu command (`toggleList`).
  case toggle
  /// A rightward swipe on the session (`PanelSwipe`), the drawer following the finger (`ListDrawer`).
  case swipe
  /// A tap or a leftward drag on the session beside the open drawer, or on the drawer outside its rows.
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

  /// A tap or a leftward drag on the session beside the open drawer, or on the drawer outside its rows.
  public func closeDrawerFromOutside() {
    setDrawerOpen(false, cause: .outside)
  }

  /// The list's open drawer stands over the screen on the route.
  public var listDrawerCoversScreen: Bool {
    drawerOpen && detail != nil
  }

  /// A drawer stands over the screen on the route: the list's, or the right panel's (open only on a phone, where the
  /// panel is always a drawer, at any width and in both orientations). The open drawer holds the keyboard
  /// (`InspectorDrawerKeyResponder`), so every responder of the covered screen reads this: its message field, the
  /// session screen and its terminal take no keyboard focus from code until the drawer closes, and Return, a digit and
  /// Esc that reach the screen anyway neither send, answer, deny a card nor interrupt the turn. Read it when the key
  /// comes, not from a value handed down by a render: one render late, it would let the screen take the keys back
  /// from the drawer that just opened. One drawer opened over the other keeps this `true` throughout: the panel's
  /// opening sets the panel before it closes the list, and the list's sets the list before it closes the panel.
  public func drawerCoversScreen(_ state: AppState) -> Bool {
    listDrawerCoversScreen || inspectorSheetSession(state) != nil
  }

  /// The list's column stands beside the open screen and takes its width from it: the panel's room and the screen's
  /// banners read this. The drawer covers the screen without narrowing it.
  public var listBeside: Bool {
    listPlacement == .column && detail != nil && !listHidden
  }

  /// The list is on screen: alone (no screen open), beside the screen, or as the open drawer. Keys that act on the
  /// list, the terminal list poll and the voice agent's circle read this.
  public var listOnScreen: Bool {
    !listHidden
  }

  /// The list stands over the detail column, which stays in the window under it: the open drawer over a screen, or the
  /// drawer's list filling the window with no screen open. What both could draw, a toast with an action and the
  /// sentence under the bar, then stands over the list alone, once (`ToastPlacement`, `ListNoticeOverlay`).
  public var listCoversDetail: Bool {
    listPlacement == .drawer && (drawerOpen || detail == nil)
  }

  /// The list looks like the column beside a screen (the box, the open session's row highlighted) rather than the
  /// list alone (the phone's ground, the last visited row highlighted): in a column, and as a drawer over a screen.
  /// A drawer with no screen fills the window alone.
  public var listLooksBeside: Bool {
    listPlacement == .column || detail != nil
  }
}
