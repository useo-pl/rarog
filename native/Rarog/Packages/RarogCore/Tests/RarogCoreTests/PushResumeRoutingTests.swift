import Foundation
import RarogActivity
import RarogContract
@testable import RarogCore
import Testing

// What resumes the asleep voice conversation from outside the app's screens: the Resume address of its tile, read
// back to the value it carries and never a navigation link, and a notification tap judged by its kind, its session
// and the time the system delivered it against the moment of the sleep.
@Suite("resume routing: the tile's Resume address and the notification taps that resume")
struct PushResumeRoutingTests {
  static let value = "0b7e4d2a-5c1f-4e8a-9d3b-6f2a1c0e9b47"

  /// Catches a Resume address the app does not read back (the button would open the app and resume nothing): the
  /// tile's own address gives exactly its value.
  @Test("the tile's Resume address reads back to its value")
  func roundTrip() throws {
    let state = VoiceActivityAttributes.ContentState(
      kind: .conversation, phase: .asleep, scope: .allSessions, startedAt: Date(timeIntervalSince1970: 0),
      resume: VoiceActivityResumeKey(text: Self.value))
    let link = try #require(VoiceActivityPresentation(state).resumeLink)
    #expect(PushRouting.resumeValue(url: link) == Self.value)
  }

  /// Catches an address without a value, with more than one, of another host or scheme that still gives a value
  /// (the press of a forged or cut address would reach the resume entry), and a Resume address that navigates (it
  /// would wait in the store's pending links, which outlive a logout, with the bearer value).
  @Test("only rarog://resume/<one value> gives a value, and it is never a navigation link")
  func shapes() throws {
    let value = Self.value
    let cases: [(String, String?)] = [
      ("rarog://resume/\(value)", value),
      ("RAROG://resume/\(value)", value),
      ("rarog://resume", nil),
      ("rarog://resume/", nil),
      ("rarog://resume/\(value)/more", nil),
      ("rarog://session/\(value)", nil),
      ("rarog://list", nil),
      ("https://rarog.ai/resume/\(value)", nil),
      ("other://resume/\(value)", nil),
    ]
    for (text, expected) in cases {
      let url = try #require(URL(string: text))
      #expect(PushRouting.resumeValue(url: url) == expected, "\(text)")
    }
    for text in ["rarog://resume/\(value)", "rarog://resume", "rarog://resume/\(value)/more"] {
      #expect(PushRouting.link(url: try #require(URL(string: text))) == nil, "\(text)")
    }
  }

  static let sleep = Date(timeIntervalSince1970: 10_000)

  static func tap(_ kind: ApnsPushKind?, at delivered: Date, session: String? = "s1") -> PushTap {
    PushTap(kind: kind, target: session.map { PushTarget(sessionId: $0) }, deliveredAt: delivered, serial: 1)
  }

  /// Catches a tap that resumes the conversation from a notification it never slept through (delivered before the
  /// sleep, a clock in the future), from a kind that asks nothing of the user (`done` and the rest only navigate), or
  /// from a notification without a session: only a question, a permission or an error of a session, delivered after
  /// the sleep and not after now, resumes.
  @Test("a question, permission or error of a session delivered after the sleep resumes; nothing else does")
  func tapFilter() {
    let now = Self.sleep + 600
    let after = Self.sleep + 60
    for kind: ApnsPushKind in [.question, .permission, .error] {
      #expect(Self.tap(kind, at: after).resumes(asleepSince: Self.sleep, now: now), "\(kind)")
      #expect(Self.tap(kind, at: now).resumes(asleepSince: Self.sleep, now: now), "\(kind) delivered now")
      #expect(!Self.tap(kind, at: Self.sleep - 1).resumes(asleepSince: Self.sleep, now: now), "\(kind) before")
      #expect(!Self.tap(kind, at: Self.sleep).resumes(asleepSince: Self.sleep, now: now), "\(kind) at the sleep")
      #expect(!Self.tap(kind, at: now + 1).resumes(asleepSince: Self.sleep, now: now), "\(kind) in the future")
      #expect(!Self.tap(kind, at: after, session: nil).resumes(asleepSince: Self.sleep, now: now), "\(kind) no session")
    }
    let others = ApnsPushKind.allCases.filter { ![.question, .permission, .error].contains($0) }
    #expect(others.contains(.done))
    for kind in others {
      #expect(!Self.tap(kind, at: after).resumes(asleepSince: Self.sleep, now: now), "\(kind)")
    }
    #expect(!Self.tap(nil, at: after).resumes(asleepSince: Self.sleep, now: now), "an unknown kind")
  }
}
