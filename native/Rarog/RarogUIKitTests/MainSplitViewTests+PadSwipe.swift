import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The real split view in an iPad window at a regular width, where the list and the right panel stand as columns: the
/// window's swipe opens and closes the panel's column, and where the panel fits only without the list it hides the
/// list and opens the panel in one lift. While the finger is down only the panel's box moves over the session; the list
/// and the stored choices stay as they were until the lift, and a lift short of the threshold or a cancel writes
/// nothing. A start on the panel or on its width handle is theirs. The split view's own edge gesture is off, so a fast
/// swipe from the leading edge is the window's alone. Owner: app shell.
extension MainSplitViewTests {
  /// An 11-inch iPad in landscape: the panel does not fit beside the list (890 pt) but fits without it (1210 pt). A
  /// leftward swipe takes the panel's box along under the finger, and its lift hides the list and stands the panel at
  /// once, without waiting for the detail column's next measurement. A rightward swipe then closes the panel and leaves
  /// the list hidden, also for the next launch.
  func testPadSwapOpensThePanelAtOnceAndTheListStaysHiddenAfterIt() throws {
    let rig = try Rig(width: 1210, height: 834, phone: false)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    guard case .beside = rig.layout?.list else {
      return XCTFail("the list stands beside: \(String(describing: rig.layout?.line))")
    }
    XCTAssertFalse(rig.navigation.inspector.canOpen, "no room for the panel beside the list")
    let swipe = try XCTUnwrap(panelSwipe(rig), "the iPad window's swipe")
    XCTAssertTrue(swipe.begin(at: CGPoint(x: 800, y: 417), step: .left), "a leftward swipe takes the panel")
    swipe.handle(.began, travel: 10)
    swipe.handle(.changed, travel: 120)
    rig.spin()
    let pulled = try XCTUnwrap(Self.panelScroll(in: rig.window), "the panel's box under the finger")
    XCTAssertGreaterThan(pulled.convert(pulled.bounds, to: rig.window).minX, 1210 - 320 + 40, "only partway in")
    guard case .beside = rig.layout?.list else {
      return XCTFail("the list does not move with the finger: \(String(describing: rig.layout?.line))")
    }
    XCTAssertFalse(rig.navigation.listCollapsed, "nothing stored while the finger is down")

    swipe.handle(.ended, travel: 120)
    XCTAssertTrue(rig.navigation.inspectorVisible(rig.store.state), "the lift stands the panel at once")
    XCTAssertTrue(rig.navigation.listCollapsed, "and hides the list")
    rig.spin()
    XCTAssertEqual(rig.layout?.list, .hidden, "the list column is hidden")
    let box = try XCTUnwrap(Self.panelScroll(in: rig.window), "the panel stands")
    XCTAssertEqual(box.convert(box.bounds, to: rig.window).maxX, 1210 - ControlMetrics.Box.screenInset, accuracy: 1)
    XCTAssertTrue(rig.prefs.bool(forKey: NavigationPreferences.listCollapsed), "the hide is stored")

    XCTAssertTrue(swipe.begin(at: CGPoint(x: 400, y: 417), step: .right), "a rightward swipe takes the open panel")
    swipe.handle(.began, travel: 10)
    swipe.handle(.ended, travel: 120)
    rig.spin()
    XCTAssertFalse(rig.navigation.inspectorVisible(rig.store.state), "the lift closes the panel")
    XCTAssertNil(Self.panelScroll(in: rig.window), "the panel leaves the window")
    XCTAssertEqual(rig.layout?.list, .hidden, "the list stays hidden after the panel")
    XCTAssertTrue(rig.prefs.bool(forKey: NavigationPreferences.listCollapsed), "also for the next launch")
  }

  /// A swap that does not happen, lifted short of the threshold or cancelled, leaves the list beside the session, the
  /// panel closed and nothing stored.
  func testPadSwapThatDoesNotHappenWritesNothing() throws {
    let rig = try Rig(width: 1210, height: 834, phone: false)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let swipe = try XCTUnwrap(panelSwipe(rig), "the iPad window's swipe")
    for lift: CGFloat? in [ListDrawerPull.opens - 20, nil] {
      let name = lift.map { "lift at \($0)" } ?? "cancelled"
      XCTAssertTrue(swipe.begin(at: CGPoint(x: 800, y: 417), step: .left), name)
      swipe.handle(.began, travel: 10)
      swipe.handle(.changed, travel: 120)
      if let lift { swipe.handle(.ended, travel: lift) } else { swipe.handle(.cancelled, travel: 0) }
      rig.spin()
      XCTAssertFalse(rig.navigation.inspectorVisible(rig.store.state), "\(name): no panel")
      XCTAssertNil(Self.panelScroll(in: rig.window), "\(name): the box went back out")
      XCTAssertFalse(rig.navigation.listCollapsed, "\(name): the list stays")
      XCTAssertNil(rig.prefs.object(forKey: NavigationPreferences.listCollapsed), "\(name): nothing stored")
      guard case .beside = rig.layout?.list else {
        return XCTFail("\(name): the list beside: \(String(describing: rig.layout?.line))")
      }
    }
  }

  /// A 13-inch iPad in landscape has room for both columns: a leftward swipe opens the panel beside the shown list.
  /// With the panel open, a start on the panel and on its width handle, whose strip reaches out over the session,
  /// opens and closes nothing; a start on the session closes it.
  func testPadSwipeOpensThePanelBesideTheListAndLeavesItsHandleAlone() throws {
    let rig = try Rig(width: 1376, height: 1032, phone: false)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let swipe = try XCTUnwrap(panelSwipe(rig), "the iPad window's swipe")
    XCTAssertTrue(swipe.begin(at: CGPoint(x: 900, y: 516), step: .left))
    swipe.handle(.began, travel: 10)
    swipe.handle(.ended, travel: 120)
    rig.spin()
    XCTAssertTrue(rig.navigation.inspectorVisible(rig.store.state), "the panel opens")
    XCTAssertFalse(rig.navigation.listCollapsed, "beside the list")
    guard case .beside = rig.layout?.list else {
      return XCTFail("the list stays beside: \(String(describing: rig.layout?.line))")
    }

    let edge = 1376 - CGFloat(rig.navigation.inspector.displayedWidth)
    let handle = edge - InspectorResizeHandle.hitWidth / 2 + 2
    for (name, x) in [("on the panel", edge + 100), ("on the handle beside the session", handle)] {
      for step in [PanelSwipe.Step.right, .left] {
        XCTAssertFalse(swipe.begin(at: CGPoint(x: x, y: 516), step: step), "\(name), \(step)")
      }
    }
    XCTAssertTrue(swipe.begin(at: CGPoint(x: 700, y: 516), step: .right), "a start on the session closes it")
    swipe.handle(.cancelled, travel: 0)
    rig.spin()
    XCTAssertTrue(rig.navigation.inspectorVisible(rig.store.state), "the cancel leaves it open")
  }

  /// An 11-inch iPad in portrait has no room for the panel even without the list: a leftward swipe does nothing and
  /// the list stays shown, not stored as hidden.
  func testPadWithoutRoomForThePanelKeepsTheList() throws {
    let rig = try Rig(width: 834, height: 1210, phone: false)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let swipe = try XCTUnwrap(panelSwipe(rig), "the iPad window's swipe")
    XCTAssertFalse(swipe.begin(at: CGPoint(x: 600, y: 600), step: .left), "a leftward swipe does nothing")
    XCTAssertFalse(rig.navigation.listCollapsed)
    XCTAssertNil(rig.prefs.object(forKey: NavigationPreferences.listCollapsed), "nothing stored")
    XCTAssertFalse(swipe.begin(at: CGPoint(x: 600, y: 600), step: .right), "the list already stands beside")
  }

  /// The split view's own edge gesture is off on the iPad, with the list beside and with it hidden from the launch (its
  /// column never loaded), and turning it off leaves the shown list column in place; it stays on beside a phone's list
  /// column and goes off again where a phone's list turns back into a drawer. With it on, a fast swipe from the leading
  /// edge was the system's and laid the list over the session.
  func testPadTurnsTheSplitViewsEdgeGestureOff() throws {
    for hidden in [false, true] {
      let rig = try Rig(width: 1210, height: 834, listHidden: hidden, phone: false)
      defer { rig.close() }
      rig.navigation.selectSession("a")
      rig.spin()
      XCTAssertEqual(rig.split?.presentsWithGesture, false, "list \(hidden ? "hidden" : "shown"): the gesture is off")
      if !hidden {
        guard case .beside = rig.layout?.list else {
          return XCTFail("the list stays beside: \(String(describing: rig.layout?.line))")
        }
      }
    }
    let phone = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { phone.close() }
    phone.navigation.selectSession("a")
    phone.spin()
    XCTAssertEqual(phone.split?.presentsWithGesture, false, "a phone's list drawer: the gesture is off")
    phone.resize(width: 900, height: 402, horizontal: .regular, vertical: .compact)
    XCTAssertEqual(phone.navigation.listPlacement, .column)
    XCTAssertEqual(phone.split?.presentsWithGesture, true, "a phone's list column keeps the gesture")
    phone.resize(width: 402, height: 874, horizontal: .compact, vertical: .regular)
    XCTAssertEqual(phone.navigation.listPlacement, .drawer)
    XCTAssertEqual(phone.split?.presentsWithGesture, false, "back to the drawer: off again")
  }

  /// Only the detail's probe holds the split view's edge gesture. In a phone's turn from the drawer to the column the
  /// split view can lay its empty column over the session while the navigation already says column, and SwiftUI updates
  /// the probes one after the other: for a moment the detail's probe has the new value while the empty column's probe
  /// still stands. Two holders with different values write each other's value back without end (a hang or a stack
  /// overflow). Here the empty column stands over a regular phone width's session with its probe's live read saying the
  /// list is no longer a drawer, as in that turn, and the detail's probe takes the column's value first: the gesture
  /// settles at the detail's value with one write.
  func testOnlyTheDetailsProbeHoldsTheEdgeGesture() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    let split = try XCTUnwrap(rig.split, "the split view")
    XCTAssertEqual(split.presentsWithGesture, false, "a phone's list drawer: the gesture is off")
    let detail = try XCTUnwrap(
      Self.splitProbe(split, in: .secondary), "the detail's probe: \(Self.splitProbes(rig))")
    let column = try XCTUnwrap(
      Self.splitProbe(split, in: .primary), "the empty column's probe: \(Self.splitProbes(rig))")
    let writes = GestureWrites()
    let watch = split.observe(\.presentsWithGesture, options: [.prior]) { _, change in
      guard change.isPrior else { return }
      MainActor.assumeIsolated {
        writes.count += 1
        // Two holders never stop on their own: past the bound the detail's probe lets go, so the run ends on the
        // assertions below rather than in a stack overflow.
        if writes.count > 10 { detail.presentsWithGesture = nil }
      }
    }
    defer { watch.invalidate() }

    // The turn: the navigation says column before SwiftUI updates the probes, and the empty column stands.
    column.drawer = { false }
    split.preferredDisplayMode = .oneOverSecondary
    split.view.layoutIfNeeded()
    XCTAssertNotNil(column.window, "the empty column stands: \(Self.splitProbes(rig))")
    writes.count = 0
    // SwiftUI's update for the list's column reaches the detail's probe first, as `updateUIView` passes it.
    detail.presentsWithGesture = true
    detail.apply()
    XCTAssertLessThanOrEqual(writes.count, 2, "the gesture settles: \(writes.count) writes")
    XCTAssertEqual(split.presentsWithGesture, true, "at the detail's value")
  }

  /// While the list is a drawer the split view's own column stays hidden: where the split view lays its empty column
  /// over a regular phone width's session, that column's probe hides it again, though it leaves the edge gesture to the
  /// detail's probe.
  func testTheDrawersEmptyColumnHidesItselfAgain() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    let split = try XCTUnwrap(rig.split, "the split view")
    let column = try XCTUnwrap(
      Self.splitProbe(split, in: .primary), "the empty column's probe: \(Self.splitProbes(rig))")
    split.preferredDisplayMode = .oneOverSecondary
    split.view.layoutIfNeeded()
    let shown = Self.splitProbes(rig)
    rig.spin()
    XCTAssertEqual(
      split.displayMode, .secondaryOnly, "the column hides again: \(Self.splitProbes(rig)); shown: \(shown)")
    XCTAssertNil(column.window, "and leaves the window: \(Self.splitProbes(rig))")
  }

  /// The gesture's writes a test counts, before each one lands.
  @MainActor
  final class GestureWrites {
    var count = 0
  }

  /// The split view's display-mode probe in `column`'s view, in the window or not.
  static func splitProbe(_ split: UISplitViewController, in column: UISplitViewController.Column)
    -> SplitDisplayModeProbeView?
  {
    split.viewController(for: column).flatMap {
      ProjectTreeListTests.views(SplitDisplayModeProbeView.self, in: $0.view).first
    }
  }

  /// Every display-mode probe of the rig, by column, for a failure's message.
  static func splitProbes(_ rig: Rig) -> String {
    guard let split = rig.split else { return "no split view" }
    let probes: [String] = [UISplitViewController.Column.primary, .secondary].compactMap { column in
      splitProbe(split, in: column).map { probe in
        "\(column == .primary ? "column" : "detail") (in the window: \(probe.window != nil), value: "
          + "\(String(describing: probe.presentsWithGesture)))"
      }
    }
    return "collapsed: \(split.isCollapsed), mode: \(split.displayMode.rawValue), " + probes.joined(separator: ", ")
  }
}
