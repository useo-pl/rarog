import RarogContract
import RarogTransport
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The real split view on a phone, unfolded in landscape (the list a column) and in portrait (the list a drawer), and an
/// ordinary phone at a compact width or height: the right panel opens as a drawer over the session, which keeps its
/// width, no popover stands, and the list stays as it was. The window's leftward swipe opens it only while it is
/// closed. Owner: panel.
extension MainSplitViewTests {
  func testPanelOpensAsDrawerOverTheSessionInBothOrientations() throws {
    for (width, height) in [(951.0, 669.0), (669.0, 951.0)] {
      let rig = try Rig(width: width, height: height)
      defer { rig.close() }
      rig.navigation.selectSession("a")
      rig.spin()
      let list = rig.layout?.list, bar = rig.layout?.bar
      XCTAssertNotNil(bar, "\(width) pt: the session column stands")
      let swipe = try XCTUnwrap(panelSwipe(rig), "\(width) pt: the window's swipe")
      let middle = CGPoint(x: width / 2, y: height / 2)
      XCTAssertTrue(swipe.begin(at: middle, step: .left), "\(width) pt: a leftward swipe opens the drawer")
      swipe.handle(.cancelled, travel: 0)

      rig.navigation.pressInspectorButton(rig.store.state, phone: true)
      rig.spin()

      XCTAssertEqual(rig.navigation.inspectorPresentation(phone: true), .drawer, "\(width) pt")
      XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "\(width) pt: the drawer is open")
      XCTAssertFalse(rig.navigation.inspectorVisible(rig.store.state), "\(width) pt: no column")
      XCTAssertNil(rig.window.rootViewController?.presentedViewController, "\(width) pt: no popover or sheet")
      XCTAssertEqual(rig.layout?.list, list, "\(width) pt: the list stays as it was")
      XCTAssertEqual(rig.layout?.bar, bar, "\(width) pt: the session keeps its width under the drawer")
      XCTAssertFalse(swipe.begin(at: middle, step: .left), "\(width) pt: no swipe opens it while it is open")

      rig.navigation.toggleInspector(rig.store.state)
      rig.spin()
      XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(width) pt: Cmd+I closes it")
      XCTAssertEqual(rig.layout?.list, list)
    }
  }

  /// The dim takes a tap anywhere beside the drawer, also in the window's safe-area insets (a phone in landscape has
  /// them at both sides): with its content shape taken before it extended into the insets, a tap there went to the
  /// session under the dim and the drawer stayed open.
  func testDimTakesTapsInTheSafeAreaInsets() throws {
    let rig = try Rig(width: 956, height: 440)
    defer { rig.close() }
    rig.window.rootViewController?.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
    rig.navigation.selectSession("a")
    rig.spin()
    let middle = CGPoint(x: 300, y: 220)
    let session = try XCTUnwrap(rig.window.hitTest(middle, with: nil), "the session under the closed drawer")
    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "the drawer is open")
    let dim = try XCTUnwrap(rig.window.hitTest(middle, with: nil), "the dim beside the drawer")
    XCTAssertFalse(dim === session || dim.isDescendant(of: session), "the dim stands over the session")

    for point in [CGPoint(x: 5, y: 220), CGPoint(x: 40, y: 220), CGPoint(x: 300, y: 5), CGPoint(x: 300, y: 435)] {
      XCTAssertTrue(rig.window.hitTest(point, with: nil) === dim, "\(point): the dim takes the tap")
    }
  }

  /// Every phone opens the panel as the drawer, also at a compact width or height (an iPhone in portrait and in
  /// landscape, a 375 pt phone, a large phone in landscape): no popover or sheet stands, and a strip of the session
  /// stays beside the drawer. The dim over that strip takes a tap where the session's foot (the message field and the
  /// cards) and its header stand under it, so the tap closes the drawer and reaches nothing of the covered screen.
  func testEveryPhoneOpensTheDrawerWithADimThatTakesTapsBesideIt() throws {
    let windows: [(CGFloat, CGFloat, UIUserInterfaceSizeClass, UIUserInterfaceSizeClass)] = [
      (402, 874, .compact, .regular), (874, 402, .compact, .compact), (375, 667, .compact, .regular),
      (956, 440, .regular, .compact)]
    for (width, height, horizontal, vertical) in windows {
      let rig = try Rig(width: width, height: height, horizontal: horizontal, vertical: vertical)
      defer { rig.close() }
      rig.navigation.selectSession("a")
      rig.spin()
      let session = try XCTUnwrap(rig.session?.view, "\(width) pt: the session screen")
      // A large phone in landscape shows the list column at the leading side, so the points stand in the session.
      let frame = session.convert(session.bounds, to: rig.window)
      let foot = CGPoint(x: frame.minX + 12, y: frame.maxY - 60), header = CGPoint(x: frame.minX + 30, y: 30)
      let under = try XCTUnwrap(rig.window.hitTest(foot, with: nil), "\(width) pt: the foot under the closed drawer")
      XCTAssertTrue(under.isDescendant(of: session), "\(width) pt: the session's foot takes the tap: \(under)")

      rig.navigation.pressInspectorButton(rig.store.state, phone: true)
      rig.spin()
      XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "\(width) pt: the drawer is open")
      XCTAssertNil(rig.window.rootViewController?.presentedViewController, "\(width) pt: no popover or sheet")
      XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "\(width) pt: the drawer covers the screen")
      let dim = try XCTUnwrap(rig.window.hitTest(CGPoint(x: 5, y: height / 2), with: nil), "\(width) pt: the dim")
      XCTAssertFalse(dim === session || dim.isDescendant(of: session), "\(width) pt: the dim stands over the session")
      for point in [foot, header] {
        XCTAssertTrue(rig.window.hitTest(point, with: nil) === dim, "\(width) pt, \(point): the dim takes the tap")
      }
    }
  }

  /// A tap on the session beside the panel right after the drawer closes reaches the session. The bug it catches: the
  /// dim beside the drawer left with an opacity transition and kept taking touches until the transition ended, about
  /// 0.45 s after the close, so a tap there went to the dim's own tap, which closes a drawer already closed.
  func testATapRightAfterThePanelDrawerClosesReachesTheSession() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let session = try XCTUnwrap(rig.session?.view, "the session screen")
    let frame = session.convert(session.bounds, to: rig.window)
    let beside = CGPoint(x: frame.minX + 12, y: frame.midY)
    let before = try XCTUnwrap(rig.window.hitTest(beside, with: nil), "the session under the closed drawer")
    XCTAssertTrue(before.isDescendant(of: session), "the session takes the tap: \(before)")

    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "the drawer is open")
    let dim = rig.window.hitTest(beside, with: nil)
    XCTAssertFalse(dim.map { $0.isDescendant(of: session) } ?? true, "the dim stands over the session")

    rig.navigation.closeInspectorSheet()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    let hit = rig.window.hitTest(beside, with: nil)
    // The root's hosting view, when a SwiftUI view over the split view takes the touch; its full name runs long.
    let taker = hit.map { String(String(describing: type(of: $0)).prefix(40)) } ?? "nothing"
    XCTAssertTrue(
      hit.map { $0.isDescendant(of: session) } ?? false,
      "a tap 0.1 s after the close reaches the session, not \(taker)")
  }

  /// The closed drawer builds no panel: the panel's file tree and closed threads stay shut and no file is read until
  /// the drawer opens, and they shut again when it closes. The bug it catches: a drawer that kept the panel built while
  /// closed read the session's files with nothing on screen and rebuilt the hidden panel at every change of the state.
  func testTheClosedPanelDrawerBuildsNoPanel() throws {
    let reads = Calls()
    var transport = UIKitTransport()
    transport.onSessionFiles = { id, dir throws(TransportError) in
      reads.ids.withLock { $0.append(id) }
      return FileListing(dir: dir, entries: [], truncated: false, maxBytes: 1_048_576)
    }
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: transport)
    defer { rig.close() }
    let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","capabilities":["files"]}"#
    rig.store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertFalse(rig.store.fileTree.panelOpen, "the closed drawer opens no file tree")
    XCTAssertFalse(rig.store.closedThreads.panelOpen, "the closed drawer opens no closed threads")
    XCTAssertEqual(reads.ids.withLock { $0 }, [], "the closed drawer reads no files")

    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertTrue(rig.store.fileTree.panelOpen, "the open drawer's panel opens the file tree")
    XCTAssertTrue(reads.ids.withLock { $0 }.contains("a"), "the open drawer's panel reads the session's files")

    rig.navigation.closeInspectorSheet()
    rig.spin()
    XCTAssertFalse(rig.store.fileTree.panelOpen, "the closed drawer's panel is gone")
  }

  /// Only the open drawer's box takes touches where its host stands: beside it the dim takes the tap, in the box's
  /// shadow toward the session, in the screen inset at its trailing side and in a landscape phone's trailing safe
  /// area; with the drawer closed the session takes a tap where the box stands open. The bug it catches: the
  /// navigation stack that hosts the box took every touch in its frame, so a tap beside the box closed nothing and a
  /// tap on the session under the closed drawer reached nothing.
  func testOnlyThePanelDrawersBoxTakesTouchesWhereItsHostStands() throws {
    let rig = try Rig(width: 956, height: 440, horizontal: .regular, vertical: .compact)
    defer { rig.close() }
    rig.window.rootViewController?.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
    rig.navigation.selectSession("a")
    rig.spin()
    let session = try XCTUnwrap(rig.session?.view, "the session screen")
    let edge = 956 - 62 - CGFloat(InspectorDrawerMotion.frameWidth(window: 956))
    let inside = CGPoint(x: edge + 100, y: 220)
    let under = try XCTUnwrap(rig.window.hitTest(inside, with: nil), "the session where the box stands open")
    XCTAssertTrue(under.isDescendant(of: session), "the closed drawer leaves the session the tap: \(under)")

    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "the drawer is open")
    let dim = try XCTUnwrap(rig.window.hitTest(CGPoint(x: 300, y: 220), with: nil), "the dim beside the drawer")
    let box = try XCTUnwrap(rig.window.hitTest(inside, with: nil), "the box")
    XCTAssertFalse(box === dim || box.isDescendant(of: session), "the box takes a tap inside it: \(box)")
    let beside = [
      CGPoint(x: edge - 3, y: 220), CGPoint(x: 956 - 62 - ControlMetrics.Box.screenInset / 2, y: 220),
      CGPoint(x: 956 - 31, y: 220)]
    for point in beside {
      XCTAssertTrue(rig.window.hitTest(point, with: nil) === dim, "\(point): the dim takes the tap")
    }
  }

  /// A tap beside the panel's drawer that a swipe's lift sends open, before its sheet is set two frames later, lands on
  /// the dim, not on the session the box slides over. The bug it catches: the dim took touches only once the sheet
  /// was set, so a tap in those frames reached the covered session.
  func testThePanelDimTakesATapFromTheLiftThatOpensTheDrawer() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let strip = CGPoint(x: 30, y: 437)
    let session = try XCTUnwrap(rig.session?.view, "session a's screen")
    let before = try XCTUnwrap(rig.window.hitTest(strip, with: nil), "the session beside the closed drawer")
    XCTAssertTrue(before.isDescendant(of: session), "the tap reaches the session while the drawer is closed")

    try liftPanelSwipeOpen(rig)
    renderPanelLift(rig)
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "the sheet still waits for its frames")
    let hit = try XCTUnwrap(rig.window.hitTest(strip, with: nil), "the dim beside the opening drawer")
    XCTAssertFalse(hit.isDescendant(of: session), "the tap lands on the dim, not on the session")
    rig.spin()
    XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "the drawer opens")
  }

  /// From a swipe's lift that sends the panel's drawer open, before its sheet is set, the screen under it is covered:
  /// Return in the message field sends nothing and Esc ends the opening without interrupting the turn. The bug it
  /// catches: with the sheet set two frames after the lift and the cover counted only from then, Return in those
  /// frames sent the draft and Esc interrupted the turn.
  func testTheMessageFieldsKeysActOnNothingFromTheLiftThatOpensThePanelDrawer() throws {
    let sends = Calls(), interrupts = Calls()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: Self.keysTransport(sends, interrupts))
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "running")
    session.hardwareKeyboard = { false }
    let field = session.composer.textView
    XCTAssertTrue(field.becomeFirstResponder(), "the caret in the message field")
    field.insertText("draft")
    let send = try XCTUnwrap(SessionSearchUIKitTests.keyTarget("\r", in: rig.window), "Return")
    XCTAssertTrue(send.responder === field, "Return is the field's")

    try liftPanelSwipeOpen(rig)
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "the sheet still waits for its frames")
    field.perform(try XCTUnwrap(send.command.action), with: send.command)
    rig.spin()
    XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "the drawer opens")
    XCTAssertEqual(sends.ids.withLock { $0 }, [], "nothing sent")
    XCTAssertEqual(session.composer.text, "draft", "the draft stays")
    rig.navigation.closeInspectorSheet()
    rig.spin()

    XCTAssertTrue(field.isFirstResponder, "the field has its caret back")
    try liftPanelSwipeOpen(rig)
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "the sheet still waits for its frames")
    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertEqual(interrupts.ids.withLock { $0 }, [], "the turn works on")
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "Esc ends the opening: the drawer stays closed")
    XCTAssertEqual(sends.ids.withLock { $0 }, [], "nothing sent")
  }

  /// A screen opened between a swipe's lift and the panel drawer's sheet being set, another session's or the same
  /// session picked again (a notification, a link), stands uncovered: the drawer stays closed, the cover ends and a
  /// tap beside the drawer's place reaches the screen. The bug it catches: the flip waiting for its frames opened the
  /// drawer over the screen that came after the lift.
  func testAScreenOpenedBeforeThePanelDrawerOpensStandsUncovered() throws {
    for next in ["b", "a"] {
      let rig = try Rig(width: 402, height: 874, horizontal: .compact)
      defer { rig.close() }
      try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
      rig.navigation.selectSession("a")
      rig.spin()

      try liftPanelSwipeOpen(rig)
      XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(next): the sheet still waits")
      rig.navigation.selectSession(next)
      rig.spin()
      XCTAssertEqual(rig.navigation.detail, .session(next), "\(next): the screen opened")
      XCTAssertNil(rig.navigation.inspector.sheet, "\(next): the drawer stays closed")
      XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "\(next): the screen is uncovered")
      let session = try XCTUnwrap(rig.session?.view, "\(next): the session's screen")
      let hit = rig.window.hitTest(CGPoint(x: 30, y: 437), with: nil)
      XCTAssertTrue(hit?.isDescendant(of: session) ?? false, "\(next): a tap beside the drawer's place reaches it")
    }
  }

  /// The panel's drawer goes (another screen takes the window from the split view, as the pairing screen does after a
  /// refused key) within the two frames after a lift that sends it open: its opening ends at once, once, and the
  /// waiting flip, run then, leaves the drawer closed, so it does not stand open when the split view comes back, and
  /// its frames run nothing more. The bug it catches: the flip still waiting for its frames opened the drawer after it
  /// had gone.
  func testAPanelDrawerGoneBeforeItsFlipStaysClosed() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()

    try liftPanelSwipeOpen(rig)
    XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "the opening covers the screen")
    let uncovers = rig.navigation.screenUncovers
    rig.window.rootViewController = UIViewController()
    rig.spin()
    XCTAssertNil(rig.navigation.inspector.sheet, "the drawer stays closed")
    XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "and covers nothing")
    XCTAssertEqual(rig.navigation.screenUncovers, uncovers + 1, "the screen comes out from under it once")
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    XCTAssertNil(rig.navigation.inspector.sheet, "the flip's frames open nothing")
    XCTAssertEqual(rig.navigation.screenUncovers, uncovers + 1, "nor uncover the screen again")
  }

  /// The slide after a lift that sends the panel's drawer open runs on the drawer's host, the navigation stack's view
  /// that carries the whole box, and on the panel's dim; a new gesture takes the drawer over from it: the flip still
  /// waiting runs at once, the slide comes off the host and the dim, and what it still added comes back, the box
  /// standing out of its place and the dim lighter than its rest. The bug it catches: no Core Animation slide carried
  /// the panel's box, so the main thread's work for the flip held it in mid-travel.
  func testANewGestureTakesThePanelDrawerOverFromASlideUnderWay() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let host = try XCTUnwrap(panelStack(rig), "the panel drawer's stack")
    let dim = try XCTUnwrap(panelDim(rig), "the panel drawer's dim")
    let motion = try XCTUnwrap(panelSlide(host), "the panel drawer's slide")

    try liftPanelSwipeOpen(rig)
    renderPanelLift(rig)
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "the sheet still waits for its frames")
    XCTAssertEqual(panelSlides(host).count, 1, "a slide carries the host")
    XCTAssertEqual(panelSlides(dim).count, 1, "and the dim")
    XCTAssertEqual(Double(dim.alpha), ListDrawer<EmptyView>.dim, accuracy: 0.001, "the dim's own opacity is its rest")

    let taken = motion.takeOver()
    XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "the waiting flip runs at once")
    XCTAssertTrue(taken.box > 0, "the box stood out of its place: \(taken.box)")
    XCTAssertTrue(taken.dim < 0 && taken.dim >= -ListDrawer<EmptyView>.dim, "the dim lighter: \(taken.dim)")
    XCTAssertEqual(panelSlides(host), [], "the slide is off the host")
    XCTAssertEqual(panelSlides(dim), [], "and off the dim")
    rig.spin()
    XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "the drawer stays open")
  }

  /// Every open and close of the panel's drawer with no lift (the header's panel button, a tap beside the drawer,
  /// Cmd+I, the list's toggle) flips the sheet at once and moves the drawer by a Core Animation slide on its host and
  /// on the dim, started in the flip's own update: the host's own place and the dim's own opacity stand at their rest
  /// at once, and the host on screen comes in, or goes out, from there. Closing, the box stays built at its place in
  /// the host while the host carries it off screen, and leaves once the slide is over, the host back at its place with
  /// nothing in it. Under Reduce Motion nothing slides. The bug it catches: these flips moved the box by a SwiftUI
  /// animation on the main thread, so the work of the flip held it still in mid-travel and then it jumped.
  func testAPanelFlipWithoutALiftSlidesTheDrawerOffTheMainThread() throws {
    for reduceMotion in [false, true] {
      let rig = try Rig(width: 402, height: 874, horizontal: .compact, reduceMotion: reduceMotion)
      defer { rig.close() }
      let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","capabilities":["files"]}"#
      rig.store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
      rig.navigation.selectSession("a")
      rig.spin()
      let host = try XCTUnwrap(panelStack(rig), "the panel drawer's stack")
      let dim = try XCTUnwrap(panelDim(rig), "the panel drawer's dim")
      let edge = rig.window.bounds.width
      let flips: [(String, () -> Void, Bool)] = [
        ("the panel button opens", { rig.navigation.pressInspectorButton(rig.store.state, phone: true) }, true),
        ("a tap beside the drawer closes", { rig.navigation.closeInspectorSheet() }, false),
        ("Cmd+I opens", { rig.navigation.toggleInspector(rig.store.state) }, true),
        ("the list's toggle closes", { rig.navigation.toggleList() }, false),
      ]
      for (flip, run, open) in flips {
        let name = "\(flip)\(reduceMotion ? ", Reduce Motion" : "")"
        run()
        renderPanelLift(rig)
        XCTAssertEqual(
          rig.navigation.inspectorSheetSession(rig.store.state), open ? "a" : nil, "\(name): the sheet flips at once")
        if reduceMotion {
          XCTAssertEqual(panelSlides(host), [], "\(name): no slide on the host")
          XCTAssertEqual(panelSlides(dim), [], "\(name): nor on the dim")
        } else {
          XCTAssertFalse(panelSlides(host).isEmpty, "\(name): a slide carries the host")
          XCTAssertFalse(panelSlides(dim).isEmpty, "\(name): and the dim")
          XCTAssertEqual(
            host.convert(host.bounds, to: nil).maxX, edge, accuracy: 1, "\(name): the host's own place is its rest")
          XCTAssertEqual(
            Double(dim.alpha), open ? ListDrawer<EmptyView>.dim : 0, accuracy: 0.001,
            "\(name): so is the dim's own opacity")
          RunLoop.main.run(until: Date().addingTimeInterval(0.08))
          let shift = panelShift(host)
          XCTAssertTrue(shift > 1, "\(name): the host stands out of its place on screen: \(shift)")
          if !open { XCTAssertTrue(rig.store.fileTree.panelOpen, "\(name): the box goes out with the host") }
        }
        rig.spin()
        XCTAssertEqual(panelShift(host), 0, accuracy: 0.5, "\(name): the host comes to rest at its place")
        XCTAssertEqual(rig.store.fileTree.panelOpen, open, "\(name): the box stands only while the drawer is open")
      }
    }
  }

  /// A flip of the panel's drawer that comes while a slide still carries its host goes on from where the host stands
  /// on screen, either way: a close during the opening slide, and an opening during the closing slide that holds the
  /// host off screen. The flip a lift asked for adds no second slide to the lift's own. The bugs it catches: a reopened
  /// box that jumped to its place, a close or an opening thrown back to the far end of the travel, and a slide for the
  /// lift's flip that ran the box through its travel twice. The slide runs on while the flip renders, so the host may
  /// stand further along its way than where it was read before the flip, never back.
  func testAPanelFlipDuringASlideGoesOnFromWhereTheHostStands() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let host = try XCTUnwrap(panelStack(rig), "the panel drawer's stack")
    let travel = CGFloat(rig.window.bounds.width)
    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    renderPanelLift(rig)
    RunLoop.main.run(until: Date().addingTimeInterval(0.06))
    let opening = panelShift(host)
    XCTAssertTrue(opening > 20 && opening < travel, "the opening slide is under way: \(opening)")

    rig.navigation.closeInspectorSheet()
    renderPanelLift(rig)
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "the tap closes the drawer")
    let closing = panelShift(host)
    XCTAssertTrue(
      closing > 0 && closing <= opening + 24,
      "the close goes on from where it stood: \(opening) → \(closing), \(panelSlides(host))")
    RunLoop.main.run(until: Date().addingTimeInterval(0.12))
    let out = panelShift(host)
    XCTAssertTrue(out > closing, "the host goes out: \(closing) → \(out), \(panelSlides(host))")
    // Well short of the far end: an opening from off screen, which runs some way in during the render, cannot pass
    // for one from here.
    XCTAssertTrue(out < travel - 60, "the host still stands on screen: \(out) of \(travel)")

    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    renderPanelLift(rig)
    XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "the button opens it again")
    // The render of the flip moves the host by little between the two reads.
    let back = panelShift(host)
    XCTAssertEqual(back, out, accuracy: 8, "the opening goes on from where the host stood: \(out) → \(back)")
    rig.spin()
    XCTAssertEqual(panelShift(host), 0, accuracy: 0.5, "the host comes to rest open")
    XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "the drawer stays open")

    rig.navigation.closeInspectorSheet()
    rig.spin()
    try liftPanelSwipeOpen(rig)
    renderPanelLift(rig)
    XCTAssertEqual(panelSlides(host).count, 1, "the lift's slide")
    XCTAssertTrue(Self.until { rig.navigation.inspectorSheetSession(rig.store.state) == "a" }, "the lift's flip lands")
    XCTAssertEqual(panelSlides(host).count, 1, "and adds no slide of its own")
  }

  /// The session search opened between a swipe's lift that sends the panel's drawer open and its sheet two frames
  /// later stands in front of the session, so the flip refuses: the search window stays and keeps the keys, and the
  /// drawer stays closed. The bug it catches: the flip waiting for its frames opened the drawer under the search
  /// window, and the drawer took the keys from it.
  func testTheSessionSearchOpenedBeforeAPanelLiftsFlipKeepsTheDrawerClosed() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "waiting-input")
    session.hardwareKeyboard = { false }
    rig.spin()

    try liftPanelSwipeOpen(rig)
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "the sheet still waits for its frames")
    SessionSearchHost.openGlobal(
      search: rig.search, store: rig.store, navigation: rig.navigation, keyboard: true, blocked: { false })
    rig.spin()
    XCTAssertTrue(rig.search.windowShown, "the search window stays")
    XCTAssertNil(rig.navigation.inspector.sheet, "the drawer stays closed")
    XCTAssertFalse(rig.navigation.inspectorDrawerOpens, "its opening ends")
    XCTAssertTrue(
      Self.keyHolder(in: rig.window) is SessionSearchTextField, "the search field keeps the keys")
  }

  /// The caret in the message field, the panel's drawer opened by its button, the caret moved into the panel's file
  /// search field, then the drawer closed by Cmd+I or by a tap beside it: once the drawer's keys have left, the
  /// message field has its caret back, with the drawer's motion and under Reduce Motion. The bug it catches: a search
  /// field that kept the caret while the box goes off screen, so that the drawer's keys, leaving before the box, find
  /// someone holding the keyboard and give nothing back, and nobody holds the keys once the panel has gone.
  func testThePanelDrawerClosedFromItsFileSearchGivesTheMessageFieldItsCaretBack() throws {
    let closes: [(String, (Rig, RarogShortcutContext) -> Void)] = [
      ("Cmd+I", { _, shortcuts in shortcuts.perform(.toggleInspector) }),
      ("a tap beside the drawer", { rig, _ in rig.navigation.closeInspectorSheet() }),
    ]
    for reduceMotion in [false, true] {
      for (close, run) in closes {
        let name = "\(close)\(reduceMotion ? ", Reduce Motion" : "")"
        var transport = Self.keysTransport(Calls(), Calls())
        transport.onSessionFiles = { _, dir throws(TransportError) in
          FileListing(
            dir: dir, entries: [FileEntry(name: "README.txt", kind: .file, size: 10)], truncated: false,
            maxBytes: 1_048_576)
        }
        let rig = try Rig(width: 669, height: 951, transport: transport, reduceMotion: reduceMotion)
        defer { rig.close() }
        let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","capabilities":["files"]}"#
        rig.store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
        let session = try Self.openSession(rig, state: "waiting-input")
        // The entry focus must not put the caret back on its own (the simulator reports the Mac's keyboard).
        session.hardwareKeyboard = { false }
        let message = session.composer.textView
        XCTAssertTrue(message.becomeFirstResponder(), "\(name): the caret in the message field")
        let shortcuts = RarogShortcutContext.live(
          store: rig.store, navigation: rig.navigation, search: rig.search, blocked: { false })
        rig.navigation.pressInspectorButton(rig.store.state, phone: true)
        rig.spin()
        XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name): the panel's drawer is open")
        XCTAssertTrue(
          Self.until { !ProjectTreeListTests.views(FileSearchTextFieldView.self, in: rig.window).isEmpty },
          "\(name): the panel shows its file search")
        let files = try XCTUnwrap(ProjectTreeListTests.views(FileSearchTextFieldView.self, in: rig.window).first)
        XCTAssertTrue(files.becomeFirstResponder(), "\(name): the caret in the panel's file search")

        run(rig, shortcuts)
        rig.spin()
        XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name): the drawer closes")
        XCTAssertFalse(rig.store.fileTree.panelOpen, "\(name): the panel has gone")
        XCTAssertTrue(
          message.isFirstResponder,
          "\(name): the message field gets its caret back, not \(String(describing: Self.keyHolder(in: rig.window)))")
      }
    }
  }

  /// A leftward swipe on the session lifted well past the threshold, driven without touches. The main loop does not
  /// run after the lift, so the drawer's sheet still waits for its frames when this returns.
  private func liftPanelSwipeOpen(_ rig: Rig) throws {
    let swipe = try XCTUnwrap(panelSwipe(rig), "the window's swipe")
    let middle = CGPoint(x: rig.window.bounds.midX, y: rig.window.bounds.midY)
    XCTAssertTrue(swipe.begin(at: middle, step: .left), "a leftward swipe on the session")
    swipe.handle(.began, travel: 2)
    swipe.handle(.changed, travel: 120)
    rig.spin()
    swipe.handle(.ended, travel: 160)
  }

  /// One render of the lift, with at most one pass of the main loop: a display link ticks only while the loop runs,
  /// and the flip waits for two ticks, so it is still waiting when this returns.
  private func renderPanelLift(_ rig: Rig) {
    rig.window.layoutIfNeeded()
    RunLoop.main.run(mode: .default, before: Date())
  }

  /// The panel drawer's `NavigationStack`: of the navigation controllers outside the split view, the one at the
  /// window's trailing edge. The list's drawer has a stack of its own at the leading edge.
  private func panelStack(_ rig: Rig) -> UIView? {
    var controllers = rig.window.rootViewController.map { [$0] } ?? []
    var found: [UIView] = []
    while let controller = controllers.popLast() {
      if let stack = controller as? UINavigationController, stack.splitViewController == nil,
        stack.view.convert(stack.view.bounds, to: nil).maxX >= rig.window.bounds.width - 1
      {
        found.append(stack.view)
      }
      controllers.append(contentsOf: controller.children)
    }
    XCTAssertEqual(found.count, 1, "one stack outside the split view at the trailing edge")
    return found.first
  }

  /// The panel drawer's slide, as its host's view hands it the stack (`DrawerStackAccessibilityView`).
  private func panelSlide(_ stack: UIView) -> DrawerSlide? {
    var views: [UIView] = [stack]
    while let view = views.popLast() {
      if let host = view as? DrawerStackAccessibilityView, let motion = host.motion { return motion }
      views.append(contentsOf: view.subviews)
    }
    return nil
  }

  /// The dim beside the panel's drawer.
  private func panelDim(_ rig: Rig) -> DrawerDimView? {
    var views: [UIView] = [rig.window]
    while let view = views.popLast() {
      if let dim = view as? DrawerDimView, dim.accessibilityIdentifier == "inspector.drawer.dim" { return dim }
      views.append(contentsOf: view.subviews)
    }
    return nil
  }

  /// How far out of its own place the panel drawer's host stands on screen, across.
  private func panelShift(_ host: UIView) -> CGFloat {
    let shown = host.layer.presentation()?.value(forKeyPath: "transform.translation.x") as? NSNumber
    let own = host.layer.value(forKeyPath: "transform.translation.x") as? NSNumber
    return CGFloat((shown?.doubleValue ?? 0) - (own?.doubleValue ?? 0))
  }

  /// The drawer's slides (`DrawerSlide`) on `view`'s layer.
  private func panelSlides(_ view: UIView) -> [String] {
    (view.layer.animationKeys() ?? []).filter { $0.hasPrefix("drawer.slide.") }
  }

  /// Under Reduce Motion no drawer follows the window's swipe, rightward the list's and leftward the panel's, and
  /// nothing opens while the finger is down: the lift at least 40 pt in opens the drawer, also after a last step short
  /// of it; a swipe cancelled after passing 40 pt (a window coming on top) and a finger brought back short of it
  /// before the lift leave it closed. The bug it catches: the drawer opened at the step that passed 40 pt, so the
  /// cancel and the finger brought back left it open.
  func testUnderReduceMotionOnlyTheLiftOpensADrawer() throws {
    let opens = ListDrawerPull.opens
    // The steps while the finger is down, then the lift's travel (`nil` = the swipe is cancelled).
    let cases: [([CGFloat], CGFloat?, Bool)] = [
      ([2, opens + 10], opens + 20, true), ([2, opens - 10], opens + 10, true), ([2, opens + 10], nil, false),
      ([2, opens + 10], opens - 10, false), ([2, opens - 20], opens - 10, false)]
    for step in [PanelSwipe.Step.right, .left] {
      for (steps, lift, open) in cases {
        let name = "\(step), steps \(steps), lift \(lift.map { "at \($0)" } ?? "cancelled")"
        let rig = try Rig(width: 669, height: 951, reduceMotion: true)
        defer { rig.close() }
        rig.navigation.selectSession("a")
        rig.spin()
        let view = try XCTUnwrap(panelSwipe(rig), "the window's swipe")
        XCTAssertTrue(view.begin(at: CGPoint(x: 330, y: 475), step: step), "\(name): the swipe begins")
        view.handle(.began, travel: steps[0])
        for travel in steps.dropFirst() { view.handle(.changed, travel: travel) }
        rig.spin()
        XCTAssertFalse(drawerOpen(rig, step), "\(name): nothing opens while the finger is down")
        if let lift { view.handle(.ended, travel: lift) } else { view.handle(.cancelled, travel: 0) }
        rig.spin()
        XCTAssertEqual(drawerOpen(rig, step), open, name)
      }
    }
  }

  /// The drawer a swipe in `step`'s direction opens: rightward the list's, leftward the panel's.
  private func drawerOpen(_ rig: Rig, _ step: PanelSwipe.Step) -> Bool {
    step == .right ? rig.navigation.drawerOpen : rig.navigation.inspectorSheetSession(rig.store.state) != nil
  }

  /// The open drawer takes the keyboard from the covered session's message field: Esc closes the drawer and does not
  /// interrupt the working turn, and Return and typing go nowhere near the field. Before, the field stayed the first
  /// responder under the drawer, so its own Esc interrupted the turn and Return sent the hidden draft.
  func testDrawerTakesTheKeysFromTheMessageField() throws {
    let calls = DrawerCalls()
    let (rig, session) = try workingSession(calls)
    defer { rig.close() }
    let field = session.composer.textView
    XCTAssertTrue(field.becomeFirstResponder(), "the caret in the message field")
    field.insertText("draft")

    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "the drawer is open")
    XCTAssertFalse(field.isFirstResponder, "the field gives up the keyboard to the drawer")
    let holder = try XCTUnwrap(SessionSearchUIKitTests.firstResponder(in: rig.window), "someone holds the keys")
    XCTAssertFalse(
      (holder as? UIView)?.isDescendant(of: session.view) ?? false, "the keys are not the covered session's: \(holder)")

    let returnKey = SessionSearchUIKitTests.keyTarget("\r", in: rig.window)?.responder
    XCTAssertFalse(returnKey === field || returnKey === session, "Return reaches nothing of the covered session")
    let escape = try XCTUnwrap(SessionSearchUIKitTests.keyTarget(UIKeyCommand.inputEscape, in: rig.window))
    XCTAssertFalse(
      escape.responder === field || escape.responder === session, "Esc is the drawer's: \(escape.responder)")
    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "Esc closes the drawer")
    XCTAssertEqual(calls.interrupts, [], "the turn works on")
    XCTAssertEqual(calls.sends, 0, "nothing sent")
    XCTAssertEqual(session.composer.text, "draft", "the draft stays")
  }

  /// An ordinary iPhone in portrait and in landscape: the open drawer takes the keys from the message field the same
  /// way, so Esc closes the drawer without interrupting the turn and the draft stays.
  func testDrawerTakesTheKeysOnACompactPhone() throws {
    for (width, height, vertical) in [(CGFloat(402), CGFloat(874), UIUserInterfaceSizeClass.regular),
                                      (874, 402, .compact)] {
      let calls = DrawerCalls()
      let (rig, session) = try workingSession(
        calls, width: width, height: height, horizontal: .compact, vertical: vertical)
      defer { rig.close() }
      let field = session.composer.textView
      XCTAssertTrue(field.becomeFirstResponder(), "\(width) pt: the caret in the message field")
      field.insertText("draft")

      rig.navigation.pressInspectorButton(rig.store.state, phone: true)
      rig.spin()
      XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(width) pt: the drawer is open")
      XCTAssertFalse(field.isFirstResponder, "\(width) pt: the field gives up the keyboard to the drawer")
      let escape = try XCTUnwrap(SessionSearchUIKitTests.keyTarget(UIKeyCommand.inputEscape, in: rig.window))
      XCTAssertFalse(escape.responder === field || escape.responder === session,
                     "\(width) pt: Esc is the drawer's: \(escape.responder)")
      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(width) pt: Esc closes the drawer")
      XCTAssertEqual(calls.interrupts, [], "\(width) pt: the turn works on")
      XCTAssertEqual(calls.sends, 0, "\(width) pt: nothing sent")
      XCTAssertEqual(session.composer.text, "draft", "\(width) pt: the draft stays")
    }
  }

  /// From a swipe's lift that sends the panel's drawer open, before its sheet is set two frames later, the covered
  /// screen reads the cover, and Esc in its message field ends that opening: the drawer stays closed, the screen is
  /// uncovered and the turn works on. The bug it catches: the screen handed Esc to the panel's drawer only once its
  /// sheet was set, so Esc in those frames did nothing and the drawer opened anyway.
  func testEscapeInTheFieldEndsThePanelDrawersOpeningFromALift() throws {
    let calls = DrawerCalls()
    let (rig, session) = try workingSession(calls, width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    let field = session.composer.textView
    XCTAssertTrue(field.becomeFirstResponder(), "the caret in the message field")
    rig.navigation.noteInspectorDrawerOpening()
    XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "the opening covers the screen")

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.navigation.inspectorDrawerOpens, "Esc ends the opening")
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "the drawer stays closed")
    XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "the screen is uncovered")
    XCTAssertEqual(calls.interrupts, [], "the turn works on")
  }

  /// Esc on the session screen's own key commands (a decision card's focus, the screen holding the keys) while the
  /// drawer covers the screen closes the drawer and neither dismisses a card nor interrupts the turn: the safety net
  /// behind the drawer's responder, as the session search has.
  func testEscapeOnTheCoveredScreenClosesTheDrawer() throws {
    let calls = DrawerCalls()
    let (rig, session) = try workingSession(calls)
    defer { rig.close() }
    let isEscape: (UIKeyCommand) -> Bool = { $0.input == UIKeyCommand.inputEscape && $0.modifierFlags.isEmpty }
    let cardEscape = try XCTUnwrap(session.cardKeyCommands.first(where: isEscape)?.action)
    let turnEscape = try XCTUnwrap(session.interruptKeyCommands.first(where: isEscape)?.action)
    XCTAssertFalse(session.canPerformAction(cardEscape, withSender: nil), "no drawer and no card: not the card's Esc")

    for (name, action) in [("card", cardEscape), ("turn", turnEscape)] {
      EscapeGrace.reset()
      rig.navigation.pressInspectorButton(rig.store.state, phone: true)
      rig.spin()
      XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name): the drawer is open")
      XCTAssertTrue(session.canPerformAction(action, withSender: nil), "\(name): the screen takes Esc for the drawer")
      session.perform(action)
      rig.spin()
      XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name): Esc closes the drawer")
    }
    EscapeGrace.reset()
    XCTAssertEqual(calls.interrupts, [], "the turn works on")
  }

  /// The window's swipe does not begin while a controller the navigation does not know is presented in the window (the
  /// model pill's popover is presented by the session screen, a child of the root) or while the session search window
  /// stands: it would open the drawer under the popover.
  func testSwipeRestsUnderPresentations() throws {
    let calls = DrawerCalls()
    let (rig, session) = try workingSession(calls)
    defer { rig.close() }
    let swipe = try XCTUnwrap(panelSwipe(rig), "the window's swipe")
    let middle = CGPoint(x: 600, y: 330)
    XCTAssertTrue(swipe.begin(at: middle, step: .left), "nothing in front")
    swipe.handle(.cancelled, travel: 0)

    let search = SessionSearch()
    XCTAssertFalse(InspectorDrawer.edgeBlocked(window: rig.window, search: search))
    search.openScoped(keyboard: false, entries: SessionSearchUIKitTests.entries("a"), current: .session("a"))
    XCTAssertTrue(InspectorDrawer.edgeBlocked(window: rig.window, search: search), "the search window stops it")

    session.present(UIViewController(), animated: false)
    rig.spin()
    XCTAssertNotNil(session.presentedViewController, "a popover over the session")
    XCTAssertNil(rig.navigation.popup, "the navigation does not know the popover")
    XCTAssertFalse(swipe.begin(at: middle, step: .left), "the popover stops the swipe")
    session.dismiss(animated: false)
  }

  /// The drawer's key responder, with the current first responder given by the test: it takes the keyboard on entering
  /// a window and gives it back to the responder from before when it leaves, unless somebody else took it meanwhile;
  /// it never gives the field a focus the field did not have.
  func testDrawerKeyResponderGivesTheKeyboardBack() async throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    let root = UIViewController()
    window.rootViewController = root
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let field = UITextField(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
    let other = UITextField(frame: CGRect(x: 0, y: 60, width: 200, height: 40))
    root.view.addSubview(field)
    root.view.addSubview(other)
    let current: @MainActor () -> UIResponder? = { [weak window] in
      window.flatMap(SessionSearchUIKitTests.firstResponder(in:))
    }
    func drawer() -> InspectorDrawerKeyResponder {
      let view = InspectorDrawerKeyResponder()
      view.currentResponder = current
      return view
    }

    XCTAssertTrue(field.becomeFirstResponder())
    var keys = drawer()
    root.view.addSubview(keys)
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertTrue(keys.isFirstResponder, "the drawer takes the keyboard")
    keys.removeFromSuperview()
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertTrue(field.isFirstResponder, "the field gets its focus back")

    keys = drawer()
    root.view.addSubview(keys)
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertTrue(other.becomeFirstResponder(), "somebody else takes the keyboard")
    keys.removeFromSuperview()
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertTrue(other.isFirstResponder, "the drawer does not take it from them")

    XCTAssertTrue(other.resignFirstResponder())
    keys = drawer()
    root.view.addSubview(keys)
    try await Task.sleep(for: .milliseconds(80))
    keys.removeFromSuperview()
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertNil(current(), "no focus before the drawer: none after it")
  }

  /// The drawer's key responder lets the keyboard focus keys go on up the chain, where the focus system moves over the
  /// drawer's rows (Tab, Shift+Tab, the arrows) and activates the focused one (Space), together with Esc and the keys
  /// with Cmd; Return, keypad Enter, letters and digits stop at it, so no blind Return reaches the session under the
  /// drawer. The bug it catches: the responder kept Tab, the arrows and Space too, so the open list drawer could not be
  /// walked with the keyboard.
  func testDrawerKeyResponderPassesTheFocusKeysAndKeepsReturn() {
    let parent = PressRecorder(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    let keys = InspectorDrawerKeyResponder()
    parent.addSubview(keys)
    let passed: [(String, UIKeyboardHIDUsage, UIKeyModifierFlags, String)] = [
      ("Tab", .keyboardTab, [], "\t"), ("Shift+Tab", .keyboardTab, .shift, "\t"),
      ("up", .keyboardUpArrow, [], UIKeyCommand.inputUpArrow),
      ("down", .keyboardDownArrow, [], UIKeyCommand.inputDownArrow),
      ("left", .keyboardLeftArrow, [], UIKeyCommand.inputLeftArrow),
      ("right", .keyboardRightArrow, [], UIKeyCommand.inputRightArrow), ("Space", .keyboardSpacebar, [], " "),
      ("Esc", .keyboardEscape, [], UIKeyCommand.inputEscape), ("Cmd+K", .keyboardK, .command, "k"),
    ]
    let kept: [(String, UIKeyboardHIDUsage, UIKeyModifierFlags, String)] = [
      ("Return", .keyboardReturnOrEnter, [], "\r"), ("Shift+Return", .keyboardReturnOrEnter, .shift, "\r"),
      ("keypad Enter", .keypadEnter, [], "\r"), ("a", .keyboardA, [], "a"), ("1", .keyboard1, [], "1"),
    ]
    for (name, code, modifiers, characters) in passed + kept {
      parent.began = 0
      parent.ended = 0
      let press = KeyPress(code, modifiers, characters)
      keys.pressesBegan([press], with: nil)
      keys.pressesEnded([press], with: nil)
      let goesOn = passed.contains { $0.0 == name }
      XCTAssertEqual(parent.began, goesOn ? 1 : 0, "\(name): the press \(goesOn ? "goes on" : "stops at the drawer")")
      XCTAssertEqual(parent.ended, goesOn ? 1 : 0, "\(name): its end follows the press")
    }
  }

  /// A working session `a` with a loaded transcript, by default open on an unfolded phone in landscape (the list a
  /// column).
  private func workingSession(
    _ calls: DrawerCalls, width: CGFloat = 951, height: CGFloat = 669,
    horizontal: UIUserInterfaceSizeClass = .regular, vertical: UIUserInterfaceSizeClass = .regular
  ) throws -> (Rig, SessionViewController) {
    let transport = UIKitTransport(
      onSend: { _, _ throws(TransportError) in
        calls.record { $0.sends += 1 }
        return nil
      },
      onInterrupt: { sessionId throws(TransportError) in
        calls.record { $0.interrupts.append(sessionId) }
        throw .http(APIFailure(status: 409, code: "conflict", message: "Test: no interrupt."))
      })
    let rig = try Rig(width: width, height: height, horizontal: horizontal, vertical: vertical, transport: transport)
    try Rig.frame(rig.store, #"""
      {"type":"sessions-snapshot","sessions":[{"id":"a","cwd":"/Users/demo/atlas","title":"atlas",
       "label":"session a","state":"running","seen":true,"stateSince":"2026-10-06T10:00:00.000Z",
       "createdAt":"2026-10-06T09:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
      """#)
    rig.navigation.selectSession("a")
    rig.store.dispatch(.streamOpened(.session(id: "a"), resumedWithCursor: false))
    let event = try EventDecoder.decode(Data(#"""
      {"type":"transcript-snapshot","sessionId":"a","messages":[
       {"seq":1,"role":"assistant","at":"2026-10-06T10:00:00.000Z","blocks":[{"type":"text","text":"Working."}]}],
       "pendingPermissions":[],"pendingQuestions":[]}
      """#.utf8)).get().event
    rig.store.dispatch(.frame(event, source: .session("a"), cursor: nil))
    rig.spin()
    let session = try XCTUnwrap(Self.sessionController(rig.window.rootViewController), "the session screen")
    return (rig, session)
  }

  private static func sessionController(_ controller: UIViewController?) -> SessionViewController? {
    guard let controller else { return nil }
    if let session = controller as? SessionViewController { return session }
    return controller.children.lazy.compactMap { sessionController($0) }.first
  }
}

/// What the drawer tests saw of the transport: interrupts by session and sends.
private final class DrawerCalls: @unchecked Sendable {
  struct Calls {
    var interrupts: [String] = []
    var sends = 0
  }

  private let lock = NSLock()
  private var calls = Calls()

  func record(_ change: (inout Calls) -> Void) { lock.withLock { change(&calls) } }
  var interrupts: [String] { lock.withLock { calls.interrupts } }
  var sends: Int { lock.withLock { calls.sends } }
}

/// Counts the presses that come up the responder chain to it.
private final class PressRecorder: UIView {
  var began = 0
  var ended = 0

  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) { began += presses.count }
  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { ended += presses.count }
}

/// A hardware key press. `UIPress` and `UIKey` have no initializer for a given key, so the test subclasses both.
private final class KeyPress: UIPress {
  private let pressed: UIKey

  init(_ code: UIKeyboardHIDUsage, _ modifiers: UIKeyModifierFlags, _ characters: String) {
    pressed = PressedKey(code, modifiers, characters)
    super.init()
  }

  override var key: UIKey? { pressed }
}

private final class PressedKey: UIKey {
  private let code: UIKeyboardHIDUsage
  private let modifiers: UIKeyModifierFlags
  private let text: String

  init(_ code: UIKeyboardHIDUsage, _ modifiers: UIKeyModifierFlags, _ characters: String) {
    self.code = code
    self.modifiers = modifiers
    text = characters
    super.init()
  }

  required init?(coder: NSCoder) { nil }

  override var keyCode: UIKeyboardHIDUsage { code }
  override var modifierFlags: UIKeyModifierFlags { modifiers }
  override var characters: String { text }
  override var charactersIgnoringModifiers: String { text }
}
