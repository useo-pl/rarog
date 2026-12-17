import Foundation

// The right panel's drawer on a phone as plain values, tested on macOS: how far the box travels, where it stands
// under a finger, the drag that pushes it out and the gate on the panel's row taps during that drag. The view:
// `InspectorDrawer`. Owner: panel.

/// How far the drawer's box travels as it opens or closes: from where it stands, at the trailing edge of the safe
/// area, to past the screen's trailing edge with its shadow. Plain values, so the logic tests on macOS check it.
enum InspectorDrawerMotion {
  /// How far the box's shadow reaches beyond its edge (the CSS blur, twice the SwiftUI radius).
  static var shadowReach: Double { PaletteTokens.BoxRim.shadowBlur }

  /// The box's frame in a window `window` pt wide (the box and the screen inset on its trailing side): the panel's
  /// default width, cut as the list's drawer is, so a strip of the dimmed session stays beside it on a narrow phone
  /// (`ListDrawerMetrics`).
  static func frameWidth(window: Double) -> Double {
    Double(ListDrawerMetrics.width(window: CGFloat(window), ideal: CGFloat(InspectorModel.defaultWidth)))
  }

  /// The box's frame `width`, the safe area beside it and its shadow: the move's slow end then runs off screen, not
  /// beside the system strip a landscape phone keeps in its trailing safe area.
  static func travel(width: Double, trailingSafeArea: Double) -> Double {
    width + trailingSafeArea + shadowReach
  }

  /// The box's offset from its place while a finger swipes `inward`, leftward: it starts `travel` out, off
  /// screen, and comes in with the finger, never past its place and never back past the start.
  static func pulled(inward: CGFloat, travel: CGFloat) -> CGFloat {
    travel - ListDrawerPull.reveal(translation: inward, width: travel)
  }

  /// How much of its full depth the dim has with the box `offset` out of `travel`: none off screen, all in place.
  static func shade(offset: CGFloat, travel: CGFloat) -> Double {
    guard travel > 0 else { return 1 }
    return Double(1 - min(max(0, offset), travel) / travel)
  }

  /// How far into its own path a gesture starts that takes the box from a slide still under way, with the box
  /// `stands` out of its place on screen: a swipe's pull, which brings the box in from `travel` out, starts
  /// `travel - stands` in (``pulled(inward:travel:)``); a drag on the open drawer, which pushes the box out from its
  /// place, starts `stands` out. The gesture then moves the box on from where it stands instead of from its start.
  static func taken(stands: CGFloat, pull: Bool, travel: CGFloat) -> CGFloat {
    let stands = min(max(0, stands), travel)
    return pull ? travel - stands : stands
  }
}

/// Where the panel drawer's box stands as drawn: the session it stands open for (`nil` = closed), whether something
/// other than a slide moves it off its place (a finger, or a settle off screen after one), where its host carries it
/// across at rest (`0` = its place, the travel = off screen) and the dim's opacity.
struct InspectorDrawerDrawn: Equatable {
  let session: String?
  let held: Bool
  let place: CGFloat
  let dim: Double

  /// The slide that carries the box's host from here to `new` on screen when the open state flips with no lift waiting
  /// for it (`InspectorDrawer`): from `box` across, the host's own place being `0`, to `out` (`0` where an opening ends;
  /// the travel where a close ends, holding the host off screen until the box leaves it, because the host clips the
  /// box), and the dim from `dim` over its new opacity. `nil` = nothing slides: no flip, Reduce Motion, a flip that
  /// lands where the box already stands (the one a lift asked for, its own slide having put the box there), or a box
  /// that a finger or a settle moves on either side of the flip.
  func slide(to new: InspectorDrawerDrawn, reduceMotion: Bool) -> (box: CGFloat, dim: Double, out: CGFloat)? {
    guard (session == nil) != (new.session == nil), !held, !new.held, !reduceMotion else { return nil }
    guard abs(place - new.place) > 0.5 || abs(dim - new.dim) > 0.001 else { return nil }
    return (place, dim - new.dim, new.place)
  }
}

/// A drag on the open drawer (on the panel or the dimmed session) that pushes the box out under the finger. Its first
/// step settles its direction: a mostly vertical drag is the panel's scroll and never moves the box; a horizontal one
/// moves it by the finger's travel across from that step, so the box does not jump by the drag's starting distance.
/// Lifted at least ``ListDrawerPull/opens`` out, the drawer closes; shorter, the box goes back to its place. The
/// finger's travel from where it went down decides, less at most ``lead``: a first step that came late, after the main
/// thread was busy as the drag began, does not swallow the travel before it, so a flick still closes the drawer.
struct InspectorDrawerPush: Equatable {
  /// Where the finger stood across when the drag took its direction; `nil` = a vertical drag.
  let start: CGFloat?

  /// The most of the finger's travel before its first step that the lift leaves out: the distance the drawer's own
  /// drags wait for before their first step (the panel's and the list drawer's, `minimumDistance`). A drag on the dim
  /// begins sooner, so its first step on time counts from where it came. A first step the other way, away from the
  /// close, leaves nothing out: the finger brought back to where it touched down closes nothing.
  static var lead: CGFloat { 20 }

  init(first translation: CGSize) {
    start = abs(translation.width) > abs(translation.height) ? translation.width : nil
  }

  /// The box's offset from its place for the drag's `translation`; `nil` = the drag does not move the box.
  func offset(_ translation: CGSize, travel: CGFloat) -> CGFloat? {
    guard let start else { return nil }
    return ListDrawerPull.reveal(translation: translation.width - start, width: travel)
  }

  /// Whether the drawer closes when the finger lifts after `translation`. Under `reduceMotion` the box stays in place,
  /// so nothing jumps and the finger's whole travel across counts toward the threshold, as on the window's swipe.
  func closes(_ translation: CGSize, reduceMotion: Bool = false) -> Bool {
    guard let start else { return false }
    let before = reduceMotion ? 0 : min(max(start, 0), Self.lead)
    return ListDrawerPull.opensOnRelease(translation: translation.width - before)
  }
}

/// Keeps a drag on the open drawer from ending as a tap on the panel's row under the finger. A row is a button, and the
/// drag on the panel goes along with it (the panel's vertical scroll must keep working), so the lift would tap the row:
/// a short drag stays inside the row, a long one carries the row along with the box. Once the drag takes the
/// horizontal direction the rows' taps wait, and for ``linger`` after the lift, whichever of the two the system
/// delivers first. A plain tap never takes a direction, so it passes.
@MainActor
final class InspectorDrawerTapGate {
  static let linger: TimeInterval = 0.3
  private var dragging = false
  private var heldUntil = Date.distantPast

  /// A drag on the drawer took the horizontal direction.
  func hold() { dragging = true }

  /// The drag under way ended at `now` (lifted or cancelled); nothing happens without one.
  func release(at now: Date = Date()) {
    guard dragging else { return }
    dragging = false
    heldUntil = now.addingTimeInterval(Self.linger)
  }

  /// Whether a row's tap at `now` goes through.
  func passes(at now: Date = Date()) -> Bool {
    !dragging && now >= heldUntil
  }
}
