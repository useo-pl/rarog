import XCTest

/// The session header's look, measured from the screenshot's pixels:
/// - row insets: the tabs' first text and the git line start 16 pt from the column's left edge, like the transcript's
///   text; the pills' right edge and the context ring (the demo has none) are measured by `HeaderChromeTests` in
///   `RarogUIKitTests`;
/// - one divider: a line under the last row separates the header from the transcript, under the status line, and
///   under the tab bar only when there is no status line;
/// - the bar's icon: a quiet glyph with a 44 pt target at the medium scale (≤ 18.5 pt, over 16.5 pt); the session
///   "×" in the current tab, 36 pt wide, keeps its place when armed;
/// - a tab without a state mark before its label: the state is the color of the square, the current tab stands on
///   the plate; the project's other sessions stand behind the siblings chip, no digit on the bar.
///
/// Demo: `demo-willow` has a branch and divergence (the status line stands) and the sibling `demo-willow-parser`. A
/// session without a status line is a fresh one from "+" in the map-view project (the demo does not know its git);
/// the test closes it.
final class HeaderChromeUITests: XCTestCase {
  /// Wspólne wcięcie treści ekranu sesji (tekst transkryptu).
  private static let inset: CGFloat = 16

  /// Where the first tab's first ink stands from the column's edge. Beside the list: on the shared content inset. On
  /// the phone the first tab's target starts in line with the system back button, on the navigation bar's margin
  /// (`HeaderMetrics.phoneBarSideInset`: 20 pt from a 414 pt wide column, 16 pt below), and the ink stands the tab's
  /// label inset (12 pt) after it.
  private static func tabInkInset(column: CGRect) -> CGFloat {
    guard UIDevice.current.userInterfaceIdiom == .phone else { return inset }
    return (column.width >= 414 ? 20 : 16) + 12
  }

  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testContentInsets() throws {
    // Pomiary są niezależne: raport ma pokazać każde odstępstwo naraz, nie tylko pierwsze.
    continueAfterFailure = true
    let app = try launchLoggedIn()
    let shot = try openSession(app, "demo-willow", "naglowek-wciecia")
    let column = shot.column

    // Pierwszy atrament zakładek: kwadracik stanu, `tabLabelInset` (12 pt) od brzegu celu. Tło liczy się w kadrze
    // zakładki (`dominant`): bieżąca stoi na płytce, która sięga brzegu celu. Pas w środku płytki (10 pt pod górą,
    // 6 pt nad dołem celu); próg 6, bo cichy kwadracik stoi blisko tła. W demo bieżąca (`demo-willow`) czeka, więc
    // kwadracik jest bursztynowy.
    let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.'"))
    let first = try XCTUnwrap(tabs.allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX }).frame
    let tabInk = try XCTUnwrap(
      shot.pixels.ink(in: Self.squareBand(first), background: shot.pixels.dominant(in: first), threshold: 6),
      "kwadracik pierwszej zakładki")
    assertInset(tabInk.minX - column.minX, "pierwszy atrament pierwszej zakładki", at: Self.tabInkInset(column: column))

    // Bez znaku stanu przed etykietą. `demo-willow` czeka na zgodę: bursztyn stoi tylko w kwadraciku 12 pt od brzegu
    // celu — „!” za nim poszerzyłby bursztynowy pas o glif i odstęp.
    let waiting = element(app, "tab.demo-willow").frame
    let amber = try XCTUnwrap(
      shot.pixels.bounds(in: waiting, near: 0xFFB454) ?? shot.pixels.bounds(in: waiting, near: 0x9B5700),
      "bursztynowy kwadracik zakładki, która czeka")
    XCTAssertEqual(amber.minX - waiting.minX, 12, accuracy: 1.5, "bursztyn od brzegu celu")
    XCTAssertLessThanOrEqual(amber.maxX - waiting.minX, 12 + 14, "bez „!” za kwadracikiem: \(amber)")

    // Linia gita: pierwszy jest tekst gałęzi albo pierścień kontekstu (demo-willow dostaje kontekst, gdy wcześniejsze
    // testy bramki wyślą do niej wiadomość). Tor pierścienia stoi w jasnym motywie blisko tła, a łuk małego procentu
    // zaczyna się na godzinie 12 — próg 48 brał łuk zamiast toru (23 pt zamiast 16), więc tu
    // atramentem jest każdy piksel inny niż tło.
    let git = element(app, "header.git")
    let gitInk = try XCTUnwrap(shot.pixels.ink(in: git.frame, background: shot.background, threshold: 6), "linia gita")
    assertInset(gitInk.minX - column.minX, "linia gita")
  }

  @MainActor
  func testSingleDividerUnderStatusLine() throws {
    let app = try launchLoggedIn()
    let shot = try openSession(app, "demo-willow", "naglowek-kreska")
    let status = element(app, "header.status").frame
    let statusRow = CGRect(x: shot.column.minX, y: status.minY, width: shot.column.width, height: status.height)
    XCTAssertTrue(shot.pixels.hasLine(atBottomOf: statusRow, background: shot.background), "kreska pod linią statusu")
    XCTAssertFalse(shot.pixels.hasLine(atBottomOf: shot.column, background: shot.background),
                   "bez kreski między paskiem zakładek a linią statusu")
  }

  /// Sesja bez linii statusu: kreska stoi pod paskiem zakładek, bo to on jest ostatnim rzędem nagłówka.
  @MainActor
  func testDividerUnderTabsWithoutStatusLine() throws {
    let app = try launchLoggedIn()
    DemoServer.reveal(app, "demo-map-view").tap()
    XCTAssertTrue(element(app, "tab.demo-map-view").waitForAppearance(timeout: 10), "projekt map-view otwarty")
    XCTAssertNotNil(DemoServer.addSessionFromPlus(app), "nowa zakładka")
    let close = element(app, "header.close")
    XCTAssertTrue(close.waitForAppearance(timeout: 10))
    // Cleanup: the test's own session goes with two presses of “×” (the demo has a pane cap). A teardown block,
    // not `defer`: stopping after a failure (`continueAfterFailure = false`) does not run `defer`.
    addTeardownBlock { @MainActor in
      guard close.exists else { return }
      close.tap()
      close.tap()
    }
    sleep(1)
    guard !element(app, "header.status").exists else {
      throw XCTSkip("świeża sesja demo ma już linię statusu — nie ma czego sprawdzić")
    }
    let shot = try capture(app, "naglowek-bez-linii-statusu")
    XCTAssertTrue(shot.pixels.hasLine(atBottomOf: shot.column, background: shot.background), "kreska pod paskiem zakładek")
  }

  /// The bar's icon ("Pop-Up Terminal"): a glyph in a filled circle that stands off the column, a touch target
  /// ≥ 44 pt, the medium scale, the glyph ≤ 18.5 pt (at the small scale ≤ 16 pt, system ones without a style 17–25 pt).
  /// The glyph is measured inside the square the circle inscribes, against the circle's fill, so the circle's rim
  /// does not count as ink. The session "×" is not in the corner: it stands in the current tab, an element of its own after the
  /// label and the divider, 28 pt wide and as tall as the tab, with a quiet glyph. Armed, it keeps its place and width
  /// and the card under the bar says what the next press does (it goes by itself after 5 s and closes nothing).
  @MainActor
  func testQuietToolbarIcons() throws {
    continueAfterFailure = true
    let app = try launchLoggedIn()
    let shot = try openSession(app, "demo-willow", "naglowek-ikony")
    let popup = element(app, "header.terminalPopup")
    XCTAssertTrue(popup.exists, "header.terminalPopup in the header")
    if popup.exists {
      let frame = popup.frame
      let inner = frame.insetBy(dx: frame.width * (1 - 1 / 2.squareRoot()) / 2, dy: frame.height * (1 - 1 / 2.squareRoot()) / 2)
      let fill = shot.pixels.dominant(in: inner)
      XCTAssertGreaterThan(HeaderPixels.distance(fill, shot.background), 3, "popup: the circle stands off the column")
      let ink = try XCTUnwrap(shot.pixels.ink(in: inner, background: fill), "popup glyph")
      print("header: header.terminalPopup target \(frame.size), glyph \(ink.size)")
      XCTAssertLessThanOrEqual(max(ink.width, ink.height), 18.5, "popup: glyph \(ink.size) in target \(frame.size)")
      XCTAssertGreaterThan(max(ink.width, ink.height), 16.5, "popup: glyph at the medium scale")
      XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 43.5, "popup: touch target \(frame.size)")
    }

    let close = element(app, "header.close")
    let tab = element(app, "tab.demo-willow")
    XCTAssertTrue(close.exists && tab.exists, "the current tab and its “×”")
    let target = close.frame
    let label = tab.frame
    print("header: header.close target \(target), the tab's label \(label)")
    XCTAssertEqual(target.width, 36, accuracy: 0.5, "“×”: 36 pt wide")
    XCTAssertGreaterThanOrEqual(target.height, 43.5, "“×”: as tall as the tab")
    XCTAssertEqual(target.midY, label.midY, accuracy: 0.5, "“×” in the tab's row")
    // No divider: the label's button ends where the "×" begins, two elements side by side on one plate.
    XCTAssertEqual(target.minX - label.maxX, 0, accuracy: 0.6, "“×” right after the label: \(label) → \(target)")
    XCTAssertLessThan(target.maxX, popup.frame.minX, "the “×” is not in the corner")
    let ink = try XCTUnwrap(shot.pixels.ink(in: target, background: shot.pixels.dominant(in: target)), "“×” glyph")
    print("header: “×” glyph \(ink.size)")
    XCTAssertLessThanOrEqual(max(ink.width, ink.height), 18.5, "“×”: quiet glyph \(ink.size)")

    // The circle around the glyph, on the label's axis (2 pt below the target's middle): the wash fills only it.
    let circle = CGRect(x: target.midX - 6, y: target.midY + 2 - 6, width: 12, height: 12)
    let restingCell = shot.pixels.dominant(in: circle)
    close.tap()
    XCTAssertTrue(wait(NSPredicate(format: "label BEGINSWITH 'Na pewno?'"), close, timeout: 3), "armed “×”")
    // Single reads, no waiting: everything up to the screenshot has to fit in the 5 s of the arming.
    let card = element(app, "tabs.closeArmed")
    XCTAssertTrue(card.exists, "the arming card")
    let cardFrame = card.frame
    let armedTarget = close.frame
    let armedLabel = tab.frame
    let bar = element(app, "tabs.bar").frame
    let armed = try capture(app, "naglowek-uzbrojone-zamkniecie")
    // The card stands under the bar: over the tab row it would hide the "×" the next press needs.
    print("header: arming card \(cardFrame), bar bottom \(bar.maxY)")
    XCTAssertGreaterThanOrEqual(cardFrame.minY, bar.maxY - 0.5, "the card under the bar: \(cardFrame), bar \(bar)")
    XCTAssertFalse(cardFrame.intersects(armedTarget), "the card leaves the “×” visible: \(cardFrame)")
    XCTAssertGreaterThan(
      HeaderPixels.distance(armed.pixels.dominant(in: circle), restingCell), 3, "armed: the `err` wash in the “×”'s circle")
    XCTAssertEqual(armedTarget.minX, target.minX, accuracy: 0.5, "armed: the same place")
    XCTAssertEqual(armedTarget.width, target.width, accuracy: 0.5, "armed: the same width")
    XCTAssertEqual(armedLabel.width, label.width, accuracy: 0.5, "armed: the label keeps its width")
  }

  /// The Cmd digits are not on the bar (they stand in the rows of the project's window): with a hardware keyboard the
  /// current tab has its state square, 10 pt, 12 pt from its target's edge and on the header's inset, as without one.
  /// The project's other session stands behind the siblings chip after the "×"; a tap on the chip opens the window of
  /// the project's tabs, and while it stands the chip is selected and takes the selected fill (`TabTokens.chip`). The
  /// keyboard is faked (`RAROG_UI_TEST_HW_KEYBOARD`), so the result does not depend on the simulator.
  @MainActor
  func testShortcutKeysOnTabs() throws {
    continueAfterFailure = true
    let app = try launchLoggedIn(environment: ["RAROG_UI_TEST_HW_KEYBOARD": "1"])
    let shot = try openSession(app, "demo-willow", "naglowek-klawisze")
    let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.'"))
    XCTAssertEqual(tabs.count, 1, "only the current session is a tab")
    let tab = element(app, "tab.demo-willow").frame
    let square = try XCTUnwrap(
      shot.pixels.ink(in: Self.squareBand(tab), background: shot.pixels.dominant(in: tab), threshold: 6),
      "the state square")
    print(String(format: "nagłówek: kwadracik od %.1f pt, %.1f pt szeroki", square.minX - tab.minX, square.width))
    XCTAssertEqual(square.minX - tab.minX, 12, accuracy: 1.5, "the square from the target's edge")
    XCTAssertEqual(square.width, 10, accuracy: 1, "a square, no digit tile")
    assertInset(
      square.minX - shot.column.minX, "kwadracik bieżącej zakładki", at: Self.tabInkInset(column: shot.column))

    let chip = element(app, "tabs.siblings")
    let close = element(app, "header.close")
    XCTAssertTrue(chip.exists && close.exists, "the siblings chip and the “×”")
    XCTAssertGreaterThanOrEqual(chip.frame.minX, close.frame.maxX - 0.5, "the chip after the current tab")
    XCTAssertFalse(chip.isSelected, "at rest")
    // The capsule's middle band (the target is 44 pt, the capsule 28 pt on the label's axis).
    let band = CGRect(
      x: chip.frame.minX + 6, y: chip.frame.midY + 2 - 6, width: chip.frame.width - 12, height: 12)
    let rest = shot.pixels.dominant(in: band)
    XCTAssertGreaterThan(HeaderPixels.distance(rest, shot.background), 3, "the chip's control fill")

    chip.tap()
    let window = element(app, "search.window")
    XCTAssertTrue(window.waitForAppearance(timeout: 5), "the chip opens the window of the project's tabs")
    XCTAssertTrue(wait(NSPredicate(format: "selected == true"), chip, timeout: 3), "the chip shows the window is open")
    // A plain screenshot: `capture` hides the keyboard, which could take the window's focus.
    let screenshot = app.screenshot()
    let pixels = try XCTUnwrap(HeaderPixels(screenshot, pointsWidth: app.frame.width))
    let open = pixels.dominant(in: band)
    print(String(format: "nagłówek: chip w spoczynku #%06X, otwarty #%06X", rest, open))
    // The selected fill stands a step further from the column than the fill at rest (lighter in dark mode, darker in
    // light mode).
    XCTAssertGreaterThan(
      HeaderPixels.distance(open, shot.background), HeaderPixels.distance(rest, shot.background) + 3,
      "open: the selected fill")
    element(app, "search.row.demo-willow").tap()
    XCTAssertTrue(window.waitForDisappearance(timeout: 5), "picking the current row closes the window")
    XCTAssertTrue(wait(NSPredicate(format: "selected == false"), chip, timeout: 3), "the chip at rest again")
  }

  /// Bez klawiatury sprzętowej (iPhone, iPad z samym ekranem) przed etykietą stoi kwadracik 10 pt w kolorze stanu,
  /// także w ciszy, 12 pt od brzegu celu. Brak klawiatury test wymusza (`RAROG_UI_TEST_NO_HW_KEYBOARD`), bo
  /// symulator zgłasza ją raz tak, raz nie.
  @MainActor
  func testStateSquaresWithoutKeyboard() throws {
    continueAfterFailure = true
    let app = try launchLoggedIn(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    let shot = try openSession(app, "demo-willow", "naglowek-kwadraciki")
    let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.'"))
    XCTAssertEqual(tabs.count, 1, "only the current session is a tab; demo-willow's sibling stands behind the chip")
    let tab = element(app, "tab.demo-willow").frame
    // Pas przed etykietą: kwadracik stoi od 12 do 22 pt, etykieta zaczyna się 6 pt dalej.
    let square = try XCTUnwrap(
      shot.pixels.ink(in: Self.squareBand(tab), background: shot.pixels.dominant(in: tab), threshold: 6), "kwadracik")
    print(String(format: "nagłówek: kwadracik od %.1f pt, %.1f × %.1f pt",
                 square.minX - tab.minX, square.width, square.height))
    XCTAssertEqual(square.minX - tab.minX, 12, accuracy: 1, "kwadracik od brzegu celu")
    XCTAssertEqual(square.width, 10, accuracy: 1, "bok kwadracika")
    XCTAssertEqual(square.height, 10, accuracy: 1, "bok kwadracika")
    // `demo-willow` czeka na zgodę: jej kwadracik jest bursztynowy.
    XCTAssertNotNil(
      shot.pixels.bounds(in: tab, near: 0xFFB454) ?? shot.pixels.bounds(in: tab, near: 0x9B5700),
      "bursztynowy kwadracik zakładki, która czeka")
  }

  /// The square's rows before the label: 9 pt around the label's axis (2 pt under the target's middle), from 4 pt in,
  /// so the capsule plate's curved edge and rim stay outside; the square (10 pt) starts `tabLabelInset` in.
  private static func squareBand(_ tab: CGRect) -> CGRect {
    CGRect(x: tab.minX + 4, y: tab.midY + 2 - 4.5, width: 22, height: 9)
  }

  // MARK: - Pomocnicze

  /// Zrzut ekranu sesji z paskiem zakładek: bitmapa, kolumna szczegółu i jej tło.
  private struct Shot {
    let pixels: HeaderPixels
    let column: CGRect
    let background: UInt32
  }

  /// Otwiera sesję z listy i robi zrzut (w wyniku testu pod nazwą `name`) bez klawiatury ekranowej.
  @MainActor
  private func openSession(_ app: XCUIApplication, _ id: String, _ name: String) throws -> Shot {
    DemoServer.reveal(app, id).tap()
    let bar = element(app, "tabs.bar")
    XCTAssertTrue(bar.waitForAppearance(timeout: 10) && element(app, "header.git").waitForAppearance(timeout: 10),
                  "pasek zakładek i linia gita")
    return try capture(app, name)
  }

  @MainActor
  private func capture(_ app: XCUIApplication, _ name: String) throws -> Shot {
    DemoServer.hideKeyboard(app)
    sleep(1)
    let screenshot = app.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    let pixels = try XCTUnwrap(HeaderPixels(screenshot, pointsWidth: app.frame.width))
    let column = detailColumn(app, element(app, "tabs.bar"))
    // Tło paska tuż nad jego dolną krawędzią, przed pierwszą zakładką. Nie przy górnej krawędzi: ramka paska
    // w drzewie dostępności zaczyna się od góry ekranu (y = 0), pod paskiem nawigacji w innym kolorze.
    return Shot(pixels: pixels, column: column,
                background: pixels.color(at: CGPoint(x: column.minX + 3, y: column.maxY - 3)))
  }

  /// Pasek zakładek w poziomie przycięty do kolumny szczegółu. Na iPadzie (iOS 26+) pasek sięga pod listę
  /// (ramka od x = 0, treść wcięta obszarem bezpiecznym), więc lewą krawędzią kolumny jest prawa krawędź listy.
  /// W pionie ramka sięga od góry ekranu do dolnej krawędzi paska — liczy się tylko `maxY`.
  @MainActor
  private func detailColumn(_ app: XCUIApplication, _ bar: XCUIElement) -> CGRect {
    let list = element(app, "session.list")
    let left = list.exists && list.frame.maxX < bar.frame.midX ? max(bar.frame.minX, list.frame.maxX) : bar.frame.minX
    print(String(format: "nagłówek: kolumna od %.1f do %.1f pt", left, bar.frame.maxX))
    return CGRect(x: left, y: bar.frame.minY, width: bar.frame.maxX - left, height: bar.frame.height)
  }

  private func assertInset(
    _ value: CGFloat, _ what: String, at inset: CGFloat = HeaderChromeUITests.inset, file: StaticString = #filePath, line: UInt = #line
  ) {
    print(String(format: "nagłówek: %@ na %.1f pt", what, value))
    // Atrament litery stoi do ~1,5 pt za ramką tekstu (prawy odstęp znaku), nigdy przed nią.
    XCTAssertGreaterThanOrEqual(value, inset - 0.5, "\(what): \(value) pt", file: file, line: line)
    XCTAssertLessThanOrEqual(value, inset + 1.5, "\(what): \(value) pt", file: file, line: line)
  }

  @MainActor
  private func launchLoggedIn(environment: [String: String] = [:]) throws -> XCUIApplication {
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port, environment: environment)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "lista sesji")
    return app
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func wait(_ predicate: NSPredicate, _ object: Any, timeout: TimeInterval = 10) -> Bool {
    XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: object)], timeout: timeout) == .completed
  }
}

/// Zrzut jako bitmapa sRGB: gdzie stoi atrament (piksele odróżnialne od tła) i czy w rzędzie stoi kreska.
struct HeaderPixels {
  private let width: Int
  private let height: Int
  private let scale: CGFloat
  private let bytes: [UInt8]

  @MainActor
  init?(_ screenshot: XCUIScreenshot, pointsWidth: CGFloat) {
    guard let image = screenshot.image.cgImage, pointsWidth > 0,
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    let width = image.width
    let height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(
        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    self.width = width
    self.height = height
    self.scale = CGFloat(width) / pointsWidth
    self.bytes = bytes
  }

  func color(at point: CGPoint) -> UInt32 {
    pixel(Int(point.x * scale), Int(point.y * scale))
  }

  /// Najczęstszy kolor kadru (tło pod glifem paska nawigacji).
  func dominant(in frame: CGRect) -> UInt32 {
    var counts: [UInt32: Int] = [:]
    let (x0, x1, y0, y1) = bounds(frame)
    for y in y0..<y1 { for x in x0..<x1 { counts[pixel(x, y), default: 0] += 1 } }
    return counts.max { $0.value < $1.value }?.key ?? 0
  }

  /// Ramka (w punktach) pikseli, które wyraźnie różnią się od tła; `nil` = w kadrze nic nie stoi.
  func ink(in frame: CGRect, background: UInt32, threshold: Int = 48) -> CGRect? {
    let (x0, x1, y0, y1) = bounds(frame)
    var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
    for y in y0..<y1 {
      for x in x0..<x1 where Self.distance(pixel(x, y), background) > threshold {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
      }
    }
    guard maxX >= 0 else { return nil }
    return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                  width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
  }

  /// Ramka (w punktach) pikseli kadru w kolorze bliskim podanemu (±40 na kanał); `nil` = takiego koloru nie ma.
  func bounds(in frame: CGRect, near color: UInt32) -> CGRect? {
    let (x0, x1, y0, y1) = bounds(frame)
    var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
    for y in y0..<y1 {
      for x in x0..<x1 where Self.distance(pixel(x, y), color) <= 40 {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
      }
    }
    guard maxX >= 0 else { return nil }
    return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                  width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
  }

  /// Liczba pikseli kadru w kolorze bliskim podanemu (±40 na kanał).
  func count(in frame: CGRect, near color: UInt32) -> Int {
    let (x0, x1, y0, y1) = bounds(frame)
    var n = 0
    for y in y0..<y1 { for x in x0..<x1 where Self.distance(pixel(x, y), color) <= 40 { n += 1 } }
    return n
  }

  /// Kreska przez całą szerokość w ostatnim punkcie kadru: ≥ 90 % próbek ostatniego rzędu odstaje od tła.
  func hasLine(atBottomOf frame: CGRect, background: UInt32) -> Bool {
    let y = min(height - 1, Int((frame.maxY * scale).rounded()) - 1)
    let (x0, x1, _, _) = bounds(frame.insetBy(dx: 24, dy: 0))
    let samples = stride(from: x0, to: x1, by: 3).map { pixel($0, y) }
    guard !samples.isEmpty else { return false }
    let off = samples.filter { Self.distance($0, background) > 6 }.count
    return Double(off) >= Double(samples.count) * 0.9
  }

  private func bounds(_ frame: CGRect) -> (Int, Int, Int, Int) {
    (max(0, Int((frame.minX * scale).rounded(.down))), min(width, Int((frame.maxX * scale).rounded(.up))),
     max(0, Int((frame.minY * scale).rounded(.down))), min(height, Int((frame.maxY * scale).rounded(.up))))
  }

  private func pixel(_ x: Int, _ y: Int) -> UInt32 {
    let i = (min(max(0, y), height - 1) * width + min(max(0, x), width - 1)) * 4
    return UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2])
  }

  /// Największa różnica kanału.
  static func distance(_ a: UInt32, _ b: UInt32) -> Int {
    [16, 8, 0].map { shift in abs(Int((a >> UInt32(shift)) & 0xFF) - Int((b >> UInt32(shift)) & 0xFF)) }.max() ?? 0
  }
}
