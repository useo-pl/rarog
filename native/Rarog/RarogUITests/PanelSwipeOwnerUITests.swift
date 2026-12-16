import XCTest

/// Where the window's swipe on a phone gives way: a drag that starts on a view that owns horizontal motion stays with
/// that view and opens no side panel. The owners a phone's demo screens reach: the terminal's key bar, which also
/// scrolls sideways where its keys run past it, and its arrow pad, selected text in the message field, an Inbox row in the direction of
/// its swipe action. The terminal without a selection owns nothing: a rightward swipe on it opens the
/// list, slow and fast.
///
/// The drags start away from the window's edges, where the list always comes out, and move at a finger's pace
/// (300 pt/s) unless a test says fast. The app runs without a hardware keyboard and, for the terminal, with the fake
/// terminal screen of a debug build (`RAROG_UI_TEST_FAKE_TERMINAL=1`): the demo has no terminal of its own.
final class PanelSwipeOwnerUITests: XCTestCase {
  private let showList = "Pokaż listę sesji"
  private let hideList = "Ukryj listę sesji"
  /// A terminal route for a session outside the list; the fake terminal shows its screen without a connection.
  private let terminalURL = "rarog://terminal/0123456789abcdef?session=demo-not-listed"
  private let slow = XCUIGestureVelocity(300)

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  // MARK: - The terminal's key bar and arrow pad

  /// A swipe on the terminal's key bar stays the bar's, measured by the bar's real overflow. Where the keys run past
  /// the bar (most phones in portrait) they scroll both ways under the swipe and the rightward one opens no list.
  /// Where they fit (a wide phone, such as the iPhone 17 Pro Max) nothing scrolls, so the bar's own claim on
  /// horizontal motion alone keeps a rightward swipe: the keys stay put and no list opens.
  @MainActor
  func testKeyBarScrollsUnderASwipe() throws {
    let app = try launchOnTerminal()
    let bar = element(app, "terminal.keyBar")
    let esc = element(app, "terminal.key.esc")
    let tab = element(app, "terminal.key.tab")
    let history = element(app, "terminal.key.history")
    XCTAssertTrue(bar.waitForAppearance(timeout: 10) && esc.exists && tab.exists && history.exists, "the key bar")
    let before = esc.frame
    let overflow = history.frame.maxX - bar.frame.maxX
    print("key bar \(bar.frame.width) pt wide, last key ends \(overflow) pt past it")
    guard overflow > 1 else {
      drag(app, from: CGPoint(x: tab.frame.midX, y: tab.frame.midY), by: CGVector(dx: 150, dy: 0))
      settle(1.5)
      XCTAssertEqual(toggle(app).label, showList, "a rightward swipe on keys that fit opens no list")
      XCTAssertEqual(esc.frame.minX, before.minX, accuracy: 1, "keys that fit do not move under the swipe")
      app.terminate()
      return
    }
    drag(app, from: CGPoint(x: tab.frame.midX, y: tab.frame.midY), by: CGVector(dx: -150, dy: 0))
    settle(1.5)
    let scrolled = esc.frame
    XCTAssertLessThan(scrolled.minX, before.minX - overflow / 2, "keys that run past the bar scroll under the swipe")
    drag(app, from: CGPoint(x: tab.frame.midX, y: tab.frame.midY), by: CGVector(dx: 150, dy: 0))
    settle(1.5)
    XCTAssertEqual(toggle(app).label, showList, "a rightward swipe on the keys opens no list")
    XCTAssertGreaterThan(esc.frame.minX, scrolled.minX + overflow / 2, "the keys scroll back under the rightward swipe")
    app.terminate()
  }

  /// A rightward drag on the arrow pad stays the pad's and opens no list. The arrows it sends do not show: the fake
  /// terminal has no connection.
  @MainActor
  func testArrowPadKeepsItsDrag() throws {
    let app = try launchOnTerminal()
    let pad = element(app, "terminal.key.pad")
    XCTAssertTrue(pad.waitForAppearance(timeout: 10), "the arrow pad")
    drag(app, from: CGPoint(x: pad.frame.midX, y: pad.frame.midY), by: CGVector(dx: 150, dy: 0))
    settle(1.5)
    XCTAssertEqual(toggle(app).label, showList, "the drag on the arrow pad opens no list")
    app.terminate()
  }

  // MARK: - Selected text

  /// A swipe that starts on selected text in the message field opens nothing and keeps the selection; a hold on the
  /// selected word, then a drag, still moves the word.
  @MainActor
  func testSelectedDraftTextKeepsTheSwipe() throws {
    let app = try launchOnSession("demo-rarog")
    let field = app.textViews["composer.field"]
    field.tap()
    settle(1)
    field.typeText("abracadabra bravo charlie")
    settle(1)
    DemoServer.hideKeyboard(app)
    settle(1)
    // The middle of the draft's long first word, away from the selection's handles at its ends and from the caret
    // after the draft's last word.
    let word = CGPoint(x: field.frame.minX + 50, y: field.frame.minY + 14)
    point(app, word).doubleTap()
    settle(1)
    drag(app, from: word, by: CGVector(dx: 180, dy: 0))
    settle(1.5)
    XCTAssertEqual(toggle(app).label, showList, "a swipe over selected text opens no list")
    // Typing replaces the selection: the first word was still selected after the swipe.
    field.typeText("Xylophone")
    XCTAssertEqual(field.value as? String, "Xylophone bravo charlie", "the swipe leaves the selection as it was")
    shot("selection-typed")

    point(app, word).doubleTap()
    settle(1)
    let draft = field.value as? String
    point(app, word).press(forDuration: 0.8, thenDragTo: point(app, word).withOffset(CGVector(dx: 150, dy: 0)),
      withVelocity: slow, thenHoldForDuration: 0.3)
    settle(1.5)
    XCTAssertEqual(toggle(app).label, showList, "the dragged word opens no list")
    XCTAssertNotEqual(field.value as? String, draft, "a hold on the selected word, then a drag, moves the word")
    app.terminate()
  }

  // MARK: - An Inbox row

  /// An Inbox row has its Remove action on a leftward swipe: the leftward swipe shows it and opens nothing, while a
  /// rightward swipe on the same row opens the list as anywhere on the Inbox.
  @MainActor
  func testInboxRowKeepsOnlyItsLeftwardSwipe() throws {
    let app = try launchOnList()
    let inbox = element(app, "list.inbox")
    XCTAssertTrue(inbox.waitForAppearance(timeout: 10), "the Inbox button on the list")
    inbox.tap()
    let card = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'inbox.card.'")).firstMatch
    XCTAssertTrue(card.waitForAppearance(timeout: 10), "an Inbox card")
    XCTAssertTrue(waitLabel(toggle(app), showList), "the Inbox under the closed drawer")
    settle(1)
    let row = card.frame
    drag(app, from: CGPoint(x: row.midX + 60, y: row.midY), by: CGVector(dx: -150, dy: 0))
    XCTAssertTrue(app.buttons["Usuń"].waitForAppearance(timeout: 5), "the leftward swipe shows the row's Remove")
    XCTAssertEqual(toggle(app).label, showList, "and opens no list")
    XCTAssertFalse(element(app, "inspector.panel").exists, "nor a panel")
    // A tap beside the action closes it, and the row stands as before.
    point(app, CGPoint(x: row.minX + 40, y: row.midY)).tap()
    XCTAssertTrue(app.buttons["Usuń"].waitForDisappearance(timeout: 5), "the row closes its action")
    settle(1)
    drag(app, from: CGPoint(x: row.midX - 60, y: row.midY), by: CGVector(dx: 180, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), hideList), "a rightward swipe on the row opens the list")
    app.terminate()
  }

  // MARK: - The terminal

  /// Without a selection the terminal gives a rightward swipe to the list, at a finger's pace and fast.
  @MainActor
  func testTerminalWithoutSelectionGivesARightSwipeToTheList() throws {
    let app = try launchOnTerminal()
    let surface = try terminalSurface(app)
    let start = CGPoint(x: surface.frame.midX - 80, y: surface.frame.midY)
    drag(app, from: start, by: CGVector(dx: 180, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), hideList), "a slow swipe over the terminal opens the list")
    let window = app.windows.firstMatch.frame
    point(app, CGPoint(x: window.maxX - 30, y: window.midY)).tap()
    XCTAssertTrue(waitLabel(toggle(app), showList), "a tap on the dimmed terminal closes the list")
    settle(1)
    let origin = point(app, start)
    origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 180, dy: 0)))
    XCTAssertTrue(waitLabel(toggle(app), hideList), "a fast swipe over the terminal opens the list")
    app.terminate()
  }

  // MARK: - Steps

  @MainActor
  private func phoneOnly() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
  }

  /// The list alone in portrait, no screen open; the fake terminal screen for terminal routes.
  @MainActor
  private func launchOnList() throws -> XCUIApplication {
    try phoneOnly()
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = DemoServer.launch(
      port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1", "RAROG_UI_TEST_FAKE_TERMINAL": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    return app
  }

  /// A Claude session in portrait with the list's drawer closed.
  @MainActor
  private func launchOnSession(_ session: String) throws -> XCUIApplication {
    let app = try launchOnList()
    try open(app, "rarog://session/\(session)")
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "the session's message field")
    XCTAssertTrue(waitLabel(toggle(app), showList), "the session under the closed drawer")
    return app
  }

  /// A terminal in portrait with the list's drawer closed.
  @MainActor
  private func launchOnTerminal() throws -> XCUIApplication {
    let app = try launchOnList()
    try open(app, terminalURL)
    XCTAssertTrue(element(app, "terminal.close").waitForAppearance(timeout: 10), "the terminal screen")
    XCTAssertTrue(waitLabel(toggle(app), showList), "the terminal under the closed drawer")
    return app
  }

  @MainActor
  private func open(_ app: XCUIApplication, _ link: String) throws {
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
    XCTAssertTrue(toggle(app).waitForAppearance(timeout: 10), "the screen's header with the list toggle")
    settle(2)
    let tip = app.buttons["Continue"]
    if tip.exists { tip.tap() }
    DemoServer.hideKeyboard(app)
    settle(1)
  }

  @MainActor
  private func terminalSurface(_ app: XCUIApplication) throws -> XCUIElement {
    let surface = element(app, "terminal.surface.view")
    XCTAssertTrue(surface.waitForAppearance(timeout: 10), "the terminal's surface")
    settle(1)
    return surface
  }

  @MainActor
  private func point(_ app: XCUIApplication, _ point: CGPoint) -> XCUICoordinate {
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y))
  }

  /// A slow drag from `start` (window points) by `vector`, lifted at once.
  @MainActor
  private func drag(_ app: XCUIApplication, from start: CGPoint, by vector: CGVector) {
    let origin = point(app, start)
    origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(vector), withVelocity: slow, thenHoldForDuration: 0)
  }

  @MainActor
  private func toggle(_ app: XCUIApplication) -> XCUIElement {
    element(app, "header.listToggle")
  }

  private func waitLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 10) -> Bool {
    let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
    return XCTWaiter.wait(for: [state], timeout: timeout) == .completed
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
      to: URL(fileURLWithPath: dir).appending(path: "owner-\(name).png"))
  }
}
