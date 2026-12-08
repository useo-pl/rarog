import XCTest

/// The session list's search, New Session and Settings: on a folded foldable (the `iPhone Duo` simulator, folded by
/// default) they stand in the system strip on the trailing edge, right of the list's filter row, one under the other,
/// after the menu of "AGENTS (N)", and the filter row stands in the navigation bar's row in the title's place;
/// elsewhere they stand in the list's navigation bar, in one row with "AGENTS (N)", and the filter row under it.
/// Either way each opens what it opens: the session search window, the New Session sheet and Settings, and the title's
/// menu chooses the Active only mode. With `RAROG_SCREENSHOT_DIR` set the list goes there as
/// `list-strip-items-<model>.png`.
final class ListStripItemsUITests: XCTestCase {
  private static let ids = ["list.search", "list.newSession", "list.settings"]

  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testListButtonsStandInStripOrBar() throws {
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "the session list")
    DemoServer.hideKeyboard(app)
    let title = element(app, "list.title")
    let inbox = element(app, "list.inbox")
    XCTAssertTrue(title.waitForAppearance(timeout: 10) && inbox.waitForAppearance(timeout: 10), "title and Inbox")
    let buttons = Self.ids.map { element(app, $0) }
    for button in buttons {
      XCTAssertTrue(waitOnTop(button, timeout: 10), "\(button.identifier) reachable")
      // One copy only: a leftover in the other bar would hide behind `firstMatch`.
      XCTAssertEqual(
        app.descendants(matching: .any).matching(identifier: button.identifier).count, 1,
        "one \(button.identifier)")
    }
    sleep(1)
    let window = app.windows.firstMatch.frame
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "device"
    keep(app, "list-strip-items-\(model)")

    if strip(app) {
      // The filter row keeps the safe area, so its Inbox circle ends before the strip; the strip's items stand right
      // of it, inside the screen, from the top down: the title's menu first, then the bar's order.
      let items = [title] + buttons
      XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "list.title").count, 1, "one title menu")
      for item in items {
        let frame = item.frame
        XCTAssertGreaterThanOrEqual(frame.minX, inbox.frame.maxX, "\(item.identifier) in the strip: \(frame)")
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX + 0.5, "\(item.identifier) on screen: \(frame)")
      }
      for (upper, lower) in zip(items, items.dropFirst()) {
        XCTAssertLessThanOrEqual(
          upper.frame.maxY, lower.frame.minY + 0.5, "\(upper.identifier) above \(lower.identifier)")
      }
      // The filter row and Inbox stand in the navigation bar's row, where the title stood, with no title text left in
      // the bar, 12 pt from the screen's leading edge; the cards start right under the row.
      let filter = element(app, "list.filter")
      let bar = app.navigationBars.containing(.any, identifier: "list.filter").firstMatch
      XCTAssertTrue(bar.exists, "the filter row in the list's navigation bar")
      for control in [filter, inbox] {
        XCTAssertGreaterThanOrEqual(control.frame.minY, bar.frame.minY - 0.5, "\(control.identifier) in the bar")
        XCTAssertLessThan(control.frame.minY, bar.frame.maxY, "\(control.identifier) in the bar's row: \(bar.frame)")
      }
      print("strip layout: window \(window), bar \(bar.frame), filter \(filter.frame), inbox \(inbox.frame)")
      XCTAssertEqual(filter.frame.minX - window.minX, 12, accuracy: 1, "the row's leading edge: \(filter.frame)")
      let card = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'project.'"))
        .firstMatch
      XCTAssertTrue(card.exists, "a project card")
      XCTAssertLessThan(card.frame.minY - filter.frame.maxY, 24, "the first card under the row: \(card.frame)")
      // The system minimizes a bar beside the strip on a scroll down; this one stays, with the row in it.
      let rowTop = filter.frame.minY
      element(app, "session.list").swipeUp(velocity: .slow)
      sleep(1)
      XCTAssertTrue(filter.exists && filter.isHittable, "the filter row stays while the list scrolls")
      XCTAssertEqual(filter.frame.minY, rowTop, accuracy: 1, "the row where it stood: \(filter.frame)")
      keep(app, "list-strip-scrolled-\(model)")
      element(app, "session.list").swipeDown(velocity: .fast)
    } else {
      // The navigation bar's row: level with the title, after it, inside the screen.
      for button in buttons {
        let frame = button.frame
        XCTAssertEqual(frame.midY, title.frame.midY, accuracy: 4, "\(button.identifier) in the bar's row: \(frame)")
        XCTAssertGreaterThan(frame.minX, title.frame.maxX, "\(button.identifier) after the title: \(frame)")
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX + 0.5, "\(button.identifier) on screen: \(frame)")
      }
    }

    // The search last: its field takes the on-screen keyboard, and while the window stands the app never reports its
    // animations complete, so every later step would wait a minute.
    buttons[1].tap()
    let sheet = element(app, "newSession.sheet")
    XCTAssertTrue(sheet.waitForAppearance(timeout: 10), "New Session opens its sheet")
    element(app, "newSession.cancel").tap()
    XCTAssertTrue(sheet.waitForDisappearance(timeout: 10), "the sheet closes")
    DemoServer.hideKeyboard(app)

    XCTAssertTrue(waitOnTop(buttons[2], timeout: 5), "Settings reachable again")
    buttons[2].tap()
    let form = element(app, "settings.form")
    XCTAssertTrue(form.waitForAppearance(timeout: 10), "Settings open")
    DemoServer.dismissSheet(app, form)
    XCTAssertTrue(form.waitForDisappearance(timeout: 5), "Settings close")

    XCTAssertTrue(waitOnTop(buttons[0], timeout: 5), "the magnifier reachable again")
    buttons[0].tap()
    let search = element(app, "search.window")
    XCTAssertTrue(search.waitForAppearance(timeout: 5), "the magnifier opens the session search")
    keep(app, "list-strip-search-\(model)")
    // Cancel closes it without a jump (on the folded Duo the window's rows reach the top of the screen, so a tap above
    // it would open a session); back on the list, with the keyboard down, the three stand where they stood.
    element(app, "search.cancel").tap()
    XCTAssertTrue(search.waitForDisappearance(timeout: 5), "Cancel closes the search")
    DemoServer.hideKeyboard(app)
    keep(app, "list-strip-after-search-\(model)")
    XCTAssertTrue(DemoServer.listShown(app, timeout: 5), "the list again")
    for button in buttons {
      XCTAssertTrue(waitOnTop(button, timeout: 5), "after the search \(button.identifier) reachable")
    }
    app.terminate()
  }

  /// The title's menu (the strip's first item on the folded Duo, the bar's title elsewhere) chooses the Active only
  /// mode: the idle session leaves the list and the menu's label says the mode; All Sessions brings the session back.
  @MainActor
  func testTitleMenuChoosesActiveOnly() async throws {
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let idle = try await control.create("idle", label: "Idle row")
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "the session list")
    DemoServer.hideKeyboard(app)
    let title = element(app, "list.title")
    XCTAssertTrue(waitOnTop(title, timeout: 10), "the title's menu reachable")
    if strip(app) {
      let inbox = element(app, "list.inbox")
      XCTAssertGreaterThanOrEqual(title.frame.minX, inbox.frame.maxX, "the menu in the strip: \(title.frame)")
      XCTAssertLessThan(title.frame.maxY, element(app, "list.search").frame.minY + 0.5, "the menu first")
    }
    XCTAssertTrue(DemoServer.reveal(app, idle).exists, "the idle session on the list")

    title.tap()
    let active = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tylko aktywne")).firstMatch
    XCTAssertTrue(active.waitForAppearance(timeout: 5), "the Active Only option")
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "device"
    keep(app, "list-strip-menu-\(model)")
    active.tap()
    XCTAssertTrue(wait("label BEGINSWITH 'Aktywne, '", title), "the mode's label: \(title.label)")
    XCTAssertTrue(DemoServer.row(app, idle).waitForDisappearance(timeout: 5), "the idle session leaves the list")

    title.tap()
    let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Wszystkie sesje")).firstMatch
    XCTAssertTrue(all.waitForAppearance(timeout: 5), "the All Sessions option")
    all.tap()
    XCTAssertTrue(wait("label BEGINSWITH 'Agenci ('", title), "all sessions again: \(title.label)")
    XCTAssertTrue(DemoServer.reveal(app, idle).exists, "the idle session is back")
    app.terminate()
    try await control.reset()
  }

  // MARK: - Helpers

  private func wait(_ format: String, _ object: Any, timeout: TimeInterval = 10) -> Bool {
    let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: object)
    return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
  }

  /// The folded iPhone Duo is the one simulator whose list stands alone beside a vertical bar. Unfolded in portrait it
  /// has no vertical bar; unfolded in landscape the list stands in a column beside the session, where its buttons
  /// keep the navigation bar's row.
  @MainActor
  private func strip(_ app: XCUIApplication) -> Bool {
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
    return model == "iPhone19,4" && app.frame.width < 600
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  @MainActor
  private func waitOnTop(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !(element.exists && element.isHittable) {
      guard Date() < deadline else { return false }
      RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }
    return true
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
