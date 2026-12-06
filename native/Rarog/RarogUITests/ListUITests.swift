import UIKit
import XCTest

/// Geometria listy sesji przeciw serwerowi demo (poprawki wyglądu z iPhone'a): nagłówek
/// w jednym wierszu paska, który nie zmienia wysokości przy przewijaniu, stopka limitów przy krawędzi
/// ekranu i równy panel limitów. Właściciel: lista.
final class ListUITests: XCTestCase {
  override func setUp() {
    // Każde zgłoszenie osobno: czerwony przebieg ma pokazać wszystkie rozjazdy naraz.
    continueAfterFailure = true
  }

  /// „Header za duży, powinien być w jednej linii z Tailscale; przy przewijaniu animacja haczy":
  /// pasek bez dużego tytułu ma stałą wysokość, a „AGENCI (N)" stoi w jednym wierszu z „Nową sesją".
  @MainActor
  func testHeaderIsOneLineAndKeepsHeightWhileScrolling() async throws {
    let port = try DemoServer.requirePort()
    // Larger text and an extra session: the list has to overflow the screen, otherwise the scroll bounces and
    // there is nothing to measure (the demo seeds alone need not overflow it).
    let control = DemoControl(port: port)
    try await control.reset()
    _ = try await control.create("idle", label: "M1 nagłówek")
    let app = DemoServer.makeApp()
    app.launchEnvironment["RAROG_UI_TEST_BASE_URL"] = "http://127.0.0.1:\(port)"
    app.launchEnvironment["RAROG_UI_TEST_RESET"] = "1"
    app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
    app.launch()
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "lista sesji")
    let newSession = element(app, "list.newSession")
    XCTAssertTrue(newSession.waitForAppearance(timeout: 5))
    let bar = app.navigationBars.containing(.any, identifier: "list.newSession").firstMatch
    XCTAssertTrue(bar.exists, "pasek listy")
    let list = element(app, "session.list")
    // Pierwszy wiersz na ekranie, nie konkretna sesja: w drzewie projekty stoją alfabetycznie, a przy dużym
    // piśmie komórek spoza ekranu nie ma w drzewie dostępności.
    let visible = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'session.' AND identifier != 'session.list'")).firstMatch
    XCTAssertTrue(visible.waitForAppearance(timeout: 5), "wiersz na ekranie")
    let first = element(app, visible.identifier)
    let barBefore = bar.frame
    let rowBefore = first.frame
    list.swipeUp(velocity: .slow)
    sleep(1)
    // Na iPadzie cała lista mieści się w kolumnie i nie ma czego przewijać; pasek mierzy się wtedy tylko
    // w spoczynku (duży tytuł zwijał się wyłącznie w stosie na iPhonie). Wiersz, który wyjechał poza ekran, zniknął
    // z drzewa dostępności — też przewinięcie; jego ramki się nie czyta.
    if !first.exists || first.frame.minY != rowBefore.minY {
      XCTAssertEqual(bar.frame.height, barBefore.height, accuracy: 0.5, "przewijanie nie zmienia wysokości paska")
      list.swipeDown(velocity: .fast)
      list.swipeDown(velocity: .fast)
    }

    let title = element(app, "list.title")
    XCTAssertTrue(title.waitForAppearance(timeout: 5), "„AGENCI (N)” w pasku listy")
    XCTAssertTrue(title.label.hasPrefix("Agenci ("), "czytnik słyszy zwykłą wielkość liter: \(title.label)")
    // The header is the button of its menu (the Active only mode); a plain text before it.
    XCTAssertTrue([.button, .other, .staticText].contains(title.elementType), "\(title.elementType)")
    XCTAssertEqual(title.frame.midY, newSession.frame.midY, accuracy: 4, "jeden wiersz z „Nową sesją”")
    XCTAssertLessThan(title.frame.maxX, newSession.frame.minX, "tytuł po lewej")
    XCTAssertLessThan(bar.frame.height, 70, "bez dużego tytułu pod paskiem: \(bar.frame)")
    app.terminate()
    try await control.reset()
  }

  /// The footer card floats over the list: its edges stand 10 pt from the column, its bottom 14 pt above
  /// the screen edge on iPad (18 pt on an iPhone with a 34 pt home indicator), and the list scrolls under it — the
  /// list reaches the bottom of the screen. There is no expanded panel any more. The card is not a control, so the
  /// test sees only its content (the VoiceOver element) and adds the card's padding.
  @MainActor
  func testUsageCardFloatsOverTheListEdge() throws {
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    let card = element(app, "list.usage")
    let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "27 procent"), object: card)
    XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 15), .completed, "demo numbers")
    let screen = app.windows.firstMatch.frame
    let column = element(app, "session.list").frame
    // `list.usage` is one static VoiceOver element, and its frame is the card's content: it sits inside the card's
    // padding (`ListFooterMetrics.cardPaddingSide` 6 pt, `cardPaddingBottom` 4 pt). Card edge = content edge + padding;
    // the content sits `contentDrop` (3 pt) lower in the bar.
    // On iPad the list stands beside the session in a box one screen inset (`ControlMetrics.Box.screenInset`, 8 pt)
    // from the window's edge; the inset is the column's safe area, so `session.list` still starts at the window edge.
    let box: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 8 : 0
    let side: CGFloat = box + 10 + 6
    let bottom: CGFloat = (UIDevice.current.userInterfaceIdiom == .pad ? 14 : 18) + 4 - 3
    XCTAssertEqual(screen.maxY - card.frame.maxY, bottom, accuracy: 1, "card above the screen edge: \(card.frame)")
    XCTAssertEqual(card.frame.minX - column.minX, side, accuracy: 1, "left edge: \(card.frame), column \(column)")
    // The content is as wide as its widest line, so on the right it may stop short of the padding, never past it.
    XCTAssertGreaterThanOrEqual(column.maxX - card.frame.maxX, side - box - 1, "right edge: \(card.frame), column \(column)")
    XCTAssertGreaterThanOrEqual(card.frame.height, 44, "card height")
    XCTAssertEqual(column.maxY, screen.maxY, accuracy: 1, "the list reaches the screen edge under the card")
    XCTAssertFalse(element(app, "list.usage.panel").exists, "no expanded panel")
  }

  /// On a phone the list bar's gear circle stands 12 pt from the screen's right edge, as on iPad from the list box's
  /// edge (`SessionListMetrics.headerGearMargin`): its target reaches half the 6 pt gap past the circle. The phone's
  /// bar ends its trailing item further from the edge than the iPad's column, so the group's shift differs; iPad is
  /// guarded by `SplitChromeUITests`. The Inbox circle in the filter row under it ends near the same line.
  @MainActor
  func testListBarGearTwelveFromTheEdgeOnPhone() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else {
      throw XCTSkip("phone list bar: iPad is covered by SplitChromeUITests")
    }
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    let settings = element(app, "list.settings")
    XCTAssertTrue(settings.waitForAppearance(timeout: 5), "Settings in the list bar")
    let window = app.windows.firstMatch.frame
    let list = element(app, "session.list").frame
    let inbox = element(app, "list.inbox")
    let title = element(app, "list.title")
    print("list bar (phone): window \(window), list \(list), gear target \(settings.frame), title \(title.frame)")
    // The gear's circle ends half the 6 pt gap inside its target.
    let gearEnd = settings.frame.maxX - 3
    XCTAssertEqual(
      window.maxX - settings.frame.maxX, 12 - 3, accuracy: 1, "gear 12 pt from the edge: \(settings.frame)")
    if inbox.exists {
      print("list bar (phone): gear circle ends \(window.maxX - gearEnd) pt from the edge, "
        + "Inbox \(inbox.frame) ends \(window.maxX - inbox.frame.maxX) pt from it")
      XCTAssertEqual(gearEnd, inbox.frame.maxX, accuracy: 3, "gear over the Inbox circle: \(inbox.frame)")
    }
    XCTAssertEqual(title.frame.minX - list.minX, 16, accuracy: 1, "title at the bar's leading inset: \(title.frame)")
    app.terminate()
  }

  /// Zamknięcie przesunięciem bez pytania i bez popovera: krótkie przesunięcie w lewo pokazuje czerwony przycisk, który
  /// zamyka od razu, a pełne przesunięcie zamyka bez stuknięcia — jak przełącznik „Przeczytane”. Sesje zakłada test
  /// (sterowanie demo); zasiewu nie zamyka.
  @MainActor
  func testSwipeClosesWithoutQuestion() async throws {
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    // Sterowanie demo trzyma jedną sesję testu naraz (`create` zamyka poprzednią), więc druga powstaje po
    // zamknięciu pierwszej, przy działającej apce.
    let tapped = try await control.create("idle", label: "Zamknij stuknięciem")
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "lista sesji")
    DemoServer.hideKeyboard(app)

    // Krótkie przesunięcie: czerwony przycisk, stuknięcie zamyka bez pytania.
    let first = DemoServer.reveal(app, tapped)
    XCTAssertTrue(first.exists, "sesja do zamknięcia stuknięciem")
    // A slow drag of 110 pt with a hold, not `swipeLeft()`: the icon-only pill is 80 pt wide, and the system swipe
    // flicks across most of the row, which passes the full-swipe threshold and closes the session at once.
    DemoServer.waitUntilStill(first)
    let short = first.frame
    let start = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: short.minX + short.width * 0.75, dy: short.midY))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -110, dy: 0)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
    let action = app.buttons["Zamknij panel w herdr"].firstMatch
    XCTAssertTrue(action.waitForAppearance(timeout: 5), "czerwony przycisk po przesunięciu")
    shot("przesuniecie")
    action.tap()
    XCTAssertTrue(first.waitForDisappearance(timeout: 10), "stuknięcie zamyka sesję")
    XCTAssertFalse(app.popovers.firstMatch.exists, "bez dymka z pytaniem")
    XCTAssertFalse(app.sheets.firstMatch.exists, "bez arkusza z pytaniem")

    // Pełne przesunięcie przez cały wiersz: zamyka bez stuknięcia.
    let swiped = try await control.create("idle", label: "Zamknij przesunięciem")
    XCTAssertTrue(DemoServer.row(app, swiped).waitForAppearance(timeout: 15), "druga sesja na liście")
    let second = DemoServer.reveal(app, swiped)
    XCTAssertTrue(second.exists, "sesja do zamknięcia przesunięciem")
    DemoServer.waitUntilStill(second)
    // Palec rusza z 3/4 wiersza, nie przy prawej krawędzi: na iPadzie kolumna listy kończy się 12 pt za wierszem
    // i start przy niej nie przesuwa wiersza (kolumna 300 pt).
    let row = second.frame
    let origin = app.coordinate(withNormalizedOffset: .zero)
    origin.withOffset(CGVector(dx: row.minX + row.width * 0.75, dy: row.midY)).press(
      forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: row.minX + 2, dy: row.midY)),
      withVelocity: .fast, thenHoldForDuration: 0)
    shot("pelne-przesuniecie")
    XCTAssertTrue(second.waitForDisappearance(timeout: 10), "pełne przesunięcie zamyka sesję: wiersz \(row)")
    XCTAssertFalse(app.popovers.firstMatch.exists, "bez dymka z pytaniem")
    XCTAssertFalse(app.sheets.firstMatch.exists, "bez arkusza z pytaniem")
  }

  /// The header opens the menu of the Active only mode: the option hides idle sessions, the header says how many stay
  /// of all of them, and the list's last row counts the hidden ones and brings them back. With
  /// `RAROG_SCREENSHOT_DIR` the test writes the list, the open menu and the mode with its last row there; on the iPad
  /// also the mode beside an open session.
  @MainActor
  func testActiveOnlyModeFromTheHeaderMenu() async throws {
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let idle = try await control.create("idle", label: "Idle row")
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    let phone = UIDevice.current.userInterfaceIdiom == .phone
    let title = element(app, "list.title")
    XCTAssertTrue(title.waitForAppearance(timeout: 5), "the list header")
    XCTAssertTrue(title.label.hasPrefix("Agenci ("), "the default mode: \(title.label)")
    sleep(1)
    if phone { save("iphone-lista", app) }

    title.tap()
    let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tylko aktywne")).firstMatch
    XCTAssertTrue(option.waitForAppearance(timeout: 5), "the Active Only option in the header menu")
    sleep(1)
    if phone { save("iphone-menu", app) }
    option.tap()
    XCTAssertTrue(wait("label BEGINSWITH 'Aktywne, '", title), "the mode's header: \(title.label)")
    XCTAssertTrue(DemoServer.row(app, idle).waitForDisappearance(timeout: 5), "the idle session leaves the list")
    let restore = DemoServer.revealElement(app, element(app, "list.idleHidden"))
    XCTAssertTrue(restore.exists, "the count row of hidden idle sessions")
    sleep(1)
    if phone {
      save("iphone-tylko-aktywne", app)
    } else {
      let open = app.descendants(matching: .any)
        .matching(NSPredicate(format: "identifier BEGINSWITH 'session.' AND identifier != 'session.list'")).firstMatch
      open.tap()
      XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "a session beside the list")
      DemoServer.hideKeyboard(app)
      sleep(2)
      print("list beside a session: \(element(app, "session.list").frame)")
      save("ipad-tylko-aktywne", app)
    }

    let back = DemoServer.revealElement(app, element(app, "list.idleHidden"))
    XCTAssertTrue(back.exists, "the count row before the tap")
    back.tap()
    XCTAssertTrue(wait("label BEGINSWITH 'Agenci ('", title), "all sessions again: \(title.label)")
    XCTAssertTrue(DemoServer.reveal(app, idle).exists, "the idle session is back")
    XCTAssertFalse(element(app, "list.idleHidden").exists, "no count row without the mode")
    app.terminate()
    try await control.reset()
  }

  /// Writes the screen as `<name>.png` to `RAROG_SCREENSHOT_DIR`, when set.
  @MainActor
  private func save(_ name: String, _ app: XCUIApplication) {
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else { return }
    let url = URL(filePath: path, directoryHint: .isDirectory).appending(path: "\(name).png")
    XCTAssertNoThrow(try app.screenshot().pngRepresentation.write(to: url), "screenshot \(name)")
  }

  private func wait(_ format: String, _ object: Any, timeout: TimeInterval = 10) -> Bool {
    let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: object)
    return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
  }

  /// Option+Cmd+1…4 reach the app menu and choose the filter segment at that position, as a tap does: a key the
  /// system kept for itself would leave the segment where it was.
  @MainActor
  func testOptionCommandDigitsChooseFilterSegment() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("a hardware keyboard test on the iPad") }
    let start = XCUIDevice.shared.orientation
    let back: UIDeviceOrientation = start.isValidInterfaceOrientation ? start : .portrait
    XCUIDevice.shared.orientation = .landscapeLeft
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = back }
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port, reset: true, environment: ["RAROG_UI_TEST_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    // The first shortcut of a new app process does not reach the app on a simulator that already got a key from
    // XCUITest; any delivered key fixes it (`native/Rarog/docs/tests.md`, "Tests"). An idle right arrow on the list.
    app.typeKey(XCUIKeyboardKey.rightArrow, modifierFlags: [])
    let all = element(app, "list.filter.all")
    let working = element(app, "list.filter.working")
    XCTAssertTrue(all.waitForAppearance(timeout: 10) && all.isSelected, "the app starts on All")
    app.typeKey("3", modifierFlags: [.option, .command])
    XCTAssertTrue(
      working.wait(for: \.isSelected, toEqual: true, timeout: 5), "Option+Cmd+3 chooses the third segment, Working")
    app.typeKey("1", modifierFlags: [.option, .command])
    XCTAssertTrue(all.wait(for: \.isSelected, toEqual: true, timeout: 5), "Option+Cmd+1 goes back to All")

    // A session beside the list, the keyboard in its prompt field: the keys still reach the list.
    let row = DemoServer.reveal(app, "demo-rarog")
    XCTAssertTrue(row.waitForAppearance(timeout: 10), "row demo-rarog")
    row.tap()
    XCTAssertTrue(element(app, "composer.field").waitForAppearance(timeout: 10), "the session's prompt field")
    app.typeKey("2", modifierFlags: [.option, .command])
    XCTAssertTrue(
      element(app, "list.filter.needsYou").wait(for: \.isSelected, toEqual: true, timeout: 5),
      "Option+Cmd+2 beside a session chooses Needs You")
  }

  private func shot(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }
}
