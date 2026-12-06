import XCTest

/// The list as a drawer on a phone at regular size classes too narrow for the list beside the session (an unfolded
/// foldable in portrait): the simulator's phone in portrait with regular size classes forced
/// (`RAROG_UI_TEST_SIZE_CLASS`). With no session the list fills the window; a session opens with the list hidden and
/// the toggle's badge with the finished, waiting and working counts; the toggle opens the drawer over the session; a
/// tap on the session beside it, a leftward swipe there and a session picked in it close it. The header carries the
/// app's toggle alone: the split view's own sidebar button never stands beside it, also after a rotation from the
/// column (landscape) to the drawer (portrait). Screenshots go to `RAROG_SCREENSHOT_DIR` when it is set.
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
