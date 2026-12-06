#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// Pigułki modelu i trybu w rzędzie kontrolek pola wiadomości (`docs/design.md`
// „Composer"). Właściciel: nagłówek.
extension SessionViewController {
  /// Wstawia `ComposerPills` za spinacz. Woła host ekranu przy tworzeniu kontrolera: SwiftUI
  /// osadzone w UIKit nie dziedziczy środowiska ekranu, więc nawigację (zdanie pod paskiem
  /// zakładek) podaje on.
  func installComposerPills(navigation: RarogNavigation) {
    // Dymek modelu otwiera też komenda apki `/model` (`modelSheetRequests`, `+AppCommands`).
    let pills = ComposerPills(store: store, sessionId: sessionId, modelSheetRequests: modelSheetRequests)
    let slot = ComposerPillsSlot(rootView: pills.environment(navigation).textScaleHost())
    addChild(slot.host)
    composer.installControls(slot)
    slot.host.didMove(toParent: self)
  }
}

/// The pills' place in the composer row. The row, not the hosting view, owns their width: the slot's intrinsic
/// width is the content's widest form and a floor holds its narrowest (the ladder's last rung). A hosting view sized
/// from its content (`sizingOptions`) keeps the width the row squeezed it to, also once the row has room again (after
/// a fold, a rotation, a panel opening), so the slot measures the content itself on every layout.
final class ComposerPillsSlot<Content: View>: UIView {
  let host: ComposerPillsHost<Content>
  private var widest = CGSize.zero
  /// Below this the pills' last form would be cut. Just under required: a row too narrow even for it breaks this
  /// floor quietly instead of an unsatisfiable layout.
  private lazy var floor: NSLayoutConstraint = {
    let floor = widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
    floor.priority = .required - 1
    return floor
  }()

  init(rootView: Content) {
    host = ComposerPillsHost(rootView: rootView)
    super.init(frame: .zero)
    // No safe area or keyboard insets: the composer's layout drives the row, not SwiftUI.
    host.safeAreaRegions = []
    host.view.backgroundColor = .clear
    addSubview(host.view)
    floor.isActive = true
    // SwiftUI lays the content out again on every change (a new label, a spinner, a text size): measure again then.
    host.onLayout = { [weak self] in self?.measure() }
    measure()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) unused")
  }

  override var intrinsicContentSize: CGSize { widest }

  override func layoutSubviews() {
    super.layoutSubviews()
    host.view.frame = bounds
  }

  /// The widest form (no limit) and the narrowest (a 1 pt proposal: the ladder's last rung).
  private func measure() {
    let open = CGFloat.greatestFiniteMagnitude
    let full = host.sizeThatFits(in: CGSize(width: open, height: open))
    let least = host.sizeThatFits(in: CGSize(width: 1, height: open)).width
    if full != widest {
      widest = full
      invalidateIntrinsicContentSize()
    }
    if floor.constant != least { floor.constant = least }
  }
}

/// The pills' hosting controller: tells the slot each time SwiftUI laid the pills out.
final class ComposerPillsHost<Content: View>: UIHostingController<Content> {
  var onLayout: (() -> Void)?

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    onLayout?()
  }
}
#endif
