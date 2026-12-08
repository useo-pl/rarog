import XCTest

/// The right panel on an unfolded foldable phone: a drawer over the session from the trailing edge, in landscape and in
/// portrait. The simulator's phone with regular size classes forced (`RAROG_UI_TEST_SIZE_CLASS`) stands in for the
/// unfolded phone; its window is narrower than an unfolded phone's in both orientations, so its list is a drawer in
/// both (the list's column beside the panel's drawer: `MainSplitViewTests`). The panel button and a swipe from the
/// right edge open it; a tap on the session and a rightward swipe close it; the list's drawer and another session take
/// it down; a diff opened from it presents and returns to it; with the keyboard up its first section header and its
/// last row stay in reach. Screenshots go to `RAROG_SCREENSHOT_DIR` when it is set.
final class InspectorDrawerUITests: XCTestCase {
  private let environment = ["RAROG_UI_TEST_SIZE_CLASS": "regular", "RAROG_UI_TEST_NO_HW_KEYBOARD": "1"]

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  /// Landscape: the drawer opens and closes, and the list stays as it was.
  @MainActor
  func testLandscapeDrawerOpensAndCloses() throws {
    try phoneOnly()
    XCUIDevice.shared.orientation = .landscapeLeft
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    let app = try launchOnSession()
    let toggle = element(app, "header.listToggle")
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "list toggle in the header")
    let list = toggle.label
    try checkOpensAndCloses(app, prefix: "landscape", edgeSwipe: false)
    XCTAssertEqual(toggle.label, list, "the list stays as it was")
    app.terminate()
  }

  /// Portrait: the list is a drawer; opening it takes the panel's drawer down, and so does another session.
  @MainActor
  func testPortraitDrawerOpensClosesAndGivesWay() throws {
    try phoneOnly()
    XCUIDevice.shared.orientation = .portrait
    let app = try launchOnSession()
    try checkOpensAndCloses(app, prefix: "portrait", edgeSwipe: true)

    let panel = element(app, "inspector.panel")
    tap(app, "header.inspector")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "the panel opens again")
    // Cmd+B, as from a keyboard: the list's drawer opens and the panel's goes.
    app.typeKey("b", modifierFlags: .command)
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "the list's drawer takes the panel down")
    let list = element(app, "session.list")
    XCTAssertTrue(list.waitForAppearance(timeout: 5), "the list's drawer is open")

    // From the list's drawer, another session: the drawer closes and the panel stays closed.
    app.typeKey("b", modifierFlags: .command)
    tap(app, "header.inspector")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "the panel opens over the session")
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/demo-willow")))
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "another session closes the panel's drawer")
    app.terminate()
  }

  /// A file of the panel's tree opens the diff window over the drawer; closing the diff returns to the drawer.
  @MainActor
  func testDiffFromTheDrawerReturnsToIt() async throws {
    try phoneOnly()
    XCUIDevice.shared.orientation = .portrait
    let control = DemoControl(port: try DemoServer.requirePort())
    try await control.reset()
    let id = try await control.create("idle", label: "Tidy the parser")
    addTeardownBlock { try? await control.reset() }
    let app = try launchOnSession(id)
    let panel = element(app, "inspector.panel")
    tap(app, "header.inspector")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "the panel opens")
    let file = element(app, "inspector.git.file.src/notes.ts")
    try await control.emitGitStatus(sessionId: id) { file.exists }
    file.press(forDuration: 1.2)
    let item = app.buttons["Diff"]
    XCTAssertTrue(item.waitForAppearance(timeout: 5), "the row's menu offers the diff")
    item.tap()
    let diff = element(app, "diff.sheet")
    XCTAssertTrue(diff.waitForAppearance(timeout: 10), "the diff window stands")
    shot("drawer-diff")
    element(app, "diff.close").tap()
    XCTAssertTrue(diff.waitForDisappearance(timeout: 10), "the diff window closes")
    XCTAssertTrue(panel.waitForAppearance(timeout: 5) && waitHittable(panel), "back to the open drawer")
    app.terminate()
  }

  /// Portrait: the drawer takes the keyboard from the message field (the on-screen keyboard goes down, so typing
  /// cannot reach the covered field). With the keyboard up for the panel's files search, the panel's first section
  /// header shows and its last row scrolls into reach above the keyboard. Closing the drawer gives the message field
  /// its focus back without the keyboard: the keyboard asked for with the field's button lasts one focus.
  @MainActor
  func testKeyboardUpKeepsTheDrawerInReach() throws {
    try phoneOnly()
    XCUIDevice.shared.orientation = .portrait
    let app = try launchOnSession()
    let field = app.textViews["composer.field"]
    field.tap()
    // A phone without a hardware keyboard gives the field a caret only; the field's button brings the keyboard.
    let keyboardButton = element(app, "composer.floating.keyboard")
    XCTAssertTrue(waitHittable(keyboardButton), "the field's keyboard button")
    keyboardButton.tap()
    guard app.keyboards.firstMatch.waitForAppearance(timeout: 5) else {
      throw XCTSkip("no on-screen keyboard on this simulator")
    }
    let panel = element(app, "inspector.panel")
    tap(app, "header.inspector")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "the panel opens")
    XCTAssertTrue(app.keyboards.firstMatch.waitForDisappearance(timeout: 5), "the drawer takes the field's keyboard")
    let search = app.textFields["inspector.files.search"]
    for _ in 0..<6 where !search.isHittable {
      let start = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
      start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -250)))
      settle(0.5)
    }
    XCTAssertTrue(search.isHittable, "the panel's files search")
    search.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "the keyboard up for the panel's field")
    for _ in 0..<6 {
      let start = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
      start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 250)))
    }
    settle(1)
    shot("drawer-keyboard")
    // The first text of the panel is its first section's header (IN THE BACKGROUND).
    let header = panel.staticTexts.firstMatch
    XCTAssertTrue(header.waitForAppearance(timeout: 5), "the first section header")
    XCTAssertGreaterThanOrEqual(header.frame.minY, panel.frame.minY - 1, "the first section header inside the panel")
    XCTAssertLessThan(header.frame.maxY, keyboard(app).minY, "the first section header above the keyboard")
    let keyboard = keyboard(app)
    let rows = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'inspector.git.file.'"))
    XCTAssertTrue(rows.firstMatch.waitForAppearance(timeout: 15), "the tree's files")
    let last = rows.element(boundBy: rows.count - 1)
    for _ in 0..<6 where !(last.isHittable && last.frame.maxY <= keyboard.minY + 1) {
      let start = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
      start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -250)))
      settle(0.5)
    }
    shot("drawer-keyboard-scrolled")
    XCTAssertLessThanOrEqual(last.frame.maxY, keyboard.minY + 1, "the last row scrolls above the keyboard")

    tapSession(app, beside: panel)
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "a tap on the session closes the drawer")
    let refocused = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in field.value(forKey: "hasKeyboardFocus") as? Bool ?? false }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [refocused], timeout: 5), .completed, "the message field has its focus back")
    settle(1.5)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "without the keyboard: the request ended with the focus")
    app.terminate()
  }

  // MARK: - Steps

  /// The button opens the drawer at the trailing edge; a tap on the session closes it; a swipe from the right edge
  /// (`edgeSwipe`) or the button again opens it; a rightward swipe on a file row of the panel and one on the session
  /// close it, while a short swipe from the edge or a short rightward drag on either leaves the drawer as it was. A
  /// drag on a file row never opens the file. The swipes move slowly and the portrait ones hold about halfway before
  /// the lift, so frames taken from outside show the box under the finger. The tap and the swipes on the session
  /// start in the middle of the dimmed strip. In landscape on the iOS 27.2 simulator a tap or a drag at mid-height 20
  /// or 40 pt from the leading edge left the drawer open, while a tap 58 pt from it closed it and the header's toggle
  /// took a tap 45 pt from it; a drag from the right edge did not open the drawer in either landscape orientation, so
  /// landscape reopens with the button. The dim's reach into the insets in a hosted window and the edge recognizer
  /// are checked in `MainSplitViewTests`.
  @MainActor
  private func checkOpensAndCloses(_ app: XCUIApplication, prefix: String, edgeSwipe: Bool) throws {
    let panel = element(app, "inspector.panel")
    let window = app.windows.firstMatch.frame
    tap(app, "header.inspector")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10) && waitHittable(panel), "\(prefix): the button opens the panel")
    settle(1)
    shot("\(prefix)-drawer")
    let frame = panel.frame
    // At the trailing edge, inside the side safe area of a phone in landscape.
    XCTAssertGreaterThan(frame.maxX, window.maxX - 80, "\(prefix): at the trailing edge \(frame)")
    XCTAssertGreaterThanOrEqual(frame.width, 300, "\(prefix): the panel's own width")
    XCTAssertGreaterThan(frame.minX, window.minX + 40, "\(prefix): a strip of the session stays uncovered")

    tapSession(app, beside: panel)
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "\(prefix): a tap on the session closes it")
    settle(1)

    if edgeSwipe {
      let edge = app.coordinate(withNormalizedOffset: .zero)
        .withOffset(CGVector(dx: window.maxX - 1, dy: window.midY))
      edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: -20, dy: 0)))
      settle(1)
      XCTAssertFalse(panel.exists, "\(prefix): a short swipe from the right edge goes back")
      // Held about halfway before the lift: the box stands under the finger meanwhile (frames from `simctl io`).
      shot("\(prefix)-pull-start")
      edge.press(
        forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: -200, dy: 0)), withVelocity: .slow,
        thenHoldForDuration: 2)
      XCTAssertTrue(panel.waitForAppearance(timeout: 10), "\(prefix): a swipe from the right edge opens it")
    } else {
      tap(app, "header.inspector")
      XCTAssertTrue(panel.waitForAppearance(timeout: 10), "\(prefix): the button opens it again")
    }
    settle(1)

    let dim = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: (window.minX + panel.frame.minX) / 2, dy: window.midY))
    dim.press(forDuration: 0.05, thenDragTo: dim.withOffset(CGVector(dx: 30, dy: 0)))
    settle(1)
    XCTAssertTrue(waitHittable(panel), "\(prefix): a short rightward drag on the session goes back")

    // On a file row: the drag is the drawer's and never the row's tap, which would open the file over the drawer.
    let row = try fileRow(app)
    let onRow = row.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
    onRow.press(forDuration: 0.05, thenDragTo: onRow.withOffset(CGVector(dx: 40, dy: 0)))
    settle(1)
    XCTAssertTrue(waitHittable(panel), "\(prefix): a short rightward drag on a file row goes back")
    XCTAssertFalse(element(app, "diff.sheet").waitForAppearance(timeout: 2), "\(prefix): and opens no file")
    XCTAssertTrue(waitHittable(panel), "\(prefix): nothing stands over the drawer")
    shot("\(prefix)-push-start")
    let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
    start.press(
      forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 150, dy: 0)), withVelocity: .slow,
      thenHoldForDuration: edgeSwipe ? 2 : 0)
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "\(prefix): a rightward swipe on a file row closes it")
    XCTAssertFalse(element(app, "diff.sheet").waitForAppearance(timeout: 2), "\(prefix): and opens no file")
    XCTAssertTrue(waitHittable(element(app, "header.inspector")), "\(prefix): the session is back in reach")

    // A rightward swipe on the dimmed session closes it too.
    tap(app, "header.inspector")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10) && waitHittable(panel), "\(prefix): the button opens it again")
    settle(1)
    dim.press(forDuration: 0.05, thenDragTo: dim.withOffset(CGVector(dx: 150, dy: 0)), withVelocity: .slow,
      thenHoldForDuration: 0)
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "\(prefix): a rightward swipe on the session closes it")
    settle(1)
  }

  /// The first file row of the open panel's tree that takes a touch.
  @MainActor
  private func fileRow(_ app: XCUIApplication) throws -> XCUIElement {
    let rows = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'inspector.git.file.'"))
    XCTAssertTrue(rows.firstMatch.waitForAppearance(timeout: 15), "the tree's files")
    return try XCTUnwrap(rows.allElementsBoundByIndex.first { $0.isHittable }, "a file row in reach")
  }

  @MainActor
  private func keyboard(_ app: XCUIApplication) -> CGRect {
    app.keyboards.firstMatch.frame
  }

  @MainActor
  private func launchOnSession(_ id: String = "demo-rarog") throws -> XCUIApplication {
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port, environment: environment)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/\(id)")))
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "session screen")
    settle(2)
    let tip = app.buttons["Continue"]
    if tip.exists { tip.tap() }
    DemoServer.hideKeyboard(app)
    settle(1)
    return app
  }

  /// A tap on the dimmed session left of the open panel, at the window's middle height.
  @MainActor
  private func tapSession(_ app: XCUIApplication, beside panel: XCUIElement) {
    let window = app.windows.firstMatch.frame
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: (window.minX + panel.frame.minX) / 2, dy: window.midY)).tap()
  }

  @MainActor
  private func tap(_ app: XCUIApplication, _ id: String) {
    let button = element(app, id)
    XCTAssertTrue(button.waitForAppearance(timeout: 10), "\(id) on screen")
    button.tap()
  }

  @MainActor
  private func phoneOnly() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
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
