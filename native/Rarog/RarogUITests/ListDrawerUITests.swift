import XCTest

/// The list as a drawer on a phone: at a compact width (the simulator's phone in portrait as it is) and at regular
/// size classes too narrow for the list beside the session (an unfolded foldable in portrait: the same phone with
/// regular size classes forced, `RAROG_UI_TEST_SIZE_CLASS`). With no session the list fills the window; a session
/// opens with the list hidden and the toggle's badge with the finished, waiting and working counts; the toggle opens
/// the drawer over the session; a tap on the session beside it, a leftward swipe there and a session picked in it
/// close it, and the picked session takes the screen; "Open session" on an Inbox card replaces the Inbox, and the
/// drawer's Inbox button brings it back. The header carries the app's toggle alone, where a system Back
/// would stand: no Back, and the split view's own sidebar button never stands beside it, also after a rotation from
/// the column (landscape) to the drawer (portrait). Screenshots go to `RAROG_SCREENSHOT_DIR` when it is set.
final class ListDrawerUITests: XCTestCase {
  private let showList = "Pokaż listę sesji"
  private let hideList = "Ukryj listę sesji"
  /// The split view's own sidebar button in both simulator languages.
  private static let systemToggleLabels = ["Ukryj pasek boczny", "Pokaż pasek boczny", "Hide Sidebar", "Show Sidebar"]

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testDrawerOpensFromToggleAndClosesFromSession() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = DemoServer.launch(
      port: port, environment: ["RAROG_UI_TEST_SIZE_CLASS": "regular", "RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    let window = app.windows.firstMatch.frame
    let list = element(app, "session.list")
    XCTAssertEqual(list.frame.width, window.width, accuracy: 1, "no session: the list fills the window")
    shot("drawer-no-session")

    try open(app, "demo-rarog")
    let toggle = element(app, "header.listToggle")
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "list toggle in the header")
    shot("drawer-closed")
    XCTAssertTrue(toggle.isHittable, "list toggle on screen")
    assertOnlyAppToggle(app, "a session opened in portrait")
    XCTAssertEqual(toggle.label, showList, "the session opens with the list hidden")
    XCTAssertFalse(list.exists && list.isHittable, "no list over the session")
    let badge = try XCTUnwrap(toggle.value as? String, "the toggle reads the badge")
    XCTAssertFalse(badge.isEmpty, "the toggle reads the badge's counts: \(badge)")

    // Open, then a tap on the session beside the drawer.
    toggle.tap()
    XCTAssertTrue(list.waitForAppearance(timeout: 5) && waitHittable(list), "the toggle opens the drawer")
    XCTAssertLessThan(list.frame.maxX, window.maxX - 40, "the drawer leaves the session's strip uncovered")
    XCTAssertEqual(toggle.label, hideList)
    XCTAssertEqual(toggle.value as? String ?? "", "", "no badge while the list shows")
    shot("drawer-open")
    tapBeside(app, list)
    XCTAssertTrue(waitLabel(toggle, showList), "a tap on the session closes the drawer")
    XCTAssertTrue(waitGone(list), "the list leaves the screen")
    shot("drawer-tapped-beside")

    // Open, then a leftward swipe on the session.
    toggle.tap()
    XCTAssertTrue(waitLabel(toggle, hideList), "the toggle opens the drawer again")
    XCTAssertTrue(waitHittable(list), "the list in the drawer opened again")
    let strip = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: (list.frame.maxX + window.maxX) / 2, dy: window.midY))
    strip.press(forDuration: 0.05, thenDragTo: strip.withOffset(CGVector(dx: -120, dy: 0)))
    XCTAssertTrue(waitLabel(toggle, showList), "a leftward swipe on the session closes the drawer")
    XCTAssertTrue(waitGone(list), "the list leaves the screen")

    // Open, then pick another session in it.
    toggle.tap()
    XCTAssertTrue(waitLabel(toggle, hideList), "the toggle opens the drawer a third time")
    XCTAssertTrue(waitHittable(list), "the list in the drawer opened a third time")
    let other = app.descendants(matching: .any)
      .matching(NSPredicate(
        format: "identifier BEGINSWITH 'session.' AND identifier != 'session.list' AND identifier != 'session.demo-rarog'"))
      .firstMatch
    XCTAssertTrue(other.waitForAppearance(timeout: 5), "another session's row in the drawer")
    other.tap()
    XCTAssertTrue(waitLabel(toggle, showList), "picking a session closes the drawer")
    XCTAssertTrue(waitGone(list), "the list leaves the screen")
    shot("drawer-picked")
    app.terminate()
  }

  /// A phone at its own compact width: the session opens under a closed drawer with the list toggle where Back stood,
  /// the toggle opens the drawer over the session, and a session picked in it takes the screen.
  @MainActor
  func testCompactWidthDrawerOpensFromToggleAndOpensAnotherSession() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    let window = app.windows.firstMatch.frame
    guard window.width < 600 else { throw XCTSkip("a phone wide enough for the list's column: \(window)") }
    let list = element(app, "session.list")
    XCTAssertEqual(list.frame.width, window.width, accuracy: 1, "no session: the list fills the window")

    try open(app, "demo-rarog")
    let toggle = element(app, "header.listToggle")
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "list toggle in the header")
    XCTAssertTrue(toggle.isHittable, "list toggle on screen")
    shot("compact-drawer-closed")
    XCTAssertEqual(toggle.label, showList, "the session opens with the list hidden")
    XCTAssertFalse(app.buttons["BackButton"].exists, "no system Back")
    assertOnlyAppToggle(app, "a session at a compact width")
    XCTAssertFalse(list.exists && list.isHittable, "no list over the session")

    toggle.tap()
    XCTAssertTrue(waitHittable(list), "the toggle opens the drawer")
    XCTAssertEqual(toggle.label, hideList)
    XCTAssertLessThan(list.frame.maxX, window.maxX - 40, "the drawer leaves the session's strip uncovered")
    XCTAssertTrue(app.textViews["composer.field"].exists, "the session stays under the drawer")
    shot("compact-drawer-open")

    // The row stands below the first screen of the list, and a row off screen is not in the tree until scrolled to.
    let other = DemoServer.reveal(app, "demo-willow")
    XCTAssertTrue(waitHittable(other), "another session's row in the drawer")
    other.tap()
    XCTAssertTrue(waitLabel(toggle, showList), "picking a session closes the drawer")
    XCTAssertTrue(waitGone(list), "the list leaves the screen")
    let tab = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier == 'tab.demo-willow' AND selected == true")).firstMatch
    XCTAssertTrue(tab.waitForAppearance(timeout: 10), "the picked session takes the screen")
    shot("compact-drawer-picked")
    app.terminate()
  }

  /// The closed drawer waits off screen with its list built, but out of the accessibility tree: VoiceOver cannot reach
  /// its rows and a query of the session screen does not walk the whole list. The toggle brings the list back into
  /// the tree and a tap beside the drawer takes it out again.
  @MainActor
  func testClosedDrawerKeepsTheListOutOfTheAccessibilityTree() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    let window = app.windows.firstMatch.frame
    guard window.width < 600 else { throw XCTSkip("a phone wide enough for the list's column: \(window)") }
    let list = element(app, "session.list")
    let title = element(app, "list.title")

    try open(app, "demo-rarog")
    let toggle = element(app, "header.listToggle")
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "list toggle in the header")
    XCTAssertEqual(toggle.label, showList, "the session opens with the drawer closed")
    XCTAssertFalse(list.exists, "the closed drawer's list is not in the tree")
    XCTAssertFalse(title.exists, "nor the list's title")

    toggle.tap()
    XCTAssertTrue(waitHittable(list), "the toggle opens the drawer with its list in the tree")
    XCTAssertTrue(title.exists, "and the list's title")

    tapBeside(app, list)
    XCTAssertTrue(waitLabel(toggle, showList), "a tap on the session closes the drawer")
    XCTAssertTrue(waitGone(list), "the list leaves the screen")
    XCTAssertFalse(list.exists, "the closed drawer's list leaves the tree again")
    app.terminate()
  }

  /// A phone at its own compact width: "Open session" on an Inbox card replaces the Inbox with the session, whose
  /// header has the list toggle and no Back, and the Inbox button in the drawer brings the Inbox back.
  @MainActor
  func testOpenSessionFromTheInboxReplacesItAndTheDrawersInboxBringsItBack() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    let window = app.windows.firstMatch.frame
    guard window.width < 600 else { throw XCTSkip("a phone wide enough for the list's column: \(window)") }
    let list = element(app, "session.list")

    let inboxButton = element(app, "list.inbox")
    XCTAssertTrue(inboxButton.waitForAppearance(timeout: 10), "the Inbox button on the list")
    inboxButton.tap()
    let inbox = element(app, "inbox.screen")
    XCTAssertTrue(inbox.waitForAppearance(timeout: 10), "the Inbox")
    let open = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'inbox.open.'")).firstMatch
    XCTAssertTrue(open.waitForAppearance(timeout: 10), "a card's Open session on the Inbox")
    let session = String(open.identifier.dropFirst("inbox.open.".count))
    XCTAssertFalse(session.isEmpty, "the card names its session: \(open.identifier)")
    shot("inbox-phone")
    open.tap()

    // The toggle stands on the session screen also while the session has a consent card open.
    let toggle = element(app, "header.listToggle")
    XCTAssertTrue(waitHittable(toggle, timeout: 10), "the session's header with the list toggle")
    XCTAssertTrue(waitGone(inbox), "the session replaces the Inbox")
    XCTAssertFalse(app.buttons["BackButton"].exists, "no system Back to the Inbox")
    assertOnlyAppToggle(app, "a session opened from the Inbox")
    XCTAssertEqual(toggle.label, showList, "the session opens under the closed drawer")
    let tab = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier == %@ AND selected == true", "tab.\(session)")).firstMatch
    XCTAssertTrue(tab.waitForAppearance(timeout: 10), "the card's own session takes the screen: \(session)")
    shot("inbox-phone-session")

    toggle.tap()
    XCTAssertTrue(waitHittable(list), "the toggle opens the drawer")
    let drawerInbox = element(app, "list.inbox")
    XCTAssertTrue(waitHittable(drawerInbox), "the Inbox button in the drawer")
    drawerInbox.tap()
    XCTAssertTrue(inbox.waitForAppearance(timeout: 10), "the drawer's Inbox button brings the Inbox back")
    XCTAssertTrue(waitLabel(toggle, showList), "the Inbox picked in the drawer closes it")
    XCTAssertTrue(waitGone(list), "the list leaves the screen")
    shot("inbox-phone-back")
    app.terminate()
  }

  /// The column in landscape, then a turn to portrait, where the list becomes the drawer: the split view's own sidebar
  /// button does not come back beside the app's toggle.
  @MainActor
  func testRotationToTheDrawerLeavesOnlyTheAppsToggle() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .landscapeLeft
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    let app = DemoServer.launch(
      port: port, environment: ["RAROG_UI_TEST_SIZE_CLASS": "regular", "RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    try open(app, "demo-rarog")
    let toggle = element(app, "header.listToggle")
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "list toggle in the header")
    shot("toggle-landscape")
    XCUIDevice.shared.orientation = .portrait
    settle(2)
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "list toggle in the header after the turn")
    XCTAssertTrue(waitLabel(toggle, showList), "portrait: the list is a closed drawer")
    shot("toggle-portrait-after-turn")
    assertOnlyAppToggle(app, "landscape to portrait")
    app.terminate()
  }

  /// A relaunch in portrait straight onto the session the app left open: the drawer's empty column carries no system
  /// sidebar button either.
  @MainActor
  func testRelaunchOnASessionLeavesOnlyTheAppsToggle() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let environment = ["RAROG_UI_TEST_SIZE_CLASS": "regular", "RAROG_UI_TEST_NO_HW_KEYBOARD": "1"]
    let first = DemoServer.launch(port: port, environment: environment)
    DemoServer.pair(first)
    XCTAssertTrue(DemoServer.listShown(first), "session list")
    try open(first, "demo-rarog")
    first.terminate()

    let app = DemoServer.launch(port: port, reset: false, environment: environment)
    let toggle = element(app, "header.listToggle")
    if !toggle.waitForAppearance(timeout: 10) { try open(app, "demo-rarog") }
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "list toggle in the header after the relaunch")
    settle(2)
    shot("toggle-relaunch")
    assertOnlyAppToggle(app, "a relaunch onto the session")
    app.terminate()
  }

  /// No system sidebar button, and nothing to tap left of the app's toggle in the header's band.
  @MainActor
  private func assertOnlyAppToggle(_ app: XCUIApplication, _ when: String) {
    for label in Self.systemToggleLabels {
      XCTAssertFalse(app.buttons[label].exists, "\(when): the system's sidebar button \"\(label)\"")
    }
    let toggle = element(app, "header.listToggle").frame
    let window = app.windows.firstMatch.frame
    // One snapshot of the tree: querying the buttons one by one races the header's own updates.
    guard let root = try? app.snapshot() else { return XCTFail("\(when): no snapshot of the app") }
    let left = buttons(in: root).filter { button in
      let frame = button.frame
      // A 1 pt button is a hardware key's hidden target (`dismissOnEscape`), nothing a finger can tap.
      return frame.width > 2 && frame.height > 2 && frame.maxX <= toggle.minX + 1 && frame.minX >= window.minX - 1
        && frame.maxY > toggle.minY && frame.minY < toggle.maxY
    }
    XCTAssertTrue(left.isEmpty, "\(when): left of the toggle \(left.map { "\($0.label) \($0.frame)" })")
  }

  private func buttons(in snapshot: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
    let own = snapshot.elementType == .button ? [snapshot] : []
    return own + snapshot.children.flatMap { buttons(in: $0) }
  }

  /// The terminal window (Cmd+F) presented as a sheet over the open drawer, then closed with its "×": the drawer's
  /// key responder has the keys again, so Esc closes it without a tap. The UIKit rig cannot present a sheet (its
  /// window has no scene), so the app runs here.
  @MainActor
  func testTerminalWindowOverTheOpenDrawerLeavesItTheKeys() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = DemoServer.launch(
      port: port, environment: ["RAROG_UI_TEST_FAKE_TERMINAL": "1", "RAROG_UI_TEST_PROBE": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    guard app.windows.firstMatch.frame.width < 600 else { throw XCTSkip("a phone wide enough for the list's column") }
    try open(app, "demo-rarog")
    let toggle = element(app, "header.listToggle")
    let list = element(app, "session.list")
    let popup = element(app, "terminal.popup")
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "list toggle in the header")
    toggle.tap()
    XCTAssertTrue(waitHittable(list), "the toggle opens the drawer")
    // A first Cmd shortcut of the app process can be lost: an idle arrow goes before it, and it is sent again.
    for _ in 0..<3 where !popup.exists {
      app.typeKey(XCUIKeyboardKey.rightArrow, modifierFlags: [])
      app.typeKey("f", modifierFlags: .command)
      _ = popup.waitForAppearance(timeout: 4)
    }
    XCTAssertTrue(popup.exists, "Cmd+F opens the terminal window over the drawer")
    settle(1)
    element(app, "terminal.popup.close").tap()
    XCTAssertTrue(popup.waitForDisappearance(timeout: 5), "the window closes")
    settle(1)
    XCTAssertEqual(toggle.label, hideList, "the drawer stays open")
    // The simulator does not deliver a hardware Esc to the app: the probe runs the Esc command the responder chain
    // offers, as the keyboard would.
    let escape = probe(app, "escape")
    XCTAssertTrue(
      escape.hasPrefix("esc=InspectorDrawerKeyResponder") && escape.contains("sent=true"),
      "the drawer's responder has Esc: \(escape)")
    XCTAssertTrue(waitLabel(toggle, showList), "Esc closes the drawer without a tap")
    XCTAssertTrue(waitGone(list), "the list leaves the screen")
    app.terminate()
  }

  @MainActor
  private func open(_ app: XCUIApplication, _ id: String) throws {
    DemoServer.hideKeyboard(app)
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/\(id)")))
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "session screen")
    settle(2)
    let tip = app.buttons["Continue"]
    if tip.exists { tip.tap() }
    DemoServer.hideKeyboard(app)
    settle(1)
  }

  /// A tap on the session's strip beside the open drawer, at the window's middle height.
  @MainActor
  private func tapBeside(_ app: XCUIApplication, _ list: XCUIElement) {
    let window = app.windows.firstMatch.frame
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: (list.frame.maxX + window.maxX) / 2, dy: window.midY)).tap()
  }

  @MainActor
  private func waitHittable(_ view: XCUIElement, timeout: TimeInterval = 5) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
      if view.exists, view.isHittable { return true }
      settle(0.25)
    } while Date() < deadline
    return false
  }

  /// Waits for the list out of reach, then for the closing slide to end: the dim over the session fades out with it
  /// and takes a tap meant for the toggle until it is gone.
  @MainActor
  private func waitGone(_ view: XCUIElement, timeout: TimeInterval = 5) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
      if !view.exists || !view.isHittable {
        settle(1)
        return true
      }
      settle(0.25)
    } while Date() < deadline
    return false
  }

  private func waitLabel(_ element: XCUIElement, _ label: String) -> Bool {
    let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
    return XCTWaiter.wait(for: [state], timeout: 5) == .completed
  }

  private func probe(_ app: XCUIApplication, _ action: String) -> String {
    let button = element(app, "probe.\(action)")
    guard button.waitForAppearance(timeout: 3) else { return "probe: no button \(action)" }
    button.tap()
    return (element(app, "probe.state").value as? String) ?? "probe: no state"
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func settle(_ seconds: TimeInterval) {
    Thread.sleep(forTimeInterval: seconds)
  }

  private func shot(_ name: String) {
    guard let dir = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else { return }
    try? XCUIScreen.main.screenshot().pngRepresentation.write(
      to: URL(fileURLWithPath: dir).appending(path: "\(name).png"))
  }
}
