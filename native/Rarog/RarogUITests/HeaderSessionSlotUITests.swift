import XCTest

/// The session header's buttons where the window has a vertical bar: on a folded foldable (the `iPhone Duo`
/// simulator, folded by default) the system strip stands on the trailing edge, and the session's buttons stand in it,
/// to the right of the session's navigation bar, each reachable and acting. The list toggle stays in the top left
/// corner by the title, where a system Back would stand, and the strip has neither Back nor a second toggle. Elsewhere
/// the tests are skipped: the group stands in the navigation bar as before, which `HeaderChromeUITests` and
/// `PhoneTerminalUITests` cover.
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
    // A tap on the dimmed session beside the drawer closes it.
    let screen = app.windows.firstMatch.frame
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: (screen.minX + panel.frame.minX) / 2, dy: screen.midY)).tap()
    XCTAssertTrue(panel.waitForDisappearance(timeout: 5), "a tap beside the panel's drawer closes it")
  }

  /// The list toggle stands by the title, not in the strip, with no system Back anywhere, and opens the list's drawer
  /// over the session.
  @MainActor
  func testListToggleByTheTitleOpensTheDrawer() throws {
    try requireVerticalBar()
    let app = try launch(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    try requireStrip(app)
    DemoServer.openRow(app, "demo-rarog", project: "rarog")
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 15), "the session screen")
    let toggle = element(app, "header.listToggle")
    XCTAssertTrue(waitOnTop(toggle, timeout: 5), "the list toggle reachable")
    let title = element(app, "header.title").frame
    XCTAssertLessThanOrEqual(toggle.frame.maxX, title.minX + 1, "the toggle left of the title: \(toggle.frame)")
    XCTAssertLessThan(toggle.frame.minY, title.maxY, "the toggle in the title's row: \(toggle.frame), \(title)")
    // The toggle reports more than one element (the button and what SwiftUI puts inside it), all by the title: none
    // stands in the strip right of it.
    let inStrip = app.descendants(matching: .any).matching(identifier: "header.listToggle").allElementsBoundByIndex
      .map(\.frame).filter { $0.minX > title.maxX }
    XCTAssertEqual(inStrip, [], "no second list toggle in the strip")
    XCTAssertFalse(app.buttons["BackButton"].exists, "no system Back, in the bar or in the strip")
    keep(app, "folded-list-toggle")

    toggle.tap()
    let list = element(app, "session.list")
    XCTAssertTrue(waitOnTop(list, timeout: 5), "the toggle opens the list's drawer")
    XCTAssertTrue(app.textViews["composer.field"].exists, "the session stays under the drawer")
    keep(app, "folded-list-drawer")
  }

  /// A long project name takes the room of the icons that moved to the strip: the title is cut just before the
  /// navigation bar's end, not an icon group's width earlier. The session closes with two presses of its "×".
  @MainActor
  func testLongTitleTakesTheRoomOfTheIconsInTheStrip() async throws {
    try requireVerticalBar()
    // Every skip comes before `create`: a skip after it would leave the session on the demo server for the next tests.
    // The list takes the new session live.
    let app = try launch()
    try requireStrip(app)
    let control = DemoControl(port: try DemoServer.requirePort())
    try await control.reset()
    let id = try await control.create("idle", cwd: Self.longProject)
    let close = element(app, "header.close")
    addTeardownBlock { @MainActor in
      guard close.exists else { return }
      close.tap()
      close.tap()
    }
    XCTAssertTrue(DemoServer.row(app, id).waitForAppearance(timeout: 10), "the new session's row in the list")
    DemoServer.reveal(app, id).tap()
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "the session screen")
    let popup = element(app, "header.terminalPopup")
    XCTAssertTrue(waitOnTop(popup, timeout: 5), "Pop-Up Terminal reachable")
    assertInStrip(app, popup)
    let title = element(app, "header.title").frame
    let gap = popup.frame.minX - title.maxX
    // Before the strip stand the room a title that ends the row keeps (the ordinary phone bar's margin and item gap),
    // the strip's own inset (its first item at x 399 beside a 382 pt column on the iPhone Duo simulator,
    // iOS 27.2) and the cut at a character's edge; room kept for the two icons in the strip would add 96 pt.
    XCTAssertLessThan(gap, 70, "the title reaches the strip: \(title), strip's first item \(popup.frame)")
    keep(app, "folded-long-title")
  }

  /// Nothing of the session screen stands under the strip: with a draft of about twelve lines the message field's card
  /// and its floating row end before the strip, with the keyboard down and up, and so do the transcript's texts.
  /// `demo-rarog` is running, so the field stands (no decision dock or state card in its place). Screenshots
  /// `folded-tall-draft.png` and `folded-tall-draft-keyboard.png` with `RAROG_SCREENSHOT_DIR`.
  @MainActor
  func testComposerEndsBeforeStrip() throws {
    try requireVerticalBar()
    // The simulator reports a hardware keyboard while the folded Duo still shows the on-screen one; the floating row
    // and the keyboard on demand stand only without one.
    let app = try launch(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    try requireStrip(app)
    DemoServer.openRow(app, "demo-rarog", project: "rarog")
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 15), "the message field")
    let popup = element(app, "header.terminalPopup")
    XCTAssertTrue(waitOnTop(popup, timeout: 5), "the strip's Pop-Up Terminal")
    let strip = popup.frame
    let card = element(app, "composer.card")
    let row = element(app, "composer.floating.keyboard")

    // A tap gives a caret and no keyboard; a long draft wraps to about twelve lines.
    field.tap()
    XCTAssertTrue(waitOnTop(row, timeout: 5), "the floating row")
    field.typeText(Self.tallDraft)
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard down")
    XCTAssertTrue(waitUntil(timeout: 5) { card.frame.height > 200 }, "a tall card: \(card.frame)")
    sleep(1)
    keep(app, "folded-tall-draft")
    assertBeforeStrip([card, row], strip, "keyboard down")
    // The rows' cells span the list; their content keeps the safe area, so the texts, buttons and images on screen
    // are what ends before the strip.
    let content = try contentFrames(app.collectionViews["transcript"], above: row.frame.minY)
    XCTAssertFalse(content.isEmpty, "the transcript shows content")
    for frame in content {
      XCTAssertLessThanOrEqual(frame.maxX, strip.minX, "transcript content ends before the strip: \(frame)")
    }

    row.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "the floating row's Keyboard shows it")
    // A fresh simulator explains swipe typing over the keyboard once.
    sleep(2)
    for label in ["Continue", "Kontynuuj"] where app.buttons[label].exists { app.buttons[label].tap() }
    sleep(1)
    keep(app, "folded-tall-draft-keyboard")
    assertBeforeStrip([card, row], strip, "keyboard up")
  }

  /// The strip has no keyboard item: the floating row's Keyboard is the field's one keyboard control. Pop-Up Terminal
  /// and the panel toggle stand in the strip with the keyboard down and up (the simulator shows no Live Activity
  /// island, so they fit). The strip both ways goes to `RAROG_SCREENSHOT_DIR` as `folded-strip-keyboard-down.png` and
  /// `folded-strip-keyboard-up.png`.
  @MainActor
  func testStripHasNoKeyboardItem() throws {
    try requireVerticalBar()
    let app = try launch(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    try requireStrip(app)
    DemoServer.openRow(app, "demo-rarog", project: "rarog")
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 15), "the message field")
    let popup = element(app, "header.terminalPopup")
    let inspector = element(app, "header.inspector")
    field.tap()
    let keyboard = element(app, "composer.floating.keyboard")
    XCTAssertTrue(waitOnTop(keyboard, timeout: 5), "the floating row's Keyboard")
    for button in [popup, inspector] {
      XCTAssertTrue(waitOnTop(button, timeout: 5), "keyboard down: \(button.identifier) in the strip")
      assertInStrip(app, button)
    }
    XCTAssertFalse(element(app, "header.keyboard").exists, "keyboard down: no keyboard item in the strip")
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard down")
    sleep(1)
    keep(app, "folded-strip-keyboard-down")

    keyboard.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "the floating row's Keyboard shows it")
    sleep(2)
    for label in ["Continue", "Kontynuuj"] where app.buttons[label].exists { app.buttons[label].tap() }
    for button in [popup, inspector] {
      XCTAssertTrue(waitOnTop(button, timeout: 5), "keyboard up: \(button.identifier) stays in the strip")
    }
    XCTAssertFalse(element(app, "header.keyboard").exists, "keyboard up: no keyboard item in the strip")
    XCTAssertTrue(field.value(forKey: "hasKeyboardFocus") as? Bool ?? false, "the field has the focus")
    sleep(1)
    keep(app, "folded-strip-keyboard-up")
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

  /// The terminal's keyboard button stands in the strip, not in the key bar: it brings the keyboard up and hides it, on
  /// the terminal screen and in the Pop-Up Terminal window.
  @MainActor
  func testTerminalKeyboardButtonInVerticalBar() throws {
    try requireVerticalBar()
    let app = try launch(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1", "RAROG_UI_TEST_FAKE_TERMINAL": "1"])
    try requireStrip(app)
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: Self.terminalUrl)))
    let keyboard = element(app, "terminal.keyboard")
    XCTAssertTrue(waitOnTop(keyboard, timeout: 10), "the keyboard button reachable")
    assertInStrip(app, keyboard)
    XCTAssertTrue(element(app, "terminal.key.pad").exists, "the key bar")
    XCTAssertFalse(element(app, "terminal.key.keyboard").exists, "no keyboard key in the key bar")
    toggleKeyboard(app, keyboard, "folded-terminal-keyboard")
  }

  /// The same in the Pop-Up Terminal window, whose bar is the strip too.
  @MainActor
  func testPopupKeyboardButtonInVerticalBar() throws {
    try requireVerticalBar()
    let app = try launch(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1", "RAROG_UI_TEST_FAKE_TERMINAL": "1"])
    try requireStrip(app)
    try openWillow(app)
    element(app, "header.terminalPopup").tap()
    let keyboard = element(app, "terminal.popup.keyboard")
    XCTAssertTrue(waitOnTop(keyboard, timeout: 10), "the window's keyboard button reachable")
    XCTAssertFalse(element(app, "terminal.key.keyboard").exists, "no keyboard key in the key bar")
    toggleKeyboard(app, keyboard, "folded-popup-keyboard")
  }

  /// Up, then down again with the same button; a screenshot of each.
  @MainActor
  private func toggleKeyboard(_ app: XCUIApplication, _ button: XCUIElement, _ name: String) {
    XCTAssertFalse(app.keyboards.firstMatch.exists, "\(name): the keyboard starts down")
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForAppearance(timeout: 5), "\(name): the button shows the keyboard")
    sleep(2)
    for label in ["Continue", "Kontynuuj"] where app.buttons[label].exists { app.buttons[label].tap() }
    keep(app, "\(name)-up")
    XCTAssertTrue(waitOnTop(button, timeout: 5), "\(name): the button reachable over the keyboard")
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForDisappearance(timeout: 5), "\(name): the button hides the keyboard")
    keep(app, "\(name)-down")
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
    // Without a hardware keyboard the field takes no focus on entry, as in `testComposerEndsBeforeStrip`.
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

  /// A project whose name is far wider than the folded Duo's title row.
  private static let longProject = "/Users/demo/Projects/a-long-project-name-for-the-folded-header-row"

  /// A draft that wraps to about twelve lines in the folded Duo's field.
  private static let tallDraft = Array(repeating: "a draft long enough to wrap over many lines", count: 11)
    .joined(separator: " ")

  /// Each element ends before the strip (its leading edge as the strip's button reports it).
  @MainActor
  private func assertBeforeStrip(
    _ elements: [XCUIElement], _ strip: CGRect, _ state: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    for element in elements {
      XCTAssertLessThanOrEqual(
        element.frame.maxX, strip.minX,
        "\(state): \(element.identifier) ends before the strip: \(element.frame), strip \(strip)",
        file: file, line: line)
    }
  }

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
