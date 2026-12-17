import Observation
@testable import RarogUI
import UIKit
import XCTest

/// The message field's top edge for the phone's session search window (`SessionViewController+SessionSearch`,
/// `SessionSearchPromptEdge`) and the field's keyboard across a search opened from the floating row: the screen
/// reports the top of the field with its floating row in window coordinates, follows the foot without writing an
/// unchanged edge, reports none while the field hides, and the screen leaving never clears the edge of the screen
/// coming in. A close without a jump gives the field back the keyboard it showed. Where the window stands over the edge:
/// `SessionSearchPlacementTests`. Owner: shortcuts.
@MainActor
final class SessionSearchPromptEdgeTests: XCTestCase {
  private typealias Rig = MainSplitViewTests.Rig

  /// The phone's app window with session `a` open under keyboard on demand (no hardware keyboard), as on an iPhone.
  private func phone(state: String = "waiting-input") throws -> (Rig, SessionViewController) {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    let session = try MainSplitViewTests.openSession(rig, state: state)
    session.traitOverrides.userInterfaceIdiom = .phone
    session.updateTraitsIfNeeded()
    session.hardwareKeyboard = { false }
    session.keyboardRuleChanged()
    rig.spin()
    return (rig, session)
  }

  /// The top of `view` in window coordinates.
  private func top(_ view: UIView) -> CGFloat {
    view.convert(view.bounds, to: nil).minY
  }

  /// The edge is the top of the floating row while the row shows, and the top of the field's card without it.
  func testEdgeIsTheTopOfTheFieldWithItsRow() throws {
    let (rig, session) = try phone()
    defer { rig.close() }
    let row = session.composer.floatingRow
    XCTAssertFalse(row.isHidden, "the row under keyboard on demand")
    let edge = try XCTUnwrap(rig.search.promptEdge, "the screen reports its field")
    XCTAssertEqual(edge.y, top(row), accuracy: 0.5, "the floating row's top")
    XCTAssertEqual(edge.screen, ObjectIdentifier(session))

    session.hardwareKeyboard = { true }
    session.keyboardRuleChanged()
    rig.spin()
    XCTAssertTrue(row.isHidden, "a hardware keyboard: no row")
    let card = try XCTUnwrap(session.composer.textView.superview)
    XCTAssertEqual(try XCTUnwrap(rig.search.promptEdge).y, top(card), accuracy: 0.5, "the card's top")
  }

  /// The foot moving up (the window's bottom rising, as with the keyboard) moves the edge with it, and layout passes
  /// over a foot that stands write nothing: a standing window is woken only by a real move.
  func testEdgeFollowsTheFootAndIsWrittenOnlyWhenItMoves() throws {
    let (rig, session) = try phone()
    defer { rig.close() }
    let before = try XCTUnwrap(rig.search.promptEdge).y
    XCTAssertEqual(writes(to: rig.search) { for _ in 0..<3 { relayout(session) } }, 0, "a standing foot: no write")

    let moved = writes(to: rig.search) {
      rig.window.frame.size.height -= 300
      rig.spin()
    }
    XCTAssertGreaterThan(moved, 0, "the foot moved: the edge was written")
    let after = try XCTUnwrap(rig.search.promptEdge).y
    XCTAssertLessThan(after, before - 250, "the edge rose with the foot")
    XCTAssertEqual(after, top(session.composer.floatingRow), accuracy: 0.5, "the floating row's top")
    XCTAssertEqual(writes(to: rig.search) { for _ in 0..<3 { relayout(session) } }, 0, "settled: no more writes")
  }

  /// A state card in the field's place (the usage limit reached) hides the field: no edge.
  func testHiddenFieldReportsNoEdge() throws {
    let (rig, session) = try phone(state: "limit-reached")
    defer { rig.close() }
    XCTAssertTrue(session.composer.isHidden, "the card stands in the field's place")
    XCTAssertNil(rig.search.promptEdge, "no field, no edge")
  }

  /// A screen's withdrawal clears only its own report, so a screen leaving after the next one reported leaves that
  /// report standing; the screen that owns the edge withdraws it.
  func testWithdrawalOfAnotherScreenLeavesTheEdge() {
    let search = SessionSearch()
    let leaving = NSObject()
    let coming = NSObject()
    search.reportPromptEdge(700, from: leaving)
    search.reportPromptEdge(640, from: coming)
    search.reportPromptEdge(nil, from: leaving)
    XCTAssertEqual(search.promptEdge?.y, 640, "the coming screen's edge stands")
    XCTAssertEqual(search.promptEdge?.screen, ObjectIdentifier(coming))
    search.reportPromptEdge(nil, from: coming)
    XCTAssertNil(search.promptEdge, "its own withdrawal clears it")
  }

  /// The screen leaving the window withdraws its edge.
  func testScreenLeavingWithdrawsItsEdge() throws {
    let (rig, session) = try phone()
    defer { rig.close() }
    XCTAssertNotNil(rig.search.promptEdge)
    rig.navigation.detail = nil
    rig.spin()
    XCTAssertNil(session.view.window, "the screen left")
    XCTAssertNil(rig.search.promptEdge, "no field on display")
  }

  /// The keyboard shown on request before Search comes back with the focus after a close without a jump; it does not
  /// come back after a close that gives the focus to nobody, nor when it was down before Search.
  func testKeyboardComesBackAfterCancelOnlyWhenItShowedBefore() throws {
    for (shownBefore, reason) in [
      (true, SessionSearchMachine.Cancel.outside), (false, .outside), (true, .screenChange),
    ] {
      let name = "keyboard \(shownBefore ? "up" : "down"), close \(reason)"
      let (rig, session) = try phone()
      defer { rig.close() }
      let composer = session.composer
      let field = composer.textView
      if shownBefore {
        composer.floatingRow.keyboard.sendActions(for: .primaryActionTriggered)
        XCTAssertNil(field.inputView, "\(name): the keyboard asked for")
        composer.systemKeyboardShown = true
      } else {
        XCTAssertTrue(field.becomeFirstResponder(), "\(name): a caret without the keyboard")
      }
      composer.floatingRow.search.sendActions(for: .primaryActionTriggered)
      rig.spin()
      XCTAssertTrue(rig.search.windowShown, "\(name): the window")
      XCTAssertFalse(field.isFirstResponder, "\(name): the window holds the focus")

      rig.search.cancel(reason)
      rig.spin()
      if reason == .outside {
        XCTAssertTrue(field.isFirstResponder, "\(name): the focus back")
        XCTAssertEqual(field.inputView == nil, shownBefore, "\(name): the keyboard as it was")
      } else {
        XCTAssertFalse(field.isFirstResponder, "\(name): nobody gets the focus")
        XCTAssertTrue(field.becomeFirstResponder(), "\(name): a later focus from code")
        XCTAssertNotNil(field.inputView, "\(name): raises no keyboard")
      }
    }
  }

  private func relayout(_ session: SessionViewController) {
    session.view.setNeedsLayout()
    session.view.layoutIfNeeded()
  }

  /// How many times `change` wrote the search's prompt edge (Observation's change notes, re-armed after each).
  private func writes(to search: SessionSearch, during change: () -> Void) -> Int {
    let counter = WriteCounter()
    counter.watch(search)
    change()
    return counter.count
  }
}

@MainActor
private final class WriteCounter {
  var count = 0

  func watch(_ search: SessionSearch) {
    withObservationTracking {
      _ = search.promptEdge
    } onChange: { [weak self, weak search] in
      MainActor.assumeIsolated {
        self?.count += 1
        // Re-armed on the next turn: `onChange` runs before the new value is stored.
        DispatchQueue.main.async { if let self, let search { self.watch(search) } }
      }
    }
  }
}
