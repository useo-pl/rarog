#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The sink of the navigation's change lines (`NavigationChangeTrace.swift`): it names the window's size classes and
// the app state at the moment of the change, and writes on the foreground budget, beside the layout line. A change of
// the size classes is a line of its own: the layout line waits for the layout to settle and keeps one line per layout,
// so a size class that flips and comes back between two of its lines leaves no trace there. Owner: app shell.

struct NavigationChangeTraceHost: ViewModifier {
  let store: RarogStore
  let navigation: RarogNavigation
  /// The window's size classes: this modifier stands at the root, outside the split view's columns.
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical

  private struct Classes: Equatable {
    let horizontal: LayoutTrace.SizeClass
    let vertical: LayoutTrace.SizeClass
  }

  func body(content: Content) -> some View {
    content
      .onChange(of: Classes(horizontal: Self.name(horizontal), vertical: Self.name(vertical)), initial: true) {
        old, classes in
        navigation.changeTrace = { [store] change in
          let line = DiagnosticsTrace.navigation(
            change, horizontal: classes.horizontal, vertical: classes.vertical, app: Self.appState())
          store.trace(line, budget: .foreground)
        }
        if old != classes { navigation.changeTrace?(.sizeClasses) }
      }
  }

  private static func name(_ sizeClass: UserInterfaceSizeClass?) -> LayoutTrace.SizeClass {
    switch sizeClass {
    case .compact: .compact
    case .regular: .regular
    default: .unknown
    }
  }

  private static func appState() -> String {
    switch UIApplication.shared.applicationState {
    case .active: "active"
    case .inactive: "inactive"
    case .background: "background"
    @unknown default: "unknown"
    }
  }

  /// The split view's visibility as the line names it.
  static func name(_ visibility: NavigationSplitViewVisibility) -> String {
    switch visibility {
    case .all: "all"
    case .doubleColumn: "double column"
    case .detailOnly: "detail only"
    case .automatic: "automatic"
    default: "other"
    }
  }
}
#endif
