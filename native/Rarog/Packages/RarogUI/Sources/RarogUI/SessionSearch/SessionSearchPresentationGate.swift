#if os(iOS)
import UIKit

/// The session search's gate: while anything is presented in the app's window (a sheet, a popover, the terminal
/// window, history, a confirmation, an attachment preview, a file picker) the search window does not open, and a jump
/// in flight ends without going anywhere. It asks the window's root and all its children: the prompt bar's popover is
/// presented by the session controller, not the root. One place instead of a hook at every presentation.
/// Owner: shortcuts.
@MainActor
enum SessionSearchPresentationGate {
  static func isBlocked() -> Bool {
    isBlocked(window())
  }

  static func isBlocked(_ window: UIWindow?) -> Bool {
    guard let root = window?.rootViewController else { return false }
    return presented(under: root) != nil
  }

  /// The controller presented by `controller` or by any of its children.
  static func presented(under controller: UIViewController) -> UIViewController? {
    if let presented = controller.presentedViewController { return presented }
    for child in controller.children {
      if let hit = presented(under: child) { return hit }
    }
    return nil
  }

  /// The app's window in the foreground.
  static func window() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    return scene?.keyWindow ?? scene?.windows.first
  }

  /// The app's scene is active. A jump goes only then: one cut short by the system app switcher (Cmd+Tab) or by the
  /// app going to the background switches nothing.
  static func sceneIsActive() -> Bool {
    UIApplication.shared.connectedScenes.contains { $0.activationState == .foregroundActive }
  }
}
#endif
