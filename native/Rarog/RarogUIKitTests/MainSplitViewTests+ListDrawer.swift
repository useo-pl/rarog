import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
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

  /// A tap beside the drawer that a swipe's lift sends open, before its open state flips, lands on the dim, not on the
  /// session it slides over. The bug it catches: the dim took touches only once the open state flipped two frames
  /// after the lift, so a tap in those frames reached the covered session.
  func testTheDimTakesATapFromTheLiftThatOpensTheDrawer() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let strip = CGPoint(x: 402 - 30, y: 437)
    let session = try XCTUnwrap(rig.session?.view, "session a's screen")
    let before = try XCTUnwrap(rig.window.hitTest(strip, with: nil), "the session under the closed drawer")
    XCTAssertTrue(before.isDescendant(of: session), "the tap reaches the session while the drawer is closed")

    try liftSwipeOpen(rig)
    renderLift(rig)
    XCTAssertFalse(rig.navigation.drawerOpen, "the open state still waits for its frames")
    let hit = try XCTUnwrap(rig.window.hitTest(strip, with: nil), "the dim beside the opening drawer")
    XCTAssertFalse(hit.isDescendant(of: session), "the tap lands on the dim, not on the session")
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer opens")
  }

  /// A screen opened between a swipe's lift and the flip of the drawer's open state, another session's or the same
  /// session picked again (a notification, a link), stands uncovered as it does after the drawer opened: the drawer
  /// stays closed, the screen's keys are its own and a tap beside the drawer's place reaches it. The bug it catches:
  /// the flip waiting for its frames opened the drawer over the screen that came after the lift.
  func testAScreenOpenedBeforeTheDrawerOpensStandsUncovered() throws {
    for next in ["b", "a"] {
      let rig = try Rig(width: 402, height: 874, horizontal: .compact)
      defer { rig.close() }
      try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
      rig.navigation.selectSession("a")
      rig.spin()

      try liftSwipeOpen(rig)
      XCTAssertFalse(rig.navigation.drawerOpen, "\(next): the open state still waits for its frames")
      rig.navigation.selectSession(next)
      rig.spin()
      XCTAssertEqual(rig.navigation.detail, .session(next), "\(next): the screen opened")
      XCTAssertFalse(rig.navigation.drawerOpen, "\(next): the drawer stays closed")
      XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "\(next): the screen is uncovered")
      let session = try XCTUnwrap(rig.session?.view, "\(next): the session's screen")
      let hit = rig.window.hitTest(CGPoint(x: 402 - 30, y: 437), with: nil)
      XCTAssertTrue(hit?.isDescendant(of: session) ?? false, "\(next): a tap beside the drawer's place reaches it")
    }
  }

  /// The drawer goes (another screen takes the window from the split view, as the pairing screen does after a refused
  /// key) within the two frames after a lift that sends it open: the opening ends and the drawer stays closed, so it
  /// does not stand open when the split view comes back. The bug it catches: the flip still waiting for its frames
  /// opened the drawer after it had gone.
  func testADrawerGoneBeforeItsFlipStaysClosed() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()

    try liftSwipeOpen(rig)
    XCTAssertTrue(rig.navigation.listDrawerCoversScreen, "the opening covers the screen")
    rig.window.rootViewController = UIViewController()
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerOpen, "the drawer stays closed")
    XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "and covers nothing")
  }

  /// The drawer goes while a flip still waits for its frames: `finish()` runs the flip at once, and its frames run it
  /// no more. The bug it catches: a drawer gone within the two frames after a lift that sent it closed dropped the
  /// flip, so the open state stayed open with no drawer on screen (a refused key swaps the split view for the pairing
  /// screen, and the navigation outlives it).
  func testAFlipWaitingWhenTheDrawerGoesRunsAtOnceAndOnce() {
    let slide = DrawerSlide()
    var runs = 0
    slide.after { runs += 1 }
    slide.finish()
    XCTAssertEqual(runs, 1, "the waiting flip runs at once")
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    XCTAssertEqual(runs, 1, "and not again after its frames")
    slide.finish()
    XCTAssertEqual(runs, 1, "nothing waits any more")
  }

  /// A second wait for the frames comes while the first still waits (a second lift within two frames): the first
  /// action runs once, at the second wait, and the second once, after its own frames. The bug it catches: a drawer's
  /// open state that a lift asked for flipped twice, or never.
  func testASecondWaitForTheFramesRunsEachActionOnce() {
    let slide = DrawerSlide()
    var runs: [String] = []
    slide.after { runs.append("first") }
    slide.after { runs.append("second") }
    XCTAssertEqual(runs, ["first"], "the waiting action runs as the second wait starts")
    XCTAssertTrue(Self.until { runs.count > 1 }, "the second action runs after its frames")
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    XCTAssertEqual(runs, ["first", "second"], "each action once")
  }

  /// A new gesture takes the drawer over from a slide still under way: a flip still waiting for its frames runs first,
  /// once, the slide comes off the drawer's view and the dim, and what it still added to the drawer's place and to the
  /// dim's opacity comes back, so the gesture starts where the drawer stands and as dark as the dim is on screen. The
  /// bugs it catches: the slide kept adding its shrinking distance under the new gesture, so the drawer drifted under a
  /// still finger; and the dim jumped to the gesture's own opacity, as only the place was handed over.
  func testANewGestureTakesTheDrawerOverFromASlideUnderWay() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
    let box = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 874))
    let dim = UIView(frame: window.bounds)
    // The open drawer's rest: in place, the dim at its full opacity.
    dim.alpha = 0.25
    window.addSubview(dim)
    window.addSubview(box)
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let slide = DrawerSlide()
    slide.box = box
    slide.run(slide.slide(box: -200, dim: -0.25), dim: dim)
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    var flips = 0
    slide.after { flips += 1 }
    let place = (box.layer.presentation()?.value(forKeyPath: "transform.translation.x") as? NSNumber)?.doubleValue
    let shade = dim.layer.presentation().map { Double($0.opacity) }

    let taken = slide.takeOver()
    XCTAssertEqual(flips, 1, "the flip waiting for its frames runs at once")
    XCTAssertTrue(taken.box > -200 && taken.box < 0, "part of the slide's distance is left: \(taken.box)")
    XCTAssertTrue(taken.dim > -0.25 && taken.dim < 0, "and part of its dim: \(taken.dim)")
    XCTAssertEqual(Double(taken.box), try XCTUnwrap(place), accuracy: 2, "the drawer's place on screen comes back")
    XCTAssertEqual(0.25 + taken.dim, try XCTUnwrap(shade), accuracy: 0.01, "and the dim's opacity on screen")
    XCTAssertEqual(box.layer.animationKeys() ?? [], [], "the slide is off the drawer")
    XCTAssertEqual(dim.layer.animationKeys() ?? [], [], "and off the dim")
    XCTAssertEqual(slide.takeOver(), DrawerSlide.Remainder(), "nothing left to take")
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    XCTAssertEqual(flips, 1, "the flip ran once")
  }

  /// The toggle and a screen picked in the open drawer move the drawer by the same Core Animation slide as a lift:
  /// in the flip's own update the drawer's place and the dim stand at their rest, and a slide on the drawer's view and
  /// on the dim carries them there on screen. Under Reduce Motion nothing slides. The bug it catches: these flips
  /// animated the drawer's place by SwiftUI, on the main thread the flip's own work holds, so the drawer stood still in
  /// mid-travel and then jumped.
  func testAFlipWithoutALiftSlidesTheDrawerOffTheMainThread() throws {
    for reduceMotion in [false, true] {
      let rig = try Rig(width: 402, height: 874, horizontal: .compact, reduceMotion: reduceMotion)
      defer { rig.close() }
      try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
      rig.navigation.selectSession("a")
      rig.spin()
      let drawer = try XCTUnwrap(drawerStack(rig), "the drawer's stack")
      let dim = try XCTUnwrap(drawerDim(rig), "the dim")
      let flips: [(String, () -> Void, Bool)] = [
        ("the toggle opens", { rig.navigation.toggleList() }, true),
        ("a session picked closes", { rig.navigation.selectSession("b") }, false),
        ("the toggle opens again", { rig.navigation.toggleList() }, true),
        ("the toggle closes", { rig.navigation.toggleList() }, false),
      ]
      for (flip, run, open) in flips {
        let name = "\(flip)\(reduceMotion ? ", Reduce Motion" : "")"
        run()
        renderLift(rig)
        XCTAssertEqual(rig.navigation.drawerOpen, open, "\(name): the open state flips at once")
        if reduceMotion {
          XCTAssertEqual(slides(drawer), [], "\(name): no slide on the drawer")
          XCTAssertEqual(slides(dim), [], "\(name): nor on the dim")
        } else {
          XCTAssertEqual(slides(drawer).count, 1, "\(name): a slide carries the drawer")
          XCTAssertEqual(slides(dim).count, 1, "\(name): and the dim")
          let place = drawer.layer.convert(drawer.layer.bounds, to: rig.window.layer)
          if open {
            XCTAssertEqual(place.minX, 0, accuracy: 1, "\(name): the drawer's own place is its rest at once")
            XCTAssertEqual(Double(dim.alpha), ListDrawer<EmptyView>.dim, accuracy: 0.001, "\(name): so is the dim's")
          } else {
            XCTAssertLessThanOrEqual(place.maxX, 0, "\(name): the drawer's own place is its rest at once")
            XCTAssertEqual(dim.alpha, 0, accuracy: 0.001, "\(name): so is the dim's")
          }
        }
        rig.spin()
      }
    }
  }

  /// A flip that comes while a slide still carries the drawer (a tap beside the drawer the toggle is opening) goes on
  /// from where the drawer and the dim stand on screen, and the flip a lift asked for adds no second slide to the
  /// lift's own. The bugs it catches: a slide from the full travel on top of a running one, which threw the drawer
  /// back to its far end; and a slide for the lift's flip, which ran the drawer through its travel twice. The opening
  /// slide goes on while the flip renders, so the drawer may stand further in than where it was read before the tap,
  /// never further out.
  func testAFlipDuringASlideGoesOnFromWhereTheDrawerStands() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let drawer = try XCTUnwrap(drawerStack(rig), "the drawer's stack")
    let dim = try XCTUnwrap(drawerDim(rig), "the dim")
    rig.navigation.toggleList()
    renderLift(rig)
    RunLoop.main.run(until: Date().addingTimeInterval(0.06))
    let place = frame(drawer, rig).minX
    let shade = Double(dim.layer.presentation()?.opacity ?? -1)
    XCTAssertTrue(place < -20 && place > -340, "the opening slide is under way: \(place)")

    rig.navigation.closeDrawerFromOutside()
    renderLift(rig)
    XCTAssertFalse(rig.navigation.drawerOpen, "the tap closes the drawer")
    XCTAssertEqual(slides(drawer).count, 2, "the opening slide stays on and the close adds its own to it")
    let after = frame(drawer, rig).minX
    XCTAssertTrue(after >= place - 24 && after <= 0, "the drawer goes on from where it stood: \(place) → \(after)")
    let darker = Double(dim.layer.presentation()?.opacity ?? -1)
    XCTAssertGreaterThanOrEqual(darker, shade - 0.03, "and the dim from how dark it was")
    rig.spin()
    XCTAssertLessThanOrEqual(frame(drawer, rig).maxX, 0, "the drawer comes to rest closed")

    try liftSwipeOpen(rig)
    renderLift(rig)
    XCTAssertEqual(slides(drawer).count, 1, "the lift's slide")
    XCTAssertTrue(Self.until { rig.navigation.drawerOpen }, "the lift's flip lands")
    XCTAssertEqual(slides(drawer).count, 1, "and adds no slide of its own")
  }

  /// The list that comes to fill the window while a close still slides the drawer out (the last screen goes as the
  /// toggle closes the drawer) stands in its place at once. The bug it catches: the close's slide kept adding its
  /// distance to the list's view, so the list filling the window stood shifted and showed the window behind it.
  func testTheListFillingTheWindowStopsASlideUnderWay() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle"])
    rig.navigation.selectSession("a")
    rig.spin()
    let drawer = try XCTUnwrap(drawerStack(rig), "the drawer's stack")
    let dim = try XCTUnwrap(drawerDim(rig), "the dim")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer stands open")
    rig.navigation.toggleList()
    renderLift(rig)
    XCTAssertEqual(slides(drawer).count, 1, "the close slides the drawer out")

    rig.navigation.detail = nil
    renderLift(rig)
    XCTAssertEqual(slides(drawer), [], "the list filling the window carries no slide")
    XCTAssertEqual(slides(dim), [], "nor does the dim")
    XCTAssertEqual(frame(drawer, rig).minX, 0, accuracy: 1, "the list stands at the window's leading edge")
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

  /// The list drawer's `NavigationStack`: of the navigation controllers outside the split view, the one at the
  /// window's leading edge or beyond it. The right panel's drawer has a stack of its own toward the trailing edge.
  private func drawerStack(_ rig: Rig) -> UIView? {
    var controllers = rig.window.rootViewController.map { [$0] } ?? []
    var found: [UIView] = []
    while let controller = controllers.popLast() {
      if let stack = controller as? UINavigationController, stack.splitViewController == nil,
        stack.view.convert(stack.view.bounds, to: nil).minX <= 1
      {
        found.append(stack.view)
      }
      controllers.append(contentsOf: controller.children)
    }
    XCTAssertEqual(found.count, 1, "one stack outside the split view at the leading edge")
    return found.first
  }

  /// The dim beside the drawer, not the right panel drawer's dim (`inspector.drawer.dim`).
  private func drawerDim(_ rig: Rig) -> DrawerDimView? {
    var views: [UIView] = [rig.window]
    while let view = views.popLast() {
      if let dim = view as? DrawerDimView, dim.accessibilityIdentifier != "inspector.drawer.dim" { return dim }
      views.append(contentsOf: view.subviews)
    }
    return nil
  }

  /// The drawer's slides (`DrawerSlide`) on `view`'s layer.
  private func slides(_ view: UIView) -> [String] {
    (view.layer.animationKeys() ?? []).filter { $0.hasPrefix("drawer.slide.") }
  }

  private func frame(_ view: UIView, _ rig: Rig) -> CGRect {
    (view.layer.presentation() ?? view.layer).convert(view.layer.bounds, to: rig.window.layer)
  }

  /// A rightward swipe on the session lifted well past the threshold, driven without touches. The main loop does not
  /// run after the lift, so the drawer's open state still waits for its frames when this returns.
  func liftSwipeOpen(_ rig: Rig) throws {
    let swipe = try XCTUnwrap(panelSwipe(rig), "the window's swipe")
    let middle = CGPoint(x: rig.window.bounds.midX, y: rig.window.bounds.midY)
    XCTAssertTrue(swipe.begin(at: middle, step: .right), "a rightward swipe on the session")
    swipe.handle(.began, travel: 2)
    swipe.handle(.changed, travel: 120)
    rig.spin()
    swipe.handle(.ended, travel: 160)
  }

  /// One render of the lift without the two frames its open state waits for.
  func renderLift(_ rig: Rig) {
    rig.window.layoutIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.005))
  }

  /// The window's swipe, as the root view put it on the window; `nil` where there is none (an iPad window at a regular
  /// width).
  func panelSwipe(_ rig: Rig) -> PanelSwipeHostView? {
    rig.window.gestureRecognizers?.lazy.compactMap { $0 as? PanelSwipePan }.first?.delegate as? PanelSwipeHostView
  }
}
