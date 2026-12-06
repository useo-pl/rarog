import CoreGraphics
import Foundation

// The fold tap guard: on a foldable phone a finger holding the device while it folds or unfolds lands on the screen,
// and a one-tap action under it (approve, answer, send) would fire. On a device with a hinge, the touch actions that
// send something (`FoldTapGuard.allowsTap`) are dropped while the hinge moves and for `FoldTapRule.hold` after the
// hinge moved, reached its rest or the window changed size. The rule is on the action's time: SwiftUI buttons do not
// expose the touch start, so a finger resting through a fold and lifted after the hold acts. Keys and the voice agent
// are never guarded. A device without a hinge (every device before iOS 27.1) never drops a tap. Logic without UIKit,
// tested on macOS; the hinge and the window size come from `FoldTapGuardScenes`. Owner: app shell.

/// One hinge reading: `UIHinge`'s status and angle (radians), as `UIHingeInteraction` delivers it.
public struct FoldHinge: Equatable, Sendable {
  public enum Status: Equatable, Sendable {
    case unknown, closed, partiallyOpen, fullyOpen
  }

  public var status: Status
  public var angle: Double

  public init(status: Status, angle: Double) {
    self.status = status
    self.angle = angle
  }

  /// Closed and fully open are where a hinge rests; the angle trembling there is no movement.
  var atRest: Bool { status == .closed || status == .fullyOpen }
}

/// When a touch action is dropped, fed with hinge readings and window sizes as they come.
public struct FoldTapRule: Sendable {
  /// How long after a fold a touch action is dropped.
  public static let hold: Duration = .milliseconds(600)
  /// The smallest turn of a hinge out of its rest that counts as movement: below it the angle only trembles, so a phone
  /// left half open takes taps.
  static let angleStep = 2 * Double.pi / 180

  /// A hinge reading came in this process: the device folds. Stays once set, also when the hinge leaves the hierarchy.
  private(set) var hasHinge = false
  /// The reading the next one is compared with: the start, or the last one that counted as movement.
  private var reference: FoldHinge?
  private var size: CGSize?
  private var trigger: ContinuousClock.Instant?

  public init() {}

  /// A hinge update; `nil`: the hinge left the hierarchy that provides it (the window moving to another screen counts
  /// as a fold). The first reading, and the first after a `nil`, is the start, not a fold.
  public mutating func hinge(_ reading: FoldHinge?, at now: ContinuousClock.Instant) {
    guard let reading else {
      if hasHinge { trigger = now }
      reference = nil
      return
    }
    hasHinge = true
    guard let reference else {
      self.reference = reading
      return
    }
    let moved = reading.status != reference.status
      || (!reading.atRest && abs(reading.angle - reference.angle) >= Self.angleStep)
    if moved {
      trigger = now
      self.reference = reading
    }
  }

  /// The window's size; a change on a device with a hinge is a fold (the system moves the window to the other screen
  /// or resizes it as the device opens). The first size is the start.
  public mutating func windowSize(_ size: CGSize, at now: ContinuousClock.Instant) {
    defer { self.size = size }
    guard hasHinge, let previous = self.size, previous != size else { return }
    trigger = now
  }

  /// A touch action at `now` acts.
  public func allowsTap(at now: ContinuousClock.Instant) -> Bool {
    guard hasHinge, let trigger else { return true }
    return trigger.duration(to: now) >= Self.hold
  }
}

/// The app's fold tap guard: the rule on the process's clock. Each guarded touch action asks ``allowsTap()`` first.
@MainActor
public final class FoldTapGuard {
  public static let shared = FoldTapGuard()

  private(set) var rule = FoldTapRule()
  /// The process's clock; a test holds it still so a fold it feeds keeps dropping taps however slow the test runs.
  var clock: () -> ContinuousClock.Instant

  init(clock: @escaping () -> ContinuousClock.Instant = FoldTapGuard.processClock) {
    self.clock = clock
  }

  nonisolated static func processClock() -> ContinuousClock.Instant { ContinuousClock().now }

  public func hingeChanged(_ reading: FoldHinge?) {
    rule.hinge(reading, at: clock())
  }

  public func windowSizeChanged(_ size: CGSize) {
    rule.windowSize(size, at: clock())
  }

  /// A touch action asks before it acts: `false` drops it.
  public func allowsTap() -> Bool {
    rule.allowsTap(at: clock())
  }

  /// Tests put the guard back to a device without a hinge, on the process's clock.
  func reset() {
    rule = FoldTapRule()
    clock = Self.processClock
  }
}
