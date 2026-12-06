import XCTest

/// A phone at a regular width: an unfolded foldable phone (idiom phone, regular width and height) and a large phone in
/// landscape (regular width, compact height). The list stands beside the session there, so the session header keeps
/// its list toggle, the tab row scrolls, and the right panel button opens the panel. The unfolded phone is the
/// simulator scene with regular size classes forced (`RAROG_UI_TEST_SIZE_CLASS`), since the simulator does not unfold
/// a foldable without its window controls. Each method also leaves screenshots in `RAROG_SCREENSHOT_DIR` when it is
/// set (with `RAROG_SCREENSHOT_SYNC=1` through `scripts/ios-shots.sh`), and the screens methods do nothing else.
final class RegularPhoneUITests: XCTestCase {
  private let hideList = "Ukryj listę sesji"
  private static let sizeClassKey = "RAROG_UI_TEST_SIZE_CLASS"
  /// A terminal route for a session outside the list: the demo has no terminal, so the screen stands unconnected.
  private static let terminalURL = "rarog://terminal/0123456789abcdef?session=demo-not-listed"
  /// The demo project that carries the seeded project note.
  private static let noteProject = "/Users/demo/Projects/data-loader"

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  /// The unfolded phone: the list toggle stands in the header, hides and shows the list, and the panel button opens
  /// the panel.
  @MainActor
  func testUnfoldedPhoneKeepsListToggleAndOpensPanel() throws {
    try phoneOnly()
    let port = try DemoServer.requirePort()
    // Landscape, so the window is about as wide as an unfolded phone's; in portrait an iPhone's 440 pt leave the
    // session no room beside the list.
    try landscape()
    let app = DemoServer.launch(port: port, environment: [Self.sizeClassKey: "regular"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    try open(app, "demo-rarog")
    try shot(app, "unfolded-session")
    try checkToggleAndPanel(app, prefix: "unfolded")
    app.terminate()
  }

  /// A large phone in landscape: the same header as the unfolded phone. Its window is too low for the panel beside the
  /// transcript, so the panel button opens the panel's sheet inside the window, beside the list and without it.
  @MainActor
  func testLandscapePhoneKeepsListToggleAndOpensPanel() throws {
    try phoneOnly()
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    // The session opens in portrait, where its row is in plain view, then the phone turns.
    try open(app, "demo-rarog")
    try landscape()
    settle(2)
    guard app.windows.firstMatch.frame.width >= 900 else {
      throw XCTSkip("this phone stays compact in landscape: the list does not stand beside the session")
    }
    try shot(app, "landscape-session")
    try tapOpens(app, "header.inspector", ["inspector.panel"], shot: "landscape-panel-beside-list")
    try checkToggleAndPanel(app, prefix: "landscape")
    app.terminate()
  }

  /// The background-tasks pill on the unfolded phone opens a view of the tasks at a readable width inside the window:
  /// the pill opens the panel as a drawer over the session, with the list shown and hidden.
  @MainActor
  func testUnfoldedPhoneBackgroundPillOpensTasks() async throws {
    try phoneOnly()
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let id = try await control.create("standby", label: "Tidy the parser")
    addTeardownBlock { try? await control.reset() }
    try landscape()
    let app = DemoServer.launch(port: port, environment: [Self.sizeClassKey: "regular"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    try open(app, id)
    try tapOpens(app, "header.background", ["inspector.panel", "header.background.panel"], shot: "unfolded-background")
    hideListIfShown(app)
    settle(1)
    try tapOpens(
      app, "header.background", ["inspector.panel", "header.background.panel"], shot: "unfolded-background-wide")
    app.terminate()
  }

  /// The git line of a session on the unfolded phone opens its view at a readable width inside the window, as the
  /// iPad's popovers do, not squeezed to their content's narrowest width.
  @MainActor
  func testUnfoldedPhonePopoversOpenAtReadableWidth() async throws {
    try phoneOnly()
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let id = try await control.create("idle", label: "Tidy the parser")
    addTeardownBlock { try? await control.reset() }
    try landscape()
    let app = DemoServer.launch(port: port, environment: [Self.sizeClassKey: "regular"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    try open(app, id)
    let git = element(app, "header.git")
    try await control.emitGitStatus(sessionId: id) { git.exists }
    try tapOpens(app, "header.git", ["inspector.panel", "header.git.panel"], shot: "unfolded-git")
    app.terminate()
  }

  /// The composer's model pill and the note icon in the tab row on the unfolded phone open their popovers at a
  /// readable width inside the window, as on the iPad, with the list beside the session and without it.
  @MainActor
  func testUnfoldedPhoneModelAndNoteOpenAtReadableWidth() async throws {
    try phoneOnly()
    // While one of these popovers stands, the app does not report its animations complete, and XCUITest waits 60 s
    // before each action: four popovers take longer than the default five minutes.
    executionTimeAllowance = 900
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    // An idle session in the project with the demo's note: the message field and its pills stand there (the demo's
    // own session of that project is done, and its card stands instead of the field).
    let id = try await control.create("idle", label: "Tidy the parser", cwd: Self.noteProject)
    addTeardownBlock { try? await control.reset() }
    try landscape()
    // A phone in the hand: without a reported hardware keyboard the field leaves the keys alone, and no on-screen
    // keyboard covers the bottom of the window.
    let app = DemoServer.launch(
      port: port, environment: [Self.sizeClassKey: "regular", "RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    try open(app, id)
    // With the note's text loaded the icon opens the note to read; before, it opens the edit form.
    let note = element(app, "tabs.note")
    XCTAssertTrue(note.waitForAppearance(timeout: 10), "note icon in the tab row")
    let readable = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", "jest treść"), object: note)
    XCTAssertEqual(XCTWaiter.wait(for: [readable], timeout: 10), .completed, "the project's note has text")
    try tapOpens(app, "composer.model", ["model.sheet"], shot: "unfolded-model")
    try tapOpens(app, "tabs.note", ["note.panel"], shot: "unfolded-note")
    hideListIfShown(app)
    settle(1)
    try tapOpens(app, "composer.model", ["model.sheet"], shot: "unfolded-model-wide")
    try tapOpens(app, "tabs.note", ["note.panel"], shot: "unfolded-note-wide")
    app.terminate()
  }

  /// A phone in portrait (also a folded foldable, whose status bar and Back stand in a strip beside the screen): the
  /// screens of the phone's stack in the dark theme, the list and Settings in the light one too, and the
  /// background-tasks view from its pill. Screenshots only: a screen that does not open is named in the log, and the
  /// others still come.
  @MainActor
  func testScreensPhonePortrait() async throws {
    try phoneOnly()
    try screenshotsOnly()
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    addTeardownBlock { try? await control.reset() }
    XCUIDevice.shared.orientation = .portrait
    for theme in ["dark", "light"] {
      let app = launchScreens(port: port, theme: theme)
      try shot(app, "portrait-list-\(theme)")
      if reach(app, tap: "list.settings", shows: "settings.form", "Settings") {
        try shot(app, "portrait-settings-\(theme)")
      }
      app.terminate()
    }
    var app = launchScreens(port: port, theme: "dark")
    DemoServer.openSettingsPage(app, "about")
    settle(1)
    try shot(app, "portrait-settings-page-dark")
    app.terminate()
    app = launchScreens(port: port, theme: "dark")
    if reach(app, tap: "list.search", shows: "search.window", "session search") {
      try shot(app, "portrait-search-dark")
    }
    app.terminate()
    app = launchScreens(port: port, theme: "dark")
    if reach(app, tap: "list.newSession", shows: "newSession.sheet", "New Session") {
      DemoServer.hideKeyboard(app)
      settle(1)
      try shot(app, "portrait-new-session-dark")
    }
    app.terminate()
    app = launchScreens(port: port, theme: "dark", environment: ["RAROG_UI_TEST_VOICE_AGENT": "1"])
    try open(app, "demo-rarog")
    try shot(app, "portrait-session-dark")
    if reach(app, tap: "composer.voiceAgent", shows: "composer.voice.status", "voice agent", timeout: 20) {
      settle(1.5)
      try shot(app, "portrait-voice-agent-dark")
    }
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: Self.terminalURL)))
    if element(app, "terminal.close").waitForAppearance(timeout: 10) {
      settle(1.5)
      try shot(app, "portrait-terminal-dark")
    } else {
      print("screens: terminal not reached")
    }
    app.terminate()
    let id = try await control.create("standby", label: "Tidy the parser")
    app = launchScreens(port: port, theme: "dark")
    try open(app, id)
    try shot(app, "portrait-standby-session-dark")
    if reach(app, tap: "header.background", shows: ["inspector.panel", "header.background.panel"], "background tasks") {
      settle(1.5)
      try shot(app, "portrait-background-dark")
    }
    app.terminate()
  }

  /// A phone in landscape without a forced size class: the list and a session, as the phone lays them out itself
  /// (the layout line in `client.log` names the size classes). Screenshots only.
  @MainActor
  func testScreensPhoneLandscape() throws {
    try phoneOnly()
    try screenshotsOnly()
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = launchScreens(port: port, theme: "dark")
    try open(app, "demo-rarog")
    try landscape()
    settle(2)
    try shot(app, "landscape-session-dark")
    app.terminate()
  }

  /// An iPad in portrait with the list beside the session: the header and the tab row. Screenshots only.
  @MainActor
  func testScreensPadPortrait() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("an iPad screen") }
    try screenshotsOnly()
    let port = try DemoServer.requirePort()
    XCUIDevice.shared.orientation = .portrait
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    try open(app, "demo-rarog")
    try shot(app, "pad-portrait-session")
    app.terminate()
  }

  /// The list toggle hides and shows the list; the panel button opens the panel and closes it again. A window too
  /// narrow for the list beside the session (the simulator's phone in landscape is narrower than an unfolded
  /// foldable's) gives the list a drawer, closed when the session opens: the toggle opens it and a tap on the session
  /// beside it closes it.
  @MainActor
  private func checkToggleAndPanel(_ app: XCUIApplication, prefix: String) throws {
    let toggle = element(app, "header.listToggle")
    XCTAssertTrue(toggle.waitForAppearance(timeout: 10), "list toggle in the header")
    XCTAssertTrue(toggle.isHittable, "list toggle on screen, not in the bar's overflow")
    let column = toggle.label == hideList
    if column {
      toggle.tap()
    } else {
      toggle.tap()
      XCTAssertTrue(waitLabel(toggle, is: hideList), "the drawer opens")
      try shot(app, "\(prefix)-drawer")
      let window = app.windows.firstMatch.frame
      app.coordinate(withNormalizedOffset: .zero)
        .withOffset(CGVector(dx: window.minX + window.width * 0.8, dy: window.minY + window.height * 0.35)).tap()
    }
    XCTAssertTrue(waitLabel(toggle, not: hideList), "list hidden")
    try shot(app, "\(prefix)-list-hidden")
    let button = element(app, "header.inspector")
    XCTAssertTrue(button.waitForAppearance(timeout: 10), "panel button")
    button.tap()
    let panel = element(app, "inspector.panel")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "the panel opens")
    settle(1)
    XCTAssertGreaterThanOrEqual(panel.frame.width, 300, "the panel at its own width, not squeezed")
    assertInsideWindow(app, panel, "the panel")
    try shot(app, "\(prefix)-panel")
    closePanel(app, panel, button: button)
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "the panel closes")
    guard column else { return }
    toggle.tap()
    XCTAssertTrue(waitLabel(toggle, is: hideList), "list shown again")
  }

  /// Hides the list beside the session; a closed drawer is hidden already.
  @MainActor
  private func hideListIfShown(_ app: XCUIApplication) {
    let toggle = element(app, "header.listToggle")
    guard toggle.waitForAppearance(timeout: 10), toggle.label == hideList else { return }
    toggle.tap()
    XCTAssertTrue(waitLabel(toggle, not: hideList), "list hidden")
  }

  /// A tap on `source` opens one of `targets` at a readable width inside the window; a tap outside closes it.
  @MainActor
  private func tapOpens(_ app: XCUIApplication, _ source: String, _ targets: [String], shot name: String) throws {
    let button = element(app, source)
    XCTAssertTrue(button.waitForAppearance(timeout: 15), "\(source) on screen")
    DemoServer.hideKeyboard(app)
    button.tap()
    let opened = firstAppearing(app, targets, timeout: 10)
    if opened == nil { try shot(app, "\(name)-failed") }
    let view = try XCTUnwrap(opened, "\(source): \(targets) opens")
    settle(1.5)
    try shot(app, name)
    let window = app.windows.firstMatch.frame
    let what = "\(source): \(view.identifier) \(view.frame)"
    XCTAssertGreaterThanOrEqual(view.frame.width, 300, "\(what) at a readable width")
    // The view stays in the window on every edge: a phone in landscape has a window about 440 pt high, below the
    // popover's 600 pt ceiling, so the height of the popover and of the landscape sheet follows the window there.
    assertInsideWindow(app, view, what)
    XCTAssertGreaterThanOrEqual(view.frame.intersection(window).height, 100, "\(what) shows its content")
    // The panel closes as a drawer or as a sheet (`closePanel`); another popover from a tap outside
    // it, beside it at its middle height on the side with more room: on a phone in landscape a tap in the bottom
    // corner of the window, 13 pt above its edge, left the model popover standing.
    let panelButton = element(app, "header.inspector")
    if view.identifier == "inspector.panel", panelButton.exists {
      closePanel(app, view, button: panelButton)
    } else {
      let frame = view.frame
      let x = frame.minX - window.minX > window.maxX - frame.maxX
        ? (window.minX + frame.minX) / 2 : (frame.maxX + window.maxX) / 2
      app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: frame.midY)).tap()
    }
    XCTAssertTrue(view.waitForDisappearance(timeout: 10), "\(source): \(view.identifier) closes")
    settle(1)
  }

  /// `view` stands inside the app's window on every edge.
  @MainActor
  private func assertInsideWindow(_ app: XCUIApplication, _ view: XCUIElement, _ what: String) {
    let window = app.windows.firstMatch.frame
    let frame = view.frame
    let message = "\(what) \(frame) inside the window \(window)"
    XCTAssertGreaterThanOrEqual(frame.minX, window.minX - 1, message)
    XCTAssertLessThanOrEqual(frame.maxX, window.maxX + 1, message)
    XCTAssertGreaterThanOrEqual(frame.minY, window.minY - 1, message)
    XCTAssertLessThanOrEqual(frame.maxY, window.maxY + 1, message)
  }

  /// Closes the panel: the drawer at the trailing edge (an unfolded phone) by a tap on the dimmed session beside it,
  /// which also covers its header button, halfway down the part of the window above the on-screen keyboard (this
  /// test leaves the simulator's keyboard reported, so the message field takes the focus, and in landscape the
  /// keyboard and its suggestions bar fill the window's lower half from just above its middle); the sheet (a large
  /// phone in landscape) by dragging its title bar down, as a phone closes a sheet (a tap beside it does not).
  @MainActor
  private func closePanel(_ app: XCUIApplication, _ panel: XCUIElement, button: XCUIElement) {
    let window = app.windows.firstMatch.frame
    if panel.frame.minX > window.minX + 40, panel.frame.maxX > window.maxX - 80 {
      let keyboard = app.keyboards.firstMatch
      let bottom = keyboard.exists ? min(window.maxY, keyboard.frame.minY) : window.maxY
      app.coordinate(withNormalizedOffset: .zero)
        .withOffset(CGVector(dx: (window.minX + panel.frame.minX) / 2, dy: (window.minY + bottom) / 2)).tap()
    } else {
      let top = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
      let start = top.withOffset(CGVector(dx: 0, dy: -20))
      start.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 600)))
    }
  }

  /// The first of `ids` on screen within `timeout`.
  @MainActor
  private func firstAppearing(_ app: XCUIApplication, _ ids: [String], timeout: TimeInterval) -> XCUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
      for id in ids where element(app, id).exists { return element(app, id) }
      settle(0.25)
    } while Date() < deadline
    return nil
  }

  /// A screen for the screenshots: taps `source` and waits for one of `targets`; a screen that does not open is named
  /// in the log instead of failing the run.
  @MainActor
  private func reach(
    _ app: XCUIApplication, tap source: String, shows targets: [String], _ name: String, timeout: TimeInterval = 10
  ) -> Bool {
    let button = element(app, source)
    guard button.waitForAppearance(timeout: 10) else {
      print("screens: \(name) not reached, no \(source)")
      return false
    }
    button.tap()
    guard firstAppearing(app, targets, timeout: timeout) != nil else {
      print("screens: \(name) not reached, no \(targets)")
      return false
    }
    settle(1)
    return true
  }

  @MainActor
  private func reach(
    _ app: XCUIApplication, tap source: String, shows target: String, _ name: String, timeout: TimeInterval = 10
  ) -> Bool {
    reach(app, tap: source, shows: [target], name, timeout: timeout)
  }

  /// The app for the screenshots: the theme forced, no hardware keyboard (a phone in the hand), paired, on the list.
  @MainActor
  private func launchScreens(port: Int, theme: String, environment: [String: String] = [:]) -> XCUIApplication {
    var merged = ["RAROG_UI_TEST_THEME": theme, "RAROG_UI_TEST_NO_HW_KEYBOARD": "1"]
    merged.merge(environment) { $1 }
    let app = DemoServer.launch(port: port, environment: merged)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    settle(1)
    return app
  }

  @MainActor
  private func phoneOnly() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
  }

  private func screenshotsOnly() throws {
    guard ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] != nil else {
      throw XCTSkip("no RAROG_SCREENSHOT_DIR: screenshots are taken by hand, outside the gate")
    }
  }

  /// Landscape for the test; the cleanup goes back to portrait.
  @MainActor
  private func landscape() throws {
    XCUIDevice.shared.orientation = .landscapeLeft
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
  }

  /// A session from the list; the message field takes focus by itself, so the on-screen keyboard goes down.
  @MainActor
  private func open(_ app: XCUIApplication, _ id: String) throws {
    DemoServer.hideKeyboard(app)
    // The session's address, the way a notification opens it: in landscape the list shows only a few rows between
    // its header and its footer.
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "rarog://session/\(id)")))
    let field = app.textViews["composer.field"]
    if !field.waitForAppearance(timeout: 10) { try shot(app, "failed-open-\(id)") }
    XCTAssertTrue(field.exists, "session screen")
    settle(2)
    // A fresh simulator explains swipe typing over the keyboard once.
    let tip = app.buttons["Continue"]
    if tip.exists { tip.tap() }
    DemoServer.hideKeyboard(app)
    settle(1)
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func waitLabel(_ element: XCUIElement, is label: String? = nil, not other: String? = nil) -> Bool {
    let predicate =
      label.map { NSPredicate(format: "label == %@", $0) } ?? NSPredicate(format: "label != %@", other ?? "")
    let state = XCTNSPredicateExpectation(predicate: predicate, object: element)
    return XCTWaiter.wait(for: [state], timeout: 10) == .completed
  }

  private func settle(_ seconds: TimeInterval) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
  }

  /// A screenshot in `RAROG_SCREENSHOT_DIR`, when set: with `RAROG_SCREENSHOT_SYNC=1` a `<file>.request` that
  /// `scripts/ios-shots.sh` answers with `xcrun simctl io … screenshot`, otherwise (or without an answer in 20 s) the
  /// XCUITest screenshot.
  @MainActor
  private func shot(_ app: XCUIApplication, _ name: String) throws {
    let environment = ProcessInfo.processInfo.environment
    guard let path = environment["RAROG_SCREENSHOT_DIR"] else { return }
    let file = URL(filePath: path, directoryHint: .isDirectory).appending(path: "\(name).png")
    try? FileManager.default.removeItem(at: file)
    if environment["RAROG_SCREENSHOT_SYNC"] == "1" {
      let request = file.appendingPathExtension("request")
      try Data().write(to: request)
      for _ in 0..<80 where !FileManager.default.fileExists(atPath: file.path) { settle(0.25) }
      if FileManager.default.fileExists(atPath: file.path) { return }
      try? FileManager.default.removeItem(at: request)
    }
    try app.screenshot().pngRepresentation.write(to: file)
  }
}
