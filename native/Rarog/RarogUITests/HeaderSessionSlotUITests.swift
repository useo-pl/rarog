import XCTest

/// The session header's buttons where the window has a vertical bar: on a folded foldable (the `iPhone Duo`
/// simulator, folded by default) the system strip stands on the trailing edge, and the session's buttons stand in it,
/// to the right of the session's navigation bar, each reachable and acting. Elsewhere the tests are skipped: the group
/// stands in the navigation bar as before, which `HeaderChromeUITests` and `PhoneTerminalUITests` cover.
/// `testHeaderShot` and `testComposerShot` write `session-header-<device>.png` and `session-composer-<device>.png` to
/// `RAROG_SCREENSHOT_DIR` on any device, for comparing the header and the message field with an earlier build; they
/// are skipped without the variable.
final class HeaderSessionSlotUITests: XCTestCase {
  /// A terminal route with a session outside the list: the terminal screen without a tab bar, so its "⋯" and "×"
  /// both stand in the header (as in `PhoneTerminalUITests`).
  private static let terminalUrl = "rarog://terminal/0123456789abcdef?session=demo-not-listed"

  override func setUp() {
    continueAfterFailure = false
  }

  /// "Pop-Up Terminal" and the right panel toggle stand in the strip; a tap opens the terminal window and the panel.
  @MainActor
  func testSessionButtonsInVerticalBar() throws {
    try requireVerticalBar()
    // The terminal window of Pop-Up Terminal stands only with a terminal; the demo has none of its own.
    let app = try launch(environment: ["RAROG_UI_TEST_FAKE_TERMINAL": "1"])
    try requireStrip(app)
    try openWillow(app)
    let popup = element(app, "header.terminalPopup")
    let inspector = element(app, "header.inspector")
    for button in [popup, inspector] {
      XCTAssertTrue(waitOnTop(button, timeout: 5), "\(button.identifier) reachable")
      assertInStrip(app, button)
    }
    keep(app, "folded-session")

    popup.tap()
    let window = element(app, "terminal.popup")
    XCTAssertTrue(window.waitForAppearance(timeout: 10), "a tap in the strip opens the terminal window")
    keep(app, "folded-terminal-window")
    // The window is a sheet over the session with its own "×" in the strip.
    element(app, "terminal.popup.close").tap()
    XCTAssertTrue(window.waitForDisappearance(timeout: 5), "the window's \"×\" closes the terminal window")

    inspector.tap()
    let panel = element(app, "inspector.panel")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "a tap in the strip opens the right panel")
    keep(app, "folded-panel")
    DemoServer.dismissSheet(app, panel)
    XCTAssertTrue(panel.waitForDisappearance(timeout: 5), "the panel's sheet closes")
  }

  /// With the session's buttons in the strip and the keyboard down, the message field runs under the strip to the
  /// screen's edge, and the transcript's texts end before the strip. With the keyboard up the field stands at the
  /// strip buttons' height, so it ends before the strip; the strip's keyboard button brings it up. `demo-rarog` is
  /// running, so the field stands (no decision dock or state card in its place).
  @MainActor
  func testComposerRunsUnderStrip() throws {
    try requireVerticalBar()
    // The simulator reports a hardware keyboard while the folded Duo still shows the on-screen one, and with a
    // hardware keyboard the session screen hands the keys back to the field after every render, so the keyboard could
    // not go down: the test runs as a phone without one.
    let app = try launch(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    try requireStrip(app)
    DemoServer.openRow(app, "demo-rarog", project: "rarog")
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 15), "the message field")
    let popup = element(app, "header.terminalPopup")
    XCTAssertTrue(waitOnTop(popup, timeout: 5), "the strip's Pop-Up Terminal")
    let strip = popup.frame

    // A fresh simulator explains swipe typing over the keyboard once.
    sleep(2)
    for label in ["Continue", "Kontynuuj"] where app.buttons[label].exists { app.buttons[label].tap() }
    // The folded Duo's keyboard has no hide key: the composer's own button hides it, when it stands.
    let hide = element(app, "composer.hideKeyboard")
    if app.keyboards.firstMatch.exists, hide.exists, hide.isHittable { hide.tap() }
    if !waitUntil(timeout: 5, { !app.keyboards.firstMatch.exists }) { keep(app, "folded-composer-keyboard-stays") }
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard goes down")
    XCTAssertTrue(
      waitUntil(timeout: 5) { field.frame.maxX > strip.minX },
      "the field runs under the strip: \(field.frame), \(strip)")
    sleep(1)
    keep(app, "folded-composer")
    // The rows' cells span the list, which reaches under the strip with the screen; their content keeps the safe
    // area, so the texts, buttons and images on screen are what ends before the strip.
    let content = try contentFrames(app.collectionViews["transcript"], above: field.frame.minY)
    XCTAssertFalse(content.isEmpty, "the transcript shows content")
    for frame in content {
      XCTAssertLessThanOrEqual(frame.maxX, strip.minX, "transcript content ends before the strip: \(frame)")
    }

    // A tap gives the field a caret only; the strip's keyboard button brings the keyboard.
    field.tap()
    let keyboard = element(app, "header.keyboard")
    XCTAssertTrue(waitOnTop(keyboard, timeout: 5), "the strip's keyboard button")
    keyboard.tap()
    XCTAssertTrue(
      waitUntil(timeout: 5) { app.keyboards.firstMatch.exists && field.frame.maxX <= strip.minX },
      "with the keyboard up the field ends before the strip: \(field.frame), \(strip)")
    sleep(1)
    keep(app, "folded-composer-keyboard")
  }

  /// The message field's keyboard button in the strip: with the keyboard down Pop-Up Terminal, the panel toggle and
  /// the keyboard button stand as separate items; with the keyboard up only the keyboard button stands, and it brings
  /// the keyboard down again with the field's focus kept. The strip both ways goes to `RAROG_SCREENSHOT_DIR` as
  /// `folded-strip-keyboard-down.png` and `folded-strip-keyboard-up.png`.
  @MainActor
  func testStripKeyboardItem() throws {
    try requireVerticalBar()
    let app = try launch(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    try requireStrip(app)
    DemoServer.openRow(app, "demo-rarog", project: "rarog")
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 15), "the message field")
    let popup = element(app, "header.terminalPopup")
    let inspector = element(app, "header.inspector")
    let keyboard = element(app, "header.keyboard")
    for button in [popup, inspector, keyboard] {
      XCTAssertTrue(waitOnTop(button, timeout: 5), "keyboard down: \(button.identifier) in the strip")
      assertInStrip(app, button)
    }
    XCTAssertGreaterThan(keyboard.frame.minY, inspector.frame.maxY, "the keyboard button last")
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard down")
    sleep(1)
    keep(app, "folded-strip-keyboard-down")

    keyboard.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "the strip's button shows the keyboard")
    // A fresh simulator explains swipe typing over the keyboard once.
    sleep(2)
    for label in ["Continue", "Kontynuuj"] where app.buttons[label].exists { app.buttons[label].tap() }
    XCTAssertTrue(
      waitUntil(timeout: 5) { !popup.exists && !inspector.exists }, "keyboard up: Pop-Up Terminal and the panel go")
    XCTAssertTrue(waitOnTop(keyboard, timeout: 5), "keyboard up: the keyboard button stays")
    XCTAssertTrue(field.value(forKey: "hasKeyboardFocus") as? Bool ?? false, "the field has the focus")
    sleep(1)
    keep(app, "folded-strip-keyboard-up")

    keyboard.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForDisappearance(timeout: 5), "again: the keyboard goes down")
    XCTAssertTrue(field.value(forKey: "hasKeyboardFocus") as? Bool ?? false, "the field keeps the focus")
    XCTAssertTrue(waitOnTop(popup, timeout: 5) && waitOnTop(inspector, timeout: 5), "keyboard down: the items back")
  }

  /// The terminal screen's "⋯" stands in the strip and opens its menu; the corner "×" arms with its text in the
  /// navigation bar and arms the close (the second press would end the shell, so the test stops at the first).
  @MainActor
  func testTerminalButtonsInVerticalBar() throws {
    try requireVerticalBar()
    let app = try launch()
    try requireStrip(app)
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: Self.terminalUrl)))
    let menu = element(app, "terminal.menu")
    XCTAssertTrue(waitOnTop(menu, timeout: 10), "the terminal's \"⋯\" reachable")
    assertInStrip(app, menu)
    keep(app, "folded-terminal")

    menu.tap()
    let copy = app.buttons["Kopiuj"].firstMatch
    XCTAssertTrue(copy.waitForAppearance(timeout: 5), "the \"⋯\" in the strip opens its menu")
    keep(app, "folded-terminal-menu")
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).tap()
    XCTAssertTrue(copy.waitForDisappearance(timeout: 5), "the menu closes")

    let close = element(app, "terminal.close")
    XCTAssertTrue(waitOnTop(close, timeout: 5), "the terminal's \"×\" reachable")
    close.tap()
    XCTAssertTrue(
      waitUntil(timeout: 5) { close.label.hasPrefix("Zamknij terminal — ") },
      "the first press arms the close: \(close.label)")
    keep(app, "folded-terminal-armed")
  }

  /// The header of a session for a pixel comparison between builds.
  @MainActor
  func testHeaderShot() throws {
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else {
      throw XCTSkip("no RAROG_SCREENSHOT_DIR: the screenshot is for a comparison by hand")
    }
    let app = try launch()
    try openWillow(app)
    sleep(2)
    let idiom = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "device"
    let file = URL(filePath: path, directoryHint: .isDirectory)
      .appending(path: "session-header-\(idiom)-\(model).png")
    try app.screenshot().pngRepresentation.write(to: file)
    print("header frames: title \(element(app, "header.title").frame)")
  }

  /// The message field of a running session with the keyboard down, for a pixel comparison between builds.
  @MainActor
  func testComposerShot() throws {
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else {
      throw XCTSkip("no RAROG_SCREENSHOT_DIR: the screenshot is for a comparison by hand")
    }
    // Without a hardware keyboard the field takes no focus on entry, as in `testComposerRunsUnderStrip`.
    let app = try launch(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.openRow(app, "demo-rarog", project: "rarog")
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 15), "the message field")
    sleep(2)
    for label in ["Continue", "Kontynuuj"] where app.buttons[label].exists { app.buttons[label].tap() }
    let hide = element(app, "composer.hideKeyboard")
    if hide.exists, hide.isHittable { hide.tap() }
    DemoServer.hideKeyboard(app)
    XCTAssertTrue(waitUntil(timeout: 5) { !app.keyboards.firstMatch.exists }, "the keyboard goes down")
    sleep(1)
    let idiom = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "device"
    let file = URL(filePath: path, directoryHint: .isDirectory)
      .appending(path: "session-composer-\(idiom)-\(model).png")
    try app.screenshot().pngRepresentation.write(to: file)
    print("composer frames: field \(field.frame)")
  }

  // MARK: - Helpers

  /// The folded iPhone Duo is the one simulator with a vertical bar; XCUITest cannot fold or unfold it.
  @MainActor
  private func requireVerticalBar() throws {
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
    guard model == "iPhone19,4" else {
      throw XCTSkip("no vertical bar on \(model.isEmpty ? "this device" : model): the folded iPhone Duo has one")
    }
  }

  /// Unfolded in portrait the Duo has no vertical bar (its status bar is horizontal, on top).
  @MainActor
  private func requireStrip(_ app: XCUIApplication) throws {
    guard app.frame.width < 600 || app.frame.width > app.frame.height else {
      throw XCTSkip("the iPhone Duo stands unfolded in portrait: no vertical bar")
    }
  }

  @MainActor
  private func launch(environment: [String: String] = [:]) throws -> XCUIApplication {
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port, environment: environment)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "the session list")
    DemoServer.hideKeyboard(app)
    return app
  }

  /// The session `demo-willow` with its tab bar and git line (the demo session waits for a permission, so the
  /// composer may stand behind its card).
  @MainActor
  private func openWillow(_ app: XCUIApplication) throws {
    DemoServer.reveal(app, "demo-willow").tap()
    let bar = element(app, "tabs.bar")
    let git = element(app, "header.git")
    XCTAssertTrue(
      bar.waitForAppearance(timeout: 10) && git.waitForAppearance(timeout: 10),
      "the session screen: tab bar and git line")
    DemoServer.hideKeyboard(app)
  }

  /// The button stands in the strip: right of the header's title and below the navigation bar's row, where the
  /// horizontal bar's items stand beside the title. XCUITest reports the navigation bar and the screen's rows across
  /// the whole window, strip included, so no frame tells where the strip starts.
  @MainActor
  private func assertInStrip(
    _ app: XCUIApplication, _ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line
  ) {
    let title = element(app, "header.title").frame
    let frame = button.frame
    XCTAssertGreaterThan(frame.minX, title.maxX, "\(button.identifier) right of the title: \(frame), title \(title)",
                         file: file, line: line)
    XCTAssertGreaterThan(frame.minY, title.maxY, "\(button.identifier) below the bar's row: \(frame), title \(title)",
                         file: file, line: line)
  }

  /// The frames of the texts, text views, buttons and images inside the element, on screen above `bottom`, from one
  /// snapshot.
  @MainActor
  private func contentFrames(_ element: XCUIElement, above bottom: CGFloat) throws -> [CGRect] {
    let kinds: Set<XCUIElement.ElementType> = [.staticText, .textView, .button, .image, .link]
    var frames: [CGRect] = []
    var stack: [XCUIElementSnapshot] = [try element.snapshot()]
    while let node = stack.popLast() {
      let frame = node.frame
      if kinds.contains(node.elementType), frame.width > 0, frame.minY >= 0, frame.maxY <= bottom {
        frames.append(frame)
      }
      stack.append(contentsOf: node.children)
    }
    return frames
  }

  /// The screenshot in the test result (also on success) and, with `RAROG_SCREENSHOT_DIR`, as a file.
  @MainActor
  private func keep(_ app: XCUIApplication, _ name: String) {
    let screenshot = app.screenshot()
    let shot = XCTAttachment(screenshot: screenshot)
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
    if let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] {
      let file = URL(filePath: path, directoryHint: .isDirectory).appending(path: "\(name).png")
      try? screenshot.pngRepresentation.write(to: file)
    }
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  @MainActor
  private func waitOnTop(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
    waitUntil(timeout: timeout) { element.exists && element.isHittable }
  }

  @MainActor
  private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
      guard Date() < deadline else { return false }
      RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }
    return true
  }
}
