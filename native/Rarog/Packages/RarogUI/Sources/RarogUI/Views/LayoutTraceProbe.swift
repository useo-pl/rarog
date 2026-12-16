#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The window layout line in `client.log` (`LayoutTrace`): a probe behind the split view, on the whole window, measures
// the window, the split view's columns, the session column's navigation bar, the status bar and the safe area after
// every layout change (a fold, a rotation, the list shown or hidden) and writes a line when they changed. The
// foreground budget: the shared one would run out within an hour of rotations. Owner: app shell.

struct LayoutTraceProbe: UIViewRepresentable {
  let store: RarogStore
  /// The width the split view measures (`MainSplitView.windowWidth`), written into the line as it is.
  let splitWidth: CGFloat
  /// Inputs that change the columns without resizing the window: each new value measures again.
  let listHidden: Bool
  let listWidth: CGFloat
  let panelReserve: CGFloat
  /// The list as `MainSplitView` draws it where it is a drawer; `nil` where the split view's columns tell.
  var drawn: LayoutTrace.List?

  func makeUIView(context: Context) -> LayoutTraceProbeView {
    LayoutTraceProbeView()
  }

  func updateUIView(_ view: LayoutTraceProbeView, context: Context) {
    view.trace = { [store] line in store.trace(line, budget: .foreground) }
    view.splitWidth = splitWidth
    view.drawn = drawn
    view.schedule()
  }
}

final class LayoutTraceProbeView: UIView {
  var trace: (@MainActor (String) -> Void)?
  var splitWidth: CGFloat = 0
  var drawn: LayoutTrace.List?
  private var gate = LayoutTraceGate()
  private var pending: DispatchWorkItem?
  /// The split view's column moves are animated: the line waits for the layout to settle.
  private static let settleDelay: TimeInterval = 0.5

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) {
      (view: LayoutTraceProbeView, _: UITraitCollection) in
      view.schedule()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    schedule()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    schedule()
  }

  func schedule() {
    pending?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.measure() }
    }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay, execute: work)
  }

  private func measure() {
    guard let window, let trace, let snapshot = Self.snapshot(window: window, splitWidth: splitWidth, drawn: drawn),
      let line = gate.admit(snapshot.line)
    else { return }
    trace(line)
  }

  static func snapshot(window: UIWindow, splitWidth: CGFloat, drawn: LayoutTrace.List? = nil) -> LayoutTrace? {
    guard let split = window.rootViewController.flatMap(splitController(in:)) else { return nil }
    let traits = window.traitCollection
    let list: LayoutTrace.List
    let session: UIViewController?
    if split.isCollapsed {
      // Collapsed the split view shows the screen alone: the list is the drawer the root view draws, or none while
      // the navigation has not yet learned the window's placement.
      list = drawn ?? .hidden
      session = split.viewController(for: .compact) ?? split.viewControllers.first
    } else {
      let primary = split.viewController(for: .primary) ?? split.viewControllers.first
      let hidden = split.displayMode == .secondaryOnly || primary?.view.window == nil
      list = drawn ?? (hidden ? .hidden : .beside(primary?.view.frame.width ?? 0))
      session = split.viewController(for: .secondary) ?? split.viewControllers.last
    }
    let bar = session.flatMap(navigationController(in:))?.navigationBar
    let insets = window.safeAreaInsets
    let rtl = traits.layoutDirection == .rightToLeft
    return LayoutTrace(
      idiom: idiom(traits.userInterfaceIdiom), horizontal: sizeClass(traits.horizontalSizeClass),
      vertical: sizeClass(traits.verticalSizeClass), window: window.bounds.size, split: splitWidth, list: list,
      bar: bar?.window == nil ? nil : bar?.bounds.width,
      statusBar: window.windowScene?.statusBarManager?.statusBarFrame ?? .zero,
      safeArea: LayoutTrace.Insets(
        top: insets.top, leading: rtl ? insets.right : insets.left, bottom: insets.bottom,
        trailing: rtl ? insets.left : insets.right))
  }

  private static func splitController(in controller: UIViewController) -> UISplitViewController? {
    if let split = controller as? UISplitViewController { return split }
    for child in controller.children {
      if let split = splitController(in: child) { return split }
    }
    return nil
  }

  private static func navigationController(in controller: UIViewController) -> UINavigationController? {
    if let navigation = controller as? UINavigationController { return navigation }
    for child in controller.children {
      if let navigation = navigationController(in: child) { return navigation }
    }
    return controller.navigationController
  }

  private static func idiom(_ idiom: UIUserInterfaceIdiom) -> LayoutTrace.Idiom {
    switch idiom {
    case .phone: .phone
    case .pad: .pad
    case .mac: .mac
    default: .unknown
    }
  }

  private static func sizeClass(_ sizeClass: UIUserInterfaceSizeClass) -> LayoutTrace.SizeClass {
    switch sizeClass {
    case .compact: .compact
    case .regular: .regular
    default: .unknown
    }
  }
}
#endif
