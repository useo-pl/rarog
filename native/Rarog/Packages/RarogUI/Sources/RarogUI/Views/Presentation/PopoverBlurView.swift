#if os(iOS)
import SwiftUI
import UIKit

// The blur under the popover glass: the system's ultra-thin material held at a share of its strength. Every system
// material (and Liquid Glass) blurs so hard that the lines of text behind a popover melt into one grey, so nothing
// shows through; at `PaletteTokens.popoverGlassBlur` of the effect the lines stay as soft bands and the letters do
// not. UIKit has no blur radius to set, so a property animator runs from no effect to the material, paused at that
// share (`fractionComplete`), which UIKit renders as a weaker blur. Once the effect view is in a window the animator
// is stopped where it stands and the effect keeps that share: a paused animator is a running animation, and while
// one stands the app never goes idle, so every XCUITest action waits for its idle timeout as long as a popover is
// open. `PopoverGlassUITests` checks on screen that the stripes behind a popover still show, also after the app
// comes back from the background. Owner: header.

/// The tuned blur as a SwiftUI view (`PopoverGlassFill`).
struct PopoverBlur: UIViewRepresentable {
  let fraction: Double

  func makeUIView(context: Context) -> PopoverBlurView { PopoverBlurView(fraction: fraction) }

  func updateUIView(_ view: PopoverBlurView, context: Context) {}
}

final class PopoverBlurView: UIView {
  private let fraction: CGFloat
  private var blur: UIVisualEffectView?
  private var animator: UIViewPropertyAnimator?
  private var foreground: NSObjectProtocol?

  init(fraction: Double) {
    self.fraction = CGFloat(fraction)
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    rebuild()
    // Core Animation drops a paused animation when the app leaves the foreground, and an effect view whose animator
    // was still paused would come back at full strength: back in the foreground the blur is built again.
    foreground = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.rebuild() }
    }
    // The material follows the theme.
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PopoverBlurView, _: UITraitCollection) in
      view.rebuildSoon()
    }
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  isolated deinit {
    stop()
    if let foreground { NotificationCenter.default.removeObserver(foreground) }
  }

  /// A move to another window (a presentation moves its background) drops the paused animation too.
  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil { rebuildSoon() }
  }

  /// The rebuild on the next turn of the main queue: during SwiftUI's update and a presentation's layout UIKit runs
  /// with animations off, and an animator made there applies the full material at once.
  private func rebuildSoon() {
    DispatchQueue.main.async { [weak self] in
      guard let self, window != nil else { return }
      rebuild()
    }
  }

  /// A fresh effect view whose animator, from no effect to the material, is paused at `fraction` BEFORE the view
  /// goes on screen: an animator started on an effect view already on screen renders the full material. In a window
  /// the transaction with the paused animation is committed (`CATransaction.flush()`) and the animator then stopped
  /// without finishing, which leaves the effect at the paused share. A stop before the effect view is in a window
  /// leaves the full material, and a stop one main-queue turn later, without the flush, left no blur under a SwiftUI
  /// popover; so outside a window the animator stays paused until the move to a window builds the blur again.
  private func rebuild() {
    stop()
    blur?.removeFromSuperview()
    let view = UIVisualEffectView(effect: nil)
    view.frame = bounds
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.isUserInteractionEnabled = false
    let material = UIBlurEffect(style: .systemUltraThinMaterial)
    let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { view.effect = material }
    animator.fractionComplete = fraction
    addSubview(view)
    blur = view
    self.animator = animator
    guard window != nil else { return }
    CATransaction.flush()
    stop()
  }

  /// Stops the paused animator where it stands, so it can be released and no animation stays running.
  private func stop() {
    guard let animator else { return }
    if animator.state == .active { animator.stopAnimation(true) }
    self.animator = nil
  }
}
#endif
