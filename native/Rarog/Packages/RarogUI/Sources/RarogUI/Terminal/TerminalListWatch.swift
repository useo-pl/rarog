#if os(iOS)
import RarogCore
import SwiftUI

/// The one owner of the terminal list poll (`RarogStore.watchTerminals`: `GET /api/term` every 5 s at most): it runs
/// while a project screen stands or the session search window is open, whose rows carry the terminals of every
/// project. One condition in one place, so the window closing over a project screen leaves the poll the screen needs
/// running.
/// Owner: terminal.
struct TerminalListWatch: ViewModifier {
  let store: RarogStore
  let navigation: RarogNavigation
  let search: SessionSearch

  func body(content: Content) -> some View {
    let onProject = navigation.detail != nil && navigation.detail != .inbox
    content.onChange(of: onProject || search.windowShown, initial: true) { _, watching in
      store.watchTerminals(watching)
    }
  }
}
#endif
