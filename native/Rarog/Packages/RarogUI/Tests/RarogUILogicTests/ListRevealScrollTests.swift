import CoreGraphics
import Foundation
import RarogCore
@testable import RarogUI
import Testing

// A screen opened elsewhere than the list: whether the list owes it a scroll, to which row, and where to. On the real
// list: `RarogUIKitTests/TreeListRevealScrollTests`. Owner: list.

@Suite("list reveal scroll")
@MainActor
struct ListRevealScrollTests {
  private typealias Reveal = ListRevealScroll

  private func navigation() -> RarogNavigation {
    RarogNavigation(prefs: MemoryPreferences())
  }

  @Test("a session opened from a tab, a shortcut or a notification leaves a reveal for the list")
  func routeFromElsewhereLeavesReveal() {
    let nav = navigation()
    nav.detail = .session("a")
    #expect(nav.pendingListReveal != nil)
    nav.spendListReveal()
    nav.detail = .terminal("t1")
    #expect(nav.pendingListReveal != nil, "a terminal too")
  }

  @Test("a row picked in the list leaves no reveal: the human already sees it")
  func listPickLeavesNone() {
    let nav = navigation()
    nav.pickedInList { nav.detail = .session("a") }
    #expect(nav.pendingListReveal == nil)
    nav.detail = .session("b")
    #expect(nav.pendingListReveal != nil, "the pick names only its own write")
  }

  @Test("a pick that writes no route (a refused new terminal) leaves nothing for the next route change")
  func pickWithoutWriteLeavesNothing() {
    let nav = navigation()
    nav.pickedInList { nav.openTerminal(.next, in: "/Users/demo/p1", state: AppState(clientBuild: 1)) }
    #expect(nav.detail == nil, "the terminal feature is off: refused")
    nav.detail = .session("a")
    #expect(nav.pendingListReveal != nil, "the next route change from elsewhere still reveals its row")
  }

  @Test("the screen already on the route, a project screen, the Inbox and the list alone leave no reveal")
  func otherChangesLeaveNone() {
    let nav = navigation()
    nav.detail = .session("a")
    nav.spendListReveal()
    nav.detail = .session("a")
    #expect(nav.pendingListReveal == nil, "the same screen picked again")
    nav.detail = .project("/p")
    #expect(nav.pendingListReveal == nil)
    nav.detail = .inbox
    #expect(nav.pendingListReveal == nil)
    nav.detail = .session("b")
    nav.detail = nil
    #expect(nav.pendingListReveal == nil, "back to the list alone: the return scroll's case")
  }

  @Test("the route moving to the terminal its agent stands in keeps the reveal it had, and adds none")
  func adoptionKeepsReveal() {
    var state = AppState(clientBuild: 1)
    state.sessions["a"] = Sample.session(id: "a", extra: #""termId":"0123456789abcdef""#)
    let nav = navigation()
    nav.detail = .session("a")
    nav.settleHostedRoute(state)
    #expect(nav.detail == .terminal("0123456789abcdef"))
    #expect(nav.pendingListReveal != nil, "the notification's reveal survives the move")

    let picked = navigation()
    picked.pickedInList { picked.detail = .session("a") }
    picked.settleHostedRoute(state)
    #expect(picked.pendingListReveal == nil, "a row tapped in the list stays without a scroll")
  }

  @Test("the reveal animates only where the list stood on screen at the change and still does, without Reduce Motion")
  func animation() {
    let nav = navigation()
    nav.noteListPlacement(.column)
    nav.detail = .session("a")
    let beside = nav.pendingListReveal
    #expect(beside?.listShown == true)
    #expect(Reveal.animates(beside, listOnScreen: true, reduceMotion: false))
    #expect(!Reveal.animates(beside, listOnScreen: true, reduceMotion: true))
    #expect(!Reveal.animates(beside, listOnScreen: false, reduceMotion: false))

    let drawer = navigation()
    drawer.noteListPlacement(.drawer)
    drawer.detail = .session("a")
    #expect(drawer.pendingListReveal?.listShown == false, "the closed drawer: the scroll runs out of sight")
    #expect(!Reveal.animates(drawer.pendingListReveal, listOnScreen: true, reduceMotion: false))
  }

  @Test("the screen's row: the session, the agent standing in the terminal on screen, else the terminal in its project")
  func targets() {
    var state = AppState(clientBuild: 1)
    let hosted = Sample.session(id: "a", title: "atlas", extra: #""termId":"0123456789abcdef""#)
    state.sessions["a"] = hosted
    let nav = navigation()
    nav.detail = .session("a")
    #expect(nav.listRevealTarget(state) == .session("a", project: hosted.projectKey))
    nav.detail = .terminal("0123456789abcdef")
    #expect(nav.listRevealTarget(state) == .session("a", project: hosted.projectKey), "the agent's row holds the plate")
    nav.terminalCwds["fedcba9876543210"] = "/Users/demo/Projects/atlas/"
    nav.detail = .terminal("fedcba9876543210")
    #expect(nav.listRevealTarget(state) == .terminal("fedcba9876543210", project: "/Users/demo/Projects/atlas"))
    nav.detail = .inbox
    #expect(nav.listRevealTarget(state) == nil)
  }

  @Test("a session this device just started, which the list does not know yet, waits for its row until the grace ends")
  func launchedSessionWaitsForItsRow() throws {
    let start = Date(timeIntervalSince1970: 1_000_000)
    let state = AppState(clientBuild: 1)
    let nav = navigation()
    nav.openLaunched("new", now: start)
    let target = nav.listRevealTarget(state, now: start.addingTimeInterval(1))
    #expect(Reveal.row(for: try #require(target), in: Self.rows, mirrored: true) == .wait, "the 202 came first")
    let late = nav.listRevealTarget(state, now: start.addingTimeInterval(RarogNavigation.launchGrace + 1))
    #expect(Reveal.row(for: try #require(late), in: Self.rows, mirrored: true) == .none, "the list never got it")

    var known = state
    known.sessions["new"] = Sample.session(id: "new", title: "atlas")
    let arrived = nav.listRevealTarget(known, now: start.addingTimeInterval(1))
    let rows = Self.rows + [.session("new")]
    #expect(Reveal.row(for: try #require(arrived), in: rows, mirrored: true) == .row(rows.count - 1))

    let other = navigation()
    other.detail = .session("gone")
    let unknown = other.listRevealTarget(state, now: start)
    #expect(Reveal.row(for: try #require(unknown), in: Self.rows, mirrored: true) == .none, "not started here")
  }

  // MARK: - The row that stands for the screen

  /// Two cards: "/p" expanded with its terminals unfolded, "/q" expanded with its terminals folded; "/r" collapsed.
  private static let rows: [ProjectTreeID] = [
    .project("/p"), .session("a"), .terminals("/p"), .terminal("t1"), .terminal("t2"), .newTerminal("/p"),
    .project("/q"), .session("b"), .terminals("/q"),
    .project("/r"),
  ]

  @Test("a session: its own row")
  func sessionRow() {
    #expect(Reveal.row(for: .session("b", project: "/q"), in: Self.rows, mirrored: false) == .row(7))
  }

  @Test("a session whose row the list has not built yet waits for the list's mirror of the selection")
  func sessionWaitsForMirror() {
    #expect(Reveal.row(for: .session("c", project: "/r"), in: Self.rows, mirrored: false) == .wait)
  }

  @Test("a session the list does not show once it is mirrored: its project's header, else nothing")
  func sessionFallsBackToHeader() {
    #expect(Reveal.row(for: .session("c", project: "/r"), in: Self.rows, mirrored: true) == .row(9))
    #expect(Reveal.row(for: .session("c", project: "/x"), in: Self.rows, mirrored: true) == .none)
    #expect(Reveal.row(for: .session("c", project: nil), in: Self.rows, mirrored: true) == .none)
  }

  @Test("a terminal: its own unfolded row, else its card's terminals row, else its card's header")
  func terminalRows() {
    #expect(Reveal.row(for: .terminal("t2", project: "/p"), in: Self.rows, mirrored: true) == .row(4))
    #expect(Reveal.row(for: .terminal("t3", project: "/q"), in: Self.rows, mirrored: true) == .row(8))
    #expect(Reveal.row(for: .terminal("t4", project: "/r"), in: Self.rows, mirrored: true) == .row(9))
    #expect(Reveal.row(for: .terminal(nil, project: "/q"), in: Self.rows, mirrored: true) == .row(8), "still opening")
    #expect(Reveal.row(for: .terminal("t5", project: "/x"), in: Self.rows, mirrored: true) == .none)
  }

  // MARK: - The offset

  /// A 700 pt collection with a 50 pt bar on top and an 80 pt footer card at the bottom, 3000 pt of content: at
  /// offset 0 the visible part runs from 50 to 620.
  private static let viewport = ListReturnScroll.Viewport(
    offset: 0, boundsHeight: 700, contentHeight: 3000, insetTop: 50, insetBottom: 80)

  @Test("a row standing whole in the visible part keeps the list where it is")
  func wholeRowStays() {
    #expect(Reveal.offset(.init(minY: 50, maxY: 100), in: Self.viewport) == nil)
    #expect(Reveal.offset(.init(minY: 570, maxY: 620), in: Self.viewport) == nil, "flush with the footer card")
  }

  @Test("a row cut by an edge or out of sight is centered in the visible part")
  func cutRowCentered() {
    // Center of the visible part (570 pt high) at the row's center: 625 − 50 − 285.
    #expect(Reveal.offset(.init(minY: 600, maxY: 650), in: Self.viewport) == 290, "cut by the footer card")
    #expect(Reveal.offset(.init(minY: 2000, maxY: 2050), in: Self.viewport) == 1690, "far below")
    let scrolled = ListReturnScroll.Viewport(
      offset: 1000, boundsHeight: 700, contentHeight: 3000, insetTop: 50, insetBottom: 80)
    #expect(Reveal.offset(.init(minY: 30, maxY: 80), in: scrolled) == -50, "near the top: held at the content's start")
  }

  @Test("a jump pill on screen covers its band of the visible part; a pill that gave way or is absent covers nothing")
  func pillBandsShrinkTheVisiblePart() {
    let side = ListJumpPill.Side(waiting: 1, target: .session("z"))
    let heights = ListJumpPill.PillHeights(above: 40, below: 60)
    let below = Reveal.PillBands(.init(below: side), fits: true, heights: heights)
    #expect(below == .init(top: 0, bottom: 60), "only the bottom band")
    #expect(Reveal.PillBands(.init(above: side), fits: true, heights: heights) == .init(top: 40, bottom: 0))
    #expect(Reveal.PillBands(.init(above: side, below: side), fits: true, heights: heights) == .init(top: 40, bottom: 60))
    #expect(Reveal.PillBands(.init(above: side, below: side), fits: false, heights: heights) == .init(top: 0, bottom: 0),
            "pills that gave way are not drawn")
    #expect(Reveal.PillBands(.none, fits: true, heights: heights) == .init(top: 0, bottom: 0))

    // The visible part runs from 50 to 620; the bottom pill covers 560 to 620. A row whole above the footer card but
    // under the pill is centered between the bar and the pill (510 pt): 565 − 50 − 255.
    #expect(Reveal.offset(.init(minY: 510, maxY: 560), in: Self.viewport, pills: below) == nil, "flush with the pill")
    #expect(Reveal.offset(.init(minY: 540, maxY: 590), in: Self.viewport) == nil, "whole above the footer card")
    #expect(Reveal.offset(.init(minY: 540, maxY: 590), in: Self.viewport, pills: below) == 260, "under the pill")
  }

  @Test("centering between the pills never scrolls past the content's start")
  func pillBandsKeepTheContentStart() {
    let side = ListJumpPill.Side(waiting: 1, target: .session("z"))
    let above = Reveal.PillBands(.init(above: side), fits: true, heights: .init(above: 40, below: 60))
    let scrolled = ListReturnScroll.Viewport(
      offset: 1000, boundsHeight: 700, contentHeight: 3000, insetTop: 50, insetBottom: 80)
    #expect(Reveal.offset(.init(minY: 30, maxY: 80), in: scrolled, pills: above) == -50, "the bar's inset, not the pill's")
  }
}
