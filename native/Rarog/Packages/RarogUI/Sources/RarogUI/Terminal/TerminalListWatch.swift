#if os(iOS)
import RarogCore
import SwiftUI

/// The one owner of the terminal list poll (`RarogStore.watchTerminals`: `GET /api/term` every 5 s at most): it runs
/// while a project screen stands, while the list stands alone or beside the Inbox in a regular-width window (its
/// expanded project cards end with their terminals row), or while the session search window is open, whose rows carry
/// the terminals of every project. The phone's Inbox, which hides the list, does not poll. One condition in one place
/// (`TerminalListPoll.watches`), so the window closing over a project screen leaves the poll the screen needs running.
/// Applied at the root of the app, where the horizontal size class is the window's, not a column's.
/// Owner: terminal.
struct TerminalListWatch: ViewModifier {
  let store: RarogStore
  let navigation: RarogNavigation
  let search: SessionSearch
  @Environment(\.horizontalSizeClass) private var sizeClass

  func body(content: Content) -> some View {
    let watching = TerminalListPoll.watches(
      detail: navigation.detail, regularWidth: sizeClass == .regular, listHidden: navigation.listHidden,
      searchWindowShown: search.windowShown)
    content.onChange(of: watching, initial: true) { _, watching in
      store.watchTerminals(watching)
    }
  }
}
#endif
