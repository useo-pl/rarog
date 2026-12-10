#if os(iOS)
import SwiftUI
#endif

/// Motion of the app: one curve for every move, its durations, and the Reduce Motion rule. Views ask for a move's
/// animation here and pass the setting in; they do not repeat the Reduce Motion rule themselves.
/// Plain values without SwiftUI, so the logic tests on macOS check the rule (`MotionTests`).
enum Motion {
  /// A cubic Bézier curve through (0, 0), the two control points and (1, 1).
  struct Curve: Equatable, Sendable {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double

    static let linear = Curve(x1: 0, y1: 0, x2: 1, y2: 1)
    /// The one curve of the app's moves: a quick start that settles softly.
    static let standard = Curve(x1: 0.32, y1: 0.72, x2: 0, y2: 1)
    /// The new state colour grows past its size and settles back.
    static let overshoot = Curve(x1: 0.34, y1: 1.56, x2: 0.64, y2: 1)
    static let easeIn = Curve(x1: 0.42, y1: 0, x2: 1, y2: 1)
    static let easeOut = Curve(x1: 0, y1: 0, x2: 0.58, y2: 1)
    static let easeInOut = Curve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
  }

  /// Duration, delay and curve of one move, in seconds.
  struct Timing: Equatable, Sendable {
    let duration: Double
    var delay: Double = 0
    var curve: Curve = .standard
  }

  enum Move: CaseIterable, Sendable {
    /// The list box and the panel coming in or going away.
    case surface
    /// The plate sliding under the chosen segment.
    case segmentPlate
    /// A card folding or unfolding.
    case cardCollapse
    /// A popover bubble coming in or going away.
    case bubble
    /// The current tab's plate moving to a near tab, and to a far one.
    case tabPlateShort
    case tabPlateLong
    /// Changing content: its opacity, and its shift by a few points.
    case contentFade
    case contentShift
    /// The state dot: the old colour fades, the new one grows, and the ring runs once on entering "waiting".
    case dotFadeOut
    case dotGrow
    case dotRing
    /// The ring of a fresh unread result: one half of its breath, from dim to bright or back, repeated while it lasts.
    case dotBreath
    /// A state colour changing in place, after the dot has started to fade (the tab's state square).
    case stateColor
  }

  /// The only animation under Reduce Motion: a short linear cross-fade.
  static let reducedFade = Timing(duration: 0.2, curve: .linear)

  /// The move's timing, or `nil` for no animation. Under Reduce Motion a move of place or size (a plate, a fold, a
  /// shift, the ring, the growing dot) stops, and so does a repeating breath; a move of presence or colour becomes the
  /// short cross-fade. The
  /// cross-fade animates opacity only: under Reduce Motion a view shows a surface or a bubble with an opacity
  /// transition instead of its move, because a timing alone would still animate position or scale.
  static func timing(for move: Move, reduceMotion: Bool) -> Timing? {
    if reduceMotion {
      switch move {
      case .segmentPlate, .tabPlateShort, .tabPlateLong, .cardCollapse, .contentShift, .dotRing, .dotGrow, .dotBreath:
        return nil
      case .surface, .bubble, .contentFade, .dotFadeOut, .stateColor:
        return reducedFade
      }
    }
    switch move {
    case .surface: return Timing(duration: 0.42)
    case .segmentPlate: return Timing(duration: 0.38)
    case .cardCollapse: return Timing(duration: 0.36)
    case .bubble: return Timing(duration: 0.32)
    case .tabPlateShort: return Timing(duration: 0.22)
    case .tabPlateLong: return Timing(duration: 0.34)
    case .contentFade: return Timing(duration: 0.24)
    case .contentShift: return Timing(duration: 0.36)
    case .dotFadeOut: return Timing(duration: 0.16, curve: .easeIn)
    case .dotGrow: return Timing(duration: 0.34, delay: 0.14, curve: .overshoot)
    case .dotRing: return Timing(duration: 0.9, delay: 0.22, curve: .easeOut)
    case .dotBreath: return Timing(duration: 1.5, curve: .easeInOut)
    case .stateColor: return Timing(duration: 0.2, delay: 0.14)
    }
  }

  /// Two contents swapping in one place (the card's branch line and its folded dots): the old one fades out in the
  /// first half of the content fade and the new one fades in after it, so the two never show on top of each other.
  /// `nil` when the content fade has no animation.
  static func swap(reduceMotion: Bool) -> (out: Timing, in: Timing)? {
    guard let fade = timing(for: .contentFade, reduceMotion: reduceMotion) else { return nil }
    let half = fade.duration / 2
    return (Timing(duration: half, delay: fade.delay, curve: fade.curve),
            Timing(duration: half, delay: fade.delay + half, curve: fade.curve))
  }
}

#if os(iOS)
extension Motion {
  /// The SwiftUI animation of a move, or `nil` for no animation (`withAnimation(nil)` changes at once).
  static func animation(for move: Move, reduceMotion: Bool) -> Animation? {
    timing(for: move, reduceMotion: reduceMotion).map(\.animation)
  }
}

extension Motion.Timing {
  var animation: Animation {
    Animation.timingCurve(curve.x1, curve.y1, curve.x2, curve.y2, duration: duration).delay(delay)
  }
}
#endif
