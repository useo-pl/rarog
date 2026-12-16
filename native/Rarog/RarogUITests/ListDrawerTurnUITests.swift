import XCTest

/// A phone turned with a session open. In portrait the list is a drawer over the collapsed split view, which keeps the
/// session on top of an empty list column: after turns an edge drag from the left edge and a fast flick over the
/// transcript leave the session on screen with its draft and focus (the drag may open the drawer over it). On a phone
/// wide enough for the list's column in landscape (a large phone), the turn to landscape shows the list beside the
/// session, as an entry to that width does. Screenshots go to `RAROG_SCREENSHOT_DIR` when it is set.
final class ListDrawerTurnUITests: XCTestCase {
  private let showList = "Pokaż listę sesji"
  private let hideList = "Ukryj listę sesji"

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testSwipesAfterTurnsLeaveTheSessionOnScreen() throws {
    let app = try launchOnSession()
    let field = app.textViews["composer.field"]
    field.tap()
    settle(1)
    field.typeText("a draft")
    for turn in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
      XCUIDevice.shared.orientation = turn
      settle(2.5)
    }
    try assertSessionStands(app, "after the turns")
    shot("turns-portrait")

    // A fast flick over the transcript, away from the edge.
    swipe(app, from: 0.45, to: 0.95, fast: true)
    try assertSessionStands(app, "a fast flick after the turns")
    shot("turns-fast-flick")

    // From the screen's left edge, as a finger starts it, well past the middle: the drawer opens over the session.
    swipe(app, from: 0.005, to: 0.7, fast: false)
    try assertSessionStands(app, "an edge drag after the turns")
    shot("turns-edge-drag")
    app.terminate()
  }

  @MainActor
  func testTurnToLandscapeShowsTheList() throws {
    let app = try launchOnSession()
    let toggle = element(app, "header.listToggle")
    XCTAssertEqual(toggle.label, showList, "portrait: the list is a closed drawer")

    XCUIDevice.shared.orientation = .landscapeLeft
    settle(2.5)
    // An ordinary phone in landscape (874 pt) keeps both size classes compact and so the drawer; the column's
    // landscape is the large phone's regular width.
    guard app.windows.firstMatch.frame.width >= 900 else {
      throw XCTSkip("this phone stays compact in landscape: \(app.windows.firstMatch.frame)")
    }
    shot("turn-landscape")
    XCTAssertTrue(waitLabel(toggle, hideList), "landscape: the list stands beside the session")
    let list = element(app, "session.list")
    XCTAssertTrue(list.exists && list.isHittable, "the list's column on screen")
    XCTAssertTrue(app.textViews["composer.field"].exists, "the session beside it")
    app.terminate()
  }

  // MARK: - Steps

  @MainActor
  private func launchOnSession() throws -> XCUIApplication {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/demo-rarog")))
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "session screen")
    settle(2)
    let tip = app.buttons["Continue"]
    if tip.exists { tip.tap() }
    DemoServer.hideKeyboard(app)
    settle(1)
    XCTAssertTrue(element(app, "header.listToggle").waitForAppearance(timeout: 10), "list toggle in the header")
    return app
  }

  /// The session stays on screen with its draft and its field's focus, after a drawer the gesture opened over it
  /// closes. A pop that the split view undoes at once (it keeps the screen on top) leaves all of this as it was, so
  /// only a screen really taken off shows here; whether the pop gestures are off at all is `MainSplitViewTests`.
  @MainActor
  private func assertSessionStands(_ app: XCUIApplication, _ when: String) throws {
    settle(1.5)
    let toggle = element(app, "header.listToggle")
    if toggle.exists, toggle.label == hideList {
      // The open drawer covers the toggle; a tap on the dimmed session's strip beside it closes it.
      let list = element(app, "session.list")
      let window = app.windows.firstMatch.frame
      app.coordinate(withNormalizedOffset: .zero)
        .withOffset(CGVector(dx: (list.frame.maxX + window.maxX) / 2, dy: window.midY)).tap()
      XCTAssertTrue(waitLabel(toggle, showList), "\(when): the drawer closes from the session beside it")
      settle(1)
    }
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.exists && field.isHittable, "\(when): the session's message field on screen")
    XCTAssertTrue(toggle.exists && toggle.isHittable, "\(when): the session's header with the list toggle")
    XCTAssertEqual(toggle.label, showList, "\(when): the list closed")
    XCTAssertTrue((field.value as? String ?? "").contains("a draft"), "\(when): the draft stays")
    XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, true, "\(when): the field keeps the focus")
  }

  /// A rightward drag at the window's middle height between two fractions of its width.
  @MainActor
  private func swipe(_ app: XCUIApplication, from: CGFloat, to: CGFloat, fast: Bool) {
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.45))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.45))
    if fast {
      start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    } else {
      start.press(forDuration: 0.05, thenDragTo: end)
    }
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
