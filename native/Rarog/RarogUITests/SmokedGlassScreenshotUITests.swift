import XCTest

/// One screen per method to compare with the Smoked Glass mockups: the 13-inch iPad in landscape (`test…` without
/// `Phone`) and the phone in portrait (`testPhone…`), dark, plus light variants of six screens. The app runs in
/// English like the mockups; the demo content stays in the language the demo server was started with, so the
/// comparison is about layout. Each iPad session screen stands on the same base as the mockups: the list, an open
/// session and the inspector; Settings and New Session open over it. The Background panel is the exception: its
/// pill stands only while the inspector is closed.
///
/// Files `<screen>-<theme>.png` in `RAROG_SCREENSHOT_DIR`; without it every method skips (screenshots are taken by
/// hand, outside the gate), and a method for the other device skips too. The landscape iPad screenshot comes from the
/// Mac side: with `RAROG_SCREENSHOT_SYNC=1` the test leaves `<file>.request` and waits for `scripts/ios-shots.sh`
/// (`scripts/zrzut-ipad.sh` runs both); the phone writes `XCUIScreen.main.screenshot()` itself.
final class SmokedGlassScreenshotUITests: XCTestCase {
  private var directory: URL!
  /// Orientation before the test: teardown goes back to it.
  private var startOrientation: UIDeviceOrientation?

  private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

  override func setUpWithError() throws {
    continueAfterFailure = false
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else {
      throw XCTSkip("no RAROG_SCREENSHOT_DIR: screenshots are taken by hand, outside the gate")
    }
    directory = URL(filePath: path, directoryHint: .isDirectory)
  }

  override func tearDown() {
    if let startOrientation, startOrientation != XCUIDevice.shared.orientation {
      XCUIDevice.shared.orientation = startOrientation
    }
    super.tearDown()
  }

  // MARK: - iPad, dark

  @MainActor
  func testStartDark() throws { try start("dark") }

  /// The list scrolled by 190 pt under its header, the session and the inspector beside it.
  @MainActor
  func testStartScrolledDark() throws {
    let app = try padBase("dark")
    scrollList(app, by: 190)
    try shot(app, "start-scrolled-dark")
  }

  /// Dictation recording in the message field (the scripted system recognizer of the Debug build).
  @MainActor
  func testStartDictationDark() throws {
    let app = try padBase("dark", environment: DemoServer.dictation("system"))
    let mic = app.buttons["composer.mic"]
    XCTAssertTrue(mic.waitForAppearance(timeout: 5), "microphone in the field")
    mic.tap()
    XCTAssertTrue(app.staticTexts["composer.voice.status"].waitForAppearance(timeout: 10), "recording row")
    settle(1.5)
    try shot(app, "start-dictation-dark")
  }

  /// The voice agent's status row in place of the activity row (the scripted conversation of the Debug build).
  @MainActor
  func testStartVoiceAgentDark() throws {
    let app = try padBase("dark", environment: ["RAROG_UI_TEST_VOICE_AGENT": "1"])
    let button = app.buttons["composer.voiceAgent"]
    XCTAssertTrue(button.waitForAppearance(timeout: 10), "voice agent button")
    button.tap()
    XCTAssertTrue(app.staticTexts["composer.voice.status"].waitForAppearance(timeout: 20), "voice agent status row")
    settle(1.5)
    try shot(app, "start-voice-agent-dark")
  }

  @MainActor
  func testIpadDialogDark() throws { try ipadDialog("dark") }

  /// The Background panel under its pill in the status line of a session with a workflow run.
  @MainActor
  func testIpadBackgroundDark() async throws {
    try await ipadBackground(scenario: "workflow", label: "Run the benchmark suite", name: "ipad-background-dark")
  }

  /// The Background panel of an idle session whose subagent waits on two commands of its own: the task's hatched
  /// node on the steps axis with the commands hanging under it.
  @MainActor
  func testIpadBackgroundStandbyDark() async throws {
    try await ipadBackground(
      scenario: "standby", label: "Measure test coverage", name: "ipad-background-standby-dark",
      shown: ["header.background.task.m1-standby", "header.background.task.m1-standby.own.m1-standby-cmd-1"])
  }

  /// The terminal window over the session (a fake terminal screen, the demo has no shell).
  @MainActor
  func testIpadTerminalDark() throws {
    let app = try padBase("dark", environment: ["RAROG_UI_TEST_FAKE_TERMINAL": "1"])
    let icon = element(app, "header.terminalPopup")
    XCTAssertTrue(icon.waitForAppearance(timeout: 5), "Terminal in a Window in the session header")
    icon.tap()
    XCTAssertTrue(element(app, "terminal.popup").waitForAppearance(timeout: 10), "terminal window")
    settle(1.5)
    try shot(app, "ipad-terminal-dark")
  }

  /// The project's window under the tab bar, opened by the siblings chip, with the Cmd keys of a hardware keyboard.
  @MainActor
  func testIpadProjectWindowDark() throws {
    let app = try padBase("dark", environment: ["RAROG_UI_TEST_HW_KEYBOARD": "1"])
    let chip = element(app, "tabs.siblings")
    XCTAssertTrue(chip.waitForAppearance(timeout: 5), "the siblings chip")
    chip.tap()
    XCTAssertTrue(element(app, "search.window").waitForAppearance(timeout: 5), "the project's window")
    settle(1)
    try shot(app, "ipad-project-window-dark")
  }

  /// The commit popover of the status line over the session's transcript: the popover glass with the blurred
  /// transcript text showing through.
  @MainActor
  func testIpadGitPopoverDark() async throws { try await ipadGitPopover("dark") }

  /// The session search window centred over the session, opened by the list's magnifier: the popover glass with the
  /// transcript showing through.
  @MainActor
  func testIpadSessionSearchDark() throws {
    let app = try padBase("dark")
    let magnifier = element(app, "list.search")
    XCTAssertTrue(magnifier.waitForAppearance(timeout: 5), "the list's magnifier")
    magnifier.tap()
    XCTAssertTrue(element(app, "search.window").waitForAppearance(timeout: 5), "the session search window")
    settle(1)
    try shot(app, "ipad-session-search-dark")
  }

  /// The system menu of the tab bar's "+" over the transcript, to compare its glass with the app's popover glass.
  @MainActor
  func testIpadAddMenuDark() throws {
    try requirePad()
    let app = launch(port: try DemoServer.requirePort(), theme: "dark")
    openRunning(app)
    hideKeyboard(app)
    let add = element(app, "tabs.add")
    XCTAssertTrue(add.waitForAppearance(timeout: 5), "the tab bar's +")
    add.tap()
    XCTAssertTrue(element(app, "tabs.add.session").waitForAppearance(timeout: 5), "the + menu")
    settle(1)
    try shot(app, "ipad-add-menu-dark")
  }

  @MainActor
  func testSettingsDark() throws { try settings("dark") }

  @MainActor
  func testTextSizeDark() throws {
    let app = try padBase("dark")
    DemoServer.openSettingsPage(app, "textSize")
    settle(1.5)
    try shot(app, "text-size-dark")
  }

  @MainActor
  func testNewSessionDark() throws { try newSession("dark") }

  /// New Session with the directory browser in place of the project card.
  @MainActor
  func testNewSessionBrowserDark() throws {
    let app = try padBase("dark")
    openNewSession(app)
    let path = app.textFields["newSession.path"]
    if !path.waitForAppearance(timeout: 3) { element(app, "newSession.changeDirectory").tap() }
    XCTAssertTrue(path.waitForAppearance(timeout: 5), "directory browser")
    hideKeyboard(app)
    settle(1.5)
    try shot(app, "new-session-browser-dark")
  }

  // MARK: - iPad, dark, screens outside the mockups

  /// The pairing screen of an app that is not paired yet.
  @MainActor
  func testPairingDark() throws {
    try requirePad()
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_THEME": "dark"], language: .en)
    addTeardownBlock { @MainActor in app.terminate() }
    XCTAssertTrue(element(app, "pair.start").waitForAppearance(timeout: 15), "pairing screen")
    settle(1.5)
    try shot(app, "pairing-dark")
  }

  /// The model window over an idle session, opened from the model pill in the field (a working session only says
  /// the model changes after its turn).
  @MainActor
  func testModelWindowDark() async throws {
    try requirePad()
    let app = try await openModelWindow("dark")
    try shot(app, "model-window-dark")
  }

  /// A note conflict: a change "from another device" while dictation keeps the note's form unsaved shows the banner
  /// with Merge and Compare, then the Compare page.
  @MainActor
  func testNoteConflictDark() async throws {
    try requirePad()
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    addTeardownBlock { try? await control.reset() }
    let original = try await control.wait("the seed note") { $0.noteText?.isEmpty == false }.noteText ?? ""
    let app = launch(port: port, theme: "dark", environment: ["RAROG_UI_TEST_VOICE": "1"])
    DemoServer.reveal(app, "demo-data-loader").tap()
    XCTAssertTrue(element(app, "tab.demo-data-loader").waitForAppearance(timeout: 10), "session demo-data-loader")
    hideKeyboard(app)
    // Taps, not ⌘J and ⌥⌘M: a typed key switches the simulator to its on-screen keyboard for the rest of the run.
    let noteIcon = element(app, "tabs.note")
    XCTAssertTrue(noteIcon.waitForAppearance(timeout: 10), "note icon in the tab bar")
    noteIcon.tap()
    let edit = element(app, "note.panel.edit")
    XCTAssertTrue(edit.waitForAppearance(timeout: 10), "note bubble with Edit")
    edit.tap()
    let editor = app.textViews["note.editor"]
    XCTAssertTrue(editor.waitForAppearance(timeout: 10), "note form")
    element(app, "note.mic").tap()
    let dictating = NSPredicate { _, _ in ((editor.value as? String) ?? "") != original }
    let started = XCTNSPredicateExpectation(predicate: dictating, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 10), .completed, "dictation writes into the note")
    try await control.noteRemote(original + "\n- from another device")
    XCTAssertTrue(element(app, "note.banner").waitForAppearance(timeout: 10), "conflict banner")
    settle(1.5)
    try shot(app, "note-conflict-dark")
    element(app, "note.compare").tap()
    XCTAssertTrue(element(app, "note.compare.page").waitForAppearance(timeout: 10), "Compare page")
    settle(1.5)
    try shot(app, "note-compare-dark")
  }

  // MARK: - iPad, light

  @MainActor
  func testStartLight() throws { try start("light") }

  @MainActor
  func testIpadDialogLight() throws { try ipadDialog("light") }

  @MainActor
  func testSettingsLight() throws { try settings("light") }

  @MainActor
  func testNewSessionLight() throws { try newSession("light") }

  @MainActor
  func testIpadGitPopoverLight() async throws { try await ipadGitPopover("light") }

  // MARK: - Phone

  @MainActor
  func testPhoneListDark() throws {
    let app = try phoneList("dark")
    try shot(app, "phone-list-dark")
  }

  @MainActor
  func testPhoneListScrolledDark() throws {
    let app = try phoneList("dark")
    scrollList(app, by: 190)
    try shot(app, "phone-list-scrolled-dark")
  }

  @MainActor
  func testPhoneSessionDark() throws { try phoneSession("dark") }

  @MainActor
  func testPhoneSessionLight() throws { try phoneSession("light") }

  /// The permission card in place of the message field.
  @MainActor
  func testPhoneDialogDark() throws {
    let app = try phoneList("dark")
    openWillow(app)
    try shot(app, "phone-dialog-dark")
  }

  @MainActor
  func testPhoneSettingsDark() throws {
    let app = try phoneList("dark")
    openSettings(app)
    try shot(app, "phone-settings-dark")
  }

  @MainActor
  func testPhoneNewSessionDark() throws {
    let app = try phoneList("dark")
    openNewSession(app)
    hideKeyboard(app)
    settle(1.5)
    try shot(app, "phone-new-session-dark")
  }

  /// The model window as the phone's sheet with its title bar.
  @MainActor
  func testPhoneModelWindowDark() async throws {
    guard !pad else { throw XCTSkip("phone screen: runs on the phone simulator only") }
    let app = try await openModelWindow("dark")
    try shot(app, "phone-model-window-dark")
  }

  // MARK: - Screens shared by the themes

  /// The model window over an idle session the demo control creates, opened from the model pill in the field.
  @MainActor
  private func openModelWindow(_ theme: String) async throws -> XCUIApplication {
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let idle = try await control.create("idle", label: "Tidy the parser")
    addTeardownBlock { try? await control.reset() }
    let app = launch(port: port, theme: theme)
    openCreated(app, idle)
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 15), "idle session")
    hideKeyboard(app)
    let pill = element(app, "composer.model")
    XCTAssertTrue(pill.waitForAppearance(timeout: 10), "model pill in the field")
    pill.tap()
    XCTAssertTrue(element(app, "model.sheet").waitForAppearance(timeout: 10), "model window")
    XCTAssertFalse(element(app, "model.blocked").exists, "the model window offers a change")
    settle(1.5)
    return app
  }

  @MainActor
  private func start(_ theme: String) throws {
    let app = try padBase(theme)
    try shot(app, "start-\(theme)")
  }

  /// A session waiting for permission: the card stands in place of the message field.
  @MainActor
  private func ipadDialog(_ theme: String) throws {
    try requirePad()
    let port = try DemoServer.requirePort()
    let app = launch(port: port, theme: theme)
    openWillow(app)
    showInspector(app)
    settle(1.5)
    try shot(app, "ipad-dialog-\(theme)")
  }

  /// A session the demo control creates from `scenario` and its Background panel under the pill. No inspector: a
  /// standing inspector shows the background tasks itself and takes the pill away. `shown` lists the panel's
  /// elements to wait for before the screenshot.
  @MainActor
  private func ipadBackground(scenario: String, label: String, name: String, shown: [String] = []) async throws {
    try requirePad()
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let id = try await control.create(scenario, label: label)
    addTeardownBlock { try? await control.reset() }
    let app = launch(port: port, theme: "dark")
    openCreated(app, id)
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 15), "\(scenario) session")
    let pill = element(app, "header.background")
    XCTAssertTrue(pill.waitForAppearance(timeout: 15), "the background pill")
    hideKeyboard(app)
    pill.tap()
    XCTAssertTrue(element(app, "header.background.panel").waitForAppearance(timeout: 10), "the Background panel")
    for item in shown {
      XCTAssertTrue(element(app, item).waitForAppearance(timeout: 10), item)
    }
    settle(1.5)
    try shot(app, name)
  }

  /// The base session with its git line (a `git-status` frame from the demo control) and the commit popover open.
  /// No inspector: a standing inspector shows the changes itself, so the git line opens no popover.
  @MainActor
  private func ipadGitPopover(_ theme: String) async throws {
    try requirePad()
    let app = launch(port: try DemoServer.requirePort(), theme: theme)
    openRunning(app)
    let git = element(app, "header.git")
    try await DemoControl(port: try DemoServer.requirePort()).emitGitStatus(sessionId: "demo-rarog") { git.exists }
    XCTAssertTrue(git.waitForAppearance(timeout: 10), "the git line")
    git.tap()
    XCTAssertTrue(element(app, "header.git.panel").waitForAppearance(timeout: 10), "the commit popover")
    settle(1.5)
    try shot(app, "ipad-git-popover-\(theme)")
  }

  @MainActor
  private func settings(_ theme: String) throws {
    let app = try padBase(theme)
    openSettings(app)
    try shot(app, "settings-\(theme)")
  }

  @MainActor
  private func newSession(_ theme: String) throws {
    let app = try padBase(theme)
    openNewSession(app)
    hideKeyboard(app)
    settle(1.5)
    try shot(app, "new-session-\(theme)")
  }

  @MainActor
  private func phoneSession(_ theme: String) throws {
    let app = try phoneList(theme)
    openRunning(app)
    settle(1.5)
    try shot(app, "phone-session-\(theme)")
  }

  // MARK: - Bases

  /// iPad in landscape: the list, the running session `demo-rarog` with its message field, and the inspector.
  @MainActor
  private func padBase(_ theme: String, environment: [String: String] = [:]) throws -> XCUIApplication {
    try requirePad()
    let port = try DemoServer.requirePort()
    let app = launch(port: port, theme: theme, environment: environment)
    openRunning(app)
    showInspector(app)
    hideKeyboard(app)
    settle(1.5)
    return app
  }

  /// The phone's agent list, keyboard down.
  @MainActor
  private func phoneList(_ theme: String) throws -> XCUIApplication {
    guard !pad else { throw XCTSkip("phone screen: runs on the phone simulator only") }
    let port = try DemoServer.requirePort()
    let app = launch(port: port, theme: theme)
    settle(1.5)
    return app
  }

  @MainActor
  private func requirePad() throws {
    guard pad else { throw XCTSkip("iPad screen: runs on the iPad simulator only") }
    startOrientation = XCUIDevice.shared.orientation
    XCUIDevice.shared.orientation = .landscapeLeft
  }

  /// The app in English, paired with the demo, on the agent list. Teardown ends it.
  @MainActor
  private func launch(port: Int, theme: String, environment: [String: String] = [:]) -> XCUIApplication {
    var merged = ["RAROG_UI_TEST_THEME": theme]
    // The simulator reports a hardware keyboard while it shows the on-screen one, so the session screen would take
    // the field's focus back after the keyboard is hidden; the phone stands for a phone in the hand.
    if !pad { merged["RAROG_UI_TEST_NO_HW_KEYBOARD"] = "1" }
    merged.merge(environment) { $1 }
    let app = DemoServer.launch(port: port, environment: merged, language: .en)
    addTeardownBlock { @MainActor in app.terminate() }
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    hideKeyboard(app)
    return app
  }

  // MARK: - Steps

  /// A session with its message field: by default the running `demo-rarog`.
  @MainActor
  private func openRunning(_ app: XCUIApplication, _ id: String = "demo-rarog") {
    DemoServer.reveal(app, id).tap()
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 15), "session \(id)")
    settle(1)
    hideKeyboard(app)
  }

  /// The session waiting for permission; its card replaces the message field.
  @MainActor
  private func openWillow(_ app: XCUIApplication) {
    DemoServer.reveal(app, "demo-willow").tap()
    XCTAssertTrue(
      element(app, "card.permission.demo-perm-willow").waitForAppearance(timeout: 15), "permission card of willow")
    settle(1)
    hideKeyboard(app)
  }

  /// A session the demo control created in project `rarog`. The project may stand collapsed; a tap on its header
  /// expands it (the English value of a collapsed header starts with "collapsed", after "pinned" when pinned).
  @MainActor
  private func openCreated(_ app: XCUIApplication, _ id: String) {
    var row = DemoServer.reveal(app, id)
    if !row.exists {
      let header = DemoServer.revealProject(app, "rarog")
      if header.exists, (header.value as? String)?.contains("collapsed") == true {
        header.tap()
        settle(1)
      }
      row = DemoServer.reveal(app, id)
    }
    XCTAssertTrue(row.exists && row.isHittable, "row \(id) in project rarog")
    row.tap()
  }

  @MainActor
  private func showInspector(_ app: XCUIApplication) {
    let panel = element(app, "inspector.panel")
    if !panel.exists {
      let button = element(app, "header.inspector")
      XCTAssertTrue(button.waitForAppearance(timeout: 10), "inspector button in the header")
      button.tap()
    }
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "inspector")
  }

  @MainActor
  private func openSettings(_ app: XCUIApplication) {
    element(app, "list.settings").tap()
    XCTAssertTrue(element(app, "settings.form").waitForAppearance(timeout: 10), "Settings")
    settle(1.5)
  }

  @MainActor
  private func openNewSession(_ app: XCUIApplication) {
    element(app, "list.newSession").tap()
    XCTAssertTrue(element(app, "newSession.sheet").waitForAppearance(timeout: 10), "New Session")
    settle(1)
  }

  /// Drags the agent list up by `points` and holds before lifting, so the list stops where the finger did.
  @MainActor
  private func scrollList(_ app: XCUIApplication, by points: CGFloat) {
    let list = element(app, "session.list")
    XCTAssertTrue(list.waitForAppearance(timeout: 10), "agent list")
    let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
    start.press(
      forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -points)), withVelocity: .slow,
      thenHoldForDuration: 0.5)
    settle(1.5)
  }

  /// A fresh simulator shows the keyboard's slide-to-type tip once; the simulator's keyboard has no hide key, so the
  /// composer's own button hides it. That button stands only while the field has focus, so it is gone once the
  /// keyboard is down. A tap that lands while the keyboard (and the row with the button) is still moving leaves the
  /// keyboard up, so the button gets up to three taps, each after its frame stands still.
  @MainActor
  private func hideKeyboard(_ app: XCUIApplication) {
    let tip = app.buttons["Continue"]
    if tip.waitForAppearance(timeout: 1) { tip.tap() }
    let hide = element(app, "composer.hideKeyboard")
    for _ in 0..<3 where app.keyboards.firstMatch.exists || hide.exists {
      if tip.exists { tip.tap() }
      if hide.exists {
        DemoServer.waitUntilStill(hide)
        if hide.isHittable {
          hide.tap()
        } else {
          hide.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        _ = hide.waitForDisappearance(timeout: 3)
      }
      DemoServer.hideKeyboard(app)
      if app.keyboards.firstMatch.waitForDisappearance(timeout: 5) { break }
    }
  }

  /// Writes `<name>.png`. With `RAROG_SCREENSHOT_SYNC=1` the Mac side takes it on request (the landscape iPad
  /// screenshot of XCUITest comes out rotated and cut), and no answer fails the test instead of saving that image.
  @MainActor
  private func shot(_ app: XCUIApplication, _ name: String) throws {
    // The phone raises its keyboard (and once its slide-to-type tip) a moment after a session opens.
    if !pad {
      hideKeyboard(app)
      settle(1)
    }
    let file = directory.appending(path: "\(name).png")
    // An old file would pass for the answer.
    try? FileManager.default.removeItem(at: file)
    guard ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_SYNC"] == "1" else {
      try XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
      return
    }
    let request = file.appendingPathExtension("request")
    try Data().write(to: request)
    for _ in 0..<80 where !FileManager.default.fileExists(atPath: file.path) { settle(0.25) }
    guard FileManager.default.fileExists(atPath: file.path) else {
      // The request goes, so a late Mac side does not save a later screen under this name.
      try? FileManager.default.removeItem(at: request)
      XCTFail("no answer from scripts/ios-shots.sh for \(name).png")
      return
    }
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  /// Time for a presentation animation to end.
  private func settle(_ seconds: TimeInterval = 1) {
    Thread.sleep(forTimeInterval: seconds)
  }
}
