import XCTest

/// Screens of the coordinator's flows against the demo scene of project atlas, to compare with the mockups (dark,
/// English): the Inbox with the ready thread's card and its Merge, the ready thread with its ready card, the merged
/// thread, the coordinator's conversation, and the New Session sheet with the Coordinator switch on (willow). Files
/// `coordinator-<device>-<frame>.png` in `RAROG_SCREENSHOT_DIR`; without it the test skips. The phone opens each
/// screen from the list and goes back; the iPad shows it beside the list.
final class CoordinatorScreensUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

  @MainActor
  func testCaptureCoordinatorFlowScreens() throws {
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else {
      throw XCTSkip("no RAROG_SCREENSHOT_DIR: screenshots are taken by hand, outside the gate")
    }
    let directory = URL(filePath: path, directoryHint: .isDirectory)
    let port = try DemoServer.requirePort()
    let device = pad ? "ipad" : "iphone"
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_THEME": "dark"], language: .en)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)

    // The Inbox first, before any session is opened: the ready thread's result card stands the ready card with its
    // Merge over the reply field. The phone goes back to the list from it; the iPad switches the detail from the list.
    let inbox = element(app, "list.inbox")
    XCTAssertTrue(inbox.waitForAppearance(timeout: 10), "the Inbox button")
    inbox.tap()
    XCTAssertTrue(element(app, "inbox.screen").waitForAppearance(timeout: 10), "the Inbox")
    let card = element(app, "inbox.card.demo-atlas-fix-checkout")
    let screen = element(app, "inbox.screen")
    for _ in 0..<6 where !(card.exists && card.isHittable) { screen.swipeUp() }
    XCTAssertTrue(card.waitForAppearance(timeout: 10), "the ready thread's Inbox card")
    XCTAssertTrue(
      card.descendants(matching: .any)["card.merge"].firstMatch.waitForAppearance(timeout: 10),
      "the Merge on the Inbox card")
    sleep(1)
    try shot(app, directory, "coordinator-\(device)-inbox-merge")
    back(app)

    // The threads fold under a new coordinator: the chevron unfolds them before a thread row is tapped.
    let chevron = DemoServer.revealElement(app, element(app, "tree.coordinatorToggle.demo-atlas-coordinator"))
    XCTAssertTrue(chevron.exists, "the coordinator's chevron")
    if chevron.label.hasPrefix("Show") { chevron.tap() }
    open(app, "demo-atlas-fix-checkout")
    XCTAssertTrue(element(app, "card.merge").waitForAppearance(timeout: 10), "the ready card of the thread")
    try shot(app, directory, "coordinator-\(device)-thread-ready")

    back(app)
    open(app, "demo-atlas-login-copy", field: false)
    XCTAssertTrue(element(app, "card.state").waitForAppearance(timeout: 10), "the merged card of the thread")
    XCTAssertTrue(element(app, "state.close").exists, "Remove from list on the merged card")
    try shot(app, directory, "coordinator-\(device)-thread-merged")

    back(app)
    open(app, "demo-atlas-coordinator")
    try shot(app, directory, "coordinator-\(device)-conversation")

    // New Session opens on the project visited last, willow, which has no coordinator: the switch stands. The demo
    // lists only the picker's projects, so a sheet on atlas falls back to browsing and its coordinator line stays out.
    back(app)
    open(app, "demo-willow", field: false)
    back(app)
    openNewSession(app)
    let toggle = app.switches["newSession.coordinator"]
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "the Coordinator switch for willow")
    XCTAssertFalse(element(app, "newSession.coordinatorNote").exists, "off: no sentence")
    // The switch's own control, at its trailing edge: a tap on the middle of a form row lands on its label.
    toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    XCTAssertTrue(element(app, "newSession.coordinatorNote").waitForAppearance(timeout: 5), "on: its sentence")
    let summary = element(app, "newSession.launchSummary")
    XCTAssertTrue(summary.label.hasPrefix("willow · Coordinator · "), summary.label)
    try shot(app, directory, "coordinator-\(device)-new-session-switch")
    closeNewSession(app)
    app.terminate()
  }

  // MARK: - Helpers

  /// Opens a session from the tree and waits for its message field (`field`), keyboard down. A merged thread and a
  /// session on a permission card show no field, so it waits for nothing there.
  @MainActor
  private func open(_ app: XCUIApplication, _ id: String, field: Bool = true) {
    DemoServer.reveal(app, id).tap()
    if field {
      XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "session \(id)")
    }
    sleep(2)
    hideKeyboard(app)
  }

  /// The phone focuses the field of a session it opens, and the keyboard may come up after the screen settles. A
  /// fresh simulator shows the keyboard's slide-to-type tip over the keys once; the simulator's keyboard has no hide
  /// key, so the composer's own button hides it.
  @MainActor
  private func hideKeyboard(_ app: XCUIApplication) {
    let tip = app.buttons["Continue"]
    if tip.waitForAppearance(timeout: 1) { tip.tap() }
    let hide = element(app, "composer.hideKeyboard")
    if hide.exists, hide.isHittable { hide.tap() }
    DemoServer.hideKeyboard(app)
    _ = app.keyboards.firstMatch.waitForDisappearance(timeout: 5)
  }

  /// The phone goes back to the list; the iPad keeps the list beside the session.
  @MainActor
  private func back(_ app: XCUIApplication) {
    guard !pad else { return }
    DemoServer.hideKeyboard(app)
    let button = app.navigationBars.buttons.element(boundBy: 0)
    XCTAssertTrue(button.waitForAppearance(timeout: 5), "Back")
    button.tap()
    DemoServer.expectList(app)
  }

  @MainActor
  private func openNewSession(_ app: XCUIApplication) {
    element(app, "list.newSession").tap()
    XCTAssertTrue(element(app, "newSession.sheet").waitForAppearance(timeout: 10), "New Session")
    sleep(2)
  }

  @MainActor
  private func closeNewSession(_ app: XCUIApplication) {
    element(app, "newSession.cancel").tap()
    XCTAssertTrue(element(app, "newSession.sheet").waitForDisappearance(timeout: 10), "New Session closed")
  }

  @MainActor
  private func shot(_ app: XCUIApplication, _ directory: URL, _ name: String) throws {
    if app.keyboards.firstMatch.exists { hideKeyboard(app); sleep(1) }
    let screenshot = app.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    try screenshot.pngRepresentation.write(to: directory.appending(path: "\(name).png"))
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }
}
