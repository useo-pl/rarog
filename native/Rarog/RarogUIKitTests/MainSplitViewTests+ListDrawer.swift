import RarogContract
@testable import RarogCore
@testable import RarogUI
import UIKit
import XCTest

/// The list's drawer on an unfolded phone in portrait: the dim beside the open drawer takes taps in the window's
/// safe-area insets too and none once a drawer closes, and the window's swipe (`PanelSwipeHost`, driven here without
/// touches) opens a drawer only while both are closed, shows a hidden column on the lift and cancels when the state
/// under it changes. Owner: app shell.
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

  /// The window's swipe opens a drawer only over an open screen with both drawers closed: rightward the list's,
  /// leftward the panel's.
  func testSwipeOpensOnlyWhileNothingIsOpen() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    let swipe = try XCTUnwrap(panelSwipe(rig), "the window's swipe")
    let middle = CGPoint(x: 330, y: 475)
    XCTAssertFalse(swipe.begin(at: middle, step: .right), "no screen: the list fills the window")
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertTrue(swipe.begin(at: middle, step: .right), "a session: rightward opens the list")
    swipe.handle(.cancelled, travel: 0)
    XCTAssertTrue(swipe.begin(at: middle, step: .left), "a Claude session: leftward opens the panel")
    swipe.handle(.cancelled, travel: 0)
    XCTAssertFalse(swipe.begin(at: middle, step: .vertical), "a vertical first step scrolls")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertFalse(swipe.begin(at: middle, step: .right), "the list's drawer open: its own gestures")
    XCTAssertFalse(swipe.begin(at: middle, step: .left), "the list's drawer open: no panel over it")

    rig.navigation.toggleList()
    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "the panel's drawer is open")
    XCTAssertFalse(swipe.begin(at: middle, step: .right), "the panel's drawer open: no list over it")
    XCTAssertFalse(swipe.begin(at: middle, step: .left), "the panel's drawer open: its own gestures")
  }

  /// What changes under a swipe under way cancels it and leaves the state from before the swipe: something that
  /// comes up in front of the session (a popover, Cmd+K's search window), a new route, a new window size. The pull
  /// goes back and the lift opens nothing; without the cancel the drawer opened under a popover or over the new route.
  /// Each case gets its own window: a controller presented without animation in this test's window stays "being
  /// presented" and refuses to be dismissed, so it would stand over the next case.
  func testSwipeCancelsWhenTheStateUnderItChanges() throws {
    let middle = CGPoint(x: 330, y: 475)
    let changes: [(String, (Rig) -> Void)] = [
      ("a presentation", { rig in rig.window.rootViewController?.present(UIViewController(), animated: false) }),
      ("a new route", { rig in rig.navigation.selectSession("b") }),
      ("a new window size", { rig in
        rig.window.frame = CGRect(x: 0, y: 0, width: 700, height: 951)
        rig.window.layoutIfNeeded()
      }),
    ]
    for (name, change) in changes {
      for step in [PanelSwipe.Step.right, .left] {
        let rig = try Rig(width: 669, height: 951)
        defer { rig.close() }
        try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
        rig.navigation.selectSession("a")
        rig.spin()
        let swipe = try XCTUnwrap(panelSwipe(rig), "\(name), \(step): the window's swipe")
        XCTAssertTrue(swipe.begin(at: middle, step: step), "\(name), \(step): the swipe begins")
        swipe.handle(.began, travel: 2)
        swipe.handle(.changed, travel: 20)
        change(rig)
        rig.spin()
        swipe.handle(.changed, travel: 80)
        swipe.handle(.ended, travel: 160)
        rig.spin()
        XCTAssertFalse(rig.navigation.drawerOpen, "\(name), \(step): no list's drawer")
        XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name), \(step): no panel's drawer")
      }
    }
  }

  /// Beside the list's column (an unfolded phone in landscape) a rightward swipe on the session shows the hidden column
  /// on a lift at least 40 pt in, and a finger that came back short of that shows nothing; a start in the column itself
  /// does nothing.
  func testSwipeShowsTheHiddenColumnOnTheLift() throws {
    let rig = try Rig(width: 951, height: 669)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(rig.navigation.listPlacement, .column)
    let swipe = try XCTUnwrap(panelSwipe(rig), "the window's swipe")
    rig.navigation.setListCollapsed(true)
    rig.spin()
    let session = CGPoint(x: 600, y: 330)
    XCTAssertTrue(swipe.begin(at: session, step: .right), "the hidden column: rightward shows it")
    swipe.handle(.began, travel: 10)
    swipe.handle(.changed, travel: 60)
    swipe.handle(.ended, travel: ListDrawerPull.opens - 10)
    rig.spin()
    XCTAssertTrue(rig.navigation.listCollapsed, "the finger came back short: the column stays hidden")

    XCTAssertTrue(swipe.begin(at: session, step: .right))
    swipe.handle(.began, travel: 10)
    swipe.handle(.ended, travel: ListDrawerPull.opens + 20)
    rig.spin()
    XCTAssertFalse(rig.navigation.listCollapsed, "the lift past the threshold shows the column")

    XCTAssertFalse(swipe.begin(at: session, step: .right), "the column shown: rightward does nothing")
    XCTAssertFalse(swipe.begin(at: CGPoint(x: 60, y: 330), step: .left), "a start in the column does nothing")
  }

  /// The closed drawer waits wholly past the leading edge, also once the dim beside it has gone: the drawer's layer
  /// shrank to the drawer's width without the dim, the overlay centred it, and the opaque box stood out into the
  /// session from the left.
  func testClosedListDrawerWaitsPastTheLeadingEdge() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    let drawer = try XCTUnwrap(drawerStack(rig), "the drawer's stack")
    XCTAssertLessThanOrEqual(frame(drawer, rig).maxX, 0, "closed from the start: past the leading edge")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open")
    XCTAssertGreaterThan(frame(drawer, rig).maxX, 0, "open: the drawer stands on the screen")
    XCTAssertEqual(frame(drawer, rig).minX, 0, accuracy: 1, "open: the drawer starts at the leading edge")

    rig.navigation.toggleList()
    rig.spin()
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerOpen, "the drawer is closed")
    XCTAssertLessThanOrEqual(frame(drawer, rig).maxX, 0, "closed again: past the leading edge")
  }

  /// Every turn from the column (an unfolded phone in landscape) to the drawer (portrait) leaves the split view's own
  /// sidebar button off. The bug: with the list moved out of the split view into the drawer, SwiftUI's bar bridge
  /// set the button back to automatic after the drawer's probe had turned it off, and UIKit put a second sidebar
  /// button beside the app's toggle until the next rotation.
  func testTurnsFromTheColumnToTheDrawerLeaveTheSystemSidebarButtonOff() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let split = try XCTUnwrap(rig.split, "the split view")
    for turn in 1...4 {
      rig.window.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
      rig.window.layoutIfNeeded()
      rig.spin()
      XCTAssertEqual(rig.navigation.listPlacement, .column, "turn \(turn), landscape: the column")
      rig.window.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
      rig.window.layoutIfNeeded()
      rig.spin()
      RunLoop.main.run(until: Date().addingTimeInterval(0.4))
      XCTAssertEqual(rig.navigation.listPlacement, .drawer, "turn \(turn), portrait: the drawer")
      XCTAssertEqual(
        split.displayModeButtonVisibility, .never,
        "turn \(turn), portrait: the split view's sidebar button stays off (raw value 1 is never)")
    }
  }

  /// The terminal already on screen picked again among the drawer's unfolded terminal rows uncovers it, as its session
  /// row does: the drawer closes. The bug it catches: the row opened nothing for the terminal on screen, so the drawer
  /// stayed over it.
  func testTheTerminalOnScreenPickedAgainInTheDrawerClosesIt() throws {
    let surface = FakeSurface()
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, terminalSurfaces: TerminalSurfaceFactory { _ in surface })
    defer { rig.close() }
    _ = try Self.openTerminal(rig, surface)
    let entry = try XCTUnwrap(rig.store.state.terminals.entries.first, "the terminal on screen")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the terminal")

    ProjectTreeRows.terminalActions(entry.cwd, navigation: rig.navigation, store: rig.store).open(entry)
    XCTAssertFalse(rig.navigation.drawerOpen, "the terminal's row closes the drawer")
    XCTAssertEqual(rig.navigation.detail, .terminal(entry.id), "the terminal stays on screen")
  }

  /// A tap on the session screen right after the drawer closes reaches the screen: the Scroll to Bottom button of a
  /// session picked in the drawer, back at its remembered place above the bottom, and of the session the toggle
  /// uncovered. The bug it catches: the dim beside the drawer left with an opacity transition and kept taking touches
  /// until the transition ended, about 0.45 s after the drawer's first closing frame, though the drawer looked closed
  /// after about a quarter of it. A tap there went to the dim's own tap, which closes a drawer already closed, so the
  /// button did nothing.
  func testATapRightAfterTheDrawerClosesReachesTheSessionScreen() throws {
    TranscriptMemory.positions = TranscriptPositionMemory()
    addTeardownBlock { @MainActor in TranscriptMemory.positions = TranscriptPositionMemory() }
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
    rig.navigation.selectSession("a")
    try Self.longTranscript(rig.store, "a")
    rig.spin()
    // The reader leaves session a at its top, so it comes back there with the bar standing.
    let first = try XCTUnwrap(rig.session, "session a's screen")
    first.collectionView.setContentOffset(.zero, animated: false)
    first.endGestureOnList()
    XCTAssertNotNil(TranscriptMemory.positions.recall("a"), "session a's place is remembered")
    rig.navigation.selectSession("b")
    try Self.longTranscript(rig.store, "b")
    rig.spin()

    for close in ["a session picked in the drawer", "the toggle"] {
      rig.navigation.toggleList()
      rig.spin()
      XCTAssertTrue(rig.navigation.drawerOpen, "\(close): the drawer is open")
      if close == "the toggle" { rig.navigation.toggleList() } else { rig.navigation.selectSession("a") }
      // The first frames of the uncovered screen: it stands, back at its place, with the bar.
      var screen: SessionViewController?
      for _ in 0..<300 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        screen = rig.session.flatMap { $0.sessionId == "a" && $0.readingChrome.jumpBar.isShown ? $0 : nil }
        if screen != nil { break }
      }
      let bar = try XCTUnwrap(screen?.readingChrome.jumpBar, "\(close): session a's screen with the bar")
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      XCTAssertFalse(rig.navigation.drawerOpen, "\(close): the drawer is closed")
      let center = bar.convert(CGPoint(x: bar.bounds.midX, y: bar.bounds.midY), to: rig.window)
      let hit = rig.window.hitTest(center, with: nil)
      // The root's hosting view, when a SwiftUI view over the split view takes the touch; its full name runs long.
      let taker = hit.map { String(String(describing: type(of: $0)).prefix(40)) } ?? "nothing"
      XCTAssertTrue(
        hit.map { $0 === bar || $0.isDescendant(of: bar) } ?? false,
        "\(close): a tap 0.1 s after the screen's first frame reaches the bar, not \(taker)")
      rig.spin()
    }
  }

  /// Forty agent replies, long enough that the transcript runs several screens on a phone.
  private static func longTranscript(_ store: RarogStore, _ id: String) throws {
    store.dispatch(.streamOpened(.session(id: id), resumedWithCursor: false))
    let body = (1...40).map { seq in
      let text = "Reply \(seq).\\n\\nA second paragraph, long enough to wrap on a narrow screen into a few lines."
      return #"""
        {"seq":\#(seq),"role":"assistant","at":"2026-10-06T10:00:00.000Z",
         "blocks":[{"type":"text","text":"\#(text)"}]}
        """#
    }.joined(separator: ",")
    try SessionToastTests.frame(store, #"""
      {"type":"transcript-snapshot","sessionId":"\#(id)","messages":[\#(body)],
       "pendingPermissions":[],"pendingQuestions":[]}
      """#, source: .session(id))
  }

  /// The drawer's `NavigationStack`: the one navigation controller outside the split view.
  private func drawerStack(_ rig: Rig) -> UIView? {
    var controllers = rig.window.rootViewController.map { [$0] } ?? []
    var found: [UINavigationController] = []
    while let controller = controllers.popLast() {
      if let stack = controller as? UINavigationController, stack.splitViewController == nil { found.append(stack) }
      controllers.append(contentsOf: controller.children)
    }
    XCTAssertEqual(found.count, 1, "one stack outside the split view")
    return found.first?.view
  }

  private func frame(_ view: UIView, _ rig: Rig) -> CGRect {
    (view.layer.presentation() ?? view.layer).convert(view.layer.bounds, to: rig.window.layer)
  }

  /// The window's swipe, as the root view put it on the window; `nil` where there is none (an iPad window at a regular
  /// width).
  func panelSwipe(_ rig: Rig) -> PanelSwipeHostView? {
    rig.window.gestureRecognizers?.lazy.compactMap { $0 as? PanelSwipePan }.first?.delegate as? PanelSwipeHostView
  }
}
