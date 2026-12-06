#if os(iOS)
import SwiftUI
import UIKit

// The list column's visibility as the navigation wants it, applied to the `UISplitViewController` itself. After the
// first layout the split view in a hosted window (measured in `MainSplitViewTests`, iOS 27.2 simulator, phone and
// iPad idiom) did not take a new `columnVisibility` from SwiftUI: a list hidden in place (the toggle, Cmd+B) stayed
// beside. The probe hides or shows the column when the split view disagrees; the split view's own write that follows
// goes through the `columns` binding (`Navigation+SplitWrites.swift`) and agrees with the navigation. Owner: app shell.

struct SplitColumnProbe: UIViewRepresentable {
  /// The list column hidden beside the screen; `nil` where the split view's column is not the list (the drawer, the
  /// stack).
  var listHidden: Bool?

  func makeUIView(context: Context) -> SplitColumnProbeView {
    SplitColumnProbeView()
  }

  func updateUIView(_ view: SplitColumnProbeView, context: Context) {
    view.listHidden = listHidden
    view.schedule()
  }
}

final class SplitColumnProbeView: UIView {
  var listHidden: Bool?
  private var pending = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    schedule()
  }

  /// After SwiftUI's update, so the split view's write does not land inside it.
  func schedule() {
    guard !pending else { return }
    pending = true
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        self?.pending = false
        self?.apply()
      }
    }
  }

  private func apply() {
    guard let listHidden, window != nil, let split = splitController, !split.isCollapsed else { return }
    let shown = split.displayMode != .secondaryOnly
    if listHidden, shown {
      split.hide(.primary)
    } else if !listHidden, !shown {
      split.show(.primary)
    }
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
