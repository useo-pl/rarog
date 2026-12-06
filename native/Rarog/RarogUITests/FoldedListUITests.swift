import XCTest

/// The session list on a folded foldable (the `iPhone Duo` simulator, folded by default), whose system strip stands on
/// the trailing edge: the project cards run under the strip, and each project header's three buttons stay in reach
/// left of it. Where the cards and the buttons stand, `SessionListVerticalBarTests` checks; this test leaves the
/// screenshots `folded-list.png` and `folded-list-swipe.png` (an agent row swiped open) in `RAROG_SCREENSHOT_DIR` when
/// it is set. Elsewhere it is skipped.
final class FoldedListUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  /// Every project header on screen has its New Session, pop-up terminal and "⋯" in reach; a swiped agent row shows
  /// its close action in reach.
  @MainActor
  func testFoldedList() throws {
    try requireVerticalBar()
    let app = try launch()
    try requireStrip(app)
    let list = app.collectionViews["session.list"]
    XCTAssertTrue(list.waitForAppearance(timeout: 10), "the session list")
    sleep(1)
    keep(app, "folded-list")
    let names = projectNames(app)
    XCTAssertFalse(names.isEmpty, "the list shows project headers")
    for name in names {
      for id in ["tree.new.\(name)", "tree.terminal.\(name)", "tree.more.\(name)"] {
        XCTAssertTrue(app.buttons[id].isHittable, "\(id) in reach: \(app.buttons[id].frame)")
      }
    }

    // A slow drag of 110 pt with a hold, as in `ListUITests`: a flick would pass the full-swipe threshold and close it.
    let row = DemoServer.reveal(app, "demo-rarog")
    DemoServer.waitUntilStill(row)
    let frame = row.frame
    let start = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: frame.minX + frame.width * 0.6, dy: frame.midY))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -110, dy: 0)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
    let close = app.buttons["Zamknij panel w herdr"].firstMatch
    XCTAssertTrue(close.waitForAppearance(timeout: 5), "the swiped row's close action")
    sleep(1)
    keep(app, "folded-list-swipe")
    XCTAssertTrue(close.isHittable, "the close action in reach: \(close.frame)")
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
  private func launch() throws -> XCUIApplication {
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "the session list")
    DemoServer.hideKeyboard(app)
    return app
  }

  /// The project names with a header in the list's upper part, clear of the jump pill and the footer card that float
  /// over its bottom, from the header elements' identifiers (`project.<name>`).
  @MainActor
  private func projectNames(_ app: XCUIApplication) -> [String] {
    let headers = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'project.'"))
    return headers.allElementsBoundByIndex.compactMap { header in
      guard header.isHittable, header.frame.maxY < app.frame.height * 0.6 else { return nil }
      return String(header.identifier.dropFirst("project.".count))
    }
  }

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
}
