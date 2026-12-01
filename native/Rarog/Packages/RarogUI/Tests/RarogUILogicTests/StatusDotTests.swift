import Foundation
import RarogCore
@testable import RarogUI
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
}
