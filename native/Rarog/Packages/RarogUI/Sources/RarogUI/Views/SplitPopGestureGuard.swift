#if os(iOS)
import SwiftUI
import UIKit

// Where the list is a drawer the collapsed split view keeps the session screen on top of an empty list column, with
// its Back hidden. The navigation controllers of the split view still have their pop gestures (the left edge swipe
// and the fast swipe over the content), which would take the screen off to that empty column. The guard turns both
// off on every navigation controller of the split view, not on presented sheets and not on the drawer's own list. A
// navigation controller the split view makes at a fold or an unfold starts with its gestures on, so the guard applies
// again at every window entry, size class change and layout. It never turns a gesture back on: outside the drawer the
// split view's columns have nothing to pop. Owner: app shell.

struct SplitPopGestureGuard: UIViewRepresentable {
  /// The list is a drawer: the pop gestures go off.
  var active: Bool

  func makeUIView(context: Context) -> SplitPopGestureGuardView {
    SplitPopGestureGuardView()
  }

  func updateUIView(_ view: SplitPopGestureGuardView, context: Context) {
    view.active = active
    view.apply()
  }
}

final class SplitPopGestureGuardView: UIView {
  var active = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) {
      (view: SplitPopGestureGuardView, _: UITraitCollection) in
      view.apply()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    apply()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    apply()
  }

  func apply() {
    guard active, window != nil, let split = splitController else { return }
    for navigation in Self.navigationControllers(in: split) {
      navigation.interactivePopGestureRecognizer?.isEnabled = false
      navigation.interactiveContentPopGestureRecognizer?.isEnabled = false
    }
  }

  /// The navigation controllers among the split view's children, at any depth; presented controllers are not children.
  static func navigationControllers(in controller: UIViewController) -> [UINavigationController] {
    let own = (controller as? UINavigationController).map { [$0] } ?? []
    return own + controller.children.flatMap { navigationControllers(in: $0) }
  }

  private var splitController: UISplitViewController? {
    var responder: UIResponder? = self
    while let current = responder {
      if let split = current as? UISplitViewController { return split }
      responder = current.next
    }
    return nil
  }
}
#endif
