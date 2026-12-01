#if os(iOS)
import RarogCore
import SwiftUI

// The alert before Close Project, on the session list. Owner: list and projects.

/// The system alert of ``RarogNavigation/projectCloseAlert``: the title names the project, the message counts what the
/// close ends (`ProjectCloseAlert`), the red Close closes it and Cancel leaves everything as it was.
struct ProjectCloseAlertPresenter: ViewModifier {
  let navigation: RarogNavigation
  let store: RarogStore

  func body(content: Content) -> some View {
    let alert = navigation.projectCloseAlert
    let shown = Binding(
      get: { navigation.projectCloseAlert != nil },
      set: { if !$0 { navigation.cancelProjectClose() } })
    content.alert(
      alert?.title() ?? "",
      isPresented: shown,
      presenting: alert
    ) { alert in
      Button(alert.confirm(), role: .destructive) {
        Task { await navigation.confirmProjectClose(alert, store: store) }
      }
      .accessibilityIdentifier("projectClose.confirm")
      Button(UICopy.cancel, role: .cancel) { navigation.cancelProjectClose() }
        .accessibilityIdentifier("projectClose.cancel")
    } message: { alert in
      Text(alert.message())
    }
  }
}
#endif
