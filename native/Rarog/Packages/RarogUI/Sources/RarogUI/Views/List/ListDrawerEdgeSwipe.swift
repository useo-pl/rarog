#if os(iOS)
import SwiftUI
import UIKit

// The swipe from the left edge that pulls the list's drawer out over the session (`ListDrawer`). Owner: app shell.

/// A swipe from the left edge of the window: a `UIScreenEdgePanGestureRecognizer` on the window, in the pattern of the
/// right panel's edge swipe (`InspectorDrawer`), so the edge takes no taps from what stands there and a drag that
/// starts away from it is never seen. It reports the finger's rightward travel while it moves, and the travel when it
/// lifts; a cancelled swipe reports `nil`. `blocked` is asked when the swipe would begin and at every step of it (a
/// popover, a sheet or the session search window in front of the session): one that comes up during the swipe cancels
/// it. The swipe does not begin while the right edge's swipe is under way, so the two drawers never pull out together.
struct ListDrawerEdgeSwipe: UIViewRepresentable {
  let enabled: Bool
  let blocked: @MainActor (UIWindow?) -> Bool
  /// The finger's travel from where the swipe began, while it moves.
  let moved: @MainActor (CGFloat) -> Void
  /// The finger's travel when it lifts; `nil` = the swipe was cancelled.
  let ended: @MainActor (CGFloat?) -> Void

  func makeUIView(context: Context) -> ListDrawerEdgeSwipeView {
    ListDrawerEdgeSwipeView()
  }

  func updateUIView(_ view: ListDrawerEdgeSwipeView, context: Context) {
    view.moved = moved
    view.ended = ended
    view.blocked = blocked
    view.enabled = enabled
  }
}

final class ListDrawerEdgeSwipeView: UIView, UIGestureRecognizerDelegate {
  var moved: (@MainActor (CGFloat) -> Void)?
  var ended: (@MainActor (CGFloat?) -> Void)?
  var blocked: @MainActor (UIWindow?) -> Bool = { _ in false }
  var enabled = false {
    didSet { recognizer.isEnabled = enabled }
  }
  private lazy var recognizer: UIScreenEdgePanGestureRecognizer = {
    let recognizer = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(pan(_:)))
    recognizer.edges = .left
    recognizer.delegate = self
    recognizer.isEnabled = enabled
    return recognizer
  }()
  /// Something came up in front of the session during the current swipe: the rest of it reports nothing.
  private var stopped = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    recognizer.view?.removeGestureRecognizer(recognizer)
    newWindow?.addGestureRecognizer(recognizer)
  }

  @objc private func pan(_ recognizer: UIScreenEdgePanGestureRecognizer) {
    handle(recognizer.state, travel: recognizer.translation(in: recognizer.view).x)
  }

  /// One step of the swipe: its state and the finger's travel. Tests drive it without touches.
  func handle(_ state: UIGestureRecognizer.State, travel: CGFloat) {
    if state == .began { stopped = false }
    guard !stopped else { return }
    switch state {
    case .began, .changed, .ended:
      guard !blocked(window) else { return stop() }
      if state == .ended { ended?(travel) } else { moved?(travel) }
    case .cancelled, .failed:
      ended?(nil)
    default:
      break
    }
  }

  /// Cancels the swipe under way: the pull goes back, and the recognizer lets the finger go.
  private func stop() {
    stopped = true
    ended?(nil)
    recognizer.isEnabled = false
    recognizer.isEnabled = enabled
  }

  /// The delegate's question about the window's edge recognizer; `UIView` declares the same selector, and this view
  /// holds no recognizer of its own. The window is this view's (a window's own `window` is `nil`).
  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard !blocked(window) else { return false }
    return !(gestureRecognizer.view?.gestureRecognizers ?? []).contains { other in
      guard other !== gestureRecognizer, let edge = other as? UIScreenEdgePanGestureRecognizer else { return false }
      return edge.edges.contains(.right) && [.began, .changed].contains(edge.state)
    }
  }

  /// The edge swipe goes along with the scroll views under the finger rather than waiting for them.
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
  ) -> Bool {
    true
  }
}
#endif
