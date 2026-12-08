import XCTest

/// The message field's floating row on a phone without a hardware keyboard (`RAROG_UI_TEST_NO_HW_KEYBOARD`): Paste,
/// Delete, Enter and Keyboard over the card, with the keyboard down and up; the control row has no keyboard button.
/// The rules behind the row (what Delete removes, undo, the paste routing of text, an address and an image, a denied
/// paste, Enter's line break, the circles' size): `ComposerFloatingRowTests`.
/// Screenshots go to `RAROG_SCREENSHOT_DIR` when it is set.
final class ComposerFloatingRowUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("the floating row is the phone's") }
  }

  /// Keyboard shows and hides; Delete removes one character per tap and repeats while held; the control row has no
  /// keyboard button; screenshots with the keyboard down and up.
  @MainActor
  func testKeyboardAndDelete() async throws {
    let app = try await launchOnFreshSession()
    let field = app.textViews["composer.field"]
    field.tap()
    XCTAssertTrue(waitUntil { self.focused(field) }, "focus")
    let keyboard = element(app, "composer.floating.keyboard")
    let delete = element(app, "composer.floating.delete")
    let paste = element(app, "composer.floating.paste")
    for item in [keyboard, delete, paste] {
      XCTAssertTrue(waitHittable(item), "\(item.identifier) stands")
    }
    for item in [keyboard, delete, paste] {
      XCTAssertGreaterThanOrEqual(item.frame.width, 44, "\(item.identifier): a 44 pt target")
      XCTAssertGreaterThanOrEqual(item.frame.height, 44, "\(item.identifier): a 44 pt target")
    }
    XCTAssertFalse(element(app, "composer.hideKeyboard").isHittable, "no keyboard button in the control row")
    let card = element(app, "composer.card")
    XCTAssertLessThanOrEqual(keyboard.frame.maxY, card.frame.minY, "the row over the card")
    XCTAssertEqual(keyboard.frame.maxX, card.frame.maxX, accuracy: 1, "at its trailing corner")

    field.typeText("abcdefghij")
    delete.tap()
    XCTAssertTrue(waitValue(field, "abcdefghi"), "one tap, one character")
    shot(app, "keyboard-down")

    keyboard.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "Keyboard shows it")
    XCTAssertTrue(waitLabel(keyboard, "Schowaj klawiaturę"))
    XCTAssertTrue(waitHittable(delete), "the row above the keyboard")
    XCTAssertLessThanOrEqual(
      delete.frame.maxY, app.keyboards.firstMatch.frame.minY, "the row rides the keyboard")
    shot(app, "keyboard-up")
    delete.press(forDuration: 1.6)
    let left = (field.value as? String ?? "").count
    XCTAssertLessThan(left, 7, "a held Delete repeats: \(left) left")
    settle(0.6)
    XCTAssertEqual((field.value as? String ?? "").count, left, "it stops when the finger lifts")
    keyboard.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForDisappearance(timeout: 5), "and hides it")
    XCTAssertTrue(focused(field), "the field keeps its focus")
    app.terminate()
  }

  /// Paste reads the pasteboard and pastes at the caret, also on a tap 20 pt beside its centre (its 44 pt target);
  /// the field keeps its focus. The text comes from the app's own Copy: the simulator hands the app nothing the test
  /// runner put on the pasteboard and shows no prompt for it.
  @MainActor
  func testPasteBesideTheCircle() async throws {
    let app = try await launchOnFreshSession()
    let field = app.textViews["composer.field"]
    field.tap()
    XCTAssertTrue(waitUntil { self.focused(field) }, "focus")
    let paste = element(app, "composer.floating.paste")
    XCTAssertTrue(waitHittable(paste), "Paste")
    XCTAssertGreaterThanOrEqual(paste.frame.width, 44, "a 44 pt target")
    XCTAssertGreaterThanOrEqual(paste.frame.height, 44, "a 44 pt target")
    field.typeText("beside")
    copyAll(app)
    // The copied text stays selected: typing replaces it.
    field.typeText("see ")
    XCTAssertTrue(waitValue(field, "see "), "the field before the paste: \(field.value as? String ?? "")")
    // Leading side: Delete stands on the trailing one.
    paste.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -20, dy: 0)).tap()
    let pasted = waitValue(field, "see beside")
    shot(app, "paste-beside")
    XCTAssertTrue(pasted, "a tap beside the circle pastes at the caret: \(field.value as? String ?? "")")
    XCTAssertTrue(focused(field), "the field keeps its focus after a paste")
    app.terminate()
  }

  /// With the command suggestions showing only Keyboard stays.
  @MainActor
  func testSuggestionsLeaveOnlyKeyboard() async throws {
    let app = try await launchOnFreshSession()
    let field = app.textViews["composer.field"]
    field.tap()
    XCTAssertTrue(waitUntil { self.focused(field) }, "focus")
    let paste = element(app, "composer.floating.paste")
    XCTAssertTrue(waitHittable(paste), "Paste")
    field.typeText("/c")
    XCTAssertTrue(app.scrollViews["commands.suggestions"].waitForAppearance(timeout: 10), "the suggestions")
    XCTAssertTrue(waitUntil { !paste.exists || !paste.isHittable }, "Paste hides")
    XCTAssertFalse(element(app, "composer.floating.delete").isHittable, "Delete hides")
    XCTAssertTrue(waitHittable(element(app, "composer.floating.keyboard")), "Keyboard stays")
    shot(app, "suggestions")
    app.terminate()
  }

  // MARK: - Steps

  /// A new idle session of its own open on its screen, the keyboard down.
  @MainActor
  private func launchOnFreshSession() async throws -> XCUIApplication {
    let port = try DemoServer.requirePort()
    let id = try await DemoControl(port: port).create("idle", label: "floating row")
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/\(id)")))
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 10), "session screen")
    let editable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: field)
    XCTAssertEqual(XCTWaiter.wait(for: [editable], timeout: 15), .completed, "the field takes text")
    settle(2)
    return app
  }

  /// Selects the field's text and copies it in the app: an idle arrow first (the simulator may eat the first hardware
  /// key), Cmd+A, then Cmd+C twice, since a lost Cmd+C leaves no trace here: in this test the runner's pasteboard
  /// change count did not move after the keys, so the paste that follows is the check that the copy arrived.
  @MainActor
  private func copyAll(_ app: XCUIApplication) {
    app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [])
    app.typeKey("a", modifierFlags: .command)
    app.typeKey("c", modifierFlags: .command)
    settle(1)
    app.typeKey("c", modifierFlags: .command)
    settle(1)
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

  private func waitValue(_ field: XCUIElement, _ value: String) -> Bool {
    waitUntil { (field.value as? String ?? "") == value }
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
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "device"
    let file = URL(filePath: path, directoryHint: .isDirectory).appending(path: "floating-row-\(model)-\(name).png")
    try? app.screenshot().pngRepresentation.write(to: file)
  }
}
