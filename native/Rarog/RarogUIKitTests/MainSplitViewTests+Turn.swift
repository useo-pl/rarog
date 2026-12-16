import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// A large phone turned straight from its compact width (the list a drawer over the collapsed split view) to a
/// column's width (landscape), with no drawer width between: the list column stands beside the session as on any
/// entry to that width, and a list the owner hid in the column stays hidden through the turns. Owner: app shell.
extension MainSplitViewTests {
  /// Portrait to landscape: the list stands beside the session, and nothing stored the list as hidden.
  func testTurnFromCompactWidthToTheColumnShowsTheList() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(rig.navigation.listPlacement, .drawer)

    rig.resize(width: 900, height: 402, horizontal: .regular, vertical: .compact)

    XCTAssertEqual(rig.navigation.listPlacement, .column)
    XCTAssertFalse(rig.navigation.listCollapsed, "the turn is not the owner's hide")
    XCTAssertFalse(rig.prefs.bool(forKey: NavigationPreferences.listCollapsed), "nothing stored the list as hidden")
    guard case .beside = rig.layout?.list else {
      return XCTFail("the list stands beside the session: \(String(describing: rig.layout?.line))")
    }
    XCTAssertEqual(rig.navigation.detail, .session("a"), "the session stays open")
  }

  /// Turns between portrait (the drawer) and landscape (the column) and back to portrait: every navigation controller
  /// of the collapsed split view has both pop gestures off again, and the session stays on top with no Back. A pop
  /// there would take the screen off to the empty list column and end its reading row and dictation, even where the
  /// split view puts the screen back on top.
  func testTurnsThroughTheColumnLeaveNoPopGesture() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let screen = try XCTUnwrap(rig.session, "the session screen")

    for _ in 0..<2 {
      rig.resize(width: 900, height: 402, horizontal: .regular, vertical: .compact)
      XCTAssertEqual(rig.navigation.listPlacement, .column)
      rig.resize(width: 402, height: 874, horizontal: .compact, vertical: .regular)
      XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    }

    let split = try XCTUnwrap(rig.split, "the split view")
    XCTAssertTrue(split.isCollapsed, "the split view collapsed again")
    XCTAssertTrue(rig.session === screen, "the same session screen")
    XCTAssertEqual(rig.stack?.topViewController?.navigationItem.hidesBackButton, true, "no system Back on the session")
    let navigations = SplitPopGestureGuardView.navigationControllers(in: split)
    XCTAssertFalse(navigations.isEmpty, "the split view's navigation controllers")
    for navigation in navigations {
      XCTAssertEqual(navigation.interactivePopGestureRecognizer?.isEnabled ?? false, false, "the edge pop is off")
      XCTAssertEqual(navigation.interactiveContentPopGestureRecognizer?.isEnabled ?? false, false,
                     "the content pop is off")
    }
  }

  /// The owner hid the list in the column (Cmd+B, the toggle); a turn to portrait and back keeps it hidden.
  func testOwnersHideInTheColumnSurvivesTurnsThroughTheDrawer() throws {
    let rig = try Rig(width: 900, height: 402, vertical: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    guard case .beside = rig.layout?.list else {
      return XCTFail("the list stands beside: \(String(describing: rig.layout?.line))")
    }
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(rig.layout?.list, .hidden, "the owner hid the list")

    rig.resize(width: 402, height: 874, horizontal: .compact, vertical: .regular)
    XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    rig.resize(width: 900, height: 402, horizontal: .regular, vertical: .compact)

    XCTAssertEqual(rig.navigation.listPlacement, .column)
    XCTAssertTrue(rig.navigation.listCollapsed, "the owner's hide stays")
    XCTAssertTrue(rig.prefs.bool(forKey: NavigationPreferences.listCollapsed), "and stays stored")
    XCTAssertEqual(rig.layout?.list, .hidden, "the split view lays the list out hidden")
  }
}
