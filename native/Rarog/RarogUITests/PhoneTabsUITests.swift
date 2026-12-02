import XCTest

/// Pasek zakładek na iPhonie. W stosie (`compact`) wejście z listy wpycha ekran sesji, więc pasek powstaje od nowa.
/// The bar's row scrolls sideways on the phone; only the current session is a tab and the project's other sessions
/// stand behind the siblings chip. The test finds the tabs, the chip and "+" inside that scrolling row through the
/// accessibility tree, as VoiceOver does, and with the demo's short row the current tab with its "×", the chip and "+"
/// stand whole on the screen, also with sessions added by "+". The demo has no live terminals: every terminal as a tab
/// and the scroll to the current tab are covered by `TabTokensTests.phoneKeepsEveryTerminal` and
/// `ProjectTabBarTests+Scroll.swift`.
final class PhoneTabsUITests: XCTestCase {
  private let project = "demo-willow"
  private let first = "demo-willow-parser"

  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testCurrentTabVisibleAfterEnteringFromList() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else {
      throw XCTSkip("stos lista → szczegół jest na iPhonie; iPad trzyma listę obok szczegółu")
    }
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "lista sesji")
    DemoServer.hideKeyboard(app)

    enter(app, project)
    let add = element(app, "tabs.add")
    XCTAssertTrue(add.waitForAppearance(timeout: 10), "pasek zakładek")
    // One session more, if the demo has a free pane: the old current tab goes behind the chip, the bar stays whole.
    if let created = DemoServer.addSessionFromPlus(app) {
      DemoServer.hideKeyboard(app)
      assertBarWhole(app, String(created.dropFirst("tab.".count)))
      // The test's own session goes with two presses of its "×" (the demo's pane ceiling).
      let close = element(app, "header.close")
      close.tap()
      close.tap()
      XCTAssertTrue(element(app, created).waitForDisappearance(timeout: 10), "the test's own session closed")
    }
    back(app)
    XCTAssertTrue(DemoServer.listShown(app), "lista po „wstecz”")

    // The oldest and the youngest seed of the project: each stands whole as the current tab, the other behind the chip.
    for id in [first, project, first] {
      enter(app, id)
      assertBarWhole(app, id)
      back(app)
      XCTAssertTrue(DemoServer.listShown(app), "lista po „wstecz”")
    }
  }

  // MARK: - Pomocnicze

  /// The current tab whole on the screen and selected, the only session tab; the siblings chip and "+" after it, also
  /// whole on the screen.
  @MainActor
  private func assertBarWhole(_ app: XCUIApplication, _ id: String) {
    let tab = element(app, "tab.\(id)")
    XCTAssertTrue(wait(8) { tab.exists && tab.isSelected }, "zakładka \(id) bieżąca")
    DemoServer.waitUntilStill(tab)
    let sessions = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'tab.' AND NOT identifier BEGINSWITH 'tab.term.'"))
    XCTAssertEqual(sessions.count, 1, "\(id): only the current session is a tab")
    let close = element(app, "header.close")
    let frame = close.exists && close.frame.minX >= tab.frame.maxX - 1 ? tab.frame.union(close.frame) : tab.frame
    let chip = element(app, "tabs.siblings")
    let add = element(app, "tabs.add").frame
    let width = app.frame.width
    print(String(format: "zakładki: %@ od %.1f do %.1f pt, chip do %.1f, „+” do %.1f (ekran %.1f)",
                 id, frame.minX, frame.maxX, chip.frame.maxX, add.maxX, width))
    XCTAssertGreaterThanOrEqual(frame.minX, 0, "\(id): lewa krawędź na ekranie (\(frame))")
    XCTAssertTrue(chip.exists, "\(id): the project's other sessions behind the chip")
    XCTAssertGreaterThanOrEqual(chip.frame.minX, frame.maxX - 0.5, "\(id): the chip after the current tab")
    XCTAssertLessThanOrEqual(add.maxX, width + 0.5, "\(id): “+” on the screen at the end of the demo's short row")
  }

  @MainActor
  private func enter(_ app: XCUIApplication, _ id: String) {
    DemoServer.hideKeyboard(app)
    let row = DemoServer.reveal(app, id)
    XCTAssertTrue(row.waitForAppearance(timeout: 10), "wiersz \(id)")
    row.tap()
  }

  /// Systemowy „wstecz” w pasku nawigacji szczegółu (pierwszy przycisk paska, jak w `PhoneTerminalUITests`).
  @MainActor
  private func back(_ app: XCUIApplication) {
    DemoServer.hideKeyboard(app)
    let button = app.navigationBars.buttons.element(boundBy: 0)
    XCTAssertTrue(button.waitForAppearance(timeout: 5), "przycisk „wstecz”")
    button.tap()
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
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
}
