import XCTest

/// A horizontal swipe anywhere on a Claude session on an iPad at a regular width, where the list and the right panel
/// stand as columns: leftward opens the panel, beside the list where both fit and in the list's place where the panel
/// fits only without it (the list hides, stored as the toggle stores it); rightward closes the open panel, and the
/// list the swap hid stays hidden after it. Where the panel does not fit even without the list, leftward does nothing.
/// A fast swipe from the leading edge shows the hidden list once, as a column beside the session.
///
/// Which case a test checks depends on the window's room for the panel (920 pt of detail column, the list 320 pt), so
/// each test skips on a device and orientation without its room: an 11-inch iPad runs the swap in landscape and the
/// case without room in portrait, a 13-inch iPad the swap in portrait and both columns in landscape. The drags start
/// on the transcript, away from the window's edges, and move slowly (300 pt/s), as a finger does. Every test leaves
/// the list shown and the panel closed: both are device preferences that outlive the test reset.
final class PanelSwipePadUITests: XCTestCase {
  private let showList = "Pokaż listę sesji"
  private let hideList = "Ukryj listę sesji"
  /// A demo session without an open dialog: its message field stands.
  private let session = "demo-rarog"
  private let slow = XCUIGestureVelocity(300)

  /// The window's room for the panel, as the app reckons it from the window's width.
  private enum Room {
    case withList
    case withoutList
    case none
  }

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  /// Where the panel fits only without the list (an 11-inch iPad in landscape): a leftward swipe hides the list and
  /// opens the panel; a rightward one closes the panel, and the list stays hidden, also after a relaunch.
  @MainActor
  func testSwapInLandscape() throws {
    let app = try launch(.landscapeLeft, room: .withoutList)
    try swapThenClose(app, shot: "swap-landscape")
  }

  /// The same swap where a 13-inch iPad in portrait leaves the panel room only without the list.
  @MainActor
  func testSwapInPortrait() throws {
    let app = try launch(.portrait, room: .withoutList)
    try swapThenClose(app, shot: "swap-portrait")
  }

  /// Where both columns fit (a 13-inch iPad in landscape): a leftward swipe opens the panel beside the shown list, and
  /// a rightward one closes it.
  @MainActor
  func testBothColumnsInLandscape() throws {
    let app = try launch(.landscapeLeft, room: .withList)
    let panel = element(app, "inspector.panel")
    drag(app, from: try onTranscript(app), by: CGVector(dx: -200, dy: 0))
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "the swipe opens the panel")
    XCTAssertEqual(toggle(app).label, hideList, "the list stays shown")
    let list = element(app, "session.list")
    XCTAssertLessThanOrEqual(list.frame.maxX, try onTranscript(app).minX, "the list beside the session")
    shot("both-columns")
    drag(app, from: try onTranscript(app), by: CGVector(dx: 200, dy: 0))
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "a rightward swipe closes the panel")
    XCTAssertEqual(toggle(app).label, hideList, "the list stays shown")
    app.terminate()
  }

  /// Where the panel does not fit even without the list (an 11-inch iPad in portrait): a leftward swipe opens nothing
  /// and leaves the list shown, also after a relaunch, so nothing stored it as hidden.
  @MainActor
  func testNoRoomInPortraitKeepsTheList() throws {
    let app = try launch(.portrait, room: .none)
    drag(app, from: try onTranscript(app), by: CGVector(dx: -200, dy: 0))
    settle(1.5)
    XCTAssertFalse(element(app, "inspector.panel").exists, "no panel")
    XCTAssertEqual(toggle(app).label, hideList, "the list stays shown")
    app.terminate()
    let again = try relaunch()
    XCTAssertEqual(toggle(again).label, hideList, "after a relaunch too: the hide was not stored")
    again.terminate()
  }

  /// A fast swipe from the leading edge over the session with the list hidden gives one action: the list stands
  /// beside the session as a column. With the split view's own edge gesture on, a fast one was the system's and laid
  /// the list over the session. The start stands a few points in from the window's edge, where iPadOS resizes a
  /// window smaller than the screen.
  @MainActor
  func testFastSwipeFromTheLeadingEdgeShowsTheListOnce() throws {
    let app = try launch(.landscapeLeft, room: nil)
    setList(app, shown: false)
    let window = app.windows.firstMatch.frame
    let origin = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: window.minX + 6, dy: window.midY))
    origin.press(
      forDuration: 0, thenDragTo: origin.withOffset(CGVector(dx: 300, dy: 0)), withVelocity: .fast,
      thenHoldForDuration: 0)
    XCTAssertTrue(waitLabel(toggle(app), hideList), "the swipe shows the list")
    settle(1.5)
    let list = element(app, "session.list")
    XCTAssertTrue(list.exists, "the list column")
    XCTAssertLessThanOrEqual(list.frame.maxX, try onTranscript(app).minX + 1, "the list beside the session, not over it")
    shot("edge-fast")
    app.terminate()
  }

  // MARK: - Steps

  /// The swap and the close after it, then the relaunch that finds the list still hidden.
  @MainActor
  private func swapThenClose(_ app: XCUIApplication, shot name: String) throws {
    let panel = element(app, "inspector.panel")
    drag(app, from: try onTranscript(app), by: CGVector(dx: -200, dy: 0))
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "the swipe opens the panel")
    XCTAssertTrue(waitLabel(toggle(app), showList), "and hides the list")
    shot(name)
    drag(app, from: try onTranscript(app), by: CGVector(dx: 200, dy: 0))
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "a rightward swipe closes the panel")
    settle(1)
    XCTAssertEqual(toggle(app).label, showList, "the list stays hidden after the panel")
    app.terminate()
    let again = try relaunch()
    XCTAssertEqual(toggle(again).label, showList, "also after a relaunch")
    again.terminate()
  }

  /// The session in `orientation`, the list shown and the panel closed; skips unless the window's room is `room`
  /// (`nil` = any). Puts the list back and closes the panel at the end.
  @MainActor
  private func launch(_ orientation: UIDeviceOrientation, room: Room?) throws -> XCUIApplication {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("an iPad layout") }
    XCUIDevice.shared.orientation = orientation
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    try openSession(app)
    setList(app, shown: true)
    if let room, self.room(app) != room {
      throw XCTSkip("this window has another room for the panel: \(app.windows.firstMatch.frame)")
    }
    addTeardownBlock { @MainActor [weak self] in self?.restore() }
    return app
  }

  /// The app again without the reset, on the same session.
  @MainActor
  private func relaunch() throws -> XCUIApplication {
    let app = DemoServer.launch(
      port: try DemoServer.requirePort(), reset: false, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    XCTAssertTrue(DemoServer.listShown(app), "session list without a new pairing")
    try openSession(app)
    return app
  }

  /// Leaves the list shown and the panel closed for the next test: a relaunch on the session puts both back.
  @MainActor
  private func restore() {
    guard let app = try? relaunch() else { return }
    let panel = element(app, "inspector.panel")
    if panel.exists { element(app, "header.inspector").tap() }
    setList(app, shown: true)
    app.terminate()
  }

  @MainActor
  private func openSession(_ app: XCUIApplication) throws {
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/\(session)")))
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "the session's message field")
    XCTAssertTrue(toggle(app).waitForAppearance(timeout: 10), "the session's header with the list toggle")
    settle(1)
    let tip = app.buttons["Continue"]
    if tip.exists { tip.tap() }
    DemoServer.hideKeyboard(app)
    settle(1)
  }

  /// The room as the app reckons it: 920 pt of detail column beside a 320 pt list, or without the list.
  @MainActor
  private func room(_ app: XCUIApplication) -> Room {
    let width = app.windows.firstMatch.frame.width
    if width - 320 >= 920 { return .withList }
    return width >= 920 ? .withoutList : .none
  }

  /// The transcript's middle part, above the message field: where the drags start.
  @MainActor
  private func onTranscript(_ app: XCUIApplication) throws -> CGRect {
    let transcript = app.collectionViews["transcript"]
    XCTAssertTrue(transcript.waitForAppearance(timeout: 10), "the transcript")
    DemoServer.waitUntilStill(transcript)
    let frame = transcript.frame
    let field = app.textViews["composer.field"]
    return CGRect(x: frame.minX, y: frame.minY + 60, width: frame.width, height: field.frame.minY - frame.minY - 120)
  }

  /// A slow drag from the middle of `area` by `vector`, lifted at once.
  @MainActor
  private func drag(_ app: XCUIApplication, from area: CGRect, by vector: CGVector) {
    let origin = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: area.midX, dy: area.midY))
    origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(vector), withVelocity: slow, thenHoldForDuration: 0)
  }

  /// Shows or hides the list's column with the header's toggle.
  @MainActor
  private func setList(_ app: XCUIApplication, shown: Bool) {
    let toggle = toggle(app)
    guard toggle.waitForAppearance(timeout: 10) else { return XCTFail("the list toggle") }
    if (toggle.label == hideList) != shown { toggle.tap() }
    XCTAssertTrue(waitLabel(toggle, shown ? hideList : showList), "the list \(shown ? "shown" : "hidden")")
    settle(1)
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
      to: URL(fileURLWithPath: dir).appending(path: "pad-swipe-\(name).png"))
  }
}
