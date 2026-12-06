#if DEBUG
import UIKit

// UI tests only (Debug build, `RAROG_UI_TEST_SIZE_CLASS=regular`): the scene reports a regular width and height, so an
// iPhone simulator lays out the app as an unfolded foldable phone does (idiom phone, regular size classes). The
// simulator cannot unfold a foldable without its window controls, and a phone in landscape stays compact in height.
// Owner: app shell.

@MainActor
enum UITestSizeClass {
  static let environmentKey = "RAROG_UI_TEST_SIZE_CLASS"
  private static var observer: NSObjectProtocol?

  /// Call once at launch, before the first window shows (the app's `init`). The override goes on each window as it
  /// becomes visible: the split view reads the size class of its window.
  static func installIfAsked(environment: [String: String] = ProcessInfo.processInfo.environment) {
    guard environment[environmentKey] == "regular", observer == nil else { return }
    observer = NotificationCenter.default.addObserver(
      forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main
    ) { note in
      let window = note.object as? UIWindow
      MainActor.assumeIsolated {
        // Reading an override that was never set raises, so the check asks whether it is there.
        guard let window, !window.traitOverrides.contains(UITraitHorizontalSizeClass.self) else { return }
        window.traitOverrides.horizontalSizeClass = .regular
        window.traitOverrides.verticalSizeClass = .regular
      }
    }
  }
}
#endif
