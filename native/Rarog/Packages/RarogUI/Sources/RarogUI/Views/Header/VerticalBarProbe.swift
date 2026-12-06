#if os(iOS)
import SwiftUI
import UIKit

// Where the window has a vertical bar (the system strip of a folded foldable), for the session header's icons
// (`HeaderSessionSlot`) and the session screen's foot (`SessionScreen`). SwiftUI has no environment value for
// UIKit's `verticalBarEdge` trait, so a zero-size UIKit view reads it from its window and follows its changes (a
// fold, a rotation). Owner: header.

/// The edge of the window's vertical bar.
enum VerticalBarSide: Equatable {
  /// No vertical bar: hardware without one, or a size class or orientation that uses none.
  case none
  case leading
  case trailing

  /// The window's side, read from the window's own traits: the session screen's view controller, laid out inside the
  /// safe area beside the strip, reports no edge in its own traits while its window has one (iPhone Duo simulator,
  /// iOS 27.2).
  static func of(_ window: UIWindow?) -> VerticalBarSide {
    guard #available(iOS 27.1, *), let window else { return .none }
    switch window.traitCollection.verticalBarEdge {
    case .leading: return .leading
    case .trailing: return .trailing
    default: return .none
    }
  }
}

struct VerticalBarProbe: UIViewRepresentable {
  @Binding var side: VerticalBarSide

  func makeUIView(context: Context) -> VerticalBarProbeView {
    let view = VerticalBarProbeView()
    view.changed = { side = $0 }
    return view
  }

  func updateUIView(_ view: VerticalBarProbeView, context: Context) {
    view.changed = { side = $0 }
    view.report()
  }
}

final class VerticalBarProbeView: UIView {
  var changed: ((VerticalBarSide) -> Void)?
  private var last: VerticalBarSide?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    if #available(iOS 27.1, *) {
      registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) {
        (view: VerticalBarProbeView, _: UITraitCollection) in
        view.report()
      }
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    report()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    report()
  }

  /// Reports a value only when it changed and only from a view in a window.
  func report() {
    guard let window else { return }
    let side = VerticalBarSide.of(window)
    guard side != last else { return }
    last = side
    // Never during SwiftUI's update pass: the binding's write would land in the middle of it.
    DispatchQueue.main.async { [weak self] in self?.changed?(side) }
  }
}
#endif
