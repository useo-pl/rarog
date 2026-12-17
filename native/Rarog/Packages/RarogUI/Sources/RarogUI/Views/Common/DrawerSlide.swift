#if os(iOS)
import QuartzCore
import SwiftUI
import UIKit

// A drawer's slide to rest, run by Core Animation, and the dim beside the drawer. Owner: app shell.

/// A drawer's slide to its rest after the finger lifts (open after a swipe, closed after a drag on the open drawer),
/// or as its open state flips with no lift (the list's toggle, a tap beside it, a screen picked). Opening or closing
/// a drawer re-renders much of the screen on the main thread for some 150 ms. A SwiftUI animation runs on the main
/// thread too, so under it the drawer would stand still in mid-travel for that time and then jump. Here the drawer's
/// place jumps to its rest at once, and a Core Animation animation, which runs outside the app's main thread, carries
/// the drawer and the dim there from where they stood. After a lift the open state flips only once that animation
/// has reached the screen (``after(_:)``); a flip with no lift starts the slide in its own update.
@MainActor
final class DrawerSlide {
  /// One slide: how far the drawer's rest lies from where the finger left it, across, and the same for the dim's
  /// opacity. Each slide has its own `id`, so the dim's update starts it once. `out` is where a slide that carries the
  /// drawer's view off screen ends and holds it, across (``slide(box:dim:out:)``); `0` = the view's own place.
  struct Slide: Equatable {
    let id: Int
    let box: CGFloat
    let dim: Double
    var out: CGFloat = 0
  }

  /// What the slides a gesture took off still added: across to the drawer's place and to the dim's opacity. Zero when
  /// none ran.
  struct Remainder: Equatable {
    var box: CGFloat = 0
    var dim: Double = 0
  }

  /// The view that carries the drawer's box (for the list's drawer, its navigation stack's view).
  weak var box: UIView?
  /// The dim the last slide ran on.
  private weak var dim: UIView?
  /// The keys of the slides started and maybe still running.
  private var keys: [String] = []
  private var count = 0
  private var pending: Pending?
  private static let across = "transform.translation.x"

  /// A new slide from `box` and `dim` (where the drawer and the dim stand minus where they come to rest).
  func slide(box: CGFloat, dim: Double) -> Slide {
    count += 1
    return Slide(id: count, box: box, dim: dim)
  }

  /// A new slide that carries the drawer's view out from `box` to `out` (both across, from the view's own place) and
  /// holds it there until ``stop()`` or ``takeOver()`` takes it off; the dim slides to rest as on
  /// ``slide(box:dim:)``. For a drawer whose view clips its box, so the box cannot wait at its closed rest inside the
  /// view: the box stays at its place in the view, which goes off screen with it (the right panel's drawer).
  func slide(box: CGFloat, dim: Double, out: CGFloat) -> Slide {
    count += 1
    return Slide(id: count, box: box, dim: dim, out: out)
  }

  /// Starts `slide` on the drawer's view and on `dim`. Additive: the drawer's and the dim's own values are already
  /// at rest, and each animation only adds the remaining distance, shrinking to nothing, so a slide started while
  /// another runs adds to it instead of jumping. A slide with an `out` ends there instead and stays.
  func run(_ slide: Slide, dim: UIView) {
    guard let timing = Motion.timing(for: .surface, reduceMotion: false) else { return }
    let curve = CAMediaTimingFunction(
      controlPoints: Float(timing.curve.x1), Float(timing.curve.y1), Float(timing.curve.x2), Float(timing.curve.y2))
    func animation(_ keyPath: String, from: Double) -> CABasicAnimation {
      let animation = CABasicAnimation(keyPath: keyPath)
      animation.isAdditive = true
      animation.fromValue = from
      animation.toValue = 0
      animation.duration = timing.duration
      animation.timingFunction = curve
      return animation
    }
    keys.removeAll { box?.layer.animation(forKey: $0) == nil && self.dim?.layer.animation(forKey: $0) == nil }
    let key = "drawer.slide.\(slide.id)"
    let across = animation(Self.across, from: Double(slide.box))
    if slide.out != 0 {
      across.toValue = Double(slide.out)
      across.fillMode = .forwards
      across.isRemovedOnCompletion = false
    }
    box?.layer.add(across, forKey: key)
    dim.layer.add(animation("opacity", from: slide.dim), forKey: key)
    self.dim = dim
    keys.append(key)
  }

  /// Takes the drawer over from a slide still under way, for a new gesture on it (a drag, a swipe). An action still
  /// waiting for its frames runs first, so the gesture starts from the state the lift asked for. The running slides
  /// come off the drawer's view and the dim, and what they still added to the drawer's place across and to the dim's
  /// opacity comes back: the gesture moves the drawer on from where it stands on screen and the dim from how dark it
  /// is there, instead of under a slide that keeps adding its shrinking distance.
  func takeOver() -> Remainder {
    finish()
    let running = keys.filter { box?.layer.animation(forKey: $0) != nil || dim?.layer.animation(forKey: $0) != nil }
    keys = []
    guard !running.isEmpty else { return Remainder() }
    let layer = box?.layer
    let shown = (layer?.presentation()?.value(forKeyPath: Self.across) as? NSNumber)?.doubleValue
    let model = (layer?.value(forKeyPath: Self.across) as? NSNumber)?.doubleValue
    let shade = dim?.layer.presentation()?.opacity
    let rest = dim?.layer.opacity
    for key in running {
      layer?.removeAnimation(forKey: key)
      dim?.layer.removeAnimation(forKey: key)
    }
    var left = Remainder()
    if let shown, let model { left.box = CGFloat(shown - model) }
    if let shade, let rest { left.dim = Double(shade - rest) }
    return left
  }

  /// Takes the running slides off the drawer's view and the dim and leaves an action waiting for its frames to come:
  /// the view no longer moves as a drawer (the list comes to fill the window), so what a slide still added would stand
  /// it off its place.
  func stop() {
    for key in keys {
      box?.layer.removeAnimation(forKey: key)
      dim?.layer.removeAnimation(forKey: key)
    }
    keys = []
  }

  /// Runs `action` two display frames from now: the slide started in this update is then on the screen, and the work
  /// `action` starts on the main thread no longer holds it. One frame could still fall before this update's commit.
  /// A newer call runs the waiting action at once first, so none is lost.
  func after(_ action: @escaping @MainActor () -> Void) {
    finish()
    let pending = Pending(action)
    self.pending = pending
    pending.start()
  }

  /// Runs the action waiting for its frames at once, if one waits: the drawer it changes is going. A flip the lift
  /// asked for still lands then (a close), or its own guard refuses it (an open whose opening has ended).
  func finish() {
    let waiting = pending
    pending = nil
    waiting?.fire()
  }

  /// The action waiting for its frames; the display link holds it until it fires.
  @MainActor
  private final class Pending: NSObject {
    private var action: (@MainActor () -> Void)?
    private var frames = 2
    private var link: CADisplayLink?

    init(_ action: @escaping @MainActor () -> Void) {
      self.action = action
    }

    func start() {
      let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
      link.add(to: .main, forMode: .common)
      self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
      frames -= 1
      if frames <= 0 { fire() }
    }

    func fire() {
      let action = action
      drop()
      action?()
    }

    func drop() {
      link?.invalidate()
      link = nil
      action = nil
    }
  }
}

/// The dim over the session beside a drawer: a black view at `opacity`, so Core Animation can carry its fade with the
/// drawer's slide (`DrawerSlide`). Other changes of the opacity follow the SwiftUI animation of the update that makes
/// them. It takes no touches; the drawer's gestures stand on a clear shape over it.
struct DrawerDim: UIViewRepresentable {
  let opacity: Double
  let slide: DrawerSlide.Slide?
  let motion: DrawerSlide
  /// Names the dim's view for tests that tell two drawers' dims apart; it stays out of the accessibility tree.
  var identifier: String?

  func makeUIView(context: Context) -> DrawerDimView {
    let view = DrawerDimView()
    view.alpha = opacity
    view.accessibilityIdentifier = identifier
    return view
  }

  func updateUIView(_ view: DrawerDimView, context: Context) {
    if abs(Double(view.alpha) - opacity) > 0.0001 {
      context.animate { view.alpha = opacity }
    }
    if let slide, slide.id != view.slide {
      view.slide = slide.id
      motion.run(slide, dim: view)
    }
  }
}

final class DrawerDimView: UIView {
  /// The last slide started on this view.
  var slide = 0

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .black
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
#endif
