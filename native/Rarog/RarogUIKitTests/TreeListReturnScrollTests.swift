@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// Coming back from a session to the list alone (`TreeReturnScroll`): the real `SessionListView` in the list's drawer
/// (`ListDrawer`) over an empty screen, with the list's look as `MainSplitView` gives it. The route is cleared by code
/// (a closed session, the Live Activity link), and the drawer's list grows over the whole window. The rule itself:
/// `RarogUILogicTests/ListReturnScrollTests`.
@MainActor
final class TreeListReturnScrollTests: XCTestCase {
  private struct Host: View {
    let store: RarogStore
    let navigation: RarogNavigation

    var body: some View {
      ZStack {
        Color.clear
        ListDrawer(
          navigation: navigation, width: ListDrawerMetrics.width(window: 393, ideal: 320), followers: PanelSwipeFollowers()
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
    let list: UICollectionView
    let rows: [ProjectTreeRow]

    var insets: UIEdgeInsets { list.adjustedContentInset }

    /// The row's frame in content coordinates against the visible part (under the bar, above the footer card).
    func visibility(_ id: String) throws -> (whole: Bool, any: Bool) {
      let index = try XCTUnwrap(rows.firstIndex { $0.sessionId == id }, "row \(id)")
      let frame = try XCTUnwrap(list.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame)
      let top = list.contentOffset.y + insets.top
      let bottom = list.contentOffset.y + list.bounds.height - insets.bottom
      return (frame.minY >= top - 0.5 && frame.maxY <= bottom + 0.5, frame.maxY > top && frame.minY < bottom)
    }

    /// Opens the session the way the app does (route, then the visit in the history the root view notes).
    func open(_ id: String) {
      navigation.detail = .session(id)
      navigation.noteSessionVisit(store.state)
      ProjectTreeListTests.spin()
    }

    /// Back to the list: the route cleared by code (Live Activity, a closed session).
    func goBack() {
      navigation.detail = nil
    }

    func close() { window.isHidden = true }
  }

  private static func window(store: RarogStore, navigation: RarogNavigation) -> UIWindow {
    navigation.noteListPlacement(.drawer)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    window.traitOverrides.horizontalSizeClass = .compact
    window.overrideUserInterfaceStyle = .light
    window.rootViewController = UIHostingController(rootView: Host(store: store, navigation: navigation))
    window.makeKeyAndVisible()
    return window
  }

  private func alone() throws -> Rig {
    let store = try ProjectTreeListTests.store()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let window = Self.window(store: store, navigation: navigation)
    ProjectTreeListTests.spin()
    let rows = store.state.projectTreeRows(collapsed: navigation.collapsedProjects, openCwd: nil, jumpCwd: nil)
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first {
        $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) == rows.count
      }, "tree list in the window")
    return Rig(store: store, navigation: navigation, window: window, list: list, rows: rows)
  }

  /// The last opened session entered another way than its row (a notification, the search window), its row far below
  /// the screen: the first frame that draws the list over the whole window already shows that row, and the list stays
  /// there. A scroll after that frame (a SwiftUI `onChange`, a later layout) would show the list off the row first; if
  /// the return were not taken once, the human's scroll away would be undone by the next layout.
  func testReturnBringsFarRowIntoViewOnce() throws {
    let s = try alone()
    defer { s.close() }
    let target = try XCTUnwrap(s.rows.last?.sessionId, "last agent row")
    XCTAssertFalse(try s.visibility(target).any, "precondition: the row is entirely below the visible part")
    s.open(target)
    XCTAssertFalse(s.navigation.listOnScreen, "the session covers the closed drawer's list")
    // The entry brought the row into the closed drawer's list (`TreeRevealScroll`); the human scrolled that list back
    // to the top in the drawer since.
    s.list.setContentOffset(CGPoint(x: 0, y: -s.insets.top), animated: false)
    ProjectTreeListTests.spin()
    XCTAssertFalse(try s.visibility(target).any, "precondition: the closed drawer's list does not stand on the row")

    let probe = CommitProbe { [s] in
      ListSample(width: s.list.bounds.width, whole: (try? s.visibility(target).whole) ?? false)
    }
    s.goBack()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    probe.stop()
    let first = try XCTUnwrap(probe.first(atLeast: s.window.bounds.width), "the list grew over the window")
    XCTAssertTrue(first.whole, "the first frame of the list over the whole window already shows the row")
    let during = s.list.contentOffset.y

    ProjectTreeListTests.spin()
    XCTAssertTrue(try s.visibility(target).whole, "the row stays on screen")
    XCTAssertEqual(s.list.contentOffset.y, during, accuracy: 0.5, "no jump after the first layouts")

    // The human scrolls back to the top; a later layout does not scroll for the same return again.
    s.list.setContentOffset(CGPoint(x: 0, y: -s.insets.top), animated: false)
    let helper = try XCTUnwrap(
      ProjectTreeListTests.views(TreeReturnScrollView.self, in: s.list).first, "return helper in the collection")
    helper.setNeedsLayout()
    s.list.layoutIfNeeded()
    ProjectTreeListTests.spin()
    XCTAssertEqual(s.list.contentOffset.y, -s.insets.top, accuracy: 0.5, "one scroll per return")
  }

  /// The app launched straight into a session (a notification tap): the list has never been on screen, and the first
  /// return still finds it laid out with the tree rows and scrolls before the first frame of the list over the
  /// window. If the collection only got its rows after the first layout over the whole window, the return would be
  /// spent without a scroll.
  func testReturnAfterLaunchIntoSessionBringsRowIntoView() throws {
    let store = try ProjectTreeListTests.store()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let rows = store.state.projectTreeRows(collapsed: navigation.collapsedProjects, openCwd: nil, jumpCwd: nil)
    let target = try XCTUnwrap(rows.last?.sessionId, "last agent row")
    navigation.detail = .session(target)
    navigation.noteSessionVisit(store.state)
    let window = Self.window(store: store, navigation: navigation)
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    XCTAssertNotNil(navigation.detail, "the session is on screen")
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first {
        $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) == rows.count
      }, "tree list in the closed drawer")
    let index = try XCTUnwrap(rows.firstIndex { $0.sessionId == target })
    func whole() throws -> Bool {
      let insets = list.adjustedContentInset
      let frame = try XCTUnwrap(list.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame)
      return frame.minY >= list.contentOffset.y + insets.top - 0.5
        && frame.maxY <= list.contentOffset.y + list.bounds.height - insets.bottom + 0.5
    }

    let probe = CommitProbe { ListSample(width: list.bounds.width, whole: (try? whole()) ?? false) }
    navigation.detail = nil
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    probe.stop()
    let first = try XCTUnwrap(probe.first(atLeast: window.bounds.width), "the list grew over the window")
    XCTAssertTrue(first.whole, "the first frame of the list over the whole window already shows the row")
    ProjectTreeListTests.spin()
    XCTAssertTrue(try whole(), "the row stays on screen")
  }

  /// A return while the list has no tree rows yet (the skeleton before the first session list, e.g. after a new
  /// login with the session route kept): there is nothing to scroll, so the return is spent. The skeleton rows report
  /// no collection, so the helper view only mounts with the first tree rows; if the return were still pending then,
  /// the list would jump to the row long after the return.
  func testReturnOverSkeletonIsNotReplayedWhenRowsArrive() throws {
    let loaded = try ProjectTreeListTests.store()
    let target = try XCTUnwrap(
      loaded.state.projectTreeRows(collapsed: RarogNavigation(prefs: MemoryPreferences()).collapsedProjects,
                                   openCwd: nil, jumpCwd: nil).last?.sessionId,
      "last agent row of the fixture")
    let store = RarogStore.live(
      config: RarogConfig(baseURL: URL(string: "http://127.0.0.1:9")!, clientLabel: "test·Rarog", build: 1),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    store.dispatch(.loggedIn)
    try TreeAnchorFixture.connect(store)
    XCTAssertFalse(store.state.sessionsLoaded, "precondition: the skeleton")
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session(target)
    navigation.noteSessionVisit(store.state)
    let window = Self.window(store: store, navigation: navigation)
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()

    navigation.detail = nil
    ProjectTreeListTests.spin()
    let sessions = (ProjectTreeListTests.projects + ProjectTreeListTests.below).flatMap { project in
      ["a", "b", "c", "d"].enumerated().map { index, suffix in
        ProjectTreeListTests.summary("\(project)-\(suffix)", project, minute: index)
      }
    } + [ProjectTreeListTests.summary("p7-a", "p7", minute: 0)]
    try TreeAnchorFixture.frame(
      store, #"{"type":"sessions-snapshot","sessions":[\#(sessions.joined(separator: ","))]}"#)
    ProjectTreeListTests.spin()

    let rows = store.state.projectTreeRows(collapsed: navigation.collapsedProjects, openCwd: nil, jumpCwd: nil)
    XCTAssertEqual(navigation.lastVisitedSession(store.state), target, "the plate row is the far one")
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first {
        $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) == rows.count
      }, "tree list with the rows")
    XCTAssertFalse(
      ProjectTreeListTests.views(TreeReturnScrollView.self, in: list).isEmpty, "the helper mounted with the rows")
    XCTAssertEqual(list.contentOffset.y, -list.adjustedContentInset.top, accuracy: 0.5, "the list stays at the top")
  }

  /// A last opened row already on screen keeps the list where it was: the return does not move the content offset.
  func testReturnLeavesVisibleRowInPlace() throws {
    let s = try alone()
    defer { s.close() }
    let target = try XCTUnwrap(s.rows.first { $0.sessionId != nil }?.sessionId, "first agent row")
    XCTAssertTrue(try s.visibility(target).whole, "precondition: the row is on screen")
    let before = s.list.contentOffset.y
    s.open(target)
    s.goBack()
    ProjectTreeListTests.spin()
    XCTAssertEqual(s.list.contentOffset.y, before, accuracy: 0.5, "visible row: no scroll")
  }
}

/// The tree list as one committed frame drew it: its width and whether the target row stands whole in view.
private struct ListSample {
  let width: CGFloat
  let whole: Bool
}

private extension CommitProbe<ListSample> {
  /// The first frame that drew the list at `width` or wider: the list over the whole window.
  func first(atLeast width: CGFloat) -> ListSample? { samples.first { $0.width >= width - 0.5 } }
}
