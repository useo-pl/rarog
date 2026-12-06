#if os(iOS)
import UIKit

// Feeds the fold tap guard (`FoldTapGuard`, `Model/FoldTapGuard.swift`): a `UIHingeInteraction` on the first window
// of each scene delivers the hinge's status and angle, and the scene's geometry its size. Before iOS 27.1 there is
// no hinge API and nothing is installed, so the guard never drops a tap. Owner: app shell.

@MainActor
public enum FoldTapGuardScenes {
  private static var observer: NSObjectProtocol?
  /// One watcher per scene; `AnyObject` because a stored property cannot carry the watcher's availability.
  private static var watchers: [ObjectIdentifier: AnyObject] = [:]

  /// Call once at launch, before the first window shows (the app's `init`).
  public static func start(_ guardian: FoldTapGuard = .shared) {
    guard #available(iOS 27.1, *), observer == nil else { return }
    observer = NotificationCenter.default.addObserver(
      forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main
    ) { note in
      let window = note.object as? UIWindow
      MainActor.assumeIsolated {
        guard let window, let scene = window.windowScene, watchers[ObjectIdentifier(scene)] == nil else { return }
        watchers[ObjectIdentifier(scene)] = FoldTapSceneWatcher(window: window, scene: scene, guardian: guardian)
      }
    }
  }
}

/// One scene's hinge and size for the guard.
@available(iOS 27.1, *)
@MainActor
private final class FoldTapSceneWatcher {
  private var geometry: NSKeyValueObservation?

  init(window: UIWindow, scene: UIWindowScene, guardian: FoldTapGuard) {
    window.addInteraction(UIHingeInteraction { _, update in
      guardian.hingeChanged(update.hinge.map { FoldHinge(status: .init($0.status), angle: Double($0.angle)) })
    })
    guardian.windowSizeChanged(scene.effectiveGeometry.coordinateSpace.bounds.size)
    geometry = scene.observe(\.effectiveGeometry, options: [.new]) { scene, _ in
      MainActor.assumeIsolated {
        guardian.windowSizeChanged(scene.effectiveGeometry.coordinateSpace.bounds.size)
      }
    }
  }
}

@available(iOS 27.1, *)
extension FoldHinge.Status {
  init(_ status: UIHinge.Status) {
    switch status {
    case .closed: self = .closed
    case .partiallyOpen: self = .partiallyOpen
    case .fullyOpen: self = .fullyOpen
    default: self = .unknown
    }
  }
}
#endif
