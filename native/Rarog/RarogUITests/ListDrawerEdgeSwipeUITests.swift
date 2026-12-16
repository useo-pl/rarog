import XCTest

/// The list's drawer pulled out by a swipe from the left edge on a phone at regular size classes too narrow for the
/// list beside the session (an unfolded foldable in portrait): the simulator's phone in portrait with regular size
/// classes forced (`RAROG_UI_TEST_SIZE_CLASS`). A swipe from the edge past the threshold opens the drawer, a short one
/// springs back, and a rightward drag that starts away from the edge opens it too, while the transcript keeps its own
/// scroll and text selection. The toggle's value reads the badge's counts. Screenshots go to `RAROG_SCREENSHOT_DIR`
/// when it is set.
final class ListDrawerEdgeSwipeUITests: XCTestCase {
  private let showList = "Pokaż listę sesji"
  private let hideList = "Ukryj listę sesji"

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testEdgeSwipeOpensShortSwipeSpringsBack() throws {
    let app = try launchOnSession()
    let toggle = element(app, "header.listToggle")
    let list = element(app, "session.list")
    let window = app.windows.firstMatch.frame
    XCTAssertEqual(toggle.label, showList, "the session opens with the drawer closed")
    XCTAssertFalse((toggle.value as? String ?? "").isEmpty, "the toggle reads the badge's counts")
    shot("edge-closed")

    // A short swipe from the edge: the drawer follows and springs back.
    swipe(app, from: window.minX + 1, by: 20, window: window)
    settle(1)
    XCTAssertEqual(toggle.label, showList, "a short swipe from the edge springs back")
    XCTAssertFalse(list.exists && list.isHittable, "no list over the session after a short swipe")

    // A swipe from the edge well past the threshold opens it.
    swipe(app, from: window.minX + 1, by: 160, window: window)
    XCTAssertTrue(waitLabel(toggle, hideList), "a swipe from the left edge opens the drawer")
    XCTAssertTrue(waitHittable(list), "the list in the opened drawer")
    shot("edge-opened")
    let strip = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: (list.frame.maxX + window.maxX) / 2, dy: window.midY))
    strip.press(forDuration: 0.05, thenDragTo: strip.withOffset(CGVector(dx: -120, dy: 0)))
    XCTAssertTrue(waitLabel(toggle, showList), "a leftward swipe on the dimmed session closes it")
    settle(1)

    // Opened from the edge again, then a tap on the dimmed session.
    swipe(app, from: window.minX + 1, by: 160, window: window)
    XCTAssertTrue(waitLabel(toggle, hideList), "the edge opens the drawer again")
    XCTAssertTrue(waitHittable(list), "the list in the drawer opened again")
    strip.tap()
    XCTAssertTrue(waitLabel(toggle, showList), "a tap on the session closes it")
    app.terminate()
  }

  @MainActor
  func testDragAwayFromTheEdgeOpensTheDrawerAndLeavesTheTranscriptItsGestures() throws {
    let app = try launchOnSession()
    let toggle = element(app, "header.listToggle")
    let window = app.windows.firstMatch.frame
    let transcript = app.collectionViews["transcript"]
    XCTAssertTrue(transcript.waitForAppearance(timeout: 10), "transcript")

    // A rightward drag that starts on the transcript, away from the edge, opens the drawer as one from the edge does.
    swipe(app, from: window.minX + 120, by: 200, window: window)
    XCTAssertTrue(waitLabel(toggle, hideList), "a drag away from the edge opens the drawer")
    let list = element(app, "session.list")
    XCTAssertTrue(waitHittable(list), "the list in the opened drawer")
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: (list.frame.maxX + window.maxX) / 2, dy: window.midY)).tap()
    XCTAssertTrue(waitLabel(toggle, showList), "a tap on the session closes it")
    settle(1)

    // The transcript still scrolls under a drag near, but not at, the edge.
    // The session opens at the bottom of its transcript; a drag down moves it off the bottom, which the jump bar shows.
    let jump = element(app, "transcript.jump")
    XCTAssertFalse(jump.exists && jump.isHittable, "the transcript starts at its bottom")
    let start = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: window.minX + 60, dy: transcript.frame.midY - 100))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 300)))
    XCTAssertTrue(jump.waitForAppearance(timeout: 5), "the transcript scrolled off its bottom")
    XCTAssertEqual(toggle.label, showList, "the scroll opened nothing")

    // A long press on a message's text selects it: the edit menu stands.
    let text = app.textViews.matching(NSPredicate(format: "identifier BEGINSWITH 'message.m'")).allElementsBoundByIndex
      .first { $0.isHittable }
    let target = try XCTUnwrap(text, "a message on screen")
    target.press(forDuration: 1.2)
    XCTAssertTrue(app.menuItems.firstMatch.waitForAppearance(timeout: 5), "the transcript's text selection works")
    shot("edge-selection")
    XCTAssertEqual(toggle.label, showList, "the selection opened nothing")
    app.terminate()
  }

  // MARK: - Steps

  @MainActor
  private func launchOnSession() throws -> XCUIApplication {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = DemoServer.launch(
      port: port, environment: ["RAROG_UI_TEST_SIZE_CLASS": "regular", "RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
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

  /// A rightward drag at the window's middle height from `x`, `by` points long.
  @MainActor
  private func swipe(_ app: XCUIApplication, from x: CGFloat, by distance: CGFloat, window: CGRect) {
    let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: window.midY))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)))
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
