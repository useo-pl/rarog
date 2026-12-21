#if os(iOS)
import RarogCore
import SwiftUI

// The global entries of the session search: Cmd+S from the scene's command menu and the magnifier in the session list
// header. Cmd+S goes to the search host BEFORE the rule that a menu shortcut closes the window, so a second Cmd+S
// closes the window instead of closing and opening it again. Owner: shortcuts.

extension SessionSearchHost {
  /// Cmd+K, the magnifier and a tap on the current tab: the window over every project; with the window open, the
  /// close. Opening is silent without login and while anything is presented (`blocked`). `keyboard`: a hardware
  /// keyboard is connected; `focus`: who takes the focus (the field, or the window's receiver after a tap on the
  /// current tab without a hardware keyboard).
  static func openGlobal(
    search: SessionSearch, store: RarogStore, navigation: RarogNavigation,
    keyboard: Bool = TerminalKeyboard.isConnected(), focus: SessionSearchFocus = .field,
    blocked: @MainActor () -> Bool = { SessionSearchPresentationGate.isBlocked() }
  ) {
    let state = store.state
    guard search.windowShown || (state.auth == .loggedIn && !blocked()) else { return }
    search.openGlobal(
      keyboard: keyboard, entries: navigation.searchEntries(state), current: navigation.currentTab(state),
      focus: focus, projects: navigation.searchProjects(state), fieldAtBottom: SessionSearchOverlay.fieldAtBottom)
  }
}

extension RarogShortcutContext {
  /// The scene's shortcuts as the root view gives them to the command menu (`RarogCommands`). Cmd+S goes to the
  /// search host, a key press proves the hardware keyboard; every other menu shortcut, the tab shortcuts Cmd+1–9
  /// included, closes the search window and does its own thing. A shortcut that opens a drawer over the screen
  /// (Cmd+I, Cmd+B) hands the drawer the responder the window held the keyboard for: covered, it would refuse the
  /// keyboard the window gives back, and the drawer gives it back when it closes. `blocked`: the presentation gate.
  @MainActor
  static func live(
    store: RarogStore, navigation: RarogNavigation, search: SessionSearch,
    blocked: @escaping @MainActor () -> Bool = { SessionSearchPresentationGate.isBlocked() }
  ) -> RarogShortcutContext {
    RarogShortcutContext(
      menu: navigation.shortcutMenu(store.state),
      perform: { [store, navigation, search] shortcut in
        let covered = navigation.drawerCoversScreen(store.state)
        search.cancel(.otherCommand)
        navigation.perform(shortcut, store: store)
        if !covered, navigation.drawerCoversScreen(store.state) { search.handOverFocus() }
      },
      search: { [store, navigation, search] in
        SessionSearchHost.openGlobal(
          search: search, store: store, navigation: navigation, keyboard: true, blocked: blocked)
      },
      textScale: TextScale.shared,
      textSize: TextSizeMenu(TextScale.shared))
  }
}
#endif
