import XCTest

/// Dymek o innej sesji NAD PROMPTEM przeciw demo: sesja odbioru (scenariusz `idle`)
/// pracuje i kończy, gdy człowiek ogląda `demo-rarog-stop` — dymek „Skończył" stoi nad polem wiadomości, 8 pt nad
/// kartą pola (transkrypt biegnie pod stopką) i na osi kolumny, a stuknięcie otwiera sesję i gasi dymek. Właściciel: łączność.
/// Sesja z czynnym polem i bez strumienia: przy zgodzie `demo-willow` pola nie ma, a `done` ma kartę
/// stanu.
final class ToastUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testDoneToastStandsAbovePromptAndOpensSession() async throws {
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let id = try await control.create("idle", label: "R5 dymek")
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "lista sesji")
    DemoServer.reveal(app, "demo-rarog-stop").tap()
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 10), "pole wiadomości demo-rarog-stop")
    DemoServer.hideKeyboard(app)

    // Realna praca i koniec tury w INNEJ sesji: running → waiting-input daje sygnał „skończył”.
    try await control.emit("delta", sessionId: id, text: "R5 dymek pracuje")
    sleep(1)
    try await control.emit("message", sessionId: id, text: "R5 dymek gotowe")
    // The toast stands for 6 s, and the checks below must reach the tap before it goes. Typed queries keep each
    // lookup short: a query over every element type walks the whole tree, which on a phone also holds the closed
    // list drawer's rows, and four such lookups outlasted the toast. Each frame is read once.
    let toast = app.buttons["toast.session"]
    XCTAssertTrue(toast.waitForAppearance(timeout: 10), "dymek o innej sesji")
    XCTAssertTrue(toast.label.hasPrefix("Skończył"), toast.label)
    sleep(1)
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = "dymek-nad-promptem"
    shot.lifetime = .keepAlways
    add(shot)
    let toastFrame = toast.frame
    let fieldFrame = field.frame
    let cardFrame = app.otherElements["composer.card"].frame
    let transcriptFrame = app.collectionViews["transcript"].frame
    XCTAssertLessThan(toastFrame.maxY, fieldFrame.minY, "dymek nad polem: \(toastFrame), pole \(fieldFrame)")
    // The transcript runs under the foot, so the toast stands 8 pt above the top of the composer card.
    XCTAssertEqual(toastFrame.maxY, cardFrame.minY - 8, accuracy: 2,
                   "8 pt nad kartą pola: \(toastFrame), karta \(cardFrame)")
    // Dymek na osi kolumny treści.
    // Pomiar w iPad Pro 11": odchyłka 0,0 pt w pionie i poziomie, z listą i bez. Pole tekstu w karcie ma
    // niesymetryczną wstawkę (5 i 10 pt), więc wobec pola tolerancja jest szersza.
    XCTAssertEqual(toastFrame.midX, transcriptFrame.midX, accuracy: 1,
                   "dymek na osi kolumny: \(toastFrame), transkrypt \(transcriptFrame)")
    XCTAssertEqual(toastFrame.midX, fieldFrame.midX, accuracy: 3, "dymek nad polem: \(toastFrame), pole \(fieldFrame)")

    toast.tap()
    XCTAssertTrue(wait("exists == true AND selected == true", element(app, "tab.\(id)")), "stuknięcie otwiera sesję")
    XCTAssertTrue(toast.waitForDisappearance(timeout: 2), "dymek zgasł")
    app.terminate()
    try await control.reset()
  }

  /// iPhone: the session panel's drawer covers the prompt, so a toast raised while it stands (here the end of a turn in
  /// another session) stands at the bottom of the drawer, one toast only, and a tap on it works.
  @MainActor
  func testToastStandsInPanelDrawerOnPhone() async throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else {
      throw XCTSkip("the panel is a drawer only on a phone; an iPad keeps it as a column")
    }
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let id = try await control.create("idle", label: "panel toast")
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.reveal(app, "demo-rarog-stop").tap()
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "the session screen")
    DemoServer.hideKeyboard(app)
    let button = element(app, "header.inspector")
    XCTAssertTrue(button.waitForAppearance(timeout: 10), "the panel button")
    button.tap()
    let panel = element(app, "inspector.panel")
    XCTAssertTrue(panel.waitForAppearance(timeout: 5), "the panel's drawer")
    sleep(1)

    try await control.emit("delta", sessionId: id, text: "panel toast working")
    sleep(1)
    try await control.emit("message", sessionId: id, text: "panel toast done")
    let toast = element(app, "toast.session")
    XCTAssertTrue(toast.waitForAppearance(timeout: 10), "the toast over the panel's drawer")
    XCTAssertTrue(toast.isHittable, "the toast is on top, not under the drawer: \(toast.frame)")
    XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "toast.session").count, 1, "one toast only")
    let drawer = panel.frame
    XCTAssertGreaterThan(toast.frame.minY, drawer.minY, "inside the drawer: \(toast.frame), drawer \(drawer)")
    XCTAssertGreaterThanOrEqual(toast.frame.minX, drawer.minX - 1, "over the drawer: \(toast.frame), drawer \(drawer)")
    XCTAssertLessThanOrEqual(toast.frame.maxY, app.frame.maxY - 16, "at the bottom of the drawer: \(toast.frame)")
    XCTAssertGreaterThan(
      toast.frame.midY, drawer.midY, "in the lower half of the drawer: \(toast.frame), drawer \(drawer)")
    toast.tap()
    XCTAssertTrue(toast.waitForDisappearance(timeout: 2), "a tap takes the toast away")
    app.terminate()
    try await control.reset()
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func wait(_ format: String, _ object: Any, timeout: TimeInterval = 10) -> Bool {
    let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: object)
    return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
  }
}
