import XCTest

/// The message field's floating row on a phone without a hardware keyboard (`RAROG_UI_TEST_NO_HW_KEYBOARD`): Paste,
/// Delete and Keyboard over the card, with the keyboard down and up; the control row has no keyboard button. Paste is
/// the system paste control, which the simulator lets paste without asking while no paste announcement shows. The
/// rules behind the row (what Delete removes, undo, the paste routing, a denied paste): `ComposerFloatingRowTests`.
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
      XCTAssertGreaterThanOrEqual(item.frame.width, 44, "\(item.identifier): a 44 pt target")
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

  /// Paste inserts text and an address at the caret and puts an image in the attachment strip; with the command
  /// suggestions showing only Keyboard stays.
  @MainActor
  func testPasteAndSuggestions() async throws {
    let app = try await launchOnFreshSession()
    let field = app.textViews["composer.field"]
    field.tap()
    XCTAssertTrue(waitUntil { self.focused(field) }, "focus")
    let paste = element(app, "composer.floating.paste")
    XCTAssertTrue(waitHittable(paste), "Paste")
    field.typeText("see ")

    UIPasteboard.general.string = "pasted text"
    settle(2)
    paste.tap()
    XCTAssertTrue(waitValue(field, "see pasted text"), "text at the caret: \(field.value as? String ?? "")")
    waitPasteAnnouncementGone()

    UIPasteboard.general.url = URL(string: "https://example.com/path")
    settle(2)
    paste.tap()
    let address = waitValue(field, "see pasted texthttps://example.com/path")
    if !address { shot(app, "paste-missed") }
    XCTAssertTrue(address, "an address at the caret: \(field.value as? String ?? "")")
    XCTAssertTrue(focused(field), "the field keeps its focus after a paste")
    waitPasteAnnouncementGone()

    UIPasteboard.general.image = Self.image()
    settle(2)
    paste.tap()
    XCTAssertTrue(element(app, "composer.attachments").waitForAppearance(timeout: 10), "the image in the strip")
    XCTAssertEqual(field.value as? String, "see pasted texthttps://example.com/path", "the text stays")
    shot(app, "pasted-image")

    // The row's Delete held, not `typeText` of delete keys: with the keyboard down the simulator drops part of a long
    // run of them.
    element(app, "composer.floating.delete").press(forDuration: 6)
    XCTAssertTrue(waitValue(field, ""), "a held Delete empties the field: \(field.value as? String ?? "")")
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

  private static func image() -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
      UIColor.systemTeal.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    }
  }

  /// The system's paste announcement (the banner naming the app that pasted) stands for about 3 s after a paste,
  /// coming up to 1.5 s after it. A tap on the paste control while it shows is not authorized: the system asks for
  /// permission, the simulator cannot show that prompt, and the paste never arrives. Waits for the banner to come (it
  /// may not) and to go. XCTest has no public element type for it: SpringBoard's tree names it `BannerNotification`.
  private func waitPasteAnnouncementGone() {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let showing = { springboard.debugDescription.contains("BannerNotification") }
    _ = waitUntil(timeout: 3) { showing() }
    XCTAssertTrue(waitUntil(timeout: 10) { !showing() }, "the paste announcement goes")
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
