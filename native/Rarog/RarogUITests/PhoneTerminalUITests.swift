import XCTest

/// The terminal on the iPhone. The phone's list is a drawer over the open screen, and the screen stays while a route
/// stands in it, also one that is not a list row (a terminal, "New terminal", a project without sessions). The demo
/// has no terminal, so the route comes from the address `rarog://terminal/<id>?session=<id>` (the Live Activity
/// tile, a notification) with a session off the list: the same path as a tap, `openPushTarget` → `.terminal(id)`.
/// The terminal screen then stands without a connection; what counts is that it stands, not the list, and that the
/// list toggle brings the list back in its drawer.
/// Ekran terminala rozpoznaje „×" terminala w pasku nawigacji (wiersza „Terminal 1" nie ma);
/// zrzuty ekranu sesji i terminala zostają w wyniku testu do porównania nagłówków i paska klawiszy.
final class PhoneTerminalUITests: XCTestCase {
  private static let terminalUrl = "rarog://terminal/0123456789abcdef?session=demo-not-listed"

  override func setUp() {
    continueAfterFailure = false
  }

  /// From the list: the terminal address enters the terminal screen, and the list toggle brings the list back.
  @MainActor
  func testTerminalUrlFromListShowsTerminalOnPhone() throws {
    let app = try launchOnPhone()
    let list = DemoServer.reveal(app, "demo-willow")
    XCTAssertTrue(onTop(list), "start na liście agentów")

    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: Self.terminalUrl)))
    assertTerminalStays(app, list: list, "z listy")
    assertPasteKeyReadsClipboard(app)

    back(app)
    XCTAssertTrue(waitOnTop(list, timeout: 10), "the list toggle brings the list back")
    // The terminal stays open under the drawer: the list with no open screen also fills the window as `list.drawer`,
    // so the open terminal is checked by its close button and the strip of it the drawer leaves uncovered.
    XCTAssertTrue(element(app, "terminal.close").exists, "the terminal stays open under the drawer")
    let window = app.windows.firstMatch.frame
    let drawn = element(app, "session.list").frame
    XCTAssertLessThan(drawn.maxX, window.maxX - 40, "the drawer leaves the terminal's strip uncovered: \(drawn)")
  }

  /// Z ekranu sesji (wiersz listy zaznaczony): trasa terminala nie cofa stosu do listy.
  @MainActor
  func testTerminalUrlFromSessionShowsTerminalOnPhone() throws {
    let app = try launchOnPhone()
    let list = DemoServer.reveal(app, "demo-willow")
    list.tap()
    // The session's own close button, not the message field: `demo-willow` waits for a permission, and its card
    // stands in place of the field until another test answers it.
    XCTAssertTrue(waitOnTop(element(app, "header.close"), timeout: 10), "the session screen")
    XCTAssertTrue(waitUntil(timeout: 5) { !self.onTop(list) }, "lista pod ekranem sesji")
    assertLeadingTitle(app, "sesja")
    // Ikony prawego rogu stoją w pasku, nie w systemowym „⋯" przepełnienia, które ich nie pokazuje (regułę
    // „najwyżej trzy" na ekranie terminala trzyma `HeaderTrailingIconsTests`, długi tytuł —
    // `testLongTitleKeepsIconsInBarOnPhone`).
    for id in ["header.terminalPopup", "header.close"] {
      XCTAssertTrue(waitOnTop(element(app, id), timeout: 5), "sesja: \(id) w pasku")
    }
    keep(app, "telefon-sesja")

    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: Self.terminalUrl)))
    assertTerminalStays(app, list: list, "z sesji")
    XCTAssertTrue(element(app, "terminal.menu").exists, "„⋯” terminala w pasku nawigacji")
    XCTAssertTrue(element(app, "terminal.key.pad").exists, "pasek klawiszy")
    assertLeadingTitle(app, "terminal")
    keep(app, "telefon-terminal")

    back(app)
    XCTAssertTrue(waitOnTop(list, timeout: 10), "the list toggle brings the list back")
  }

  /// Długi tytuł stoi na suficie i ikony zostają w pasku. Bez sufitu przy długiej nazwie albo
  /// ścieżce projektu tytuł zabiera ikonom miejsce, a system chowa wszystkie trzy w „⋯", które ich nie pokazuje.
  /// Tytuł to nazwa katalogu projektu, a demo ma krótkie, więc sesję w katalogu o długiej nazwie zakłada sterowanie
  /// demo.
  @MainActor
  func testLongTitleKeepsIconsInBarOnPhone() async throws {
    // Przed `create`: pominięty na iPadzie test zostawiłby panel w demo bez sprzątania.
    try requirePhone()
    let control = DemoControl(port: try DemoServer.requirePort())
    try await control.reset()
    let id = try await control.create("idle", cwd: Self.longProject)
    let app = try launchOnPhone()
    DemoServer.reveal(app, id).tap()
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "ekran sesji")
    let icons = ["header.terminalPopup", "header.close"].map { element(app, $0) }
    // Sprzątanie bez sieci: blok `async` z `control.reset()` po porażce zatrzymał przebieg na 4 h.
    // Własna sesja znika dwoma naciśnięciami „×", jak w `HeaderChromeUITests`.
    addTeardownBlock { @MainActor in
      guard icons[1].exists else { return }
      icons[1].tap()
      icons[1].tap()
    }
    for icon in icons {
      XCTAssertTrue(waitOnTop(icon, timeout: 5), "długi tytuł: \(icon.identifier) w pasku, nie w „⋯”")
    }
    // Tytuł ucięty tuż przed ikonami: sufit nie oddaje miejsca za darmo. Odstęp paska to 12 pt, reszta to cięcie
    // tekstu na granicy znaku.
    let title = element(app, "header.title")
    let gap = icons[0].frame.minX - title.frame.maxX
    XCTAssertGreaterThanOrEqual(gap, 12, "tytuł nie wchodzi w odstęp paska: \(title.frame)")
    // On a phone the ceiling counts only the icons that stand in the corner, so the title reaches the bar's gap
    // before the first of them: no empty target is kept for an icon that is not there.
    XCTAssertLessThan(gap, 30, "tytuł sięga sufitu: \(title.frame), ikona \(icons[0].frame)")
    keep(app, "telefon-dlugi-tytul")
  }

  private static let longProject = "/Users/demo/Projects/przeprojektowanie-naglowka-telefonu-raroga"

  // MARK: - Pomocnicze

  @MainActor
  private func requirePhone() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else {
      throw XCTSkip("stos lista → szczegół jest na iPhonie; iPad trzyma listę obok szczegółu")
    }
  }

  @MainActor
  private func launchOnPhone() throws -> XCUIApplication {
    try requirePhone()
    let port = try DemoServer.requirePort()
    // Pasek klawiszy stoi tylko bez klawiatury sprzętowej, a symulator zgłasza ją zawsze.
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "lista sesji")
    DemoServer.hideKeyboard(app)
    return app
  }

  /// Ekran terminala na wierzchu, lista pod nim — i tak zostaje (cofnięcie stosu przychodzi chwilę po wejściu).
  /// `list` to wiersz agenta, nie kontener `session.list`: kontener XCUITest zgłaszał jako niehittable także wtedy,
  /// gdy lista stała na wierzchu (iPhone 17 Pro, iOS 27); widok zdjęty ze stosu wypada z drzewa.
  @MainActor
  private func assertTerminalStays(_ app: XCUIApplication, list: XCUIElement, _ from: String) {
    // „×" terminala w pasku nawigacji: identyfikator widoku kontrolera (`terminal.screen`) do drzewa dostępności
    // nie trafia, przycisk paska tak.
    let screen = element(app, "terminal.close")
    XCTAssertTrue(waitOnTop(screen, timeout: 10), "ekran terminala \(from)")
    XCTAssertFalse(onTop(list), "lista agentów nie wraca na wierzch \(from)")
    RunLoop.current.run(until: Date().addingTimeInterval(2))
    XCTAssertTrue(onTop(screen), "ekran terminala stoi dalej \(from)")
    XCTAssertFalse(onTop(list), "lista dalej pod terminalem \(from)")
  }

  /// Back to the session list (`DemoServer.returnToList`).
  @MainActor
  private func back(_ app: XCUIApplication) {
    DemoServer.returnToList(app)
  }

  /// The header's title after the list toggle, in the toggle's row: the same in the session and the terminal. Between
  /// the toggle's frame and the title stand the toggle's count capsule, which hangs past the circle, and the bar's
  /// 10 pt spacing: 68 pt measured on the terminal screen with the demo's counts, so the bound leaves 4 pt over that.
  @MainActor
  private func assertLeadingTitle(_ app: XCUIApplication, _ screen: String) {
    let title = element(app, "header.title")
    XCTAssertTrue(title.waitForAppearance(timeout: 5), "header title: \(screen)")
    let toggle = DemoServer.returnToListButton(app)
    XCTAssertTrue(toggle.waitForAppearance(timeout: 5), "\(screen): the list toggle")
    let gap = title.frame.minX - toggle.frame.maxX
    XCTAssertGreaterThanOrEqual(gap, -1, "\(screen): the title after the list toggle: \(toggle.frame)")
    XCTAssertLessThanOrEqual(gap, 72, "\(screen): the title by the toggle and its capsule: \(title.frame)")
    XCTAssertEqual(title.frame.midY, toggle.frame.midY, accuracy: 4, "\(screen): one row: \(title.frame)")
  }

  /// The bar's Paste is a live key: a tap reaches the screen's clipboard read. The simulator hands the app nothing
  /// from the runner's clipboard (no prompt either), and the demo terminal is not connected, so the tap ends in one
  /// of two sentences; what the read text becomes is `TerminalScreenTests`' part.
  @MainActor
  private func assertPasteKeyReadsClipboard(_ app: XCUIApplication) {
    let paste = element(app, "terminal.key.paste")
    XCTAssertTrue(paste.waitForAppearance(timeout: 5), "Paste on the bar")
    paste.tap()
    let status = element(app, "terminal.status.text")
    let answers = ["Schowek jest pusty.", "Terminal nie jest połączony — wklejka nie poszła."]
    XCTAssertTrue(
      waitUntil(timeout: 5) { status.exists && answers.contains(status.label) },
      "a tap on Paste reads the clipboard: \(status.exists ? status.label : "no status")")
  }

  /// Zrzut ekranu w wyniku testu (także przy sukcesie).
  @MainActor
  private func keep(_ app: XCUIApplication, _ name: String) {
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  @MainActor
  private func onTop(_ element: XCUIElement) -> Bool {
    element.exists && element.isHittable
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  /// Element na wierzchu (istnieje i przyjmuje dotyk). `isHittable` pytany tylko o element, który istnieje: widok
  /// zdjęty ze stosu znika z drzewa dostępności, a pytanie o niego kończy test błędem zapytania.
  @MainActor
  private func waitOnTop(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
    waitUntil(timeout: timeout) { self.onTop(element) }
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
