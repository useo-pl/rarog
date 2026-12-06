@testable import RarogUI
import UIKit
import XCTest

/// The list's drawer on an unfolded phone in portrait: the dim beside the open drawer takes taps in the window's
/// safe-area insets too, and the swipe from the left edge is a recognizer on the window, on only while the drawer can
/// open and never while the right panel's drawer stands. Owner: app shell.
extension MainSplitViewTests {
  /// The dim takes a tap anywhere beside the open drawer, also in the window's safe-area insets: with its content shape
  /// taken before it extended into the insets, a tap there went to the session under the dim and the drawer stayed
  /// open.
  func testListDrawerDimTakesTapsInTheSafeAreaInsets() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    rig.window.rootViewController?.additionalSafeAreaInsets = UIEdgeInsets(top: 40, left: 30, bottom: 21, right: 30)
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    let strip = CGPoint(x: 669 - 45, y: 475)
    let session = try XCTUnwrap(rig.window.hitTest(strip, with: nil), "the session under the closed drawer")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open")
    let dim = try XCTUnwrap(rig.window.hitTest(strip, with: nil), "the dim beside the drawer")
    XCTAssertFalse(dim === session || dim.isDescendant(of: session), "the dim stands over the session")

    for point in [CGPoint(x: 669 - 5, y: 475), CGPoint(x: 669 - 45, y: 5), CGPoint(x: 669 - 45, y: 951 - 5)] {
      XCTAssertTrue(rig.window.hitTest(point, with: nil) === dim, "\(point): the dim takes the tap")
    }
  }

  /// The left edge opens the list's drawer only over an open screen with the drawer closed and the right panel's
  /// drawer down; the right edge rests while the list's drawer is open. Neither edge stands on the column.
  func testEdgeSwipesExcludeEachOther() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    XCTAssertEqual(listEdgeSwipe(rig)?.isEnabled ?? false, false, "no screen: the list fills the window")
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(listEdgeSwipe(rig)?.isEnabled, true, "a session with the drawer closed: the left edge opens it")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(listEdgeSwipe(rig)?.isEnabled, false, "the drawer open: the left edge rests")
    XCTAssertEqual(panelEdgeSwipe(rig)?.isEnabled, false, "the list's drawer open: the right edge rests")

    rig.navigation.toggleList()
    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "the panel's drawer is open")
    XCTAssertEqual(listEdgeSwipe(rig)?.isEnabled, false, "the panel's drawer open: the left edge rests")
  }

  /// Each edge refuses to begin while the other edge's swipe is under way, so the two drawers never pull out together.
  func testEachEdgeRefusesWhileTheOtherSwipes() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let left = try XCTUnwrap(listEdgeSwipe(rig))
    let right = try XCTUnwrap(panelEdgeSwipe(rig))
    XCTAssertEqual(left.delegate?.gestureRecognizerShouldBegin?(left), true, "nothing under way: the left edge")
    XCTAssertEqual(right.delegate?.gestureRecognizerShouldBegin?(right), true, "nothing under way: the right edge")

    for (edge, other, name) in [(UIRectEdge.left, right, "a left swipe stops the right edge"),
                                (UIRectEdge.right, left, "a right swipe stops the left edge")] {
      let running = RunningEdgePan()
      running.edges = edge
      rig.window.addGestureRecognizer(running)
      XCTAssertEqual(other.delegate?.gestureRecognizerShouldBegin?(other), false, name)
      rig.window.removeGestureRecognizer(running)
    }
  }

  /// Something that comes up in front of the session while the left edge's swipe is under way (Cmd+S's search window,
  /// a popover) cancels the swipe: the pull goes back and the lift opens nothing under it.
  func testListEdgeSwipeCancelsWhenAPresentationComesUpMidSwipe() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let view = try XCTUnwrap(listEdgeSwipe(rig)?.delegate as? ListDrawerEdgeSwipeView)
    view.handle(.began, travel: 2)
    view.handle(.changed, travel: 20)
    let cover = UIViewController()
    rig.window.rootViewController?.present(cover, animated: false)
    rig.spin()
    view.handle(.changed, travel: 80)
    view.handle(.ended, travel: 160)
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerOpen, "the lift opens no drawer under the presentation")
    cover.dismiss(animated: false)
    rig.spin()

    var blocked = false
    var moves: [CGFloat] = []
    var ends: [CGFloat?] = []
    let probe = ListDrawerEdgeSwipeView()
    probe.blocked = { _ in blocked }
    probe.moved = { moves.append($0) }
    probe.ended = { ends.append($0) }
    probe.handle(.began, travel: 2)
    probe.handle(.changed, travel: 20)
    blocked = true
    probe.handle(.changed, travel: 80)
    probe.handle(.ended, travel: 160)
    XCTAssertEqual(moves, [2, 20], "no pull once something stands in front")
    XCTAssertFalse(ends.isEmpty, "the pull is cleared")
    XCTAssertTrue(ends.allSatisfy { $0 == nil }, "the swipe ends cancelled: \(ends)")
  }

  /// The column (an unfolded phone in landscape) has no left edge swipe: the list stands beside the screen.
  func testColumnHasNoListEdgeSwipe() throws {
    let rig = try Rig(width: 951, height: 669)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(rig.navigation.listPlacement, .column)
    XCTAssertNil(listEdgeSwipe(rig))
  }

  private func listEdgeSwipe(_ rig: Rig) -> UIScreenEdgePanGestureRecognizer? {
    rig.window.gestureRecognizers?
      .compactMap { $0 as? UIScreenEdgePanGestureRecognizer }
      .first { $0.edges == .left }
  }

  private func panelEdgeSwipe(_ rig: Rig) -> UIScreenEdgePanGestureRecognizer? {
    rig.window.gestureRecognizers?
      .compactMap { $0 as? UIScreenEdgePanGestureRecognizer }
      .first { $0.edges == .right }
  }
}

/// A swipe from an edge that is under way, for the other edge's question whether it may begin.
private final class RunningEdgePan: UIScreenEdgePanGestureRecognizer {
  override var state: UIGestureRecognizer.State {
    get { .changed }
    set {}
  }
}
