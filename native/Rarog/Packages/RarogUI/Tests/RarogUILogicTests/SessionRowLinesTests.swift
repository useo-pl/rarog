import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The lines of an agent row on the list: the end of the first line (the owner-turn bar, the state word where it
// stands, the clock) and the second line, with their ink. Owner: list.

@Suite("agent row lines: one line, the clock at the end, a second line only for what needs words")
struct SessionRowLinesTests {
  /// One case of the row contract: the session, then what the row shows without Differentiate Without Color.
  struct Case: CustomTestStringConvertible, Sendable {
    let name: String
    let state: String
    var extra = ""
    var label = "zapis notatek"
    /// The second line's words (`SecondLine.text`); `nil` = a one-line row.
    let line2: String?
    /// The ink of the clock and of the second line's lead.
    let ink: SessionRowModel.LineInk
    var ownerTurn = false
    var testDescription: String { name }
  }

  static let subagent = #""activity":{"kind":"tool","delegation":"agents","summary":"Task 1.1 capability map"}"#
  static let workflow = #""backgroundTasks":[{"id":"w","kind":"workflow","description":"sidebar-rows","run":"#
    + #"{"phases":["Plan","Implementacja","Review","Poprawki"],"agents":[{"id":"1","phase":"Plan","done":true},"#
    + #"{"id":"2","phase":"Implementacja","done":false}]}}]"#

  static let cases: [Case] = [
    Case(name: "idle, short name: one line, dimmed", state: "waiting-input", extra: #""seen":true"#, line2: nil,
         ink: .muted),
    Case(name: "working without a delegation: one line", state: "running", line2: nil, ink: .muted),
    Case(name: "working with a subagent: the stage on line 2", state: "running", extra: subagent,
         line2: "subagent: Task 1.1 capability map", ink: .muted),
    Case(name: "a workflow: phase and name on line 2", state: "running", extra: workflow,
         line2: "faza 2/4 Implementacja · sidebar-rows", ink: .muted),
    Case(name: "waiting for permission: the detail on line 2, in the waiting ink", state: "waiting-permission",
         extra: #""waitingFor":{"kind":"permission","tool":"Shell","text":"pnpm test"}"#,
         line2: "zgoda: Shell · pnpm test", ink: .state(.waiting)),
    Case(name: "your turn on an idle row: one line with the bar", state: "waiting-input",
         extra: #""seen":true,"ownerTurn":true"#, line2: nil, ink: .muted, ownerTurn: true),
    Case(name: "an unread result: one line, the unread ink, no done", state: "waiting-input", line2: nil,
         ink: .state(.unread)),
    Case(name: "a failure: its word on line 2, in the failed ink", state: "error", line2: "błąd", ink: .state(.failed)),
    Case(name: "a long name with a subagent: the stage on line 2", state: "running", extra: subagent,
         label: "przegląd całej listy agentów i nowego układu wierszy w jednej linii",
         line2: "subagent: Task 1.1 capability map", ink: .muted),
  ]

  /// Catches the words of work and of a result coming back on screen, a stage or a decision detail missing from the
  /// second line, an empty second line under a calm row, the clock missing from the first line's end, and a clock or
  /// a lead in the wrong ink.
  @Test("the contract cases: line 2, the clock at the end of line 1, the ink", arguments: cases)
  func contractCases(_ item: Case) {
    let row = SessionRowModel(
      Sample.session(label: item.label, state: item.state, extra: item.extra, activityAgo: 660), ordinal: nil)
    #expect(row.secondLine()?.text == item.line2)
    let tail = row.lineTail(now: Sample.now, words: false)
    #expect(tail.word == nil, "no state word on line 1 without Differentiate Without Color")
    #expect(!tail.clock.isEmpty && tail.clock == row.clock(now: Sample.now))
    #expect(tail.ownerTurn == item.ownerTurn)
    #expect(row.lineInk(quiet: false) == item.ink)
    // The reader still hears the state word, whatever stands on screen.
    #expect(row.spoken(now: Sample.now).contains(row.status.text))
  }

  /// Catches an idle row losing its dimmed ink on the clock.
  @Test("an idle row's clock and line take the idle ink while it is dimmed")
  func idleInk() {
    let row = SessionRowModel(Sample.session(state: "waiting-input", extra: #""seen":true"#), ordinal: nil)
    #expect(row.quiet && row.lineInk(quiet: true) == .idle)
  }

  /// Catches a word of work or of a result left on line 2, or a word that should stay leaving the screen.
  @Test("which state words stay on the row and which leave it", arguments: [
    ("running", "", false), ("starting", "", false), ("waiting-input", "", false),
    ("waiting-input", #""seen":true"#, false), ("waiting-input", #""seen":true,"seenBy":"voice-agent""#, false),
    ("done", "", false), ("waiting-input", #""backgroundTasks":[{"id":"t","kind":"command"}]"#, false),
    ("error", "", true), ("limit-reached", "", true), ("interrupted", "", true), ("resumable", "", true),
    ("unsupported", "", true), ("waiting-permission", "", true), ("waiting-question", "", true),
  ])
  func wordsThatStay(_ sample: (state: String, extra: String, stays: Bool)) {
    let row = SessionRowModel(Sample.session(state: sample.state, extra: sample.extra), ordinal: nil)
    #expect(row.status.staysOnRow == sample.stays, "\(row.status.text)")
    #expect((row.secondLine()?.lead == row.status.text) == sample.stays, "\(row.status.text)")
  }

  /// Catches the stuck word leaving the screen, or the stage line under it disappearing: both stand on line 2.
  @Test("stuck on a command: the word and the subagent stage on line 2, the hourglass before the stage")
  func stuckWithStage() throws {
    let agent = #""backgroundTasks":[{"id":"a","kind":"agent","description":"Coverage","#
      + #""waitingSince":"2026-10-03T08:00:00.000Z","ownTasks":[{"id":"a-c","command":"sleep 9999"}],"#
      + #""ownCommandWait":"stuck"}]"#
    let row = SessionRowModel(Sample.session(state: "waiting-input", extra: #""seen":true,"# + agent), ordinal: nil)
    let line = try #require(row.secondLine())
    #expect(line.lead == UICopy.stuckOnCommand && line.stage == "subagent · Coverage" && row.hourglass != nil)
    #expect(line.text == "wisi na komendzie · subagent · Coverage")
  }

  /// Catches the state word missing before the clock under Differentiate Without Color, a word that stays doubled on
  /// line 1, and the decision word doubled next to its detail.
  @Test("Differentiate Without Color: the word that left comes back before the clock; a word that stays does not")
  func wordsComeBack() {
    let working = SessionRowModel(Sample.session(state: "running"), ordinal: nil)
    #expect(working.lineTail(now: Sample.now, words: true).word == "pracuje")
    let background = SessionRowModel(
      Sample.session(state: "done", extra: #""backgroundTasks":[{"id":"t","kind":"command"}]"#), ordinal: nil)
    #expect(background.lineTail(now: Sample.now, words: true).word == "pracuje w tle")
    let failed = SessionRowModel(Sample.session(state: "error"), ordinal: nil)
    #expect(failed.lineTail(now: Sample.now, words: true).word == nil && failed.secondLine()?.lead == "błąd")
    let permission = SessionRowModel(Sample.session(
      state: "waiting-permission", extra: #""waitingFor":{"kind":"permission","tool":"Shell","text":"pnpm test"}"#),
      ordinal: nil)
    #expect(permission.lineTail(now: Sample.now, words: true).word == nil)
  }

  /// Catches an empty second line while the server has not said yet what the session waits for, and a frozen row
  /// showing a detail that may have been answered at the desk.
  @Test("a decision without its detail, or frozen: line 2 is the state word")
  func decisionWithoutDetail() {
    let fresh = SessionRowModel(Sample.session(state: "waiting-question"), ordinal: nil)
    #expect(fresh.waiting == "" && fresh.secondLine()?.text == "czeka na odpowiedź")
    let frozen = SessionRowModel(Sample.session(
      state: "waiting-permission",
      extra: #""stale":true,"waitingFor":{"kind":"permission","tool":"Edit","text":"backup.conf"}"#), ordinal: nil)
    #expect(frozen.secondLine()?.text == frozen.status.text)
  }

  /// Catches the bar's words leaking into the state word the tabs, the search, the Inbox and the detail read.
  @Test("your turn: a bar at the end of line 1, no words of it in the state word; none on a frozen row")
  func ownerTurnTail() {
    let live = SessionRowModel(
      Sample.session(state: "waiting-input", extra: #""seen":true,"ownerTurn":true"#), ordinal: nil)
    #expect(live.lineTail(now: Sample.now, words: false).ownerTurn && live.status.text == "bezczynna")
    let frozen = SessionRowModel(
      Sample.session(state: "waiting-input", extra: #""seen":true,"ownerTurn":true"#), ordinal: nil, listStale: true)
    #expect(!frozen.lineTail(now: Sample.now, words: false).ownerTurn)
  }
}

@Suite("agent row lines: the coordinator and its threads")
@MainActor
struct CoordinatorRowLinesTests {
  /// Catches the thread count and the state dots both on the folded coordinator's line, and the dots missing.
  @Test("a folded coordinator: its dots alone make line 2; unfolded, the thread count does")
  func foldedCoordinatorLine() throws {
    let state = CoordinatorRowModelTests.state()
    let folded = try #require(CoordinatorRowModelTests.row(CoordinatorRowModelTests.rows(state), "C"))
    let line = try #require(folded.secondLine(), "the coordinator is idle: its dots alone make the line")
    #expect(line.dots == [CoordinationDotCount(group: .waiting, count: 2)] && line.threads == nil && line.lead == nil)
    let expanded = try #require(
      CoordinatorRowModelTests.row(CoordinatorRowModelTests.rows(state, expanded: true), "C"))
    #expect(expanded.secondLine()?.text == UICopy.coordinationThreadCount(2))
    #expect(!expanded.lineTail(now: Sample.now, words: false).clock.isEmpty, "the clock stands before the chevron")
  }

  /// Catches the thread count replacing what stands before it instead of ending the line.
  @Test("the thread count ends the line after a decision's detail")
  func countAfterDetail() throws {
    var state = CoordinatorRowModelTests.state()
    state.sessions["C"] = Sample.session(
      id: "C", label: "Coordinator", state: "waiting-permission",
      extra: #""coordination":{"role":"coordinator","threads":2},"#
        + #""waitingFor":{"kind":"permission","tool":"Shell","text":"pnpm test"}"#, createdAgo: 900)
    let row = try #require(CoordinatorRowModelTests.row(CoordinatorRowModelTests.rows(state, expanded: true), "C"))
    #expect(row.secondLine()?.text == UICopy.list(["zgoda: Shell · pnpm test", UICopy.coordinationThreadCount(2)], .dot))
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

  /// Catches a thread row growing a second line or a clock, a word that stays leaving it, and a word of work or of a
  /// result standing on it without Differentiate Without Color.
  @Test("a thread row: one line, a word that stays at its end in the state ink, no clock")
  func threadLine() throws {
    let rows = CoordinatorRowModelTests.rows(CoordinatorRowModelTests.state(), expanded: true)
    let waiting = try #require(CoordinatorRowModelTests.row(rows, "A"))
    #expect(waiting.secondLine() == nil)
    #expect(waiting.lineTail(now: Sample.now, words: false) == .init(ownerTurn: false, word: waiting.status.text,
                                                                     clock: ""))
    #expect(waiting.lineInk(quiet: false) == .state(.waiting))
    let ready = try #require(CoordinatorRowModelTests.row(rows, "B"))
    #expect(ready.lineTail(now: Sample.now, words: false).word == UICopy.coordinationStateReadyToMerge)
    let idle = CoordinatorRowModelTests.state(ready: false)
    let calm = try #require(CoordinatorRowModelTests.row(CoordinatorRowModelTests.rows(idle, expanded: true), "B"))
    #expect(calm.lineTail(now: Sample.now, words: false).word == nil)
    #expect(calm.lineTail(now: Sample.now, words: true).word == calm.status.text)
    #expect(calm.secondLine() == nil)
  }
}
