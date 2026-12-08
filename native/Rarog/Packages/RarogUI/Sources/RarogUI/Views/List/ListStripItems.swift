#if os(iOS)
import RarogCore
import SwiftUI

// The list bar's mode menu, search, New Session and Settings as separate items where the phone's list stands under a
// vertical bar on the trailing edge (`NewSessionListButton`, `VerticalBarProbe`). Owner: list.

/// On a folded foldable the session list's mode menu, search, New Session and Settings stand in the trailing strip, the
/// system's vertical bar, top to bottom, instead of the navigation bar: each is a standard item that prefers it
/// (`axisBehavior(.verticalPreferred)`), a `Menu` or `Button` with a `Label` and no style of its own, drawn by the bar
/// like the session's strip items (`HeaderStripItems`). The mode menu is the title's ("AGENTS (N)", `ListHeaderLine`):
/// the same options and counts (`ListModeMenuItems`), the title as its VoiceOver label and the title's identifier; the
/// filter row takes the title's place in the bar (`ListFilterBarLine`). The buttons' actions, labels and identifiers
/// are the circles'; an open window sets the selected trait instead of the circle's selected fill. The items carry no
/// pointer tip (`shortcutTip`), which adds a background view and a gesture around the button; the keyboard shortcuts
/// are the app's commands and do not depend on the buttons. The voice conversation's button stays in the navigation
/// bar: its lit circle is a custom view, which stands only in a horizontal bar.
struct ListStripItems: ViewModifier {
  /// The list stands alone under a vertical bar on the trailing edge.
  let shown: Bool
  let store: RarogStore
  let navigation: RarogNavigation
  /// The server's reason New Session cannot start one now, said as the button's hint. The strip draws the item itself
  /// and ignores an opacity on it (iOS 27.2 simulator), so the item does not dim; it opens the form, which says the
  /// reason under Start.
  let blocked: String?
  @Environment(NewSessionPresenter.self) private var presenter: NewSessionPresenter?
  @Environment(SessionSearch.self) private var search: SessionSearch?

  func body(content: Content) -> some View {
    if #available(iOS 27.1, *) {
      content.toolbar {
        if shown {
          ToolbarItem(placement: .topBarTrailing) { modeMenu }
            .axisBehavior(.verticalPreferred)
          ToolbarItem(placement: .topBarTrailing) { searchButton }
            .axisBehavior(.verticalPreferred)
          ToolbarItem(placement: .topBarTrailing) { newSessionButton }
            .axisBehavior(.verticalPreferred)
          ToolbarItem(placement: .topBarTrailing) { settingsButton }
            .axisBehavior(.verticalPreferred)
        }
      }
    } else {
      content
    }
  }

  /// All Sessions or Active Only, the title's menu; the label says the title as the bar would show it.
  private var modeMenu: some View {
    let title = navigation.listHeaderTitle(store.state)
    return Menu {
      ListModeMenuItems(mode: .current(store: store, navigation: navigation))
    } label: {
      Label(title.shown, systemImage: "line.3.horizontal.decrease")
    }
    .accessibilityLabel(title.spoken)
    .accessibilityIdentifier("list.title")
  }

  private var searchButton: some View {
    Button {
      if let search { SessionSearchHost.openGlobal(search: search, store: store, navigation: navigation) }
    } label: {
      Label(UICopy.shortcutSearch, systemImage: "magnifyingglass")
    }
    .accessibilityIdentifier("list.search")
  }

  private var newSessionButton: some View {
    Button {
      presenter?.openNewSession()
    } label: {
      Label(UICopy.newSessionTitle, systemImage: "square.and.pencil")
    }
    .accessibilityHint(blocked ?? "")
    .accessibilityAddTraits(presenter?.request != nil ? .isSelected : [])
    .accessibilityIdentifier("list.newSession")
  }

  private var settingsButton: some View {
    Button {
      navigation.openSettings()
    } label: {
      Label(UICopy.settingsTitle, systemImage: "gearshape")
    }
    .accessibilityAddTraits(navigation.settingsSheet != nil ? .isSelected : [])
    .accessibilityIdentifier("list.settings")
  }
}
#endif
