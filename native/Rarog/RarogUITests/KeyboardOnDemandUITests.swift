import XCTest

/// The message field's keyboard on demand on a phone without a hardware keyboard (`RAROG_UI_TEST_NO_HW_KEYBOARD`):
/// a tap gives the field a caret and no keyboard; the field's keyboard button shows the keyboard and hides it again
/// with the focus and the caret kept; Send, the background, another session and a `/` draft follow the field's rules
/// (`SessionViewController+KeyboardOnDemand`). The drawers at regular size classes: `InspectorDrawerUITests`,
/// `testKeyboardUpKeepsTheDrawerInReach`, and `testListDrawerLowersTheKeyboard` here; the strip of a folded phone:
/// `HeaderSessionSlotUITests`. Screenshots go to `RAROG_SCREENSHOT_DIR` when it is set.
final class KeyboardOnDemandUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("keyboard on demand is the phone's") }
  }

  /// Tap, the button both ways, Send with the keyboard down and up, the background with the keyboard up and down.
  @MainActor
  func testTapGivesCaretButtonSwapsAndSendAndBackgroundKeepTheState() async throws {
    let app = try await launchOnFreshSession()
    let field = app.textViews["composer.field"]
    let button = element(app, "composer.floating.keyboard")

    field.tap()
    XCTAssertTrue(waitUntil { self.focused(field) }, "a tap gives the field focus")
    settle(1.5)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "a tap: a caret and no keyboard")
    shot(app, "tap-no-keyboard")
    field.typeText("abc")

    XCTAssertTrue(waitHittable(button), "the field's keyboard button")
    XCTAssertEqual(button.label, "Pokaż klawiaturę")
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "the button shows the keyboard")
    XCTAssertTrue(waitLabel(button, "Schowaj klawiaturę"), "the button now hides it")
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForDisappearance(timeout: 5), "again: the keyboard goes down")
    XCTAssertTrue(focused(field), "the field keeps its focus")
    field.typeText("d")
    XCTAssertEqual(field.value as? String, "abcd", "the caret stayed at the end")

    // Send with the keyboard down: it stays down, the field keeps its focus.
    element(app, "composer.send").tap()
    XCTAssertTrue(waitUntil { (field.value as? String ?? "") == "" }, "sent")
    settle(1)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "Send with the keyboard down: still down")
    XCTAssertTrue(focused(field), "Send keeps the focus")

    // Send with the keyboard up: it stays up.
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5))
    field.typeText("e")
    element(app, "composer.send").tap()
    XCTAssertTrue(waitUntil { (field.value as? String ?? "") == "" }, "sent")
    settle(1)
    XCTAssertTrue(app.keyboards.firstMatch.exists, "Send with the keyboard up: still up")
    XCTAssertTrue(focused(field), "Send keeps the focus")

    // The background with the keyboard up: the system brings it back.
    XCUIDevice.shared.press(.home)
    settle(1)
    app.activate()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "back from the background: the keyboard up")
    XCTAssertTrue(focused(field), "back from the background: focus kept")

    // The background with the keyboard down: it stays down.
    XCTAssertTrue(waitHittable(button))
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForDisappearance(timeout: 5))
    XCUIDevice.shared.press(.home)
    settle(1)
    app.activate()
    settle(2)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "back from the background: the keyboard still down")
    XCTAssertTrue(focused(field), "back from the background: focus kept")
    app.terminate()
  }

  /// Another session from the keyboard up: the new screen's field has neither focus nor keyboard; a tap there gives a
  /// caret only.
  @MainActor
  func testAnotherSessionStartsWithoutTheKeyboard() async throws {
    let app = try await launchOnFreshSession()
    let field = app.textViews["composer.field"]
    field.tap()
    let button = element(app, "composer.floating.keyboard")
    XCTAssertTrue(waitHittable(button))
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "the keyboard up")

    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/demo-rarog")))
    XCTAssertTrue(waitUntil(timeout: 10) { !app.keyboards.firstMatch.exists }, "another session: no keyboard")
    let other = app.textViews["composer.field"]
    XCTAssertTrue(other.waitForAppearance(timeout: 10), "the other session's field")
    settle(1.5)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the new screen starts without the keyboard")
    XCTAssertFalse(focused(other), "and without focus")
    other.tap()
    settle(1.5)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "a tap there: a caret only")
    app.terminate()
  }

  /// A `/` draft typed with the keyboard down opens the command suggestions; the keyboard button still stands and
  /// brings the keyboard up.
  @MainActor
  func testSlashDraftWithTheKeyboardDownCanStillOpenIt() async throws {
    let app = try await launchOnFreshSession()
    let field = app.textViews["composer.field"]
    field.tap()
    XCTAssertTrue(waitUntil { self.focused(field) })
    field.typeText("/c")
    let list = app.scrollViews["commands.suggestions"]
    XCTAssertTrue(list.waitForAppearance(timeout: 10), "the suggestions after “/c”")
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard still down")
    let button = element(app, "composer.floating.keyboard")
    XCTAssertTrue(waitHittable(button), "the keyboard button stands beside the suggestions")
    shot(app, "slash-keyboard-down")
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "the keyboard up from a `/` draft")
    XCTAssertTrue(list.exists, "the suggestions stay")
    app.terminate()
  }

  /// The list's drawer (a phone at regular size classes in portrait, standing in for an unfolded foldable) opening
  /// over the keyboard: the keyboard goes down and stays down once the drawer closes; the field keeps its focus.
  @MainActor
  func testListDrawerLowersTheKeyboard() throws {
    XCUIDevice.shared.orientation = .portrait
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(
      port: port, environment: ["RAROG_UI_TEST_SIZE_CLASS": "regular", "RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/demo-rarog")))
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 10), "session screen")
    settle(2)
    field.tap()
    let button = element(app, "composer.floating.keyboard")
    XCTAssertTrue(waitHittable(button))
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "the keyboard up")

    let toggle = element(app, "header.listToggle")
    XCTAssertTrue(waitHittable(toggle), "the list toggle")
    toggle.tap()
    XCTAssertTrue(waitLabel(toggle, "Ukryj listę sesji"), "the drawer opens")
    XCTAssertTrue(app.keyboards.firstMatch.waitForDisappearance(timeout: 5), "the drawer lowers the keyboard")
    shot(app, "list-drawer-open")
    // A tap on the dimmed session beside the drawer closes it.
    let list = element(app, "session.list")
    let window = app.windows.firstMatch.frame
    XCTAssertTrue(waitHittable(list), "the list in the drawer")
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: (list.frame.maxX + window.maxX) / 2, dy: window.midY)).tap()
    XCTAssertTrue(waitLabel(toggle, "Pokaż listę sesji"), "the drawer closes")
    settle(1.5)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard stays down after the drawer")
    XCTAssertTrue(focused(field), "the field keeps its focus")
    app.terminate()
  }

  // MARK: - Steps

  /// A new idle session of its own (Send goes through) open on its screen, the keyboard down.
  @MainActor
  private func launchOnFreshSession() async throws -> XCUIApplication {
    let port = try DemoServer.requirePort()
    let id = try await DemoControl(port: port).create("idle", label: "keyboard on demand")
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/\(id)")))
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 10), "session screen")
    let editable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: field)
    XCTAssertEqual(XCTWaiter.wait(for: [editable], timeout: 15), .completed, "the field takes text")
    settle(1)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the screen opens without the keyboard")
    return app
  }

  private func focused(_ field: XCUIElement) -> Bool {
    field.value(forKey: "hasKeyboardFocus") as? Bool ?? false
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
      if Date() > deadline { return false }
      settle(0.2)
    }
    return true
  }

  private func waitHittable(_ view: XCUIElement, timeout: TimeInterval = 5) -> Bool {
    waitUntil(timeout: timeout) { view.exists && view.isHittable }
  }

  private func waitLabel(_ element: XCUIElement, _ label: String) -> Bool {
    let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
    return XCTWaiter.wait(for: [state], timeout: 5) == .completed
  }

  private func settle(_ seconds: TimeInterval) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
  }

  @MainActor
  private func shot(_ app: XCUIApplication, _ name: String) {
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else { return }
    let file = URL(filePath: path, directoryHint: .isDirectory).appending(path: "keyboard-\(name).png")
    try? app.screenshot().pngRepresentation.write(to: file)
  }
}
