import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// A screen opened elsewhere than the list (`TreeRevealScroll`): the real `SessionListView` beside the detail in a
/// split view, and in the list's drawer (`ListDrawer`) over a screen. The route changes the way the session search and a tab
/// change it (`RarogNavigation.openSearchTab`), and the core's mirror of the list selection follows as the root view
/// makes it (`RarogStore.selectListRow`). The rule itself: `RarogUILogicTests/ListRevealScrollTests`.
@MainActor
final class TreeListRevealScrollTests: XCTestCase {
  private struct DrawerHost: View {
    let store: RarogStore
    let navigation: RarogNavigation

    var body: some View {
      ZStack {
        Color.clear
        ListDrawer(
          navigation: navigation, width: ListDrawerMetrics.width(window: 393, ideal: 320),
          followers: PanelSwipeFollowers()
        ) {
          SessionListView(
            store: store, navigation: navigation, memory: ConnectionMemory(), besideDetail: navigation.listLooksBeside)
        }
      }
    }
  }

  @MainActor
  private struct Rig {
    let store: RarogStore
    let navigation: RarogNavigation
    let window: UIWindow
    /// The list's jump pills, where the test reads them.
    var pills: ListJumpPillTracker?

    var rows: [ProjectTreeRow] { navigation.treeRows(store.state, openCwd: nil, jumpCwd: nil) }

    /// The tree's collection: the one with as many items as the list has rows.
    func list() throws -> UICollectionView {
      let count = rows.count
      return try XCTUnwrap(
        ProjectTreeListTests.views(UICollectionView.self, in: window).first {
          $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) == count
        }, "the tree's collection with \(count) items")
    }

    /// Row `id` against the visible part (under the bar, above the footer card): whole, or any point of it.
    func visibility(_ id: ProjectTreeID) throws -> (whole: Bool, any: Bool) {
      let list = try list()
      let index = try XCTUnwrap(rows.firstIndex { $0.id == id }, "\(id) among the list's rows")
      let frame = try XCTUnwrap(list.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame)
      let insets = list.adjustedContentInset
      let top = list.contentOffset.y + insets.top
      let bottom = list.contentOffset.y + list.bounds.height - insets.bottom
      return (frame.minY >= top - 0.5 && frame.maxY <= bottom + 0.5, frame.maxY > top && frame.minY < bottom)
    }

    /// What the root view does after a route change: the core mirrors the list selection, the history notes the visit.
    func mirror() {
      store.selectListRow(navigation.listSelection(store.state))
      navigation.noteSessionVisit(store.state)
    }

    /// The session search (or a tab) opens `tab`; the list then settles.
    func open(_ tab: ProjectTabRef) {
      XCTAssertTrue(navigation.openSearchTab(tab, state: store.state), "\(tab) opens from the search")
      mirror()
      ProjectTreeListTests.spin()
    }

    func close() { window.isHidden = true }
  }

  /// The list in the split view's column beside a screen, the first session of the list on screen. Reduce Motion on
  /// by default: this test host drives no scroll animation (`isScrollAnimating` stays set and the offset stays put),
  /// so the place the reveal reaches is read from the scroll set at once.
  private func beside(terminals: Bool = false, reduceMotion: Bool = true) throws -> Rig {
    let store = try ProjectTreeListTests.store()
    if terminals { try Self.loadTerminals(store) }
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.noteListPlacement(.column)
    let pills = ListJumpPillTracker()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
    window.overrideUserInterfaceStyle = .light
    window.rootViewController = UIHostingController(rootView: NavigationSplitView {
      SessionListView(
        store: store, navigation: navigation, memory: ConnectionMemory(), besideDetail: true, jumpPill: pills)
    } detail: {
      Color.clear
    }
    .environment(\._accessibilityReduceMotion, reduceMotion))
    window.makeKeyAndVisible()
    let rig = Rig(store: store, navigation: navigation, window: window, pills: pills)
    rig.open(.session(Self.first))
    navigation.spendListReveal()
    return rig
  }

  /// The list in its drawer over a phone's screen, the drawer closed over the first session.
  private func drawer() throws -> Rig {
    let store = try ProjectTreeListTests.store()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.noteListPlacement(.drawer)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    window.traitOverrides.horizontalSizeClass = .compact
    window.overrideUserInterfaceStyle = .light
    window.rootViewController = UIHostingController(rootView: DrawerHost(store: store, navigation: navigation))
    window.makeKeyAndVisible()
    let rig = Rig(store: store, navigation: navigation, window: window)
    rig.open(.session(Self.first))
    return rig
  }

  /// The first agent of the list and the last one, far below the screen.
  static let first = "p1-a"
  static let far = "p12-d"
  static let farProject = "/Users/demo/p12"
  static let farTerminal = "00000000000000c1"

  /// The server's terminal list: one shell terminal in the last card.
  private static func loadTerminals(_ store: RarogStore) throws {
    let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","termEnabled":true}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    let entry = try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
      {"id":"\#(farTerminal)","cwd":"\#(farProject)","live":true,"slot":1,"proc":"zsh","role":"shell"}
      """#.utf8))
    store.dispatch(.terminals(.loaded([entry], at: Date())))
  }

  /// The server's sessions frame: the store's sessions (`ProjectTreeListTests.store`, all quiet unless `working`) and
  /// `extra` ones.
  private static func snapshot(_ store: RarogStore, adding extra: [String] = [], working: Bool = false) throws {
    var sessions = (ProjectTreeListTests.projects + ProjectTreeListTests.below).flatMap { project in
      ["a", "b", "c", "d"].enumerated().map { index, suffix in
        ProjectTreeListTests.summary("\(project)-\(suffix)", project, minute: index)
      }
    } + [ProjectTreeListTests.summary("p7-a", "p7", minute: 0)]
    if working {
      sessions = sessions.map { $0.replacingOccurrences(of: #""state":"waiting-input""#, with: #""state":"running""#) }
    }
    sessions += extra
    try TreeAnchorFixture.frame(store, #"{"type":"sessions-snapshot","sessions":[\#(sessions.joined(separator: ","))]}"#)
  }

  /// A session opened from the search beside the list, its row far below: the list brings the row whole into view.
  /// Without the reveal the plate stands off screen and the human cannot tell where they are.
  func testRouteFromSearchBringsHiddenRowIntoView() throws {
    let s = try beside()
    defer { s.close() }
    XCTAssertFalse(try s.visibility(.session(Self.far)).any, "precondition: the row is entirely below the screen")
    s.open(.session(Self.far))
    XCTAssertTrue(try s.visibility(.session(Self.far)).whole, "the row stands whole on screen")
  }

  /// Beside the screen in sight, without Reduce Motion, the list slides to the row instead of jumping: the scroll is
  /// under way after the route change, and it starts at most one visible height before the row.
  func testBesideSlidesWithoutReduceMotion() throws {
    let s = try beside(reduceMotion: false)
    defer { s.close() }
    s.open(.session(Self.far))
    let list = try s.list()
    XCTAssertTrue(list.isScrollAnimating, "the list slides to the row")
    let insets = list.adjustedContentInset
    let frame = try XCTUnwrap(list.layoutAttributesForItem(
      at: IndexPath(item: try XCTUnwrap(s.rows.firstIndex { $0.id == .session(Self.far) }), section: 0))?.frame)
    XCTAssertLessThanOrEqual(
      frame.minY - (list.contentOffset.y + insets.top), 2 * list.bounds.height,
      "the slide starts near the row, not from the top of the list")
  }

  /// A second switch while the list still slides to the first row, to a row whole on screen right now: the slide stops
  /// where it is, so it does not carry the new row away. This test host drives no animation, so the list stands at the
  /// slide's start with the animation under way.
  func testSecondSwitchStopsTheSlideToTheFirstRow() throws {
    let s = try beside(reduceMotion: false)
    defer { s.close() }
    s.open(.session(Self.far))
    let list = try s.list()
    XCTAssertTrue(list.isScrollAnimating, "precondition: the list slides to the first row")
    let second = try XCTUnwrap(
      s.rows.lazy.map(\.id).first { id in
        guard case .session = id, id != .session(Self.far) else { return false }
        return (try? s.visibility(id).whole) == true
      }, "a session row whole on screen during the slide")
    guard case let .session(id) = second else { return XCTFail("a session row") }
    let before = list.contentOffset.y

    s.open(.session(id))
    XCTAssertFalse(list.isScrollAnimating, "the slide to the first row stopped")
    XCTAssertEqual(list.contentOffset.y, before, accuracy: 0.5, "the list stays where it stood")
    XCTAssertTrue(try s.visibility(second).whole, "the second row stays whole on screen")
  }

  /// After the reveal's slide ended, a tap on a jump pill scrolls the list, and a switch to a row whole on screen
  /// arrives while that scroll runs: the reveal stops only its own slide, so the pill's scroll goes on. The route is
  /// judged in the same layout pass as the switch, before the pill's own end check, which this test host would
  /// otherwise reach first (it drives no animation).
  func testRevealLeavesTheJumpPillScrollRunning() throws {
    let s = try beside(reduceMotion: false)
    defer { s.close() }
    // Working agents off screen raise the pills.
    try Self.snapshot(s.store, working: true)
    ProjectTreeListTests.spin()
    s.open(.session(Self.far))
    let list = try s.list()
    XCTAssertTrue(list.isScrollAnimating, "precondition: the list slides to the first row")
    // The slide ends where it stands.
    list.setContentOffset(list.contentOffset, animated: false)
    ProjectTreeListTests.spin()
    XCTAssertFalse(list.isScrollAnimating, "precondition: the slide ended")

    let pills = try XCTUnwrap(s.pills)
    let direction: ListJumpPill.Direction = pills.result.below != nil ? .below : .above
    XCTAssertNotNil(direction == .below ? pills.result.below : pills.result.above, "precondition: a pill counts rows")
    pills.jump(direction, reduceMotion: false)
    XCTAssertTrue(list.isScrollAnimating, "precondition: the pill's scroll runs")
    // The session row nearest the middle of the visible part, clear of both pills.
    let insets = list.adjustedContentInset
    let middle = list.contentOffset.y + (insets.top + list.bounds.height - insets.bottom) / 2
    let second = try XCTUnwrap(
      s.rows.indices.filter { index in
        guard case .session = s.rows[index].id, s.rows[index].id != .session(Self.far) else { return false }
        return (try? s.visibility(s.rows[index].id).whole) == true
      }.min { a, b in
        let mid = { (item: Int) in
          list.layoutAttributesForItem(at: IndexPath(item: item, section: 0))?.frame.midY ?? .infinity
        }
        return abs(mid(a) - middle) < abs(mid(b) - middle)
      }.map { s.rows[$0].id }, "a session row whole on screen during the pill's scroll")
    guard case let .session(id) = second else { return XCTFail("a session row") }
    let before = list.contentOffset.y

    XCTAssertTrue(s.navigation.openSearchTab(.session(id), state: s.store.state))
    s.mirror()
    let helper = try XCTUnwrap(
      ProjectTreeListTests.views(TreeRevealScrollView.self, in: list).first, "reveal helper in the collection")
    helper.setNeedsLayout()
    list.layoutIfNeeded()
    XCTAssertNil(s.navigation.pendingListReveal, "precondition: the reveal judged the new route")
    XCTAssertEqual(list.contentOffset.y, before, accuracy: 0.5, "precondition: the row needed no scroll")
    XCTAssertTrue(list.isScrollAnimating, "the pill's scroll goes on")
  }

  /// A row whole between the bar and the footer card, but under the bottom jump pill that floats over the list: the
  /// pill covers its name, so the list brings it out from under the pill.
  func testRowUnderTheJumpPillComesOutFromUnderIt() throws {
    let s = try beside()
    defer { s.close() }
    // Working agents below the visible part raise the bottom pill.
    try Self.snapshot(s.store, working: true)
    ProjectTreeListTests.spin()
    let pills = try XCTUnwrap(s.pills)
    let list = try s.list()
    let row = ProjectTreeID.session("p3-b")
    let index = try XCTUnwrap(s.rows.firstIndex { $0.id == row })
    // The row flush with the footer card; rows measured on the way move it, so the offset follows them.
    for _ in 0..<4 {
      let frame = try XCTUnwrap(list.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame)
      list.setContentOffset(
        CGPoint(x: 0, y: frame.maxY - list.bounds.height + list.adjustedContentInset.bottom), animated: false)
      list.layoutIfNeeded()
    }
    ProjectTreeListTests.spin()
    let windowFrame = { () throws -> CGRect in
      let frame = try XCTUnwrap(list.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame)
      return list.convert(frame, to: nil)
    }
    XCTAssertTrue(try s.visibility(row).whole, "precondition: the row is whole above the footer card")
    XCTAssertNotNil(pills.result.below, "precondition: the bottom pill counts rows below")
    XCTAssertTrue(pills.fits, "precondition: the pill is drawn")
    let pill = try XCTUnwrap(pills.belowPillFrame, "precondition: the bottom pill stands on screen")
    XCTAssertTrue(try windowFrame().intersects(pill), "precondition: the pill covers the row")

    s.open(.session("p3-b"))
    XCTAssertTrue(try s.visibility(row).whole, "the row stays whole on screen")
    XCTAssertLessThanOrEqual(try windowFrame().maxY, pill.minY + 0.5, "the row stands clear of the pill")
  }

  /// A session opened from the search whose row already stands whole on screen: the list does not move.
  func testRouteToVisibleRowKeepsList() throws {
    let s = try beside()
    defer { s.close() }
    let near = "p1-c"
    XCTAssertTrue(try s.visibility(.session(near)).whole, "precondition: the row is on screen")
    let before = try s.list().contentOffset.y
    s.open(.session(near))
    XCTAssertEqual(try s.list().contentOffset.y, before, accuracy: 0.5, "visible row: no scroll")
  }

  /// A row picked in the list itself never scrolls it, even one the bottom edge cuts: the human's finger was there. The
  /// pick is a terminal's row, through the action its button runs (`ProjectTreeRows.terminalActions`): this test host
  /// gets no touches, and the `List` takes no selection from delegate calls alone.
  func testPickInListDoesNotScroll() throws {
    let s = try beside(terminals: true)
    defer { s.close() }
    s.navigation.terminalMenu = TerminalMenuState(cwd: Self.farProject)
    // Past the anchor's settle window, which holds the selected row in place after the rows change.
    ProjectTreeListTests.spin()
    ProjectTreeListTests.spin()
    let list = try s.list()
    let row = ProjectTreeID.terminal(Self.farTerminal)
    let index = try XCTUnwrap(s.rows.firstIndex { $0.id == row }, "the unfolded terminal's row")
    // The row cut in half by the footer card; rows measured on the way move it, so the offset follows them.
    let insets = list.adjustedContentInset
    for _ in 0..<4 {
      let frame = try XCTUnwrap(list.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame)
      list.setContentOffset(CGPoint(x: 0, y: frame.midY - list.bounds.height + insets.bottom), animated: false)
      list.layoutIfNeeded()
    }
    ProjectTreeListTests.spin()
    let visibility = try s.visibility(row)
    XCTAssertTrue(visibility.any && !visibility.whole, "precondition: the row is cut by the bottom edge")
    let before = list.contentOffset.y

    let entry = try XCTUnwrap(s.store.state.terminals.entry(id: Self.farTerminal))
    ProjectTreeRows.terminalActions(Self.farProject, navigation: s.navigation, store: s.store).open(entry)
    s.mirror()
    ProjectTreeListTests.spin()
    XCTAssertEqual(s.navigation.detail, .terminal(Self.farTerminal), "the pick opened the terminal")
    XCTAssertEqual(list.contentOffset.y, before, accuracy: 0.5, "a pick in the list: no scroll")
  }

  /// A session in a collapsed card opened from the search: the tree keeps its row standing once the core mirrors the
  /// selection, and the reveal waits for that row instead of spending itself on the card's header. Nothing expands.
  func testCollapsedCardSessionWaitsForItsRow() throws {
    let s = try beside()
    defer { s.close() }
    s.navigation.setProjectsCollapsed([Self.farProject], collapsed: true)
    ProjectTreeListTests.spin()
    XCTAssertFalse(s.rows.contains { $0.id == .session(Self.far) }, "precondition: the collapsed card hides the row")
    s.open(.session(Self.far))
    XCTAssertTrue(s.navigation.collapsedProjects.contains(Self.farProject), "the card stays collapsed")
    XCTAssertTrue(try s.visibility(.session(Self.far)).whole, "the selected row the card keeps stands on screen")
  }

  /// A terminal opened from the search, its card's terminals folded: the terminals row that holds it comes into view.
  func testTerminalBringsItsTerminalsRowIntoView() throws {
    let s = try beside(terminals: true)
    defer { s.close() }
    let row = ProjectTreeID.terminals(Self.farProject)
    XCTAssertFalse(try s.visibility(row).any, "precondition: the terminals row is below the screen")
    s.open(.terminal(Self.farTerminal))
    XCTAssertEqual(s.navigation.detail, .terminal(Self.farTerminal))
    XCTAssertTrue(try s.visibility(row).whole, "the terminals row stands whole on screen")
  }

  /// After the reveal the human scrolls away; a later refresh of the list does not scroll for the same route again.
  func testNoSecondScrollOnLaterRefresh() throws {
    let s = try beside()
    defer { s.close() }
    s.open(.session(Self.far))
    let list = try s.list()
    XCTAssertTrue(try s.visibility(.session(Self.far)).whole, "precondition: the reveal ran")
    let top = -list.adjustedContentInset.top
    list.setContentOffset(CGPoint(x: 0, y: top), animated: false)
    ProjectTreeListTests.spin()

    // A new agent appears in the first card: the list's rows change and lay out again.
    try Self.snapshot(s.store, adding: [ProjectTreeListTests.summary("p1-e", "p1", minute: 5)])
    ProjectTreeListTests.spin()
    let helper = try XCTUnwrap(
      ProjectTreeListTests.views(TreeRevealScrollView.self, in: list).first, "reveal helper in the collection")
    helper.setNeedsLayout()
    list.layoutIfNeeded()
    ProjectTreeListTests.spin()
    XCTAssertFalse(try s.visibility(.session(Self.far)).any, "one scroll per route change")
  }

  /// A session started from this device: the server's 202 opens its screen before the list knows it, and the core
  /// mirrors the selection of a row that does not exist yet. The reveal waits for the session's row, which the next
  /// sessions frame brings far below the screen, and then brings it into view.
  func testLaunchedSessionRevealsItsRowWhenItArrives() throws {
    let s = try beside()
    defer { s.close() }
    let launched = "p12-e"
    s.navigation.openLaunched(launched)
    s.mirror()
    ProjectTreeListTests.spin()
    XCTAssertFalse(s.rows.contains { $0.id == .session(launched) }, "precondition: the list does not know it yet")

    try Self.snapshot(s.store, adding: [ProjectTreeListTests.summary(launched, "p12", minute: 5)])
    ProjectTreeListTests.spin()
    XCTAssertTrue(try s.visibility(.session(launched)).whole, "the new session's row stands whole on screen")
  }

  /// A session opened from the search while the drawer is closed: the list scrolls out of sight, so the drawer opens
  /// on the row and does not move after it opens.
  func testClosedDrawerOpensOnTheRow() throws {
    let s = try drawer()
    defer { s.close() }
    XCTAssertFalse(s.navigation.listOnScreen, "precondition: the drawer is closed")
    XCTAssertFalse(try s.visibility(.session(Self.far)).any, "precondition: the row is below the drawer's list")
    s.open(.session(Self.far))
    XCTAssertTrue(try s.visibility(.session(Self.far)).whole, "the closed drawer's list already stands on the row")
    let before = try s.list().contentOffset.y

    s.navigation.setDrawerOpen(true, cause: .toggle)
    ProjectTreeListTests.spin()
    XCTAssertTrue(s.navigation.listOnScreen, "the drawer is open")
    XCTAssertEqual(try s.list().contentOffset.y, before, accuracy: 0.5, "no jump after the drawer opens")
    XCTAssertTrue(try s.visibility(.session(Self.far)).whole, "the open drawer shows the row")
  }
}
