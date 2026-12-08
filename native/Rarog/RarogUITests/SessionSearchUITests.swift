import UIKit
import XCTest

/// The session search window against the demo server. Cmd+K opens it over every project with the field taking the
/// keyboard: typing filters, Return opens the selected row's tab. A tap on the current tab opens the same window,
/// the recently visited sessions first. The siblings chip opens it scoped to the tab's project under the tab bar, in
/// the order of the bar with the Cmd keys. The tests read the order from the window and the bar, not from fixed ids,
/// so the demo's content does not pin them. On the iPad the hardware keyboard is faked
/// (`RAROG_UI_TEST_HW_KEYBOARD`), so the window takes it the same way on every simulator. The simulator delivers
/// neither Esc nor Return to a screen without a text field (`native/Rarog/docs/tests.md`, "Tests"): those keys over
/// the window's invisible receiver are checked by `SessionSearchUIKitTests`.
final class SessionSearchUITests: XCTestCase {
  /// Sessions the demo always has; demo-rarog shares its project with another session.
  private let visits = ["demo-willow", "demo-data-loader", "demo-rarog"]
  private let keyboard = ["RAROG_UI_TEST_HW_KEYBOARD": "1"]
  /// Letters a demo session of another project than demo-rarog's matches ("import CSV", "CSV import").
  private let query = "csv"

  override func setUp() {
    continueAfterFailure = false
  }

  /// Cmd+K over a session opens the window over every project with the caret in the field; letters filter the rows,
  /// Return opens the top row's tab, in another project. A second Cmd+K closes the window it opened.
  @MainActor
  func testCommandSTypeAndReturnJumps() throws {
    let port = try DemoServer.requirePort()
    let app = try launchPad(port: port, environment: keyboard)
    let home = visits[2]
    open(app, home)
    let window = element(app, "search.window")
    app.typeKey("k", modifierFlags: .command)
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "Cmd+K opens the window")
    XCTAssertEqual(window.frame.midX, app.frame.midX, accuracy: 2, "Cmd+K: centred across the app window")
    XCTAssertFalse(element(app, "search.scope").exists, "Cmd+K searches every project: no scope chip")
    let all = rows(app)
    XCTAssertGreaterThan(all.count, barTabs(app).count, "the rows of every project, not only the bar's")

    // Hardware key presses, like the faked keyboard: the on-screen keyboard of the simulator would type through its
    // own text input instead.
    for letter in query { app.typeKey(String(letter), modifierFlags: []) }
    let field = element(app, "search.field")
    XCTAssertTrue(wait(5) { field.value as? String == self.query }, "the letters go to the search field")
    XCTAssertTrue(wait(5) { !self.rows(app).isEmpty && self.rows(app).count < all.count }, "the letters filter")
    let top = try XCTUnwrap(rows(app).first)
    XCTAssertNotEqual(top, home, "the match is in another project")
    XCTAssertTrue(rowSelected(app, top), "the selection on the top row")
    snapshot(app, "ipad-global")
    // Return typed into the field. A hardware Return from `typeKey` did not reach the window's confirm on the
    // simulator while its on-screen keyboard stood; the key command path is covered by `SessionSearchUIKitTests`.
    field.typeText("\n")
    XCTAssertTrue(window.waitForDisappearance(timeout: 5), "Return closes the window with the jump")
    XCTAssertTrue(selected(app, top), "Return opens the matched tab")

    settle(1)
    app.typeKey("k", modifierFlags: .command)
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "Cmd+K again")
    XCTAssertEqual(element(app, "search.field").value as? String ?? "", "", "a new opening starts with an empty field")
    app.typeKey("k", modifierFlags: .command)
    XCTAssertTrue(window.waitForDisappearance(timeout: 5), "a second Cmd+K closes the window")
    XCTAssertTrue(selected(app, top), "no jump")
  }

  /// The siblings chip opens the project's window under the tab bar: 340 pt wide, the chip above it, the scope chip,
  /// the project's tabs with the Cmd key of each in the order of the command menu, the current one selected. The
  /// window stays (neither the presentation gate nor its own watch takes it for a sheet); the arrows move the
  /// selection; Cmd+digit of another row closes the window and opens that row's tab; the chip beside that tab opens
  /// the window again, and a tap on a row opens its tab.
  @MainActor
  func testChipOpensProjectWindowUnderTheBar() throws {
    let port = try DemoServer.requirePort()
    let app = try launchPad(port: port, environment: keyboard)
    let home = visits[2]
    open(app, home)
    let chip = element(app, "tabs.siblings")
    XCTAssertTrue(chip.waitForAppearance(timeout: 5), "the project of \(home) has other sessions behind the chip")

    chip.tap()
    let window = element(app, "search.window")
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "the chip opens the project's window")
    assertUnderBar(app, window, chip: chip)
    XCTAssertTrue(element(app, "search.scope").exists, "the scope chip names the project")
    let shown = rows(app)
    XCTAssertGreaterThanOrEqual(shown.count, 2, "the project's tabs: \(shown)")
    let current = try XCTUnwrap(shown.firstIndex(of: home), "the current tab is a row: \(shown)")
    let keys = shown.map { element(app, "search.row.\($0)").value as? String ?? "" }
    let menuKeys = shown.indices.map { "⌘\($0 + 1)" }
    XCTAssertEqual(keys, menuKeys, "the Cmd keys of the rows in the bar's order")
    XCTAssertTrue(rowSelected(app, home), "the selection starts on the current tab")
    snapshot(app, "ipad-project-window")
    settle(1.5)
    XCTAssertTrue(window.exists, "the window stays")
    // The window's keys reach it through its key commands (a real key press, not the UIKit test's chain walk).
    let below = shown[(current + 1) % shown.count]
    app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: [])
    XCTAssertTrue(rowSelected(app, below), "down arrow moves the selection")
    app.typeKey(XCUIKeyboardKey.upArrow, modifierFlags: [])
    XCTAssertTrue(rowSelected(app, home), "up arrow moves it back")
    XCTAssertTrue(selected(app, home), "the screen under the window stays")
    let other = current == 0 ? 1 : 0
    app.typeKey(String(other + 1), modifierFlags: .command)
    XCTAssertTrue(window.waitForDisappearance(timeout: 5), "the tab shortcut Cmd+digit closes the window")
    XCTAssertTrue(selected(app, shown[other]), "the row with that key opens")

    settle(1)
    chip.tap()
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "the chip beside the other tab opens the window")
    assertUnderBar(app, window, chip: chip)
    XCTAssertEqual(rows(app), shown, "the same tabs from the other tab")
    element(app, "search.row.\(home)").tap()
    XCTAssertTrue(window.waitForDisappearance(timeout: 5))
    XCTAssertTrue(selected(app, home), "a tap on a row opens its tab")
  }

  /// The chip opens the project's window without a keyboard; a tap outside closes it without a jump; opened again,
  /// a tap on a row jumps.
  @MainActor
  func testTapWithoutKeyboardOutsideClosesRowJumps() throws {
    let port = try DemoServer.requirePort()
    let app = try launchPad(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    let home = visits[2]
    open(app, home)
    let window = element(app, "search.window")
    let chip = element(app, "tabs.siblings")
    XCTAssertTrue(chip.waitForAppearance(timeout: 5), "the siblings chip")
    chip.tap()
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "the chip opens the window")
    let target = try XCTUnwrap(rows(app).first { $0 != home }, "another tab in the project of \(home)")
    XCTAssertEqual(element(app, "search.row.\(target)").value as? String ?? "", "", "no Cmd keys without a keyboard")
    closeOutside(app, window)
    XCTAssertTrue(selected(app, home), "no jump")
    settle(1)
    chip.tap()
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "the chip opens it again")
    element(app, "search.row.\(target)").tap()
    XCTAssertTrue(window.waitForDisappearance(timeout: 5))
    XCTAssertTrue(selected(app, target), "a tap on a row jumps at once")
  }

  /// A tap on the current tab without a hardware keyboard opens the window over every project, centred and without
  /// the on-screen keyboard: the sessions visited on this device first, the newest first, so the tab on screen
  /// stands on top and the selection on the session visited before it.
  @MainActor
  func testCurrentTabOpensGlobalRecentFirst() throws {
    let port = try DemoServer.requirePort()
    let app = try launchPad(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    for id in visits { open(app, id) }
    let home = visits[2]
    element(app, "tab.\(home)").tap()
    let window = element(app, "search.window")
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "a tap on the current tab opens the window")
    XCTAssertEqual(window.frame.midX, app.frame.midX, accuracy: 2, "centred across the app window")
    XCTAssertFalse(element(app, "search.scope").exists, "every project: no scope chip")
    XCTAssertEqual(Array(rows(app).prefix(3)), Array(visits.reversed()), "the newest visit first")
    XCTAssertTrue(rowSelected(app, visits[1]), "the selection on the session visited before")
    settle(0.5)
    XCTAssertFalse(app.keyboards.element.exists, "the tap brings up no on-screen keyboard")
    closeOutside(app, window)
    XCTAssertTrue(selected(app, home), "no jump")
  }

  /// While a sheet is open the gate keeps the window shut, also for Cmd+K; after the sheet closes a tap on the current
  /// tab opens it.
  @MainActor
  func testSilentUnderSheet() throws {
    let port = try DemoServer.requirePort()
    let app = try launchPad(port: port, environment: keyboard)
    let home = visits[2]
    open(app, home)
    let newSession = element(app, "list.newSession")
    XCTAssertTrue(newSession.waitForAppearance(timeout: 10), "New Session on the list bar")
    newSession.tap()
    let sheet = element(app, "newSession.sheet")
    XCTAssertTrue(sheet.waitForAppearance(timeout: 10), "the New Session sheet")
    app.typeKey("k", modifierFlags: .command)
    settle(1)
    XCTAssertFalse(element(app, "search.window").exists, "no window under a sheet")
    element(app, "newSession.cancel").tap()
    XCTAssertTrue(sheet.waitForDisappearance(timeout: 10))
    XCTAssertTrue(selected(app, home), "no jump")
    settle(1)
    element(app, "tab.\(home)").tap()
    let window = element(app, "search.window")
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "the gate opens after the sheet closes")
    closeOutside(app, window)
    XCTAssertTrue(selected(app, home), "no jump")
  }

  /// The phone: the magnifier on the list opens the window with the field at the bottom, right above the on-screen
  /// keyboard, and the rows above it; the best match stands nearest the field. Return of the keyboard opens it.
  @MainActor
  func testPhoneFieldAboveKeyboardBestMatchNearest() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else {
      throw XCTSkip("the field at the bottom is the phone's layout")
    }
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    let magnifier = element(app, "list.search")
    XCTAssertTrue(magnifier.waitForAppearance(timeout: 10), "the magnifier on the list")
    magnifier.tap()
    let window = element(app, "search.window")
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "the magnifier opens the window")
    let field = element(app, "search.field")
    XCTAssertTrue(wait(5) { app.keyboards.firstMatch.exists }, "the field takes the on-screen keyboard")
    // A fresh simulator shows the keyboard's slide-to-type tip over the keys once.
    let tip = app.buttons["Continue"]
    if tip.waitForAppearance(timeout: 2) { tip.tap() }
    app.typeText(query)
    XCTAssertTrue(wait(5) { field.value as? String == self.query }, "the letters go to the search field")
    XCTAssertTrue(wait(5) { !self.rows(app).isEmpty }, "rows match")
    settle(0.5)
    snapshot(app, "iphone-global")

    let keys = app.keyboards.firstMatch.frame
    XCTAssertLessThanOrEqual(field.frame.maxY, keys.minY + 1, "the field above the keyboard: \(field.frame), \(keys)")
    // Right above it: only the key hints and the window's margin between them, not the middle of the free space.
    XCTAssertLessThan(keys.minY - field.frame.maxY, 90, "the field right above the keyboard: \(field.frame), \(keys)")
    let shown = rows(app)
    let nearest = try XCTUnwrap(shown.last, "the row nearest the field")
    let lowest = element(app, "search.row.\(nearest)").frame
    XCTAssertLessThanOrEqual(lowest.maxY, field.frame.minY + 1, "the rows stand above the field")
    XCTAssertTrue(rowSelected(app, nearest), "the selection on the best match, nearest the field")
    app.typeText("\n")
    XCTAssertTrue(window.waitForDisappearance(timeout: 5), "Return closes the window with the jump")
    XCTAssertTrue(selected(app, nearest), "Return opens the best match")
  }

  /// The phone: the siblings chip opens the project's window under the tab bar with the field at its top, the rows
  /// under the field; a tap on a row opens its tab.
  @MainActor
  func testPhoneChipOpensWindowUnderTheBar() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else {
      throw XCTSkip("the phone's own layout; the iPad runs testChipOpensProjectWindowUnderTheBar")
    }
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    let home = visits[2]
    open(app, home)
    let chip = element(app, "tabs.siblings")
    XCTAssertTrue(chip.waitForAppearance(timeout: 5), "the project of \(home) has other sessions behind the chip")
    chip.tap()
    let window = element(app, "search.window")
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "the chip opens the project's window")
    assertUnderBar(app, window, chip: chip)
    let field = element(app, "search.field")
    let target = try XCTUnwrap(rows(app).first { $0 != home }, "another tab in the project of \(home)")
    let row = element(app, "search.row.\(target)")
    XCTAssertLessThan(field.frame.minY, row.frame.minY, "the field at the top, the rows under it")
    snapshot(app, "iphone-project-window")
    settle(1.5)
    XCTAssertTrue(window.exists, "the window stays")
    row.tap()
    XCTAssertTrue(window.waitForDisappearance(timeout: 5), "a tap on a row closes the window")
    XCTAssertTrue(selected(app, target), "a tap on a row opens its tab")
  }

  // MARK: - Helpers

  /// The project's window stands under the tab bar: its top edge a few points under the bar, the chip above it,
  /// 340 pt wide.
  @MainActor
  private func assertUnderBar(_ app: XCUIApplication, _ window: XCUIElement, chip: XCUIElement) {
    let bar = element(app, "tabs.bar").frame
    let frame = window.frame
    XCTAssertEqual(frame.minY, bar.maxY, accuracy: 8, "right under the bar: \(frame), bar \(bar)")
    XCTAssertEqual(frame.width, 340, accuracy: 1, "340 pt wide: \(frame)")
    if chip.exists {
      XCTAssertTrue(
        frame.minX <= chip.frame.midX && chip.frame.midX <= frame.maxX, "the chip above the window: \(chip.frame)")
    }
  }

  @MainActor
  private func launchPad(port: Int, environment: [String: String]) throws -> XCUIApplication {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("an iPad test with the list beside a session") }
    let start = XCUIDevice.shared.orientation
    let back: UIDeviceOrientation = start.isValidInterfaceOrientation ? start : .portrait
    XCUIDevice.shared.orientation = .landscapeLeft
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = back }
    let app = DemoServer.launch(port: port, reset: true, environment: environment)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    // The first shortcut of a new app process does not reach the app on a simulator that already got a key from
    // XCUITest; any delivered key fixes it (`native/Rarog/docs/tests.md`, "Tests"). An idle right arrow on the list.
    app.typeKey(XCUIKeyboardKey.rightArrow, modifierFlags: [])
    return app
  }

  @MainActor
  private func open(_ app: XCUIApplication, _ id: String) {
    DemoServer.hideKeyboard(app)
    let row = DemoServer.reveal(app, id)
    XCTAssertTrue(row.waitForAppearance(timeout: 10), "row \(id)")
    row.tap()
    settle(0.8)
    DemoServer.hideKeyboard(app)
    XCTAssertTrue(selected(app, id), "session \(id) on screen")
  }

  /// A tap in the background above the window closes it without a jump.
  @MainActor
  private func closeOutside(_ app: XCUIApplication, _ window: XCUIElement) {
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)).tap()
    XCTAssertTrue(window.waitForDisappearance(timeout: 5), "a tap outside closes the window")
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  /// The session is on screen: its tab in the project bar is selected.
  @MainActor
  private func selected(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 8) -> Bool {
    wait(timeout) {
      let tab = self.element(app, "tab.\(id)")
      return tab.exists && tab.isSelected
    }
  }

  /// Tab ids on the project's tab bar (`tab.<id>`: a session id, `term.<id>` of a terminal), from the left.
  @MainActor
  private func barTabs(_ app: XCUIApplication) -> [String] {
    let prefix = "tab."
    let found = element(app, "tabs.bar").descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).allElementsBoundByIndex
    var seen: Set<String> = []
    return found.map { (id: String($0.identifier.dropFirst(prefix.count)), left: $0.frame.minX) }
      .sorted { $0.left < $1.left }
      .compactMap { seen.insert($0.id).inserted ? $0.id : nil }
  }

  /// Tab ids in the search window (`search.row.<id>`), from the top.
  @MainActor
  private func rows(_ app: XCUIApplication) -> [String] {
    let prefix = "search.row."
    let found = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).allElementsBoundByIndex
    var seen: Set<String> = []
    return found.map { (id: String($0.identifier.dropFirst(prefix.count)), top: $0.frame.minY) }
      .sorted { $0.top < $1.top }
      .compactMap { seen.insert($0.id).inserted ? $0.id : nil }
  }

  @MainActor
  private func rowSelected(_ app: XCUIApplication, _ id: String) -> Bool {
    wait(5) { self.element(app, "search.row.\(id)").isSelected }
  }

  @MainActor
  private func wait(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if condition() { return true }
      Thread.sleep(forTimeInterval: 0.2)
    }
    return condition()
  }

  private func settle(_ seconds: TimeInterval) {
    Thread.sleep(forTimeInterval: seconds)
  }

  @MainActor
  private func snapshot(_ app: XCUIApplication, _ name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = "search-\(name)"
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
