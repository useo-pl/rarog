import Foundation
import RarogCore
@testable import RarogUI
import SwiftUI
import Testing

// The status dot of a list row changing its tone: what moves, and what stands under Reduce Motion. Owner: list.

@Suite("status dot: tone change")
struct StatusDotTests {
  private static func timing(_ move: Motion.Move, _ reduceMotion: Bool = false) -> Motion.Timing? {
    Motion.timing(for: move, reduceMotion: reduceMotion)
  }

  /// Catches the dot snapping to its new colour without the move, or moving on a change it does not have.
  @Test("old tone to new: the old colour shrinks to a point, the new one grows back; the same tone does nothing")
  func oldToneToNew() throws {
    let change = try #require(StatusDotChange(from: .waiting, to: .working, live: true, reduceMotion: false))
    #expect(change.outgoing == .shrink(try #require(Self.timing(.dotFadeOut))))
    #expect(change.incoming == .grow(try #require(Self.timing(.dotGrow))))
    #expect(StatusDotChange(from: .working, to: .working, live: true, reduceMotion: false) == nil)
  }

  /// Catches a ring on every change, which would make a busy list restless: only entering "waiting" calls the eye.
  @Test("the ring runs only on entering waiting")
  func ringOnlyOnEnteringWaiting() throws {
    let ring = try #require(Self.timing(.dotRing))
    for from in [StatusTone.working, .quiet, .unread, .failed, .backgroundWait] {
      let change = try #require(StatusDotChange(from: from, to: .waiting, live: true, reduceMotion: false))
      #expect(change.ring == ring, "\(from) to waiting")
    }
    for (from, to) in [(StatusTone.waiting, StatusTone.working), (.working, .unread), (.unread, .quiet),
                       (.working, .failed), (.quiet, .backgroundWait)] {
      let change = try #require(StatusDotChange(from: from, to: to, live: true, reduceMotion: false))
      #expect(change.ring == nil, "\(from) to \(to)")
    }
  }

  /// Catches motion under Reduce Motion: the colour changes by a short cross-fade, nothing scales and no ring runs.
  @Test("Reduce Motion: no shrink, no growth, no ring; the new colour cross-fades over the old one")
  func reduceMotionStandsStill() throws {
    let change = try #require(StatusDotChange(from: .working, to: .waiting, live: true, reduceMotion: true))
    #expect(change.outgoing == .stay)
    #expect(change.incoming == .fadeIn(Motion.reducedFade))
    #expect(change.ring == nil)
  }

  /// Catches every row ringing when the list comes back from the cache or a session regains contact: only a change
  /// seen live on both sides moves.
  @Test("a change from or into a frozen row stands still")
  func frozenStandsStill() {
    #expect(StatusDotChange(from: .working, to: .waiting, live: false, reduceMotion: false) == nil)
  }

  /// Catches a ring on a dot without a fresh result, a ring moving under Reduce Motion, and a breath that does not run
  /// both ways or loses its dim end.
  @Test("the fresh result ring: only for a pulsing dot, none under Reduce Motion, opacity between dim and bright")
  func freshResultRing() throws {
    #expect(FreshResultRing(pulses: false, reduceMotion: false) == nil)
    #expect(FreshResultRing(pulses: true, reduceMotion: true) == nil)
    #expect(FreshResultRing(pulses: false, reduceMotion: true) == nil)
    let ring = try #require(FreshResultRing(pulses: true, reduceMotion: false))
    #expect(ring.breath == Self.timing(.dotBreath))
    #expect(ring.breath.delay == 0, "the breath loops without a pause")
    #expect(FreshResultRing.dim > 0 && FreshResultRing.dim < FreshResultRing.bright && FreshResultRing.bright <= 1)
  }

  /// Catches a ring that touches the dot or lies under it, where it would read as a bigger dot.
  @Test("the ring stands apart from the dot, around it")
  func ringAroundTheDot() {
    let dot: CGFloat = 9
    let inner = FreshResultRing.diameter(dot: dot) - 2 * FreshResultRing.lineWidth
    #expect(inner > dot, "air between the dot and the ring")
  }

  /// Catches a hub drawn off the dot's centre line, where the threads' connector axis would miss it, or spilling out
  /// of its square into the row's text.
  @Test("the coordinator's hub fills its square, centred on the dot's axis")
  func hubCentredInItsSquare() {
    let side = CoordinatorHub.side
    for rect in [CGRect(x: 0, y: 0, width: side, height: side), CGRect(x: 20, y: 5, width: 28, height: 28)] {
      let box = CoordinatorHub().path(in: rect).boundingRect
      #expect(abs(box.midX - rect.midX) < 0.01, "\(rect): centred on the axis (\(box))")
      #expect(rect.insetBy(dx: -0.01, dy: -0.01).contains(box), "\(rect): inside its square (\(box))")
      #expect(box.height > rect.height * 0.7, "\(rect): fills its square (\(box))")
    }
  }
}
