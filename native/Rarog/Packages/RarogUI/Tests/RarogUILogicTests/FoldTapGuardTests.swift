import CoreGraphics
import Foundation
@testable import RarogUI
import Testing

// The fold tap guard (`FoldTapRule`): on a device with a hinge, a touch action within 600 ms of a fold or of a window
// size change is dropped, and so is one while the hinge keeps moving; a device without a hinge never drops a tap.
// Owner: app shell.

@Suite("fold tap guard: a touch during or right after a fold acts on nothing")
struct FoldTapGuardTests {
  private let start = ContinuousClock().now

  private func at(_ milliseconds: Int) -> ContinuousClock.Instant {
    start.advanced(by: .milliseconds(milliseconds))
  }

  private static let open = FoldHinge(status: .fullyOpen, angle: .pi)
  private static let closed = FoldHinge(status: .closed, angle: 0)

  private static func partly(_ degrees: Double) -> FoldHinge {
    FoldHinge(status: .partiallyOpen, angle: degrees * .pi / 180)
  }

  /// A rule that has seen the open hinge at 0 ms.
  private func restingOpen() -> FoldTapRule {
    var rule = FoldTapRule()
    rule.hinge(Self.open, at: at(0))
    return rule
  }

  @Test("the hinge leaves its rest: a tap 599 ms later is dropped, one 600 ms later acts")
  func boundaryAfterLeavingRest() {
    var rule = restingOpen()
    rule.hinge(Self.partly(150), at: at(1000))
    #expect(!rule.allowsTap(at: at(1599)))
    #expect(rule.allowsTap(at: at(1600)))
  }

  @Test("the first hinge reading is the start, not a fold: a tap right after it acts")
  func firstReadingIsNoTrigger() {
    var rule = FoldTapRule()
    rule.hinge(Self.open, at: at(0))
    #expect(rule.allowsTap(at: at(1)))
  }

  @Test("the hinge keeps moving: every turn of the angle starts the 600 ms again")
  func movingHingeDrops() {
    var rule = restingOpen()
    rule.hinge(Self.partly(170), at: at(1000))
    rule.hinge(Self.partly(140), at: at(1400))
    rule.hinge(Self.partly(100), at: at(1800))
    #expect(!rule.allowsTap(at: at(2000)), "still moving")
    #expect(!rule.allowsTap(at: at(2399)))
    #expect(rule.allowsTap(at: at(2400)))
  }

  @Test("the hinge reaches its rest: the 600 ms run from the arrival")
  func arrivalAtRestDrops() {
    var rule = restingOpen()
    rule.hinge(Self.partly(90), at: at(1000))
    rule.hinge(Self.closed, at: at(3000))
    #expect(!rule.allowsTap(at: at(3599)))
    #expect(rule.allowsTap(at: at(3600)))
  }

  @Test("a phone left half open acts once the hinge stops: partly open alone does not drop")
  func stillHalfOpenActs() {
    var rule = restingOpen()
    rule.hinge(Self.partly(100), at: at(1000))
    #expect(rule.allowsTap(at: at(1600)))
    // The angle trembles by less than the step: no movement.
    rule.hinge(Self.partly(100.5), at: at(5000))
    #expect(rule.allowsTap(at: at(5001)))
  }

  @Test("the angle trembling at rest is no fold")
  func angleAtRestIsNoTrigger() {
    var rule = restingOpen()
    rule.hinge(FoldHinge(status: .fullyOpen, angle: .pi - 0.2), at: at(1000))
    #expect(rule.allowsTap(at: at(1001)))
  }

  @Test("a slow fold counts: small turns add up to the step")
  func slowFoldAddsUp() {
    var rule = restingOpen()
    rule.hinge(Self.partly(120), at: at(0))
    rule.hinge(Self.partly(119), at: at(1000))
    #expect(rule.allowsTap(at: at(1001)), "1° is below the step")
    rule.hinge(Self.partly(117.5), at: at(2000))
    #expect(!rule.allowsTap(at: at(2001)), "2.5° from the last movement is a movement")
  }

  @Test("a window size change on a device with a hinge drops for 600 ms; the first size is the start")
  func windowSizeWithHinge() {
    var rule = restingOpen()
    rule.windowSize(CGSize(width: 669, height: 900), at: at(0))
    #expect(rule.allowsTap(at: at(1)))
    rule.windowSize(CGSize(width: 669, height: 900), at: at(500))
    #expect(rule.allowsTap(at: at(501)), "the same size is no change")
    rule.windowSize(CGSize(width: 402, height: 874), at: at(1000))
    #expect(!rule.allowsTap(at: at(1599)))
    #expect(rule.allowsTap(at: at(1600)))
  }

  @Test("no hinge: neither a window size change nor anything else drops a tap")
  func noHingeNeverDrops() {
    var rule = FoldTapRule()
    rule.windowSize(CGSize(width: 402, height: 874), at: at(0))
    rule.windowSize(CGSize(width: 874, height: 402), at: at(100))
    #expect(rule.allowsTap(at: at(101)))
    rule.hinge(nil, at: at(200))
    rule.windowSize(CGSize(width: 402, height: 874), at: at(300))
    #expect(rule.allowsTap(at: at(301)))
  }

  @Test("the hinge leaves the hierarchy on a hinged device: dropped for 600 ms, the next reading starts again")
  func hingeGoneOnHingeDevice() {
    var rule = restingOpen()
    rule.hinge(nil, at: at(1000))
    #expect(!rule.allowsTap(at: at(1599)))
    #expect(rule.allowsTap(at: at(1600)))
    rule.hinge(Self.closed, at: at(5000))
    #expect(rule.allowsTap(at: at(5001)), "a reading after the gap is a new start")
    rule.windowSize(CGSize(width: 402, height: 874), at: at(6000))
    rule.windowSize(CGSize(width: 669, height: 900), at: at(7000))
    #expect(!rule.allowsTap(at: at(7001)), "the device still has a hinge")
  }

  @MainActor
  @Test("the shared guard asks its clock: a held tap is dropped until the window passes")
  func guardUsesItsClock() {
    var now = at(0)
    let guardian = FoldTapGuard(clock: { now })
    guardian.hingeChanged(Self.open)
    now = at(1000)
    guardian.hingeChanged(Self.partly(150))
    now = at(1599)
    #expect(!guardian.allowsTap())
    now = at(1600)
    #expect(guardian.allowsTap())
  }
}
