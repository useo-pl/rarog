import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The jump pill over the real stacked list (`ListJumpPillView` and `ListJumpPillTracker` in `SessionListView`,
/// a phone-sized window): it counts at the triggers, stands at its edge and scrolls to its target. The rule itself:
/// `RarogUILogicTests/ListJumpPillTests`. Idle agents count nothing and the fixture's agents are all idle, so each test
/// gives the agents it needs a counted state; the target is the nearest waiting or failed agent past the edge, or with
/// none of them the nearest counted row. This test host has no app, and an animated
/// scroll does not advance in it (`isScrollAnimating` stays set, the offset stands; measured on iOS 27), so an
/// animated jump reaches its target here through the jump's end check: the stalled animation counts as ended and the
/// correction places the row. With `RAROG_LIST_SNAPSHOT_DIR` (`TEST_RUNNER_RAROG_LIST_SNAPSHOT_DIR` for
/// `xcodebuild`) the test also writes `list-jump-below.png`.
@MainActor
final class ListJumpPillViewTests: XCTestCase {
  @MainActor
  private struct Rig {
    let store: RarogStore
    let navigation: RarogNavigation
    let tracker: ListJumpPillTracker
    let window: UIWindow
    let list: UICollectionView

    var rows: [ProjectTreeRow] { navigation.treeRows(store.state, openCwd: nil, jumpCwd: nil) }

    /// The agent rows in list order.
    var sessions: [SessionRowModel] {
      rows.compactMap { row in
        if case let .session(model) = row { return model }
        return nil
      }
    }

    /// The live visible part: under the bar and the filter segments, above the footer card.
    var visible: (top: CGFloat, bottom: CGFloat) {
      let insets = list.adjustedContentInset
      return (list.contentOffset.y + insets.top, list.contentOffset.y + list.bounds.height - insets.bottom)
    }

    /// A row's frame in the collection.
    func frame(_ id: ProjectTreeID) throws -> CGRect {
      let index = try XCTUnwrap(rows.firstIndex { $0.id == id }, "row \(id)")
      return try XCTUnwrap(list.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame)
    }

    /// The row is on screen by the rule's half test.
    func onScreen(_ id: ProjectTreeID) throws -> Bool {
      let frame = try frame(id)
      let edges = visible
      return ListJumpPill.onScreen(.init(minY: frame.minY, maxY: frame.maxY), top: edges.top, bottom: edges.bottom)
    }

    func onScreen(_ id: String) throws -> Bool { try onScreen(.session(id)) }

    /// The nearest agent row off screen on that side by the rule's half test: below the first under the visible
    /// part, above the last over it (the fixture's projects are expanded, so only agent rows count). The pill's
    /// target when every agent works and none off screen on that side waits or failed.
    func nearestOffScreen(_ direction: ListJumpPill.Direction) throws -> ProjectTreeID {
      let edges = visible
      let middle = (edges.top + edges.bottom) / 2
      let off = try rows.filter { $0.sessionId != nil }.map(\.id).filter { id in
        let frame = try frame(id)
        guard !ListJumpPill.onScreen(.init(minY: frame.minY, maxY: frame.maxY), top: edges.top, bottom: edges.bottom)
        else { return false }
        return (frame.midY > middle) == (direction == .below)
      }
      return try XCTUnwrap(direction == .below ? off.first : off.last, "an agent off screen \(direction)")
    }

    /// The visible part's bottom edge moved to `y` in content coordinates, without animation.
    func scroll(bottomTo y: CGFloat) {
      list.setContentOffset(
        CGPoint(x: list.contentOffset.x, y: y - list.bounds.height + list.adjustedContentInset.bottom), animated: false)
      ProjectTreeListTests.spin()
    }

    /// Scrolled to the end of the list; twice, because the rows laid out on the way replace estimated heights.
    func scrollToEnd() {
      for _ in 0..<2 { scroll(bottomTo: list.contentSize.height) }
    }

    /// The visible part's bottom edge one point into the row, twice for the same reason.
    func scroll(bottomInto id: ProjectTreeID) throws {
      for _ in 0..<2 { scroll(bottomTo: try frame(id).minY + 1) }
    }

    /// An edge of the visible part in window coordinates.
    func windowY(_ contentY: CGFloat) -> CGFloat {
      list.convert(CGPoint(x: 0, y: contentY), to: window).y
    }

    func close() { window.isHidden = true }
  }

  /// The fixture list (45 agents in 12 projects, all quiet), with states and labels changed before it shows and the
  /// projects in `collapsed` (their paths) collapsed.
  private func rig(collapsed: [String] = [], _ setup: (RarogStore) throws -> Void = { _ in }) throws -> Rig {
    let store = try ProjectTreeListTests.store()
    try setup(store)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    if !collapsed.isEmpty { _ = navigation.setProjectsCollapsed(collapsed, collapsed: true) }
    let tracker = ListJumpPillTracker()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: NavigationStack {
      SessionListView(
        store: store, navigation: navigation, memory: ConnectionMemory(), besideDetail: false, jumpPill: tracker)
    })
    window.makeKeyAndVisible()
    ProjectTreeListTests.spin()
    let rows = navigation.treeRows(store.state, openCwd: nil, jumpCwd: nil)
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first {
        $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) == rows.count
      }, "the tree list")
    return Rig(store: store, navigation: navigation, tracker: tracker, window: window, list: list)
  }

  /// A row off screen turns from running to waiting while the list stands still: the "below" pill, there already for
  /// the working agents off screen, names the waiting one, its touch target on the footer card. Without the list body
  /// asking for a count, nothing in the collection would change and the pill would not say it. The waiting agent, at
  /// the end of the list, becomes the target in place of the nearer working one, and a tap brings it on screen; an
  /// agent above that then fails shows in the "above" pill under the filter segments and is that pill's target, past
  /// the working one. The idle agents between count nothing.
  func testRowTurningWaitingOffScreenShowsInPillAndTapReachesTarget() throws {
    let (last, project) = try Self.lastAgent()
    let near = "p8-a"
    let s = try rig { store in
      try Self.change(store, last, project, minute: 3, state: "running")
      try Self.change(store, near, "p8", minute: 0, state: "running")
    }
    defer { s.close() }
    XCTAssertEqual(s.sessions.last?.id, last, "precondition: the row is the list's last agent")
    XCTAssertFalse(try s.onScreen(last), "precondition: the row is below the visible part")
    XCTAssertFalse(try s.onScreen(near), "precondition: the nearer working row is below the visible part too")
    let before = try XCTUnwrap(s.tracker.result.below, "working agents off screen count: a pill below")
    XCTAssertEqual(before, ListJumpPill.Side(working: 2, target: .session(near)), "work counted, not named; idle not")
    XCTAssertNil(s.tracker.result.above)

    try Self.change(s.store, last, project, minute: 3, state: "waiting-permission")
    ProjectTreeListTests.spin()
    let below = try XCTUnwrap(s.tracker.result.below)
    XCTAssertEqual(below.waiting, 1, "the state change reaches the pill")
    XCTAssertEqual(below.count, before.count, "the same agents below")
    XCTAssertNotEqual(before.target, .session(last), "precondition: a working row stands nearer")
    XCTAssertEqual(below.target, .session(last), "the waiting agent below is the target, not the nearest row")
    XCTAssertNil(below.name, "several agents: no name")
    XCTAssertNil(s.tracker.result.above)
    let pill = try XCTUnwrap(s.tracker.belowPillFrame, "the pill is on screen")
    XCTAssertGreaterThanOrEqual(pill.height, ListJumpPillButton.minHeight - 0.5, "touch target")
    // A one-line capsule about 36 pt high in its 44 pt frame stands the edge gap over the footer, so the frame stands
    // about 4 pt less.
    let gapBelow = ListJumpPill.edgeGap - (ListJumpPillButton.minHeight - 36) / 2
    XCTAssertEqual(
      s.windowY(s.visible.bottom) - pill.maxY, gapBelow, accuracy: 3, "the capsule its edge gap over the footer")
    XCTAssertEqual(pill.midX, s.window.bounds.midX, accuracy: 1, "centered in the column")
    let offset = s.list.contentOffset.y

    s.tracker.jump(.below, reduceMotion: false)
    ProjectTreeListTests.spin()
    XCTAssertGreaterThan(s.list.contentOffset.y, offset, "the list scrolled down")
    XCTAssertTrue(try s.onScreen(last), "the waiting agent is on screen after the jump")
    XCTAssertNotEqual(s.tracker.result.below?.target, .session(last), "the pill no longer points at it")
    XCTAssertNil(s.navigation.listSelection(s.store.state), "the jump selects nothing")

    let first = try XCTUnwrap(s.sessions.first)
    XCTAssertFalse(try s.onScreen(first.id), "precondition: the first agent is above the visible part")
    XCTAssertFalse(try s.onScreen(near), "precondition: the working row stands above, nearer the edge")
    XCTAssertEqual(s.tracker.result.above?.target, .session(near), "precondition: the working row is the target")
    try Self.change(s.store, first.id, first.project, minute: 0, state: "error")
    ProjectTreeListTests.spin()
    XCTAssertEqual(s.tracker.result.above?.failed, 1)
    XCTAssertEqual(s.tracker.result.above?.count, 2, "the failed and the working agent above")
    XCTAssertEqual(s.tracker.result.above?.target, .session(first.id), "the failed agent above is the target")
    let above = try XCTUnwrap(s.tracker.abovePillFrame, "the above pill is on screen")
    XCTAssertEqual(
      above.minY - s.windowY(s.visible.top), gapBelow, accuracy: 3, "the capsule its edge gap under the header")
  }

  /// A target among rows of different heights (titles on two lines): after the scroll (and its one correction) the
  /// row is on screen.
  func testTargetAmongUnevenRowsIsOnScreenAfterJump() throws {
    let (last, project) = try Self.lastAgent()
    let s = try rig { store in
      for (index, project) in (ProjectTreeListTests.projects + ProjectTreeListTests.below).enumerated() {
        for (minute, suffix) in ["a", "b", "c", "d"].enumerated() where (index + minute).isMultiple(of: 2) {
          try Self.change(
            store, "\(project)-\(suffix)", project, minute: minute, state: "waiting-input",
            label: "a much longer session name for \(project)-\(suffix) that takes a second line in the row")
        }
      }
      try Self.change(store, last, project, minute: 3, state: "waiting-permission")
    }
    defer { s.close() }
    let target = try XCTUnwrap(s.tracker.result.below?.target)
    XCTAssertEqual(target, .session(last), "the waiting agent, past the idle ones")
    XCTAssertFalse(try s.onScreen(target))
    let heights = Set(s.rows.indices.prefix(12).compactMap { index -> CGFloat? in
      guard s.rows[index].sessionId != nil else { return nil }
      return s.list.layoutAttributesForItem(at: IndexPath(item: index, section: 0)).map { $0.frame.height.rounded() }
    })
    XCTAssertGreaterThan(heights.count, 1, "precondition: agent rows of different heights (\(heights))")

    s.tracker.jump(.below, reduceMotion: false)
    ProjectTreeListTests.spin()
    XCTAssertTrue(try s.onScreen(target), "the target is on screen after the jump")
    XCTAssertNotEqual(s.tracker.result.below?.target, target)
  }

  /// Under Reduce Motion the jump does not animate: the target is on screen as soon as the tap returns, before the
  /// run loop turns once. An animated jump only gets there after its animation.
  func testReduceMotionJumpsWithoutAnimation() throws {
    let (last, project) = try Self.lastAgent()
    let s = try rig { store in try Self.change(store, last, project, minute: 3, state: "error") }
    defer { s.close() }
    let target = try XCTUnwrap(s.tracker.result.below?.target)
    XCTAssertEqual(target, .session(last), "the failed agent at the end of the list")

    s.tracker.jump(.below, reduceMotion: true)
    XCTAssertTrue(try s.onScreen(target), "the target is on screen at once")
    ProjectTreeListTests.spin()
    XCTAssertNotEqual(s.tracker.result.below?.target, target)
  }

  /// The tree changes while a jump is in flight: the collection already holds the new rows, but the tracker still has
  /// the old ids (a layout before the rows' `onChange`). The correction must not take the target's old index, which now
  /// points at another row next to the visible part; it waits for the new ids and then finds the target where it stands
  /// now, at the top of the list.
  func testCorrectionWaitsForAppliedRowsAfterTreeChange() throws {
    // Every agent works, so the nearest agent row off screen is the pill's target.
    let s = try rig(Self.allWorking)
    defer { s.close() }
    s.scrollToEnd()
    let targetId = try XCTUnwrap(s.tracker.result.above?.target)
    XCTAssertEqual(targetId, try s.nearestOffScreen(.above))
    guard case let .session(target) = targetId else { return XCTFail("the target is an agent row") }
    let old = s.rows.map(\.id)

    s.tracker.jump(.above, reduceMotion: false)
    // The target moves to the first project, at the top; its old index stays next to the bottom of the list.
    try Self.change(s.store, target, "p1", minute: 3, state: "running")
    let new = s.rows.map(\.id)
    XCTAssertNotEqual(new.firstIndex(of: .session(target)), old.firstIndex(of: .session(target)))
    let deadline = Date().addingTimeInterval(0.04)
    while s.tracker.applied != new, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    XCTAssertEqual(s.tracker.applied, new, "precondition: the collection applied the new rows before the end check")
    s.tracker.didApply(old)
    // The jump's end checks run against the stale ids, then the rows' late report arrives.
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    s.tracker.didApply(new)
    ProjectTreeListTests.spin()
    XCTAssertTrue(try s.onScreen(target), "the target, not the row at its old index, is on screen")
  }

  /// Several states below: one pill counts the agents there that need the human and names the waiting and the failed
  /// one ("3 below ↓ · 1 waiting, 1 failed"); the unread one counts without a part, the idle ones not at all.
  func testSeveralStatesBelowShareOnePill() throws {
    let (_, project) = try Self.lastAgent()
    let s = try rig { store in
      try Self.change(store, "\(project)-b", project, minute: 1, state: "waiting-permission")
      try Self.change(store, "\(project)-c", project, minute: 2, state: "error")
      try Self.change(store, "\(project)-d", project, minute: 3, state: "waiting-input", seen: false)
    }
    defer { s.close() }
    let below = try XCTUnwrap(s.tracker.result.below)
    XCTAssertEqual([below.waiting, below.failed, below.unread], [1, 1, 1])
    let urgent: [ProjectTreeID] = [.session("\(project)-b"), .session("\(project)-c")]
    XCTAssertEqual(below.target, s.rows.map(\.id).first { urgent.contains($0) }, "the first waiting or failed agent")
    XCTAssertEqual(below.count, 3, "the idle agents below count nothing")
    try snapshot(s.window, "list-jump-below")
  }

  /// Collapsed cards under the visible part: their counted agents count at the header's place, a failed agent hidden in
  /// the third of them shows in the pill, and the target is that card's header, past the first two, whose idle agents
  /// count nothing; a tap brings it on screen.
  func testCollapsedCardsBelowCountTheirAgentsAndTapReachesHeader() throws {
    let folded = ProjectTreeListTests.below
    let s = try rig(collapsed: folded.map { "/Users/demo/\($0)" }) { store in
      try Self.change(store, "\(folded[2])-b", folded[2], minute: 1, state: "error")
    }
    defer { s.close() }
    let headers = s.rows.compactMap { row -> ProjectTreeHeaderModel? in
      if case let .header(header) = row, header.collapsed { return header }
      return nil
    }
    XCTAssertEqual(headers.count, folded.count, "precondition: the cards are collapsed")
    let first = ProjectTreeID.project(try XCTUnwrap(headers.first).row.cwd)
    let card = ProjectTreeID.project("/Users/demo/\(folded[2])")
    XCTAssertNotEqual(card, first, "precondition: the failed agent's card is not the first")
    XCTAssertTrue(headers.contains { ProjectTreeID.project($0.row.cwd) == card }, "precondition: its card is collapsed")
    // The visible part ends one point into the first card's header.
    try s.scroll(bottomInto: first)
    let below = try XCTUnwrap(s.tracker.result.below)
    XCTAssertEqual(below.target, card, "the header of the card that hides the failed agent")
    XCTAssertEqual(below.failed, 1, "the hidden failed agent shows")
    XCTAssertEqual(below.count, 1, "the idle agents of the collapsed cards count nothing")
    XCTAssertNil(below.name)
    XCTAssertFalse(try s.onScreen(card))

    s.tracker.jump(.below, reduceMotion: false)
    ProjectTreeListTests.spin()
    XCTAssertTrue(try s.onScreen(card), "the header is on screen after the jump")
    XCTAssertNil(s.navigation.listSelection(s.store.state), "the jump selects nothing")
  }

  /// The largest text in a short window (an iPad in landscape): a pill about as tall as half the visible list would
  /// leave no room to drag, so it goes while its count stays; back at the regular size in a tall window it returns.
  /// The height that brings it back is the one at the new text size, not the tall one; the hidden pill keeps its
  /// layout, so its frame follows too.
  func testPillGivesWayAtLargestTextInShortWindow() throws {
    let (last, project) = try Self.lastAgent()
    let s = try rig { store in
      try Self.change(store, last, project, minute: 3, state: "waiting-permission")
    }
    defer { s.close() }
    XCTAssertNotNil(s.tracker.result.below, "precondition: a pill below")
    XCTAssertTrue(s.tracker.fits, "a one-line pill over a phone-tall list stands")
    let host = try XCTUnwrap(s.window.rootViewController)
    let frame = s.window.frame
    s.window.frame = CGRect(x: 0, y: 0, width: frame.width, height: 760)
    host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    ProjectTreeListTests.spin()
    let pill = try XCTUnwrap(s.tracker.belowPillFrame).height
    let visible = s.visible.bottom - s.visible.top
    XCTAssertGreaterThan(pill, visible / 2, "precondition: the pill would cover more than half of \(visible) pt")
    XCTAssertNotNil(s.tracker.result.below, "the count stays")
    XCTAssertFalse(s.tracker.fits, "a \(pill) pt pill over \(visible) pt of list goes")
    s.window.frame = frame
    host.traitOverrides.preferredContentSizeCategory = .large
    ProjectTreeListTests.spin()
    XCTAssertLessThan(try XCTUnwrap(s.tracker.belowPillFrame).height, pill, "measured again while hidden")
    XCTAssertTrue(s.tracker.fits, "regular text in a tall window: the pill comes back")
  }

  /// At an accessibility text size a pill with one agent's name takes two lines and a pill with counts only one, yet
  /// the count works with the same height for both, known before any pill shows below: the two-line pill's. If the
  /// count took the height of the pill that shows it, a row at the edge would count under the taller pill and not under
  /// the shorter one, the count and the pill would swap on every layout, and the main thread would never leave the
  /// layout pass. The two agents of the test stand in projects of their own at the end of the list, so a project
  /// header, which never counts, stands between each of them and the row above it.
  func testCountUsesTheTallestPillWhateverItsText() throws {
    let (last, project) = try Self.lastAgent()
    let second = "\(project)-c"
    let s = try rig { store in
      try Self.change(store, second, "zy", minute: 2, state: "waiting-input")
      try Self.change(store, last, "zz", minute: 3, state: "waiting-input")
    }
    defer { s.close() }
    XCTAssertEqual(s.sessions.suffix(2).map(\.id), [second, last], "precondition: the two agents end the list")
    let host = try XCTUnwrap(s.window.rootViewController)
    host.traitOverrides.preferredContentSizeCategory = .accessibilityMedium
    ProjectTreeListTests.spin()
    s.scrollToEnd()
    XCTAssertNil(s.tracker.result.below, "precondition: no pill below yet")
    let before = s.tracker.heights.below

    try s.scroll(bottomInto: .session(last))
    try Self.change(
      s.store, last, "zz", minute: 3, state: "waiting-permission",
      label: "a much longer session name that takes a second line in the pill")
    ProjectTreeListTests.spin()
    XCTAssertEqual(s.tracker.result.below?.count, 1, "precondition: one agent below")
    XCTAssertNotNil(s.tracker.result.below?.name, "precondition: one agent below, with its name")
    let named = try XCTUnwrap(s.tracker.belowPillFrame).height
    let namedCount = s.tracker.heights.below

    try Self.change(s.store, second, "zy", minute: 2, state: "error")
    try s.scroll(bottomInto: .session(second))
    XCTAssertEqual(s.tracker.result.below?.count, 2, "precondition: two agents below, no name")
    XCTAssertNil(s.tracker.result.below?.name)
    let counts = try XCTUnwrap(s.tracker.belowPillFrame).height
    XCTAssertGreaterThan(named, counts + 10, "precondition: the named pill takes two lines, the counting one one")

    // The band: the two-line capsule is its own touch frame, standing the edge gap from the footer.
    let band = named + ListJumpPill.edgeGap
    XCTAssertEqual(namedCount, band, accuracy: 1, "the count works with the two-line pill's band")
    XCTAssertEqual(s.tracker.heights.below, band, accuracy: 1, "also while the pill takes one line")
    XCTAssertEqual(before, band, accuracy: 1, "known before the first pill shows")
  }

  /// The pill's glass: translucent over the blur, opaque with Reduce Transparency, and the count, the dot, the name
  /// (text ink) and the waiting and failed parts read on it (4.5:1) in both themes, over the list's grounds, also with
  /// the hover fill over it under the pointer.
  func testPillGlassFillAndInksReadInBothThemes() {
    let inks: [ListJumpPill.Segment.Role] = [.plain, .name, .state(.waiting), .state(.failed)]
    for reduced in [false, true] {
      for style in [UIUserInterfaceStyle.dark, .light] {
        let traits = UITraitCollection(userInterfaceStyle: style)
        let fill = ListJumpPillButton.fill(reduced: reduced).resolvedColor(with: traits)
        var alpha: CGFloat = 0
        fill.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        if reduced {
          XCTAssertEqual(alpha, 1, "\(style): Reduce Transparency gives a full color")
        } else {
          XCTAssertLessThan(alpha, 1, "\(style): the list shows through the glass")
        }
        let hover = ListJumpPillButton.hoverFill.resolvedColor(with: traits)
        for ground in [Palette.background, Palette.sidebar, Palette.box] {
          let base = JumpToBottomBarTests.composite(fill, over: ground.resolvedColor(with: traits))
          for (hovered, under) in [(false, base), (true, JumpToBottomBarTests.composite(hover, over: base))] {
            for role in inks {
              let ink = ListJumpPillButton.ink(role).resolvedColor(with: traits)
              let ratio = JumpToBottomBarTests.contrast(ink, under)
              XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(reduced) \(hovered) \(style) \(role): \(ratio)")
            }
          }
        }
      }
    }
  }

  /// Every fixture agent in work (`running`), the same order as the idle fixture.
  private static func allWorking(_ store: RarogStore) throws {
    for project in ProjectTreeListTests.projects + ProjectTreeListTests.below {
      for (minute, suffix) in ["a", "b", "c", "d"].enumerated() {
        try change(store, "\(project)-\(suffix)", project, minute: minute, state: "running")
      }
    }
    try change(store, "p7-a", "p7", minute: 0, state: "running")
  }

  /// The fixture's last agent row (the fourth agent, minute 3, of the last project) and its project.
  private static func lastAgent() throws -> (id: String, project: String) {
    let store = try ProjectTreeListTests.store()
    let rows = RarogNavigation(prefs: MemoryPreferences()).treeRows(store.state, openCwd: nil, jumpCwd: nil)
    let id = try XCTUnwrap(rows.last?.sessionId, "last agent row")
    XCTAssertTrue(id.hasSuffix("-d"), "the last project's fourth agent")
    return (id, String(id.dropLast(2)))
  }

  /// A session-changed frame for a fixture session in another state, optionally with another label.
  private static func change(
    _ store: RarogStore, _ id: String, _ project: String, minute: Int, state: String, seen: Bool = true,
    label: String? = nil
  ) throws {
    var summary = ProjectTreeListTests.summary(id, project, minute: minute)
      .replacingOccurrences(of: #""state":"waiting-input""#, with: #""state":"\#(state)""#)
    if !seen { summary = summary.replacingOccurrences(of: #""seen":true"#, with: #""seen":false"#) }
    if let label {
      summary = summary.replacingOccurrences(of: #""label":"sesja \#(id)""#, with: #""label":"\#(label)""#)
    }
    try ListFilterBarTests.frame(store, #"{"type":"session-changed","session":\#(summary)}"#)
  }

  private func snapshot(_ window: UIWindow, _ name: String) throws {
    guard let dir = ProcessInfo.processInfo.environment["RAROG_LIST_SNAPSHOT_DIR"], !dir.isEmpty else { return }
    // The layer tree, not `drawHierarchy`: the test target has no app host and the screen capture comes out empty.
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { context in
      window.layer.render(in: context.cgContext)
    }
    try XCTUnwrap(image.pngData(), "\(name): PNG").write(to: URL(filePath: dir).appending(path: "\(name).png"))
  }
}
