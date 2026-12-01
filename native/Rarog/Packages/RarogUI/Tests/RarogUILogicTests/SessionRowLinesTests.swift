import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The lines of an agent row on the list: what the second line says and in which ink. Owner: list.

@Suite("agent row lines: the second line's text and ink")
struct SessionRowLinesTests {
  /// Catches the waiting detail standing as a third line under "waiting for permission · 1m" again: it is the second
  /// line, in the waiting colour, and the reader still hears the state word and the clock.
  @Test("a decision with a known detail: the detail is line 2, in the waiting ink; the sentence keeps word and clock")
  func waitingDetailIsLineTwo() throws {
    let session = Sample.session(
      state: "waiting-permission", extra: #""waitingFor":{"kind":"permission","tool":"Edit","text":"backup.conf"}"#)
    let row = SessionRowModel(session, ordinal: nil)
    let detail = try #require(row.waiting)
    #expect(!detail.isEmpty)
    #expect(row.detailLine(now: Sample.now) == detail)
    #expect(row.lineInk(quiet: false) == .state(.waiting))
    let spoken = row.spoken(now: Sample.now)
    #expect(spoken.contains(row.status.text) && spoken.contains(detail), "\(spoken)")
  }

  /// Catches an empty second line while the server has not said yet what the session waits for.
  @Test("a decision without a detail yet: line 2 is the state word and the clock")
  func waitingWithoutDetail() {
    let row = SessionRowModel(Sample.session(state: "waiting-question"), ordinal: nil)
    #expect(row.waiting == "")
    #expect(row.detailLine(now: Sample.now) == row.statusLine(now: Sample.now))
    #expect(row.lineInk(quiet: false) == .state(.waiting))
  }

  /// Catches a coloured "working" line or a grey failure: only the states that need a look colour the line.
  @Test("line 2 ink: waiting, failed and unread in their colour; working and calm muted; a quiet row idle")
  func lineInk() {
    let cases: [(state: String, extra: String, ink: SessionRowModel.LineInk)] = [
      ("error", "", .state(.failed)),
      ("limit-reached", "", .state(.failed)),
      ("waiting-input", "", .state(.unread)),
      ("running", "", .muted),
      ("resumable", "", .muted),
    ]
    for item in cases {
      let row = SessionRowModel(Sample.session(state: item.state, extra: item.extra), ordinal: nil)
      #expect(row.lineInk(quiet: false) == item.ink, "\(item.state)")
      #expect(row.detailLine(now: Sample.now) == row.statusLine(now: Sample.now), "\(item.state)")
    }
    let seen = SessionRowModel(Sample.session(state: "waiting-input", extra: #""seen":true"#), ordinal: nil)
    #expect(seen.quiet)
    #expect(seen.lineInk(quiet: true) == .idle)
    #expect(seen.lineInk(quiet: false) == .muted, "the open row beside the list keeps full ink")
  }

  /// Catches a frozen row showing an answer that may have been given at the desk: no detail without contact.
  @Test("a frozen decision: no detail, line 2 is the state word")
  func frozenDecision() {
    let session = Sample.session(
      state: "waiting-permission",
      extra: #""stale":true,"waitingFor":{"kind":"permission","tool":"Edit","text":"backup.conf"}"#)
    let row = SessionRowModel(session, ordinal: nil)
    #expect(row.detailLine(now: Sample.now) == row.statusLine(now: Sample.now))
  }
}

@Suite("agent row lines: the coordinator's second line")
@MainActor
struct CoordinatorRowLinesTests {
  /// Catches the thread count and the state dots both on the folded coordinator's line: the dots replace the count.
  @Test("a folded coordinator: line 2 without the thread count, the dots stand for it; unfolded it keeps the count")
  func foldedCoordinatorLine() throws {
    let state = CoordinatorRowModelTests.state()
    let folded = try #require(CoordinatorRowModelTests.row(CoordinatorRowModelTests.rows(state), "C"))
    #expect(folded.coordinator?.groups.isEmpty == false)
    let line = folded.detailLine(now: Sample.now)
    #expect(!line.contains(UICopy.coordinationThreadCount(2)), "\(line)")
    #expect(line == UICopy.list([folded.status.text, folded.clock(now: Sample.now)], .dot))
    let expanded = try #require(
      CoordinatorRowModelTests.row(CoordinatorRowModelTests.rows(state, expanded: true), "C"))
    #expect(expanded.detailLine(now: Sample.now).hasSuffix(UICopy.coordinationThreadCount(2)))
  }

  /// Catches the spelled-out groups of a folded coordinator ending in an ellipsis on one line: with Differentiate
  /// Without Color the line wraps at every text size; an ordinary row and the dots without words keep one line.
  @Test("line 2 wraps for a folded coordinator's groups in words and at accessibility sizes, otherwise one line")
  func wordsWrap() throws {
    let rows = CoordinatorRowModelTests.rows(CoordinatorRowModelTests.state())
    let folded = try #require(CoordinatorRowModelTests.row(rows, "C"))
    #expect(folded.secondLineWraps(accessibilitySize: false, words: true))
    #expect(!folded.secondLineWraps(accessibilitySize: false, words: false))
    let plain = SessionRowModel(Sample.session(state: "working"), ordinal: nil)
    #expect(!plain.secondLineWraps(accessibilitySize: false, words: true))
    #expect(plain.secondLineWraps(accessibilitySize: true, words: false))
  }

  /// Catches a calm group's count shouting like a waiting one: only what needs the owner takes its colour and weight.
  @Test("the dots on line 2: waiting and failed counts are hot, the others stay muted")
  func hotGroups() {
    let hot = CoordinationDotGroup.allCases.filter { CoordinatorRowModel.isHot($0) }
    #expect(hot == [.failed, .waiting])
  }

  /// Catches a thread row growing the waiting detail: a thread is its name and its state word.
  @Test("a waiting thread: line 2 is its state word alone, in the waiting ink")
  func threadLine() throws {
    let rows = CoordinatorRowModelTests.rows(CoordinatorRowModelTests.state(), expanded: true)
    let thread = try #require(CoordinatorRowModelTests.row(rows, "A"))
    #expect(thread.detailLine(now: Sample.now) == thread.status.text)
    #expect(thread.lineInk(quiet: false) == .state(.waiting))
  }
}
