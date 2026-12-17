#if os(iOS)
import UIKit

// The session screen and the session search window. Owner: shortcuts.
//
// - The floating row's Search opens the window over every project (`SessionSearchHost.openGlobal`). With the on-screen
//   keyboard up the search field takes the focus and the keyboard stays; with it down the window's receiver takes it,
//   so the list has the whole height and a tap on the search field starts typing. The message field's focus and draft
//   stay as they were; a close without a jump gives the field its focus back, with its keyboard when it showed.
// - The screen reports the top edge of its message field (with the floating row) in window coordinates, which the
//   phone's global window stands over (`SessionSearchPromptEdge`): on every layout pass, written only when it changed,
//   so the foot riding the keyboard moves a standing window with it. A hidden field, a screen out of the window or under
//   a drawer reports none.
extension SessionViewController {
  /// `viewDidLoad`, after `buildComposer`.
  func installSessionSearch() {
    guard search != nil else { return }
    composer.floatingRow.onSearch = { [weak self] in self?.openSearchFromField() }
  }

  /// The floating row's Search: the global window, the focus by the on-screen keyboard as it stands now. Silent while
  /// anything is presented in this screen's window.
  func openSearchFromField() {
    guard let search, let navigation else { return }
    reportPromptEdge()
    let focus: SessionSearchFocus = composer.systemKeyboardShown ? .field : .window
    SessionSearchHost.openGlobal(
      search: search, store: store, navigation: navigation, keyboard: hardwareKeyboard(), focus: focus,
      blocked: { [weak self] in SessionSearchPresentationGate.isBlocked(self?.view.window) })
  }

  /// The top of the message field with its floating row in window coordinates, on the pixel grid; `nil` while the
  /// field hides, the screen is out of the window or a drawer covers it.
  var promptEdge: CGFloat? {
    guard isViewLoaded, let window = view.window, !drawerCovers else { return nil }
    guard !composer.isHidden, !footStack.isHidden, composer.bounds.height > 0 else { return nil }
    let y = composer.convert(composer.bounds, to: window).minY
    let scale = window.screen.scale
    return (y * scale).rounded() / scale
  }

  /// `viewDidLayoutSubviews` and the screen leaving the window: the edge to the search window.
  func reportPromptEdge() {
    search?.reportPromptEdge(promptEdge, from: self)
  }
}
#endif
