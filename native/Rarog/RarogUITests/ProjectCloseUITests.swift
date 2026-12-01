import XCTest

/// Close Project on the demo: the alert of the "⋯" menu over a project with one agent, then the project's card without
/// agents once that agent's pane is closed (the demo keeps the project open). Screenshots for visual review: the test
/// writes `close-project-alert-<device>.png` and `close-project-empty-card-<device>.png` to `RAROG_SCREENSHOT_DIR` and
/// is skipped without it. The iPad stands in landscape; with `RAROG_SCREENSHOT_SYNC=1` the Mac side takes its
/// screenshots (`scripts/zrzut-ipad.sh`). The demo server has no project close route, so the test cancels the alert
/// instead of confirming it.
final class ProjectCloseUITests: XCTestCase {
  /// A project of its own with one session, so closing that session leaves the card without agents.
  private static let project = "/Users/demo/Projects/oak"
  private var directory: URL!
  private var startOrientation: UIDeviceOrientation?

  private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }

  override func setUpWithError() throws {
    continueAfterFailure = true
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else {
      throw XCTSkip("no RAROG_SCREENSHOT_DIR: screenshots are taken by hand, outside the gate")
    }
    directory = URL(filePath: path, directoryHint: .isDirectory)
    if UIDevice.current.userInterfaceIdiom == .pad {
      startOrientation = XCUIDevice.shared.orientation
      XCUIDevice.shared.orientation = .landscapeLeft
    }
  }

  override func tearDown() {
    if let startOrientation, startOrientation != XCUIDevice.shared.orientation {
      XCUIDevice.shared.orientation = startOrientation
    }
    super.tearDown()
  }

  @MainActor
  func testScreensAlertAndEmptyCard() async throws {
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let id = try await control.create("idle", label: "Close demo", cwd: Self.project)
    let app = DemoServer.launch(port: port)
    addTeardownBlock { @MainActor in app.terminate() }
    DemoServer.pair(app)
    DemoServer.hideKeyboard(app)

    // The alert: one agent, nobody working, no terminal in the demo.
    XCTAssertTrue(DemoServer.revealProject(app, "oak").exists, "the card of oak")
    let close = DemoServer.headerMoreItem(app, project: "oak", item: "close", label: "Zamknij projekt")
    XCTAssertTrue(close.waitForAppearance(timeout: 5), "Close Project in the \"⋯\" menu")
    close.tap()
    let cancel = app.descendants(matching: .any)["projectClose.cancel"].firstMatch
    XCTAssertTrue(cancel.waitForAppearance(timeout: 10), "the alert before the close")
    XCTAssertTrue(
      app.staticTexts["Zamkniesz 1 agenta. Projekt zniknie z listy."].exists, "the alert counts the agent")
    sleep(1)
    try shot(app, "close-project-alert-\(device)")
    cancel.tap()
    XCTAssertTrue(cancel.waitForDisappearance(timeout: 5), "Cancel closes the alert")

    // The card without agents: the session's pane closes with two presses of "×", the project stays open.
    DemoServer.reveal(app, id).tap()
    let closePane = app.descendants(matching: .any)["header.close"].firstMatch
    XCTAssertTrue(closePane.waitForAppearance(timeout: 10), "the session's \"×\"")
    closePane.tap()
    closePane.tap()
    XCTAssertTrue(DemoServer.row(app, id).waitForDisappearance(timeout: 10), "the session is gone")
    let header = DemoServer.revealProject(app, "oak")
    XCTAssertTrue(header.waitForAppearance(timeout: 10), "the card stays after its last agent")
    let value = header.value as? String
    XCTAssertEqual(value, "brak agentów", "the card says no agents")
    sleep(1)
    try shot(app, "close-project-empty-card-\(device)")
  }

  @MainActor
  private func shot(_ app: XCUIApplication, _ name: String) throws {
    let screenshot = app.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    let file = directory.appending(path: "\(name).png")
    // A landscape iPad screenshot from XCUITest comes out rotated and cut on the iOS 27 simulator: with
    // `RAROG_SCREENSHOT_SYNC=1` the Mac side (`scripts/ios-shots.sh`) takes it on a `<file>.request`. An old file
    // would pass for the answer, so it goes first.
    try? FileManager.default.removeItem(at: file)
    if ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_SYNC"] == "1" {
      let request = file.appendingPathExtension("request")
      try Data().write(to: request)
      for _ in 0..<80 where !FileManager.default.fileExists(atPath: file.path) { usleep(250_000) }
      if FileManager.default.fileExists(atPath: file.path) { return }
      // No answer: the request goes, so a late Mac side does not save a later screen under this name.
      try? FileManager.default.removeItem(at: request)
    }
    try screenshot.pngRepresentation.write(to: file)
  }
}
