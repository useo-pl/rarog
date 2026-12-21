import Foundation
@testable import RarogUI
import Testing

// The status pill beside the field's floating row: a tap widens it to the whole row and it narrows again by itself.

@Suite("status pill: expanding on a tap")
struct StatusPillExpansionTests {
  private let start = Date(timeIntervalSince1970: 1_000_000)

  private func shown(_ line: ActivityBand.Line = .activity) -> StatusPillExpansion {
    var pill = StatusPillExpansion()
    pill.show(line)
    return pill
  }

  @Test("a tap widens the pill and a second tap narrows it")
  func tapToggles() {
    var pill = shown()
    #expect(!pill.isExpanded)
    pill.tap(now: start)
    #expect(pill.isExpanded)
    pill.tap(now: start.addingTimeInterval(1))
    #expect(!pill.isExpanded)
  }

  @Test("a widened pill narrows by itself after 4 s")
  func narrowsAfterFourSeconds() {
    var pill = shown()
    pill.tap(now: start)
    #expect(pill.collapseAt == start.addingTimeInterval(4))
    pill.tick(now: start.addingTimeInterval(3.9))
    #expect(pill.isExpanded, "still wide just before")
    pill.tick(now: start.addingTimeInterval(4))
    #expect(!pill.isExpanded)
    #expect(pill.collapseAt == nil)
  }

  @Test("a line of another kind narrows it; the same line keeps it wide")
  func kindChange() {
    var pill = shown(.activity)
    pill.tap(now: start)
    pill.show(.activity)
    #expect(pill.isExpanded, "the activity row's text changed, the line is the same")
    pill.show(.dictation)
    #expect(!pill.isExpanded, "the recording took the pill")
    pill.tap(now: start)
    pill.show(.voiceAgent)
    #expect(!pill.isExpanded, "the conversation took the pill")
  }

  @Test("a line that goes away narrows it, and a tap without a line does nothing")
  func lineGone() {
    var pill = shown()
    pill.tap(now: start)
    pill.show(nil)
    #expect(!pill.isExpanded)
    pill.tap(now: start)
    #expect(!pill.isExpanded, "no pill to widen")
    pill.show(.activity)
    #expect(!pill.isExpanded, "the line comes back narrow")
  }
}
