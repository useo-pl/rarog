import CoreGraphics
import Foundation
import RarogCore
@testable import RarogUI
import Testing

// The jump pill of the session list: which agents count above and below the visible part, rows and collapsed cards,
// and where a tap scrolls. Texts: `ListJumpPillCopyTests`. Owner: list.

@Suite("list jump pill: agents off screen")
struct ListJumpPillTests {
  private typealias Pill = ListJumpPill
  private typealias Row = ListJumpPill.Row

  /// Rows 60 pt high, one after another from 0; a project header first.
  private static func frames(_ rows: [Row]) -> [Pill.Span] {
    rows.indices.map { Pill.Span(minY: CGFloat($0) * 60, maxY: CGFloat($0) * 60 + 60) }
  }

  /// A 300 pt visible part without insets, scrolled to `offset`.
  private static func viewport(
    offset: CGFloat = 0, height: CGFloat = 300, insetTop: CGFloat = 0, insetBottom: CGFloat = 0
  ) -> Pill.Viewport {
    Pill.Viewport(
      offset: offset, boundsHeight: height, contentHeight: 5000, insetTop: insetTop, insetBottom: insetBottom)
  }

  private static let pills = Pill.PillHeights(above: 44, below: 44)

  /// `count` rows: a header, then quiet sessions "s1"…, with the states from `states` by row index; the indices in
  /// `headers` are expanded project headers instead ("/h4"), which never count.
  private static func rows(_ count: Int, _ states: [Int: StatusTone], headers: Set<Int> = []) -> [Row] {
    [Row.project("/p")] + (1..<count).map { index in
      headers.contains(index)
        ? Row.project("/h\(index)")
        : Row.session("s\(index)", tone: states[index] ?? .quiet, name: "name \(index)")
    }
  }

  private func evaluate(
    _ rows: [Row], frames: [Pill.Span]? = nil, applied: [ProjectTreeID]? = nil, items: Int? = nil,
    viewport: Pill.Viewport = Self.viewport(), pills: Pill.PillHeights = Self.pills
  ) -> Pill.Result? {
    let spans = frames ?? Self.frames(rows)
    return Pill.evaluate(
      rows: rows, applied: applied ?? rows.map(\.id), items: items ?? rows.count,
      frame: { spans.indices.contains($0) ? spans[$0] : nil }, viewport: viewport, pillHeights: pills)
  }

  /// The aggregate of a project's sessions in these states (`running`, `waiting-permission`, `error`, `waiting-input`
  /// unread, `done`).
  private static func aggregate(_ states: [String]) -> ProjectCardAggregate {
    ProjectCardAggregate(states.enumerated().map { index, state in
      Sample.session(id: "agg\(index)", state: state)
    })
  }

  @Test("one agent row under the visible part: below 1 with its name, the target is that row; nothing above")
  func oneBelow() throws {
    // The row over the edge is an expanded header: it never counts, also under the pill.
    let result = try #require(evaluate(Self.rows(6, [5: .waiting], headers: [4])))
    #expect(result.below == Pill.Side(waiting: 1, name: "name 5", target: .session("s5")))
    #expect(result.above == nil)
  }

  @Test("agents off screen that need the human count, idle ones do not; the states stay apart, the target is urgent")
  func bothSides() throws {
    let rows = Self.rows(13, [1: .unread, 11: .waiting, 12: .failed])
    let result = try #require(evaluate(rows, viewport: Self.viewport(offset: 300)))
    // Below: rows 10–12 off screen and row 9 under the pill; above: rows 1–4 off screen and row 5 under the pill.
    // Below the waiting agent, the idle row before it counts nothing; above only the unread agent counts, with its
    // name.
    #expect(result.below == Pill.Side(waiting: 1, failed: 1, target: .session("s11")))
    #expect(result.above == Pill.Side(unread: 1, name: "name 1", target: .session("s1")))
  }

  @Test("an agent row visible whole just above the bottom edge, nothing below: no pill (pass 1)")
  func wholeAboveEdge() throws {
    let result = try #require(evaluate(Self.rows(5, [4: .waiting])))
    #expect(result == .none, "the row spans 240…300 in a 0…300 visible part")
  }

  @Test("the same row plus agents under the visible part: the covered row counts; the target stands off screen")
  func coveredRowCounts() throws {
    let result = try #require(evaluate(Self.rows(9, [4: .waiting, 7: .failed])))
    // The covered waiting row is on screen, so the target is the failed row off screen, not the covered one.
    #expect(result.below == Pill.Side(waiting: 1, failed: 1, target: .session("s7")))
    #expect(result.above == nil)
  }

  @Test("under the pill means not on screen without its band: 48 of 60 pt above the band stays, 28 of 60 pt counts")
  func bandBoundary() throws {
    // The band of a 44 pt pill is its touch frame, which stands on the edge: the visible part without it runs
    // 0…256.
    let rows = Self.rows(9, [3: .waiting, 7: .failed], headers: [4])
    var frames = Self.frames(rows)
    frames[3] = Pill.Span(minY: 220, maxY: 280)
    #expect(try #require(evaluate(rows, frames: frames)).below?.count(.waiting) == 0, "36 pt above the band: visible")
    frames[3] = Pill.Span(minY: 230, maxY: 290)
    #expect(try #require(evaluate(rows, frames: frames)).below?.count(.waiting) == 1, "26 pt above the band: covered")
  }

  @Test("a tall pill in a short visible part covers a row whose center lies in the other half: it still counts")
  func tallPillCoversOtherHalf() throws {
    let span = { (minY: CGFloat, maxY: CGFloat) in Pill.Span(minY: minY, maxY: maxY) }
    let rows = Self.rows(3, [1: .waiting, 2: .failed])
    let below = try #require(evaluate(
      rows, frames: [span(0, 44), span(44, 104), span(164, 224)], viewport: Self.viewport(height: 160),
      pills: Pill.PillHeights(above: 44, below: 100)))
    #expect(below.below == Pill.Side(waiting: 1, failed: 1, name: nil, target: .session("s2")))
    #expect(below.above == nil)

    let mirrored = Self.rows(3, [1: .failed, 2: .waiting])
    let above = try #require(evaluate(
      mirrored, frames: [span(0, 60), span(136, 196), span(256, 316)],
      viewport: Self.viewport(offset: 200, height: 160),
      pills: Pill.PillHeights(above: 100, below: 44)))
    #expect(above.above == Pill.Side(waiting: 1, failed: 1, name: nil, target: .session("s1")))
    #expect(above.below == nil)
  }

  @Test("the pill stands its edge gap from the edge: the band is the gap, the capsule and the frame's air under it")
  func bandOfMovedPill() throws {
    // A one-line capsule 36 pt high in its 44 pt frame: the frame stands 4 pt nearer the edge than the capsule, and the
    // band is the frame's offset and the frame.
    let band = Pill.band(capsule: 36, minFrame: 44)
    #expect(Pill.frameOffset(capsule: 36, minFrame: 44) + (44 - 36) / 2 == Pill.edgeGap, "the capsule at the gap")
    #expect(band == Pill.edgeGap + 36 + 4)
    // A two-line capsule taller than the frame: the frame is the capsule, at the gap itself.
    #expect(Pill.band(capsule: 60, minFrame: 44) == Pill.edgeGap + 60)
    // Below the visible part 0…300 a waiting row whose middle lies just inside the band counts; just outside it, not.
    let rows = Self.rows(9, [1: .unread, 3: .waiting])
    var frames = Self.frames(rows)
    frames[1] = Pill.Span(minY: 500, maxY: 560)
    let pills = Pill.PillHeights(above: 44, below: band)
    let edge = 300 - band
    frames[3] = Pill.Span(minY: edge - 31, maxY: edge + 29)
    #expect(try #require(evaluate(rows, frames: frames, pills: pills)).below?.count(.waiting) == 0, "visible over the band")
    frames[3] = Pill.Span(minY: edge - 29, maxY: edge + 31)
    #expect(try #require(evaluate(rows, frames: frames, pills: pills)).below?.count(.waiting) == 1, "covered by the band")
  }

  @Test("each side's band uses that side's pill height")
  func bandPerSide() throws {
    // Above: an unread row far over the visible part, a waiting row at 10…70 just under the top edge of 0…300.
    let rows = Self.rows(9, [1: .unread, 2: .waiting])
    var frames = Self.frames(rows)
    frames[1] = Pill.Span(minY: -400, maxY: -340)
    frames[2] = Pill.Span(minY: 10, maxY: 70)
    let short = try #require(evaluate(rows, frames: frames, pills: Pill.PillHeights(above: 12, below: 44)))
    #expect(short.above?.count == 1, "band 0…20: the row is visible")
    let tall = try #require(evaluate(rows, frames: frames, pills: Pill.PillHeights(above: 80, below: 44)))
    #expect(tall.above?.count == 2, "band 0…88: the row is covered")
    #expect(tall.above?.target == .session("s1"), "the target stays the row off screen")
  }

  @Test("an agent row visible by half does not count; visible by 40 percent it does")
  func halfVisible() throws {
    let rows = Self.rows(6, [5: .waiting], headers: [4])
    var frames = Self.frames(rows)
    frames[4] = Pill.Span(minY: 210, maxY: 270)
    frames[5] = Pill.Span(minY: 270, maxY: 330)
    #expect(try #require(evaluate(rows, frames: frames)) == .none, "30 of 60 pt in the visible part")
    frames[4] = Pill.Span(minY: 216, maxY: 276)
    frames[5] = Pill.Span(minY: 276, maxY: 336)
    #expect(
      try #require(evaluate(rows, frames: frames)).below
        == Pill.Side(waiting: 1, name: "name 5", target: .session("s5")),
      "24 of 60 pt in the visible part")
  }

  @Test("a 500 pt row that fills the whole visible part is on screen")
  func tallRowOnScreen() throws {
    let rows = Self.rows(2, [1: .waiting])
    let frames = [Pill.Span(minY: -160, maxY: -100), Pill.Span(minY: -100, maxY: 400)]
    #expect(try #require(evaluate(rows, frames: frames)) == .none)
  }

  @Test("a visible part of zero or negative height: no pill on either side")
  func emptyVisiblePart() throws {
    let rows = Self.rows(8, [6: .waiting, 1: .failed])
    #expect(try #require(evaluate(rows, viewport: Self.viewport(height: 120, insetTop: 60, insetBottom: 60))) == .none)
    #expect(try #require(evaluate(rows, viewport: Self.viewport(height: 100, insetTop: 60, insetBottom: 60))) == .none)
  }

  @Test("working and background-wait rows off screen count without a named state; the idle rows count nothing")
  func workingRowsCountWithoutState() throws {
    let rows = Self.rows(10, [6: .working, 7: .working, 8: .quiet, 9: .backgroundWait])
    let below = try #require(evaluate(rows)?.below)
    #expect(below == Pill.Side(working: 3, target: .session("s6")), "rows 4, 5 and 8 idle")
    #expect(UICopy.listJumpSegments(below, .below, language: .en).map(\.text).joined() == "3 below ↓")
  }

  @Test("no waiting or failed agent off screen: the nearest counted row past the edge is the target, never an idle one")
  func nearestTarget() throws {
    // An unread result is not preferred over work: it counts like a working row.
    let rows = Self.rows(16, [1: .working, 2: .unread, 3: .unread, 12: .unread, 13: .working, 15: .unread])
    let result = try #require(evaluate(rows, viewport: Self.viewport(offset: 360)))
    #expect(result.below == Pill.Side(unread: 2, working: 1, target: .session("s12")), "past idle row 11")
    #expect(result.above == Pill.Side(unread: 2, working: 1, target: .session("s3")), "past idle rows 4 and 5")
  }

  @Test("below: quiet and unread rows first, a failed one further down: the target is the failed row")
  func urgentBelowBeforeNearest() throws {
    // Rows 5–9 off screen, row 4 under the pill.
    let failed = try #require(evaluate(Self.rows(10, [6: .unread, 8: .failed]))?.below)
    #expect(failed == Pill.Side(failed: 1, unread: 1, target: .session("s8")))
    let first = try #require(evaluate(Self.rows(10, [7: .waiting, 9: .failed]))?.below)
    #expect(first.target == .session("s7"), "the nearest of the waiting and failed rows")
  }

  @Test("above: the target is the last waiting or failed row over the visible part, past quiet and unread rows")
  func urgentAboveBeforeNearest() throws {
    // Visible 300…600: rows 1–4 off screen above, row 5 under the pill.
    let rows = Self.rows(10, [1: .failed, 2: .waiting, 3: .unread])
    let result = try #require(evaluate(rows, viewport: Self.viewport(offset: 300)))
    #expect(result.above == Pill.Side(waiting: 1, failed: 1, unread: 1, target: .session("s2")))
    #expect(result.below == nil)
  }

  @Test("a failed agent inside a collapsed card past a working row: the target is the card's header")
  func urgentInCollapsedCard() throws {
    let rows: [Row] = [
      .project("/a"), .session("a1", tone: .quiet, name: "a1"), .session("a2", tone: .quiet, name: "a2"),
      .session("a3", tone: .quiet, name: "a3"), .project("/b"), .session("b1", tone: .quiet, name: "b1"),
      .session("b2", tone: .working, name: "b2"), .project("/c", folded: Self.aggregate(["running", "error"])),
    ]
    let below = try #require(evaluate(rows)?.below)
    #expect(below == Pill.Side(failed: 1, working: 2, target: .project("/c")))
  }

  @Test("a failed thread behind a quiet folded coordinator past a working row: the target is the coordinator's row")
  func urgentBehindFoldedCoordinator() throws {
    let rows: [Row] = [
      .project("/a"), .session("a1", tone: .quiet, name: "a1"), .session("a2", tone: .quiet, name: "a2"),
      .session("a3", tone: .quiet, name: "a3"), .project("/b"), .session("b1", tone: .working, name: "b1"),
      Row(id: .session("C"), tone: .quiet, name: "C", threads: [CoordinationDotCount(group: .failed, count: 1)]),
    ]
    let below = try #require(evaluate(rows)?.below)
    #expect(below == Pill.Side(failed: 1, working: 1, target: .session("C")))
  }

  @Test("a collapsed card under the visible part counts its agents but the idle ones; the target is its header")
  func collapsedCardBelow() throws {
    let rows: [Row] = [
      .project("/a"), .session("a1", tone: .working, name: "a1"), .session("a2", tone: .quiet, name: "a2"),
      .session("a3", tone: .quiet, name: "a3"), .project("/b"),
      .project("/c", folded: Self.aggregate(["error", "waiting-permission", "running", "done"])),
    ]
    let result = try #require(evaluate(rows))
    #expect(result.below == Pill.Side(waiting: 1, failed: 1, working: 1, target: .project("/c")), "no name: a card")
    #expect(result.above == nil)
  }

  @Test("four project cards, the last two collapsed under the visible part: 2 below · 1 failed, target the first card")
  func referenceListAtTop() throws {
    let rows: [Row] = [
      .project("/homelab"),
      .session("bench", tone: .working, name: "Benchmark DNS resolvers"),
      .session("rotate", tone: .waiting, name: "Rotate backup keys"),
      .session("caddy", tone: .quiet, name: "Tidy Caddy config"),
      .project("/atlas"),
      .session("release", tone: .working, name: "Onboarding release"),
      .session("copy", tone: .waiting, name: "onboarding-copy"),
      .session("signup", tone: .working, name: "signup-form"),
      .session("pricing", tone: .working, name: "pricing-table"),
      .session("links", tone: .quiet, name: "docs-links"),
      .session("badges", tone: .working, name: "Update the README badges"),
      .session("codes", tone: .quiet, name: "Review the API error codes"),
      .project("/notes-app", folded: Self.aggregate(["error", "waiting-input"])),
      .project("/invoices", folded: Self.aggregate(["done"])),
    ]
    // Everything to the end of the second card is on screen; the collapsed cards stand under the edge. The failed and
    // the unread agent count; the card of one done agent counts nothing.
    let result = try #require(evaluate(rows, viewport: Self.viewport(height: 740)))
    let below = try #require(result.below)
    #expect(below.target == .project("/notes-app"))
    #expect(below.count == 2 && below.failed == 1 && below.waiting == 0)
    #expect(UICopy.listJumpSegments(below, .below, language: .en).map(\.text).joined() == "2 below ↓ · 1 failed")
    #expect(result.above == nil)
  }

  @Test("the same list expanded and scrolled: a working and a waiting row over the edge give 2 above · 1 waiting")
  func referenceListScrolled() throws {
    let rows: [Row] = [
      .project("/homelab"),
      .session("bench", tone: .working, name: "Benchmark DNS resolvers"),
      .session("rotate", tone: .waiting, name: "Rotate backup keys"),
      .session("caddy", tone: .quiet, name: "Tidy Caddy config"),
      .project("/atlas"),
      .session("release", tone: .working, name: "Onboarding release"),
      .session("copy", tone: .waiting, name: "onboarding-copy"),
      .session("signup", tone: .working, name: "signup-form"),
      .session("pricing", tone: .working, name: "pricing-table"),
      .session("links", tone: .quiet, name: "docs-links"),
      .session("badges", tone: .working, name: "Update the README badges"),
      .session("codes", tone: .quiet, name: "Review the API error codes"),
      .project("/notes-app"),
      .session("flaky", tone: .failed, name: "Fix flaky sync test"),
      .session("spec", tone: .unread, name: "Offline sync spec"),
      .project("/invoices"),
      .session("export", tone: .quiet, name: "Export the Q4 invoices"),
    ]
    // Scrolled to the end: the third row of the first card stands just under the top pill's band.
    let result = try #require(evaluate(rows, viewport: Self.viewport(offset: 160, height: 860)))
    let above = try #require(result.above)
    #expect(above == Pill.Side(waiting: 1, working: 1, target: .session("rotate")))
    #expect(UICopy.listJumpSegments(above, .above, language: .en).map(\.text).joined() == "2 above ↑ · 1 waiting")
    #expect(result.below == nil)
  }

  @Test("a collapsed card keeps its selected row on screen: the header counts only the agents the card hides")
  func keptRowCountsOnce() throws {
    // The card above the visible part, its kept waiting row on screen: above counts the hidden failed agent, and the
    // done one counts nothing.
    let card = Self.aggregate(["waiting-permission", "error", "done"])
    let rows: [Row] = [
      .project("/c", folded: card), .session("kept", tone: .waiting, name: "kept"),
      .project("/d"), .session("d1", tone: .quiet, name: "d1"), .session("d2", tone: .quiet, name: "d2"),
      .session("d3", tone: .quiet, name: "d3"),
    ]
    let frames = [Pill.Span(minY: -100, maxY: -40)] + (1..<rows.count).map {
      Pill.Span(minY: CGFloat($0 - 1) * 60, maxY: CGFloat($0) * 60)
    }
    let result = try #require(evaluate(rows, frames: frames, pills: Pill.PillHeights(above: 0, below: 44)))
    #expect(result.above == Pill.Side(failed: 1, target: .project("/c")), "the kept row is on screen")

    // Both under the visible part: the kept row counts itself, the header the rest, no agent twice.
    let below: [Row] = [
      .project("/d"), .session("d1", tone: .quiet, name: "d1"), .session("d2", tone: .quiet, name: "d2"),
      .session("d3", tone: .quiet, name: "d3"), .project("/e"), .project("/c", folded: card),
      .session("kept", tone: .waiting, name: "kept"),
    ]
    let both = try #require(evaluate(below))
    #expect(both.below == Pill.Side(waiting: 1, failed: 1, target: .project("/c")))
  }

  @Test("a collapsed card whose every agent stays on screen as a kept row stands for nothing; it is no target")
  func cardOfKeptRowsOnly() throws {
    let rows: [Row] = [
      .project("/a"), .session("a1", tone: .quiet, name: "a1"), .session("a2", tone: .quiet, name: "a2"),
      .session("a3", tone: .quiet, name: "a3"), .project("/h4"),
      .project("/c", folded: Self.aggregate(["waiting-permission"])), .session("kept", tone: .waiting, name: "kept"),
    ]
    let result = try #require(evaluate(rows))
    #expect(result.below == Pill.Side(waiting: 1, name: "kept", target: .session("kept")))
  }

  @MainActor
  @Test("under a segment a collapsed card counts every counted agent its dots show, members of the segment or not")
  func collapsedCardUnderSegment() throws {
    var state = AppState(clientBuild: 1)
    for session in [
      Sample.session(id: "w", title: "willow", state: "waiting-permission", createdAgo: 900),
      Sample.session(id: "r1", title: "willow", state: "running", createdAgo: 600),
      Sample.session(id: "r2", title: "willow", state: "running", createdAgo: 300),
    ] { state.sessions[session.id] = session }
    state.sessionsLoaded = true
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let willow = try #require(state.sessions["w"]).cwd
    navigation.setProjectsCollapsed([willow], collapsed: true)
    navigation.selectListFilter(.needsYou, state: state)
    let rows = navigation.treeRows(state, openCwd: nil, jumpCwd: nil).map(Row.init)
    #expect(rows.map(\.id) == [.project(willow)], "precondition: the card stands as its header alone")
    let below = try #require(evaluate(rows, frames: [Pill.Span(minY: 400, maxY: 460)])?.below)
    #expect(below == Pill.Side(waiting: 1, working: 2, target: .project(willow)))
  }

  /// The coordinator tree of `CoordinatorRowModelTests` (willow: quiet coordinator C, threads A and B waiting) as the
  /// pill's rows, with `selected` as the list's selection.
  @MainActor
  private static func coordinatorRows(
    collapsed: Bool = false, expanded: Bool = false, selected: String? = nil
  ) -> [Row] {
    var state = CoordinatorRowModelTests.state()
    if let selected { state.apply(.list(.selected(selected)), now: Sample.now) }
    return CoordinatorRowModelTests.rows(state, collapsed: collapsed, expanded: expanded).map(Row.init)
  }

  /// The header on screen at the top, every other row under the 0…300 visible part.
  private static func belowHeader(_ rows: [Row]) -> [Pill.Span] {
    rows.indices.map { index in
      index == 0 ? Pill.Span(minY: 0, maxY: 60) : Pill.Span(minY: CGFloat(index) * 60 + 400,
                                                            maxY: CGFloat(index) * 60 + 460)
    }
  }

  @MainActor
  @Test("a quiet folded coordinator under the visible part counts its folded threads by their states, no name")
  func foldedCoordinatorCountsItsThreads() throws {
    let rows = Self.coordinatorRows()
    #expect(rows.map(\.id) == [.project(CoordinatorRowModelTests.project), .session("C")], "precondition: folded")
    let below = try #require(evaluate(rows, frames: Self.belowHeader(rows))?.below)
    #expect(below == Pill.Side(waiting: 2, target: .session("C")))
    #expect(UICopy.listJumpSegments(below, .below, language: .en).map(\.text).joined() == "2 below ↓ · 2 waiting")
  }

  @MainActor
  @Test("unfolding the coordinator keeps the count for the same agents off screen")
  func unfoldedCoordinatorSameCount() throws {
    let rows = Self.coordinatorRows(expanded: true)
    #expect(rows.map(\.id) == [.project(CoordinatorRowModelTests.project), .session("C"), .session("A"),
                               .session("B")], "precondition: the threads stand")
    let below = try #require(evaluate(rows, frames: Self.belowHeader(rows))?.below)
    // The quiet coordinator's row counts nothing now; the first waiting thread is the target.
    #expect(below == Pill.Side(waiting: 2, target: .session("A")))
  }

  @MainActor
  @Test("a folded coordinator above its selected thread's row: each agent counts once")
  func foldedCoordinatorWithKeptThread() throws {
    let rows = Self.coordinatorRows(selected: "A")
    #expect(rows.map(\.id) == [.project(CoordinatorRowModelTests.project), .session("C"), .session("A")],
            "precondition: the selected thread stands under its folded coordinator")
    let below = try #require(evaluate(rows, frames: Self.belowHeader(rows))?.below)
    #expect(below == Pill.Side(waiting: 2, target: .session("C")))
  }

  @MainActor
  @Test("a collapsed card keeping its coordinator and the selected thread: each agent counts once")
  func collapsedCardKeepsCoordinatorAndThread() throws {
    let rows = Self.coordinatorRows(collapsed: true, selected: "A")
    let willow = CoordinatorRowModelTests.project
    #expect(rows.map(\.id) == [.project(willow), .session("C"), .session("A")], "precondition: two kept rows")
    let frames = rows.indices.map { Pill.Span(minY: CGFloat($0) * 60 + 400, maxY: CGFloat($0) * 60 + 460) }
    let below = try #require(evaluate(rows, frames: frames)?.below)
    #expect(below == Pill.Side(waiting: 2, target: .project(willow)))
  }

  @Test("a kept idle thread takes nothing from the folded coordinator's or the collapsed card's busy agents")
  func keptIdleThreadTakesNothing() throws {
    // C quiet, A idle and kept under it, B waiting, D working.
    let threads = [
      CoordinationDotCount(group: .waiting, count: 1), CoordinationDotCount(group: .working, count: 1),
      CoordinationDotCount(group: .quiet, count: 1),
    ]
    let pair: [Row] = [
      Row(id: .session("C"), tone: .quiet, name: "C", threads: threads),
      Row(id: .session("A"), tone: .quiet, name: "A", isThread: true),
    ]
    let expanded = [Row.project("/c")] + pair
    let below = try #require(evaluate(expanded, frames: Self.belowHeader(expanded))?.below)
    #expect(below == Pill.Side(waiting: 1, working: 1, target: .session("C")))

    // The same rows kept by a collapsed card, whose aggregate holds all four agents.
    let card = Self.aggregate(["done", "done", "waiting-permission", "running"])
    let collapsed = [Row.project("/c", folded: card)] + pair
    let frames = collapsed.indices.map { Pill.Span(minY: CGFloat($0) * 60 + 400, maxY: CGFloat($0) * 60 + 460) }
    let folded = try #require(evaluate(collapsed, frames: frames)?.below)
    #expect(folded == Pill.Side(waiting: 1, working: 1, target: .project("/c")))
  }

  @Test("idle rows off screen alone raise no pill; next to a working row they add nothing to its side")
  func idleRowsCountNothing() throws {
    #expect(try #require(evaluate(Self.rows(10, [:]))) == .none, "rows 4–9 idle")
    let below = try #require(evaluate(Self.rows(10, [7: .working]))?.below)
    #expect(below == Pill.Side(working: 1, name: "name 7", target: .session("s7")), "an idle row is never the target")
  }

  @Test("a collapsed card of idle agents raises no pill; with a kept idle row it counts only its hidden busy agents")
  func idleAgentsOfCollapsedCard() throws {
    let idle: [Row] = [
      .project("/a"), .session("a1", tone: .quiet, name: "a1"), .session("a2", tone: .quiet, name: "a2"),
      .session("a3", tone: .quiet, name: "a3"), .project("/b"),
      .project("/c", folded: Self.aggregate(["done", "done", "done"])),
    ]
    #expect(try #require(evaluate(idle)) == .none)

    let card = Self.aggregate(["done", "running", "waiting-permission"])
    let kept: [Row] = [
      .project("/a"), .session("a1", tone: .quiet, name: "a1"), .session("a2", tone: .quiet, name: "a2"),
      .session("a3", tone: .quiet, name: "a3"), .project("/b"), .project("/c", folded: card),
      .session("kept", tone: .quiet, name: "kept"),
    ]
    let below = try #require(evaluate(kept)?.below)
    #expect(below == Pill.Side(waiting: 1, working: 1, target: .project("/c")), "the kept idle row takes nothing")
  }

  @Test("a quiet folded coordinator with one working thread hidden: one agent, but not the coordinator, so no name")
  func quietCoordinatorShowsNoNameForItsThread() throws {
    let rows: [Row] = [
      .project("/c"),
      Row(id: .session("C"), tone: .quiet, name: "C", threads: [CoordinationDotCount(group: .working, count: 1)]),
    ]
    let below = try #require(evaluate(rows, frames: Self.belowHeader(rows))?.below)
    #expect(below.count == 1)
    #expect(below.name == nil, "the name would be the coordinator's, for its thread's work")
  }

  /// One project with a waiting, a working, a background-wait, a hand-marked unread and an idle agent.
  @MainActor
  private static func mixedProject(collapsed: Bool) throws -> [Row] {
    var state = AppState(clientBuild: 1)
    let monitor = #""seen":true,"backgroundTasks":[{"id":"m","kind":"monitor","description":"server log"}]"#
    for session in [
      Sample.session(id: "w", state: "waiting-permission", createdAgo: 900),
      Sample.session(id: "r", state: "running", createdAgo: 800),
      Sample.session(id: "bw", state: "waiting-input", extra: monitor, createdAgo: 700),
      Sample.session(id: "m", state: "waiting-input", extra: #""markedUnseen":true"#, createdAgo: 600),
      Sample.session(id: "q", state: "done", createdAgo: 500),
    ] { state.sessions[session.id] = session }
    state.sessionsLoaded = true
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let willow = try #require(state.sessions["w"]).cwd
    if collapsed { navigation.setProjectsCollapsed([willow], collapsed: true) }
    return navigation.treeRows(state, openCwd: nil, jumpCwd: nil).map(Row.init)
  }

  @MainActor
  @Test("background wait and a hand-marked unread result count; folding the card does not change the number")
  func backgroundWaitAndMarkedUnreadCount() throws {
    let expanded = try Self.mixedProject(collapsed: false)
    #expect(expanded.count == 6, "precondition: the header and five agent rows")
    let collapsed = try Self.mixedProject(collapsed: true)
    #expect(collapsed.count == 1, "precondition: the card stands as its header alone")
    let open = try #require(evaluate(expanded, frames: Self.belowHeader(expanded))?.below)
    let card = try #require(evaluate(collapsed, frames: [Pill.Span(minY: 400, maxY: 460)])?.below)
    #expect(open == Pill.Side(waiting: 1, unread: 1, working: 2, target: .session("w")), "done counts nothing")
    #expect(card == Pill.Side(waiting: 1, unread: 1, working: 2, target: collapsed[0].id))
  }

  @Test("the collection holds another tree: same count with other ids, or another count — no result")
  func otherTree() {
    let rows = Self.rows(8, [6: .waiting])
    var applied = rows.map(\.id)
    applied.swapAt(5, 6)
    #expect(evaluate(rows, applied: applied) == nil)
    #expect(evaluate(rows, items: rows.count - 1) == nil)
  }

  @Test("the tone decides the state: held results are quiet, an unread result with working background task is work")
  func attentionFromTone() {
    #expect(Pill.Attention(.waiting) == .waiting)
    #expect(Pill.Attention(.failed) == .failed)
    #expect(Pill.Attention(.unread) == .unread)
    #expect(Pill.Attention(.working) == nil)
    #expect(Pill.Attention(.quiet) == nil)
    #expect(Pill.Attention(.backgroundWait) == nil)
  }

  @Test("tree rows: an agent row takes its dot's tone and the name the tree row draws; the sentence row is nothing")
  func rowsFromTree() {
    let session = SessionRowModel(Sample.session(id: "w", state: "waiting-permission"), ordinal: 2)
    let row = Row(ProjectTreeRow.session(session))
    #expect(row == Row.session("w", tone: .waiting, name: session.treeTitle))
    #expect(session.treeTitle.hasSuffix(" #2"))
    #expect(Row(ProjectTreeRow.emptyFilter(.needsYou)) == Row(id: .emptyFilter, tone: nil, name: ""))
  }

  @Test("an unread result counts as unread with a pulsing dot and with the still dot of one marked unread by hand")
  func unreadWithEitherDot() {
    let summary = Sample.session(id: "u", state: "waiting-input")
    let pulsing = SessionRowModel(summary, ordinal: nil, freshResult: true)
    let still = SessionRowModel(summary, ordinal: nil, freshResult: false)
    #expect(Row(ProjectTreeRow.session(pulsing)).tone == .unread)
    #expect(Row(ProjectTreeRow.session(still)).tone == .unread)
  }

  @MainActor
  @Test("a collapsed card's header row carries the card's aggregate; an expanded header and a session row carry none")
  func collapsedHeaderCarriesAggregate() throws {
    var state = AppState(clientBuild: 1)
    for session in [
      Sample.session(id: "a", title: "willow", state: "waiting-permission", createdAgo: 900),
      Sample.session(id: "e", title: "willow", state: "error", createdAgo: 600),
      Sample.session(id: "r", title: "rarog", state: "running", createdAgo: 300),
    ] { state.sessions[session.id] = session }
    state.sessionsLoaded = true
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let willow = try #require(state.sessions["a"]).cwd
    navigation.setProjectsCollapsed([willow], collapsed: true)
    let rows = navigation.treeRows(state, openCwd: nil, jumpCwd: nil).map(Row.init)
    #expect(rows.map(\.id) == [.project(try #require(state.sessions["r"]).cwd), .session("r"), .project(willow)])
    #expect(rows.map(\.folded) == [nil, nil, ProjectCardAggregate([try #require(state.sessions["a"]),
                                                                   try #require(state.sessions["e"])])])
    #expect(rows.last?.folded?.groups.map(\.count) == [1, 1], "failed 1, waiting 1")
  }
}

/// The pills stand only while they leave the list room to scroll: together they cover at most half of the visible part.
@Suite("list jump pill: room left to scroll")
struct ListJumpPillFitTests {
  private typealias Pill = ListJumpPill

  private static let both = Pill.Result(
    above: Pill.Side(waiting: 1, target: .session("a")), below: Pill.Side(failed: 1, target: .session("b")))
  private static let belowOnly = Pill.Result(below: Pill.Side(failed: 1, target: .session("b")))

  private func fits(_ result: Pill.Result, above: CGFloat, below: CGFloat, visible: CGFloat) -> Bool {
    Pill.fits(result, pillHeights: Pill.PillHeights(above: above, below: below), visibleHeight: visible)
  }

  @Test("regular text in a tall list: both one-line pills stand")
  func regularTextTallList() {
    #expect(fits(Self.both, above: 44, below: 44, visible: 600))
    #expect(fits(Self.belowOnly, above: 44, below: 44, visible: 600))
  }

  @Test("largest text in landscape: two 125 pt pills over a 200 pt visible part go, one of them alone goes too")
  func largestTextLandscape() {
    #expect(!fits(Self.both, above: 125, below: 125, visible: 200))
    #expect(!fits(Self.belowOnly, above: 125, below: 125, visible: 200))
  }

  @Test("pills covering exactly half of the visible part stand; a half point more and they go")
  func exactlyHalf() {
    #expect(fits(Self.both, above: 50, below: 50, visible: 200))
    #expect(!fits(Self.both, above: 50, below: 50.5, visible: 200))
  }

  @Test("only the sides with a pill count: one 125 pt pill fits a 380 pt visible part, two do not")
  func onlyShownSidesCount() {
    #expect(fits(Self.belowOnly, above: 125, below: 125, visible: 380))
    #expect(!fits(Self.both, above: 125, below: 125, visible: 380))
  }

  @Test("no pill: nothing to hide, also in a visible part of no height")
  func noPill() {
    #expect(fits(.none, above: 125, below: 125, visible: 0))
  }
}
