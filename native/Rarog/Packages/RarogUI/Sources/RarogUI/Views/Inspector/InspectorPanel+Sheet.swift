#if os(iOS)
import RarogCore
import SwiftUI

// The session's right panel on a phone whose panel opens as a sheet (`InspectorPresentation.sheet`: a compact width or
// a compact height, an ordinary phone, also a large one in landscape): the same `InspectorPanel` in a popover, which
// the system shows as a sheet there, with the title bar, grabber and half and full detents of the phone's popovers
// (`popoverSheetChrome`) on `surface` (`popoverSurface`). At a regular width (a large phone in landscape) the sheet
// takes the panel's width and a height the window holds. A popover, not a `.sheet` of its own: the diff window of a
// tapped file stands from the root (`SheetHost`), and the system takes the popover down when that sheet stands. An
// unfolded foldable opens the panel as a drawer instead (`InspectorDrawer.swift`). When and with what anchor the
// panel opens: `Model/InspectorSheet.swift`. Owner: panel.

/// Where the panel stands: the column beside the transcript (the iPad), the drawer over the session or the sheet (a
/// phone).
enum InspectorPlacement {
  /// Kolumna 320 pt z kreską od transkryptu; panel sam odmierza klawiaturę.
  case column
  /// The drawer over the session (an unfolded foldable): the box at the panel's default width; the panel measures the
  /// keyboard itself.
  case drawer
  /// Arkusz telefonu: szerokość, tło i klawiaturę daje kontener.
  case sheet
}

extension View {
  /// Arkusz panelu przy sesji z `RarogNavigation.inspectorSheetSession` (telefon). `gitStale` liczy wołający, bo
  /// pamięć strumienia transkryptu trzyma ekran szczegółu (`DetailView`).
  func inspectorSheet(store: RarogStore, navigation: RarogNavigation, gitStale: @escaping (String) -> Bool) -> some View {
    modifier(InspectorSheetHost(store: store, navigation: navigation, gitStale: gitStale))
  }
}

private struct InspectorSheetHost: ViewModifier {
  let store: RarogStore
  let navigation: RarogNavigation
  let gitStale: (String) -> Bool
  /// The height of the session screen under the popover's anchor: a popover may not run taller than that.
  @State private var room: CGFloat = 0

  func body(content: Content) -> some View {
    // The drawer presentation draws the same open panel in `InspectorDrawer`, so the popover stays down there.
    let sessionId = navigation.inspectorPresentation(phone: PopoverLayout.sheetBar) == .sheet
      ? navigation.inspectorSheetSession(store.state) : nil
    // At a regular width the system sizes the popover, and the sheet it makes of one at a compact height (a large
    // phone in landscape), to the content's ideal size, which is the panel's narrowest width (measured on the iOS
    // 27.2 simulator: a sheet 104 pt wide), so the content takes a size of its own there.
    let regular = navigation.inspector.eligible
    content
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
      // Anchored at the screen's top trailing corner, under the panel button: anchored to the whole session screen,
      // a popover at a regular width stood at its content's narrowest width in the middle of the screen.
      .popover(isPresented: presented(sessionId), attachmentAnchor: .point(.topTrailing), arrowEdge: .top) {
        if let sessionId {
          InspectorPanel(store: store, sessionId: sessionId, gitStale: gitStale(sessionId), placement: .sheet)
            // The panel's width, and the iPad's height ceiling, lower in a window too low for it, so the popover or
            // the sheet stays inside the window.
            .frame(
              width: regular ? CGFloat(InspectorModel.defaultWidth) : nil,
              height: regular ? PopoverLayout.ceiling(room: room) : nil)
            // The app's toast at the bottom of the sheet (a refused file preview, a signal of another session):
            // the sheet covers the session screen, so the toast there would never be seen.
            .modifier(ToastOverlay(
              navigation: navigation, placement: ToastPlacement.resolve(navigation: navigation, state: store.state),
              slot: .inspectorSheet))
            .environment(navigation)
            .dismissOnEscape { navigation.closeInspectorSheet() }
            .popoverSheetChrome(title: UICopy.inspectorSheetTitle)
            .popoverSurface()
            .presentationCompactAdaptation(.sheet)
        }
      }
  }

  /// Gest, Esc i okno apki nad arkuszem zamykają go w nawigacji; otwiera tylko `openInspectorSheet`.
  private func presented(_ sessionId: String?) -> Binding<Bool> {
    Binding(get: { sessionId != nil }, set: { if !$0 { navigation.closeInspectorSheet() } })
  }
}
#endif
