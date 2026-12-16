import XCTest

/// Drzewo projektów na liście agentów przeciw serwerowi demo: zwijanie projektu bez ruszania trasy, otwarta i ostatnio otwarta sesja widoczne
/// w zwiniętym projekcie, pamięć zwinięcia po ponownym uruchomieniu BEZ resetu, stuknięcie w nagłówek zwija i rozwija,
/// menu kontekstowe nagłówka zakłada sesję w projekcie.
/// Kotwicę przewinięcia mierzą `ProjectTreeListTests` i `ProjectTreeExpandAnchorTests` (UIKit), nagłówek w miejscu przy
/// stuknięciu — `ProjectTreeExpandUITests`, kolejność i widoczność — testy rdzenia.
///
/// Demo: willow ma `demo-willow` (czeka na zgodę) i `demo-willow-parser` (done — cisza); data-loader ma
/// `demo-data-loader` (done).
final class ProjectTreeUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

  /// Strzałka zwija bez ruszania trasy; otwarta i ostatnio otwarta sesja stoją w zwiniętym projekcie do ręcznego
  /// zwinięcia albo rozwinięcia; zwinięcie przeżywa ponowne uruchomienie apki bez resetu.
  @MainActor
  func testCollapseKeepsRouteAndIsRemembered() throws {
    let port = try DemoServer.requirePort()
    var app = try launchLoggedIn()
    // On the phone willow stands below the screen, after atlas and its threads: the list scrolls to it.
    let header = DemoServer.revealProject(app, "willow")
    XCTAssertTrue(header.exists, "nagłówek willow")
    XCTAssertEqual(header.value as? String, "rozwinięty", "nowy projekt rozwinięty")
    let parser = DemoServer.row(app, "demo-willow-parser")
    XCTAssertTrue(DemoServer.reveal(app, "demo-willow-parser").exists, "cicha sesja w rozwiniętym projekcie")

    if pad {
      parser.tap()
      XCTAssertTrue(waitSelected(element(app, "tab.demo-willow-parser")), "sesja z drzewa")
    }
    toggle(app, "willow")
    XCTAssertTrue(wait("value BEGINSWITH 'zwinięty'", header), "strzałka zwija: \(header.value ?? "—")")
    if pad {
      XCTAssertTrue(element(app, "tab.demo-willow-parser").isSelected, "zwinięcie nie rusza trasy")
      XCTAssertTrue(parser.exists, "otwarta sesja zostaje w zwiniętym projekcie")
      DemoServer.reveal(app, "demo-data-loader").tap()
      XCTAssertTrue(waitSelected(element(app, "tab.demo-data-loader")), "tap w inny wiersz")
      XCTAssertTrue(parser.exists, "ostatnio otwarta zostaje do spokojnej chwili")
      toggle(app, "willow")
      XCTAssertTrue(wait("value == 'rozwinięty'", header), "rozwinięcie")
      toggle(app, "willow")
      XCTAssertTrue(wait("value BEGINSWITH 'zwinięty'", header), "ponowne zwinięcie")
    }
    XCTAssertTrue(parser.waitForDisappearance(timeout: 5), "cicha sesja schowana w zwiniętym projekcie")

    // Pamięć urządzenia: ponowne uruchomienie BEZ resetu (cookie i preferencje z poprzedniego przebiegu).
    app.terminate()
    app = DemoServer.launch(port: port, reset: false)
    XCTAssertTrue(DemoServer.listShown(app, timeout: 20), "drzewo po ponownym uruchomieniu")
    // The header on screen, so the hidden row would stand right under it if the collapse were not remembered.
    let again = DemoServer.revealProject(app, "willow")
    XCTAssertTrue(again.exists, "nagłówek willow po ponownym uruchomieniu")
    XCTAssertTrue(wait("value BEGINSWITH 'zwinięty'", again), "zwinięcie zapamiętane: \(again.value ?? "—")")
    XCTAssertFalse(DemoServer.row(app, "demo-willow-parser").exists, "cicha sesja dalej schowana")
    toggle(app, "willow")
    XCTAssertTrue(wait("value == 'rozwinięty'", again), "sprzątanie: projekt rozwinięty")
  }

  /// Stuknięcie w treść nagłówka zwija i rozwija projekt jak strzałka i nie wchodzi w projekt;
  /// strzałka też niczego nie otwiera. Return na nagłówku z fokusem robi to samo co tap — o ile
  /// symulator da fokus komórce listy.
  @MainActor
  func testHeaderTapTogglesAndKeepsRoute() throws {
    let app = try launchLoggedIn()
    let willow = element(app, "tab.demo-willow")
    if pad {
      DemoServer.reveal(app, "demo-willow").tap()
      XCTAssertTrue(waitSelected(willow), "sesja innego projektu na ekranie")
    }
    let header = DemoServer.revealProject(app, "data-loader")
    XCTAssertTrue(header.exists, "nagłówek data-loader")
    // Stan demo jest wspólny dla przebiegu: projekt zwinięty przez wcześniejszą klasę najpierw rozwija strzałka.
    if (header.value as? String)?.hasPrefix("zwinięty") == true { toggle(app, "data-loader") }
    XCTAssertTrue(wait("value == 'rozwinięty'", header), "projekt rozwinięty na starcie")
    header.tap()
    XCTAssertTrue(wait("value BEGINSWITH 'zwinięty'", header), "tap w treść nagłówka zwija: \(header.value ?? "—")")
    // Trasa stoi: iPad — dalej sesja willow obok; iPhone — dalej lista, bez wejścia w sesję projektu.
    sleep(1)
    if pad {
      XCTAssertTrue(willow.isSelected, "tap w nagłówek nie wchodzi w projekt")
    } else {
      XCTAssertFalse(element(app, "tab.demo-data-loader").exists, "tap w nagłówek nie wchodzi w projekt")
      XCTAssertTrue(header.exists, "lista zostaje na ekranie")
    }
    header.tap()
    XCTAssertTrue(wait("value == 'rozwinięty'", header), "drugi tap rozwija")

    toggle(app, "data-loader")
    XCTAssertTrue(wait("value BEGINSWITH 'zwinięty'", header), "strzałka zwija")
    if pad { XCTAssertTrue(willow.isSelected, "strzałka nie otwiera projektu") }
    toggle(app, "data-loader")
    XCTAssertTrue(wait("value == 'rozwinięty'", header), "sprzątanie: projekt rozwinięty")
    guard pad else { return }

    // Klawiatura: pierwszy klawisz sprzętowy symulator zużywa na przełączenie klawiatur (README, Cmd+1…9).
    app.typeKey(XCUIKeyboardKey.leftArrow, modifierFlags: [])
    let cell = app.cells.containing(.any, identifier: "project.data-loader").firstMatch
    if cell.exists, cell.hasFocus {
      app.typeKey(XCUIKeyboardKey.return, modifierFlags: [])
      XCTAssertTrue(wait("value BEGINSWITH 'zwinięty'", header), "Return na nagłówku zwija")
      XCTAssertTrue(willow.isSelected, "Return na nagłówku nie wchodzi w projekt")
      app.typeKey(XCUIKeyboardKey.return, modifierFlags: [])
      XCTAssertTrue(wait("value == 'rozwinięty'", header), "sprzątanie: Return rozwija")
    } else {
      print("klawiatura: fokus komórki listy niedostępny w symulatorze — Return i Spacja do próby ręcznej na iPadzie")
    }
  }

  /// The three circles at EVERY project, the terminal one also on the demo without a terminal: "+", terminal, "⋯",
  /// each a button of its own after the header (the header ignores its children), right of the content, on one line,
  /// in that order. The "⋯" menu's Project Note says in its subtitle whether the note has content.
  @MainActor
  func testHeaderCirclesAtEveryProject() throws {
    let app = try launchLoggedIn()
    for (project, value) in [("data-loader", "jest treść"), ("willow", "pusta")] {
      let header = DemoServer.revealProject(app, project)
      XCTAssertTrue(header.waitForAppearance(timeout: 10), "nagłówek \(project)")
      let circles = ["new", "terminal", "more"].map { element(app, "tree.\($0).\(project)") }
      for circle in circles {
        XCTAssertTrue(circle.waitForAppearance(timeout: 10), "\(project): \(circle.identifier)")
        XCTAssertEqual(circle.elementType, .button, "\(project): \(circle.identifier) is a button")
        XCTAssertTrue(circle.isHittable, "\(project): \(circle.identifier) hittable")
        // Target 44 pt high, right of the content. The header buttons are narrower on purpose (at least 36 pt,
        // `SessionListMetrics.treeButtonWidth`): the three circles stand close at equal gaps.
        XCTAssertGreaterThanOrEqual(circle.frame.width, 36, "\(project): \(circle.identifier) \(circle.frame)")
        XCTAssertGreaterThanOrEqual(circle.frame.height, 44, "\(project): \(circle.identifier) \(circle.frame)")
        XCTAssertGreaterThan(circle.frame.midX, header.frame.midX, "\(project): \(circle.identifier) on the right")
        XCTAssertEqual(circle.frame.midY, circles[0].frame.midY, accuracy: 1, "\(project): one line")
      }
      let order = circles.map(\.frame.minX)
      XCTAssertEqual(order, order.sorted(), "\(project): \"+\", terminal, \"⋯\": \(order)")
      let note = DemoServer.headerMoreItem(app, project: project, item: "note", label: "Notatka projektu, \(value)")
      XCTAssertTrue(note.waitForAppearance(timeout: 5), "\(project): Project Note in the \"⋯\" menu")
      XCTAssertEqual(note.label, "Notatka projektu, \(value)", "\(project): the note's state as the subtitle")
      // A tap outside the menu closes it (Escape does not reach a system menu): on the iPad at the top of the detail
      // column; on the iPhone the list's drawer fills the screen and a tap on the status bar leaves the menu open,
      // so the tap goes to the empty part of the list's title row, between the title and its buttons.
      if pad {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.04)).tap()
      } else {
        let title = element(app, "list.title").frame
        app.coordinate(withNormalizedOffset: .zero)
          .withOffset(CGVector(dx: app.frame.width * 0.45, dy: title.midY)).tap()
      }
      // The closed menu's items can linger in the accessibility tree for a while; the circle hittable again is the
      // sign that no menu stands over the list.
      XCTAssertTrue(wait("hittable == true", circles[2]), "\(project): the menu closes")
    }
  }

  /// The "+" circle starts a session in the header's project at once, without the form, and enters it.
  @MainActor
  func testHeaderPlusStartsSessionInProject() async throws {
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    addTeardownBlock { try? await control.reset() }
    let app = try launchLoggedIn()
    XCTAssertTrue(DemoServer.revealProject(app, "map-view").waitForAppearance(timeout: 10), "nagłówek map-view")
    let plus = element(app, "tree.new.map-view")
    XCTAssertTrue(plus.waitForAppearance(timeout: 10), "\"+\" in the header")
    plus.tap()
    XCTAssertFalse(element(app, "newSession.project").waitForAppearance(timeout: 2), "no New Session form")
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 15), "the new session's field")
    let current = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'tab.' AND selected == true")).firstMatch
    XCTAssertTrue(current.waitForAppearance(timeout: 15), "the new session's tab is the current one")
    XCTAssertNotEqual(current.identifier, "tab.demo-map-view", "a new session, not the sibling")
    XCTAssertTrue(element(app, "tabs.siblings").exists, "the new session in the header's project: the sibling's chip")
  }

  /// The header's context menu: a long press → “Nowa sesja” starts a session in THIS project and enters it, and a
  /// collapsed project stays collapsed; above the rest of the menu stands “Nowy terminal” too (the demo has no
  /// terminal, so it is dimmed). A start refused from the list menu says a sentence — on an iPhone above the list,
  /// which is on top of the stack, on an iPad in the detail beside it; always one card. The demo's pane cap is its
  /// live seed sessions plus two free panes: the test's own session and the session from `control.create` take them.
  @MainActor
  func testHeaderMenuStartsSessionAndExplainsRefusal() async throws {
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let app = try launchLoggedIn()
    let header = DemoServer.revealProject(app, "map-view")
    XCTAssertTrue(header.exists, "nagłówek map-view")
    if (header.value as? String)?.hasPrefix("zwinięty") != true { toggle(app, "map-view") }
    XCTAssertTrue(wait("value BEGINSWITH 'zwinięty'", header), "projekt zwinięty przed startem")

    // Kolejność menu: „Nowa sesja”, „Nowy terminal”, „Notatka projektu”, „Zwiń wszystkie”.
    header.press(forDuration: 1.0)
    let newSession = DemoServer.menuItem(app, id: "tree.newSession", label: "Nowa sesja")
    XCTAssertTrue(newSession.waitForAppearance(timeout: 5), "menu nagłówka ma „Nową sesję”")
    let newTerminal = DemoServer.menuItem(app, id: "tree.newTerminal", label: "Nowy terminal")
    XCTAssertTrue(newTerminal.exists, "menu nagłówka ma „Nowy terminal”")
    XCTAssertFalse(newTerminal.isEnabled, "bez terminala na serwerze pozycja wygaszona")
    let note = DemoServer.menuItem(app, id: "tree.note", label: "Notatka projektu")
    let collapseAll = app.buttons["Zwiń wszystkie"].firstMatch
    XCTAssertTrue(note.exists && collapseAll.exists, "reszta menu na miejscu")
    let order = [newSession, newTerminal, note, collapseAll].map(\.frame.minY)
    XCTAssertEqual(order, order.sorted(), "kolejność pozycji menu: \(order)")
    newSession.tap()

    // Into the new session in this project: its tab is the current one, the map-view sibling stands behind the chip.
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 15), "pole nowej sesji")
    let current = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'tab.' AND selected == true")).firstMatch
    XCTAssertTrue(current.waitForAppearance(timeout: 15), "bieżąca zakładka nowej sesji")
    let id = String(current.identifier.dropFirst("tab.".count))
    XCTAssertNotEqual(id, "demo-map-view", "nowa sesja, nie siostra")
    XCTAssertTrue(element(app, "tabs.siblings").exists, "the new session in the header's project: the sibling's chip")
    if pad {
      XCTAssertTrue(DemoServer.row(app, id).waitForAppearance(timeout: 10), "nowa sesja widoczna w zwiniętym projekcie")
      XCTAssertTrue((header.value as? String)?.hasPrefix("zwinięty") == true, "apka niczego nie rozwinęła")
    }

    // The last free pane taken: start blocked. The list menu keeps “Nowa sesja” enabled, a tap says why.
    _ = try await control.create("idle", label: "M1 sufit paneli")
    if !pad { back(app) }
    let again = DemoServer.revealProject(app, "map-view")
    XCTAssertTrue(wait("value BEGINSWITH 'zwinięty'", again), "po powrocie projekt dalej zwinięty")
    again.press(forDuration: 1.0)
    let blocked = DemoServer.menuItem(app, id: "tree.newSession", label: "Nowa sesja")
    XCTAssertTrue(blocked.waitForAppearance(timeout: 5), "menu nagłówka przy blokadzie")
    XCTAssertTrue(blocked.isEnabled, "blokada startu nie wygasza pozycji")
    blocked.tap()
    let notices = app.descendants(matching: .any).matching(identifier: "tabs.notice")
    XCTAssertTrue(notices.firstMatch.waitForAppearance(timeout: 10), pad ? "zdanie w szczególe" : "zdanie nad listą")
    print("zdanie odmowy: \(notices.firstMatch.label)")
    XCTAssertEqual(notices.count, 1, "jedna karta zdania")
    if pad {
      XCTAssertTrue(element(app, "tab.\(id)").isSelected, "odmowa nie zmienia ekranu")
      notices.firstMatch.tap()
      XCTAssertTrue(notices.firstMatch.waitForDisappearance(timeout: 5), "tap zamyka zdanie")
    } else {
      XCTAssertTrue(again.exists, "lista zostaje na wierzchu")
      // The list is the drawer over the session, which stays under it: the refusal opens no other session, and its
      // card stands over the list rather than in the covered header.
      XCTAssertTrue(element(app, "tab.\(id)").isSelected, "the refusal leaves the session under the drawer")
      let drawer = element(app, "list.drawer").frame.insetBy(dx: -1, dy: -1)
      let card = notices.firstMatch.frame
      XCTAssertTrue(drawer.contains(card), "the notice stands over the list: \(card) in \(drawer)")
      // Zdanie nad listą gaśnie samo po swoim czasie (5 s), jak w szczególe.
      XCTAssertTrue(notices.firstMatch.waitForDisappearance(timeout: 10), "zdanie nad listą gaśnie samo")
    }

    // Sprzątanie: sesja odbioru i własna sesja testu (dwa naciśnięcia „×”) zwalniają sufit paneli.
    try await control.reset()
    if !pad {
      // Wiersz własnej sesji mógł już zejść ze zwiniętego projektu (zwolniony `heldOpen`): najpierw rozwinięcie.
      toggle(app, "map-view")
      XCTAssertTrue(wait("value == 'rozwinięty'", again), "projekt rozwinięty do sprzątania")
      DemoServer.reveal(app, id).tap()
    }
    XCTAssertTrue(waitSelected(element(app, "tab.\(id)")), "własna sesja na ekranie")
    let close = element(app, "header.close")
    XCTAssertTrue(close.waitForAppearance(timeout: 5))
    close.tap()
    close.tap()
    XCTAssertTrue(element(app, "tab.\(id)").waitForDisappearance(timeout: 15), "własna sesja zamknięta")
  }

  /// Zrzuty drzewa do oceny wzrokowej (iPad i iPhone, jasny i ciemny): lista, sesja obok (iPad), zwinięty projekt —
  /// na iPadzie przy zaznaczonej sesji obok, więc jeden kadr pokazuje zaznaczenie, zwinięcie i prowadnicę.
  /// Pliki `drzewo-<kadr>-<motyw>.png` w `RAROG_SCREENSHOT_DIR`; bez katalogu test jest pomijany.
  @MainActor
  func testCaptureTreeScreens() throws {
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else {
      throw XCTSkip("brak RAROG_SCREENSHOT_DIR — zrzuty robi się ręcznie, poza bramką")
    }
    let directory = URL(filePath: path, directoryHint: .isDirectory)
    let port = try DemoServer.requirePort()
    let device = pad ? "ipad" : "iphone"
    for theme in ["dark", "light"] {
      let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_THEME": theme])
      DemoServer.pair(app)
      // On the phone willow stands below the screen, after atlas and its threads: the list scrolls to it.
      XCTAssertTrue(DemoServer.listShown(app), "lista")
      XCTAssertTrue(DemoServer.revealProject(app, "willow").exists, "drzewo")
      DemoServer.hideKeyboard(app)
      sleep(2)
      print("zrzut \(device) \(theme): tytuł \(element(app, "list.title").frame), lista \(element(app, "session.list").frame)")
      try shot(app, directory, "\(device)-lista-\(theme)")
      if pad {
        DemoServer.reveal(app, "demo-rarog").tap()
        XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "sesja obok")
        DemoServer.hideKeyboard(app)
        sleep(2)
        try shot(app, directory, "\(device)-sesja-obok-\(theme)")
      }
      toggle(app, "willow")
      sleep(1)
      try shot(app, directory, "\(device)-zwiniety-\(theme)")
      toggle(app, "willow")
      app.terminate()
    }
  }

  /// The coordinator element of project atlas: its chevron folds and unfolds the threads without opening anything,
  /// VoiceOver hears what it does and the disclosure state, and a tap on the rest of the element opens the
  /// coordinator. A new coordinator stands collapsed. The chevron stands at the trailing end of the row, folded and
  /// unfolded, and the coordinator's dot starts where an ordinary agent row's does.
  @MainActor
  func testCoordinatorChevronTogglesWithoutOpening() throws {
    let app = try launchLoggedIn()
    let willow = element(app, "tab.demo-willow")
    if pad {
      DemoServer.reveal(app, "demo-willow").tap()
      XCTAssertTrue(waitSelected(willow), "a session of another project beside the list")
    }
    let coordinator = "demo-atlas-coordinator"
    let thread = DemoServer.row(app, "demo-atlas-fix-checkout")
    let chevron = DemoServer.revealElement(app, element(app, "tree.coordinatorToggle.\(coordinator)"))
    XCTAssertTrue(chevron.exists, "the coordinator's chevron")
    XCTAssertEqual(chevron.value as? String, "zwinięte", "a new coordinator stands collapsed")
    XCTAssertTrue(chevron.label.hasPrefix("Pokaż"), "the chevron says it shows the threads: \(chevron.label)")
    XCTAssertFalse(thread.exists, "the threads fold under the coordinator")
    // An agent's dot stands under its project's chevron, 24 pt before the name's frame (the 44 pt chevron target
    // against the dot 20 pt into the cell, `ProjectTreeRows.agentIndent`); the coordinator's too, with no slot before
    // it.
    let nameLeading = DemoServer.revealProject(app, "atlas").frame.minX
    XCTAssertEqual(
      DemoServer.row(app, coordinator).frame.minX, nameLeading - 24, accuracy: 1,
      "the coordinator's dot starts where an ordinary row's does")
    assertChevronAtRowEnd(app, coordinator: coordinator, chevron: chevron, "folded")

    // A tap 3 pt inside the target's trailing edge, past the circle in the row's trailing inset, folds and unfolds too.
    chevron.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
      .withOffset(CGVector(dx: chevron.frame.width - 3, dy: 0)).tap()
    XCTAssertTrue(wait("value == 'rozwinięte'", chevron), "the chevron unfolds: \(chevron.value ?? "-")")
    XCTAssertEqual(chevron.label, "Ukryj wątki")
    XCTAssertTrue(DemoServer.reveal(app, "demo-atlas-fix-checkout").exists, "the threads stand under the coordinator")
    assertChevronAtRowEnd(app, coordinator: coordinator, chevron: DemoServer.revealElement(app, chevron), "unfolded")
    sleep(1)
    if pad {
      XCTAssertTrue(willow.isSelected, "the chevron opens nothing")
    } else {
      XCTAssertFalse(element(app, "tab.\(coordinator)").exists, "the chevron opens nothing")
    }

    DemoServer.revealElement(app, chevron).tap()
    XCTAssertTrue(wait("value == 'zwinięte'", chevron), "the chevron folds")
    XCTAssertTrue(thread.waitForDisappearance(timeout: 5), "the threads folded again")

    DemoServer.reveal(app, coordinator).tap()
    if pad {
      XCTAssertTrue(waitSelected(element(app, "tab.\(coordinator)")), "the rest of the element opens the coordinator")
    } else {
      XCTAssertTrue(element(app, "tab.\(coordinator)").waitForAppearance(timeout: 10), "the coordinator opens")
    }
  }

  /// Screens of the coordinator element in project atlas to compare with the mockups (dark, English): the list with the
  /// coordinator collapsed (iPad: with the coordinator open beside it, the header's role tag), expanded, and the
  /// project collapsed. Files `koordynator-<device>-<frame>.png` in `RAROG_SCREENSHOT_DIR`; without it the test skips.
  @MainActor
  func testCaptureCoordinatorScreens() throws {
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else {
      throw XCTSkip("no RAROG_SCREENSHOT_DIR: screenshots are taken by hand, outside the gate")
    }
    let directory = URL(filePath: path, directoryHint: .isDirectory)
    let port = try DemoServer.requirePort()
    let device = pad ? "ipad" : "iphone"
    let app = DemoServer.launch(port: port, environment: ["RAROG_UI_TEST_THEME": "dark"], language: .en)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    let coordinator = "demo-atlas-coordinator"
    if pad {
      DemoServer.reveal(app, coordinator).tap()
      XCTAssertTrue(waitSelected(element(app, "tab.\(coordinator)")), "the coordinator beside the list")
      DemoServer.hideKeyboard(app)
    }
    _ = DemoServer.revealProject(app, "atlas")
    sleep(2)
    try shot(app, directory, "koordynator-\(device)-collapsed", prefix: false)
    DemoServer.revealElement(app, element(app, "tree.coordinatorToggle.\(coordinator)")).tap()
    _ = DemoServer.revealProject(app, "atlas")
    sleep(2)
    try shot(app, directory, "koordynator-\(device)-expanded", prefix: false)
    toggle(app, "atlas")
    sleep(2)
    try shot(app, directory, "koordynator-\(device)-project-collapsed", prefix: false)
    toggle(app, "atlas")
    DemoServer.revealElement(app, element(app, "tree.coordinatorToggle.\(coordinator)")).tap()
    app.terminate()
  }

  // MARK: - Pomocnicze

  @MainActor
  private func launchLoggedIn() throws -> XCUIApplication {
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "lista sesji")
    DemoServer.hideKeyboard(app)
    return app
  }

  /// Back to the session list on the iPhone (`DemoServer.returnToList`).
  @MainActor
  private func back(_ app: XCUIApplication) {
    DemoServer.hideKeyboard(app)
    DemoServer.returnToList(app)
    DemoServer.expectList(app)
  }

  /// Strzałka projektu (wyciągnięta w widoczną część listy).
  @MainActor
  private func toggle(_ app: XCUIApplication, _ project: String) {
    let chevron = DemoServer.revealElement(app, element(app, "tree.toggle.\(project)"))
    XCTAssertTrue(chevron.exists, "strzałka \(project)")
    chevron.tap()
  }

  @MainActor
  private func shot(_ app: XCUIApplication, _ directory: URL, _ name: String, prefix: Bool = true) throws {
    let file = prefix ? "drzewo-\(name)" : name
    let screenshot = app.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = file
    attachment.lifetime = .keepAlways
    add(attachment)
    try screenshot.pngRepresentation.write(to: directory.appending(path: "\(file).png"))
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  /// The coordinator's chevron at the trailing end of its row: right of the row's own element (its dot, name and
  /// status line), its target (at least 44 pt) ending where the last button of project atlas's header ends, at the
  /// cell's trailing edge, on the title line. The demo coordinator has no scheduled tasks, so no clock stands before it.
  @MainActor
  private func assertChevronAtRowEnd(
    _ app: XCUIApplication, coordinator: String, chevron: XCUIElement, _ state: String
  ) {
    let row = DemoServer.row(app, coordinator).frame
    let more = element(app, "tree.more.atlas")
    XCTAssertTrue(more.waitForAppearance(timeout: 10), "\(state): the \"⋯\" circle of atlas")
    let target = chevron.frame
    XCTAssertGreaterThanOrEqual(target.width, 44, "\(state): the chevron's target width")
    XCTAssertGreaterThanOrEqual(target.height, 44, "\(state): the chevron's target height")
    XCTAssertGreaterThanOrEqual(target.minX, row.maxX - 1, "\(state): the chevron after the name: \(target) \(row)")
    XCTAssertEqual(target.maxX, more.frame.maxX, accuracy: 1, "\(state): the chevron at the trailing edge")
    XCTAssertLessThan(target.midY, row.midY, "\(state): the chevron on the title line")
  }

  private func wait(_ predicate: String, _ object: Any, timeout: TimeInterval = 10) -> Bool {
    let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: object)
    return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
  }

  private func waitSelected(_ element: XCUIElement) -> Bool {
    wait("exists == true AND selected == true", element)
  }
}
