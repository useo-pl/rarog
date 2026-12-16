import XCTest

/// A horizontal swipe that starts anywhere on a phone's screen: rightward brings in the list, leftward on a Claude
/// session the right panel, while nothing is open. An open drawer closes with its own gestures; a vertical or steep
/// drag scrolls. The drags start away from the window's edges and move slowly (300 pt/s), as a finger does: a fast
/// drag from XCUITest arrives as one step of some 30 pt, where the transcript's scroll can take a diagonal first.
///
/// One test per case of the phone's layouts: the list as a drawer (every phone in portrait, a folded foldable) and the
/// list as a column (a large phone in landscape at its own size classes). A test skips where the device has no such
/// layout. The drawer cases run at the runner's size classes:
/// `TEST_RUNNER_RAROG_UI_TEST_SIZE_CLASS=regular` gives the app regular ones (a regular phone narrower than the
/// column). Screenshots go to `RAROG_SCREENSHOT_DIR` when it is set.
final class PanelSwipeUITests: XCTestCase {
  private let showList = "Pokaż listę sesji"
  private let hideList = "Ukryj listę sesji"
  /// A demo session without an open dialog: its message field stands.
  private let session = "demo-rarog"
  /// A terminal route for a session outside the list: the demo has no terminal, so the screen stands unconnected.
  private let terminalURL = "rarog://terminal/0123456789abcdef?session=demo-not-listed"
  /// A finger's pace; XCUITest's default drag starts with one long step.
  private let slow = XCUIGestureVelocity(300)

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  // MARK: - The list as a drawer, nothing open

  /// A rightward swipe in the middle of a Claude session opens the list's drawer.
  @MainActor
  func testRightSwipeOnAClaudeSessionOpensTheList() throws {
    let app = try launchOnSession()
    let window = app.windows.firstMatch.frame
    drag(app, from: CGPoint(x: window.midX - 80, y: window.midY), by: CGVector(dx: 180, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), hideList), "the swipe opens the list's drawer")
    XCTAssertTrue(waitHittable(element(app, "session.list")), "the list in the drawer")
    XCTAssertFalse(element(app, "inspector.panel").exists, "no panel")
    shot("d1-list")
    app.terminate()
  }

  /// A leftward swipe in the middle of a Claude session opens the right panel's drawer.
  @MainActor
  func testLeftSwipeOnAClaudeSessionOpensThePanel() throws {
    let app = try launchOnSession()
    let window = app.windows.firstMatch.frame
    drag(app, from: CGPoint(x: window.midX + 80, y: window.midY), by: CGVector(dx: -180, dy: 0))
    XCTAssertTrue(element(app, "inspector.panel").waitForAppearance(timeout: 10), "the swipe opens the panel")
    XCTAssertEqual(toggle(app).label, showList, "the list stays closed")
    shot("d2-panel")
    app.terminate()
  }

  /// A rightward swipe on another screen than a Claude session (the Inbox) opens the list's drawer.
  @MainActor
  func testRightSwipeOnTheInboxOpensTheList() throws {
    let app = try launchOnList()
    let inboxButton = element(app, "list.inbox")
    XCTAssertTrue(inboxButton.waitForAppearance(timeout: 10), "the Inbox button on the list")
    inboxButton.tap()
    XCTAssertTrue(element(app, "inbox.screen").waitForAppearance(timeout: 10), "the Inbox")
    XCTAssertTrue(waitLabel(toggle(app), showList), "the Inbox under the closed drawer")
    settle(1)
    let window = app.windows.firstMatch.frame
    drag(app, from: CGPoint(x: window.midX - 80, y: window.midY), by: CGVector(dx: 180, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), hideList), "the swipe opens the list's drawer over the Inbox")
    shot("d3-inbox")
    app.terminate()
  }

  /// A leftward swipe on another screen than a Claude session (a terminal) does nothing: that screen has no panel.
  @MainActor
  func testLeftSwipeOnATerminalOpensNothing() throws {
    let app = try launchOnTerminal()
    let surface = try terminalSurface(app)
    drag(app, from: CGPoint(x: surface.frame.midX + 80, y: surface.frame.midY), by: CGVector(dx: -180, dy: 0))
    settle(1.5)
    XCTAssertEqual(toggle(app).label, showList, "the list stays closed")
    XCTAssertFalse(element(app, "inspector.panel").exists, "no panel")
    XCTAssertTrue(element(app, "terminal.close").exists, "the terminal stays on screen")
    app.terminate()
  }

  /// With no screen open the list fills the window, and swipes across it open nothing.
  @MainActor
  func testSwipesWithNoScreenOpenNothing() throws {
    let app = try launchOnList()
    let list = element(app, "session.list")
    let title = element(app, "list.title")
    XCTAssertTrue(title.waitForAppearance(timeout: 10), "the list's title")
    // On the list's bar, below the title: no row and its own swipe actions under the finger.
    let y = title.frame.maxY + 6
    let window = app.windows.firstMatch.frame
    drag(app, from: CGPoint(x: window.midX - 80, y: y), by: CGVector(dx: 180, dy: 0))
    drag(app, from: CGPoint(x: window.midX + 80, y: y), by: CGVector(dx: -180, dy: 0))
    settle(1)
    XCTAssertTrue(list.exists && list.isHittable, "the list still fills the window")
    XCTAssertFalse(toggle(app).exists, "no screen opened")
    XCTAssertFalse(element(app, "inspector.panel").exists, "no panel")
    app.terminate()
  }

  // MARK: - An open drawer keeps its own gestures

  /// A leftward swipe on the dimmed session beside the open list closes it.
  @MainActor
  func testLeftSwipeBesideTheOpenListClosesIt() throws {
    let app = try launchOnSession()
    try openList(app)
    drag(app, from: dimPoint(app, beside: element(app, "session.list")), by: CGVector(dx: -120, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), showList), "the swipe closes the list's drawer")
    app.terminate()
  }

  /// A slow leftward drag on the dimmed session beside the open list takes the drawer out with the finger: a short one
  /// moves it partway while the finger is down and lets it go back open on the lift, a long one closes it; so does a
  /// long one that starts on the drawer's filter row, off the rows. A short drag that starts on a filter segment does
  /// not switch the filter, and one that starts on a row is the row's own swipe and leaves the drawer in place. The
  /// drawer's farthest travel under the finger comes from the app's Debug probe (`RAROG_UI_TEST_DRAWER_PUSH`): a test
  /// cannot read a frame while its finger is down.
  @MainActor
  func testSlowLeftDragOnTheOpenListTakesItOutWithTheFinger() throws {
    let app = try launchOnSession(drawerProbe: true)
    try openList(app)
    let list = element(app, "session.list")
    let place = list.frame.minX
    drag(app, from: dimPoint(app, beside: list), by: CGVector(dx: -32, dy: 0))
    settle(1)
    let farthest = Int(element(app, "list.drawer").value as? String ?? "") ?? 0
    XCTAssertGreaterThan(farthest, 5, "the drawer moved partway with the finger while it was down")
    XCTAssertEqual(toggle(app).label, hideList, "a short drag lets the drawer go back open")
    XCTAssertEqual(list.frame.minX, place, accuracy: 1, "back in its place")

    // A short drag that starts on a filter segment moves the drawer and leaves the filter as it was: the lift is not
    // the segment's tap.
    let all = element(app, "list.filter.all"), working = element(app, "list.filter.working")
    XCTAssertTrue(waitHittable(working) && all.isSelected, "the filter row, All chosen")
    drag(app, from: CGPoint(x: working.frame.midX + 15, y: working.frame.midY), by: CGVector(dx: -32, dy: 0))
    settle(1)
    XCTAssertTrue(all.isSelected && !working.isSelected, "the drag on a segment does not switch the filter")
    XCTAssertEqual(toggle(app).label, hideList, "and the drawer goes back open")

    // A drag that starts on a row is the row's own swipe: the drawer stays where it is.
    let row = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'session.' AND identifier != 'session.list'")).firstMatch
    XCTAssertTrue(waitHittable(row), "a session's row in the drawer")
    drag(app, from: CGPoint(x: row.frame.maxX - 30, y: row.frame.midY), by: CGVector(dx: -90, dy: 0))
    settle(1)
    XCTAssertEqual(element(app, "list.drawer").value as? String, "0", "a drag on a row does not move the drawer")
    XCTAssertEqual(toggle(app).label, hideList, "and leaves it open")
    XCTAssertEqual(list.frame.minX, place, accuracy: 1, "in its place")
    // The row's actions go back with a tap on its other end.
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: row.frame.minX + 30, dy: row.frame.midY)).tap()
    settle(1)

    drag(app, from: dimPoint(app, beside: list), by: CGVector(dx: -160, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), showList), "a long drag on the dim closes the drawer")

    try openList(app)
    let filters = element(app, "list.filter")
    XCTAssertTrue(waitHittable(filters), "the list's filter row")
    drag(app, from: CGPoint(x: filters.frame.maxX - 40, y: filters.frame.midY), by: CGVector(dx: -160, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), showList), "a long drag on the drawer's filter row closes it")
    try openList(app)
    XCTAssertTrue(all.isSelected, "and leaves the filter as it was")
    app.terminate()
  }

  /// A short leftward drag that starts on a jump pill takes the drawer partway out and lets it go back, and the lift
  /// is not the pill's tap: the list stays where it was instead of jumping to the next agent that needs the human.
  @MainActor
  func testShortLeftDragOnAJumpPillMovesTheDrawerAndNotTheList() throws {
    let app = try launchOnSession(drawerProbe: true)
    try openList(app)
    let pill = try XCTUnwrap(jumpPill(app), "a jump pill over the drawer's list")
    let row = try XCTUnwrap(steadyRow(app, clearOf: pill), "a session's row in sight")
    let before = row.frame
    drag(app, from: CGPoint(x: pill.frame.midX + 15, y: pill.frame.midY), by: CGVector(dx: -32, dy: 0))
    settle(1)
    let farthest = Int(element(app, "list.drawer").value as? String ?? "") ?? 0
    XCTAssertGreaterThan(farthest, 5, "the drawer moved partway with the finger while it was down")
    XCTAssertEqual(toggle(app).label, hideList, "a short drag lets the drawer go back open")
    DemoServer.waitUntilStill(row)
    XCTAssertTrue(row.exists, "the row stays in sight")
    XCTAssertEqual(row.frame.minY, before.minY, accuracy: 1, "the drag on the pill does not scroll the list")
    app.terminate()
  }

  /// A short leftward drag that starts on the drawer's title menu or on its Settings button moves the drawer and opens
  /// neither: the lift is not their tap.
  @MainActor
  func testShortLeftDragOnTheDrawerBarOpensNothing() throws {
    let app = try launchOnSession(drawerProbe: true)
    try openList(app)
    let title = element(app, "list.title")
    XCTAssertTrue(waitHittable(title), "the drawer's title menu")
    drag(app, from: CGPoint(x: title.frame.midX + 15, y: title.frame.midY), by: CGVector(dx: -52, dy: 0))
    settle(1)
    XCTAssertGreaterThan(Int(element(app, "list.drawer").value as? String ?? "") ?? 0, 5, "the drawer moved")
    let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tylko aktywne")).firstMatch
    XCTAssertFalse(option.exists, "the title's menu stays closed")
    XCTAssertEqual(toggle(app).label, hideList, "and the drawer goes back open")

    assertShortBarDragOpensNothing(app, button: "list.settings", window: "settings.form")
    app.terminate()
  }

  /// A short leftward drag that starts on the drawer bar's magnifier moves the drawer and leaves the session search
  /// closed: the lift is not the magnifier's tap.
  @MainActor
  func testShortLeftDragOnTheDrawerSearchButtonOpensNoSearch() throws {
    let app = try launchOnSession(drawerProbe: true)
    try openList(app)
    assertShortBarDragOpensNothing(app, button: "list.search", window: "search.window")
    app.terminate()
  }

  /// A short leftward drag that starts on the drawer bar's New Session button moves the drawer and leaves the New
  /// Session form closed: the lift is not the button's tap.
  @MainActor
  func testShortLeftDragOnTheDrawerNewSessionButtonOpensNoForm() throws {
    let app = try launchOnSession(drawerProbe: true)
    try openList(app)
    assertShortBarDragOpensNothing(app, button: "list.newSession", window: "newSession.sheet")
    app.terminate()
  }

  /// At a text size where the filter segments do not fit the drawer and their row scrolls sideways, a leftward drag
  /// on the row is the row's own: it scrolls the segments and leaves the drawer in place and open.
  @MainActor
  func testLeftDragOnTheScrollingFilterRowScrollsItAndLeavesTheDrawer() throws {
    let app = try launchOnSession(
      drawerProbe: true, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
    try openList(app)
    let filters = element(app, "list.filter")
    let all = element(app, "list.filter.all"), unread = element(app, "list.filter.unread")
    XCTAssertTrue(waitHittable(all), "the filter row")
    XCTAssertGreaterThan(unread.frame.maxX, filters.frame.maxX + 1, "the segments do not fit and the row scrolls")
    let before = all.frame.minX
    drag(app, from: CGPoint(x: filters.frame.maxX - 30, y: filters.frame.midY), by: CGVector(dx: -120, dy: 0))
    settle(1)
    XCTAssertEqual(toggle(app).label, hideList, "the drawer stays open")
    XCTAssertEqual(element(app, "list.drawer").value as? String, "0", "and in place")
    XCTAssertLessThan(all.frame.minX, before - 20, "the drag scrolls the segments")
    app.terminate()
  }

  /// A rightward swipe on the open list's drawer and on the dimmed session beside it leaves the drawer open.
  @MainActor
  func testRightSwipeOnTheOpenListLeavesItOpen() throws {
    let app = try launchOnSession()
    try openList(app)
    let list = element(app, "session.list")
    let title = element(app, "list.title")
    XCTAssertTrue(title.waitForAppearance(timeout: 5), "the list's title")
    drag(app, from: CGPoint(x: list.frame.minX + 40, y: title.frame.maxY + 6), by: CGVector(dx: 120, dy: 0))
    settle(1)
    XCTAssertEqual(toggle(app).label, hideList, "a swipe on the drawer leaves it open")
    // Across the whole dimmed strip beside the drawer.
    let window = app.windows.firstMatch.frame
    let strip = window.maxX - list.frame.maxX - 12
    drag(app, from: CGPoint(x: list.frame.maxX + 6, y: window.midY), by: CGVector(dx: strip, dy: 0))
    settle(1)
    XCTAssertEqual(toggle(app).label, hideList, "a swipe on the dimmed session leaves it open")
    XCTAssertTrue(list.isHittable, "the list in reach")
    XCTAssertFalse(element(app, "inspector.panel").exists, "no panel over it")
    app.terminate()
  }

  /// A rightward swipe on the dimmed session beside the open panel closes it.
  @MainActor
  func testRightSwipeBesideTheOpenPanelClosesIt() throws {
    let app = try launchOnSession()
    let panel = try openPanel(app)
    let window = app.windows.firstMatch.frame
    let dim = CGPoint(x: (window.minX + panel.frame.minX) / 2, y: window.midY)
    drag(app, from: dim, by: CGVector(dx: 150, dy: 0))
    XCTAssertTrue(panel.waitForDisappearance(timeout: 10), "the swipe closes the panel's drawer")
    XCTAssertEqual(toggle(app).label, showList, "the list stays closed")
    app.terminate()
  }

  /// A leftward swipe on the open panel and on the dimmed session beside it leaves the panel open.
  @MainActor
  func testLeftSwipeOnTheOpenPanelLeavesItOpen() throws {
    let app = try launchOnSession()
    let panel = try openPanel(app)
    let window = app.windows.firstMatch.frame
    drag(app, from: CGPoint(x: panel.frame.midX + 60, y: panel.frame.minY + 60), by: CGVector(dx: -120, dy: 0))
    let dim = CGPoint(x: (window.minX + panel.frame.minX) / 2 + 10, y: window.midY)
    drag(app, from: dim, by: CGVector(dx: -30, dy: 0))
    settle(1)
    XCTAssertTrue(waitHittable(panel), "the panel stays open")
    XCTAssertEqual(toggle(app).label, showList, "no list over it")
    app.terminate()
  }

  // MARK: - The list as a column

  /// With the list's column hidden, a rightward swipe on the session shows it.
  @MainActor
  func testRightSwipeShowsTheHiddenListColumn() throws {
    let app = try launchOnColumn()
    setList(app, shown: false)
    let window = app.windows.firstMatch.frame
    drag(app, from: CGPoint(x: window.midX - 80, y: window.midY), by: CGVector(dx: 180, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), hideList), "the swipe shows the list's column")
    XCTAssertTrue(try isColumn(app), "the list stands beside the session")
    shot("p1-column")
    app.terminate()
  }

  /// With the list's column shown, a rightward swipe on the session changes nothing.
  @MainActor
  func testRightSwipeBesideTheShownColumnChangesNothing() throws {
    let app = try launchOnColumn()
    let session = try sessionFrame(app)
    drag(app, from: CGPoint(x: session.midX - 60, y: session.midY), by: CGVector(dx: 150, dy: 0))
    settle(1.5)
    XCTAssertEqual(toggle(app).label, hideList, "the list stays shown")
    XCTAssertFalse(element(app, "inspector.panel").exists, "no panel")
    app.terminate()
  }

  /// Beside the list's column a leftward swipe on a Claude session opens the panel's drawer.
  @MainActor
  func testLeftSwipeBesideTheColumnOpensThePanel() throws {
    let app = try launchOnColumn()
    let session = try sessionFrame(app)
    drag(app, from: CGPoint(x: session.midX + 60, y: session.midY), by: CGVector(dx: -150, dy: 0))
    XCTAssertTrue(element(app, "inspector.panel").waitForAppearance(timeout: 10), "the swipe opens the panel")
    shot("p3-panel")
    app.terminate()
  }

  /// A swipe that starts in the list's column opens nothing.
  @MainActor
  func testSwipesInTheListColumnOpenNothing() throws {
    let app = try launchOnColumn()
    let list = element(app, "session.list")
    let title = element(app, "list.title")
    XCTAssertTrue(title.waitForAppearance(timeout: 5), "the list's title")
    let y = title.frame.maxY + 6
    drag(app, from: CGPoint(x: list.frame.minX + 40, y: y), by: CGVector(dx: 150, dy: 0))
    drag(app, from: CGPoint(x: list.frame.maxX - 40, y: y), by: CGVector(dx: -150, dy: 0))
    settle(1.5)
    XCTAssertEqual(toggle(app).label, hideList, "the list stays shown")
    XCTAssertFalse(element(app, "inspector.panel").exists, "no panel")
    app.terminate()
  }

  // MARK: - The first step's axis and the gestures under the finger

  /// A slow drag 30° off the horizontal is a swipe: it opens the list and leaves the transcript where it stood.
  @MainActor
  func testSlowDragAtThirtyDegreesOpensTheList() throws {
    let app = try launchOnSession()
    let transcript = try onTranscript(app)
    let jump = element(app, "transcript.jump")
    XCTAssertFalse(jump.exists && jump.isHittable, "the transcript starts at its bottom")
    // Downward, where the transcript has room to scroll: its 90 pt of drop would take it off its bottom, past the
    // jump bar's 40 pt, if the transcript scrolled along with the swipe.
    drag(app, from: CGPoint(x: transcript.midX - 80, y: transcript.minY + 40), by: angled(30, length: 180, up: false))
    XCTAssertTrue(waitLabel(toggle(app), hideList), "a 30° drag opens the list's drawer")
    let list = element(app, "session.list")
    XCTAssertTrue(waitHittable(list), "the list in the opened drawer")
    let dim = dimPoint(app, beside: list)
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: dim.x, dy: dim.y)).tap()
    XCTAssertTrue(waitLabel(toggle(app), showList), "a tap on the dimmed session closes the list's drawer")
    settle(1.5)
    XCTAssertFalse(jump.exists && jump.isHittable, "the swipe left the transcript at its bottom")
    app.terminate()
  }

  /// A slow drag 60° off the horizontal scrolls the transcript and opens nothing.
  @MainActor
  func testSlowDragAtSixtyDegreesScrollsTheTranscript() throws {
    let app = try launchOnSession()
    let transcript = try onTranscript(app)
    let jump = element(app, "transcript.jump")
    XCTAssertFalse(jump.exists && jump.isHittable, "the transcript starts at its bottom")
    // Downward: the transcript leaves its bottom, which the jump bar shows.
    drag(app, from: CGPoint(x: transcript.midX - 60, y: transcript.minY + 40), by: angled(60, length: 240, up: false))
    XCTAssertTrue(jump.waitForAppearance(timeout: 5), "a 60° drag scrolls the transcript")
    XCTAssertEqual(toggle(app).label, showList, "and opens no list")
    XCTAssertFalse(element(app, "inspector.panel").exists, "nor the panel")
    app.terminate()
  }

  /// A swipe that starts on the draft in the message field, away from its caret, opens the list as on the session,
  /// and the draft stays.
  @MainActor
  func testSwipeOverADraftOpensTheList() throws {
    let app = try launchOnSession()
    let field = app.textViews["composer.field"]
    field.tap()
    settle(1)
    // One line on every phone: a wrapped draft can leave its last word, and the caret after it, beside the start,
    // and a touch that near the caret moves the caret instead.
    let draft = "A one-line draft to swipe over"
    field.typeText(draft)
    settle(1)
    DemoServer.hideKeyboard(app)
    settle(1)
    // On the draft's first word, well before the caret after its last one.
    let frame = field.frame
    drag(app, from: CGPoint(x: frame.minX + 24, y: frame.minY + 14), by: CGVector(dx: 180, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), hideList), "the swipe over the draft opens the list's drawer")
    XCTAssertEqual(field.value as? String, draft, "the draft stays as it was")
    app.terminate()
  }

  /// A rightward swipe over a terminal without a selection opens the list.
  @MainActor
  func testRightSwipeOverTheTerminalOpensTheList() throws {
    let app = try launchOnTerminal()
    let surface = try terminalSurface(app)
    drag(app, from: CGPoint(x: surface.frame.midX - 80, y: surface.frame.midY), by: CGVector(dx: 180, dy: 0))
    XCTAssertTrue(waitLabel(toggle(app), hideList), "the swipe over the terminal opens the list's drawer")
    shot("d3-terminal")
    app.terminate()
  }

  // MARK: - Steps

  @MainActor
  private func phoneOnly() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("a phone layout") }
  }

  /// The runner's size classes for the app (`TEST_RUNNER_RAROG_UI_TEST_SIZE_CLASS`), without the hardware keyboard.
  private var environment: [String: String] {
    var environment = ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"]
    if let sizeClass = ProcessInfo.processInfo.environment["RAROG_UI_TEST_SIZE_CLASS"] {
      environment["RAROG_UI_TEST_SIZE_CLASS"] = sizeClass
    }
    return environment
  }

  /// The list alone in portrait, no screen open.
  /// `arguments` go to the app's launch on top of the language ones (a text size).
  @MainActor
  private func launchOnList(environment: [String: String]? = nil, arguments: [String] = []) throws -> XCUIApplication {
    try phoneOnly()
    let port = try DemoServer.requirePort()
    if environment == nil { XCUIDevice.shared.orientation = .portrait }
    let app: XCUIApplication
    if arguments.isEmpty {
      app = DemoServer.launch(port: port, environment: environment ?? self.environment)
    } else {
      app = DemoServer.makeApp()
      app.launchEnvironment["RAROG_UI_TEST_BASE_URL"] = "http://127.0.0.1:\(port)"
      app.launchEnvironment["RAROG_UI_TEST_RESET"] = "1"
      app.launchEnvironment.merge(environment ?? self.environment) { $1 }
      app.launchArguments += arguments
      app.launch()
    }
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    return app
  }

  /// A Claude session in portrait with the list's drawer closed; `drawerProbe` turns on the app's probe of the list
  /// drawer's travel under the finger, `arguments` go to the app's launch.
  @MainActor
  private func launchOnSession(drawerProbe: Bool = false, arguments: [String] = []) throws -> XCUIApplication {
    var probe = environment
    probe["RAROG_UI_TEST_DRAWER_PUSH"] = "1"
    if drawerProbe { XCUIDevice.shared.orientation = .portrait }
    let app = try launchOnList(environment: drawerProbe ? probe : nil, arguments: arguments)
    try open(app, "rarog://session/\(session)")
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "the session's message field")
    XCTAssertTrue(waitLabel(toggle(app), showList), "the session under the closed drawer")
    return app
  }

  /// A terminal in portrait with the list's drawer closed.
  @MainActor
  private func launchOnTerminal() throws -> XCUIApplication {
    let app = try launchOnList()
    try open(app, terminalURL)
    XCTAssertTrue(element(app, "terminal.close").waitForAppearance(timeout: 10), "the terminal screen")
    XCTAssertTrue(waitLabel(toggle(app), showList), "the terminal under the closed drawer")
    return app
  }

  /// A Claude session in landscape at the phone's own size classes, where a large phone stands the list as a column
  /// (a regular width and a compact height); skips where the window keeps the list in a drawer. Forced regular size
  /// classes would not do: at a regular height the column needs a window wider than this simulator's phone in
  /// landscape (`ListPlacement`).
  @MainActor
  private func launchOnColumn() throws -> XCUIApplication {
    try phoneOnly()
    XCUIDevice.shared.orientation = .landscapeLeft
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    let app = try launchOnList(environment: ["RAROG_UI_TEST_NO_HW_KEYBOARD": "1"])
    try open(app, "rarog://session/\(session)")
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 10), "the session's message field")
    setList(app, shown: true)
    guard try isColumn(app) else {
      throw XCTSkip("this phone keeps the list in a drawer in landscape: \(app.windows.firstMatch.frame)")
    }
    return app
  }

  @MainActor
  private func open(_ app: XCUIApplication, _ link: String) throws {
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
    XCTAssertTrue(toggle(app).waitForAppearance(timeout: 10), "the screen's header with the list toggle")
    settle(2)
    let tip = app.buttons["Continue"]
    if tip.exists { tip.tap() }
    DemoServer.hideKeyboard(app)
    settle(1)
  }

  /// The list stands beside the session: its column ends where the message field starts.
  @MainActor
  private func isColumn(_ app: XCUIApplication) throws -> Bool {
    let list = element(app, "session.list")
    let field = app.textViews["composer.field"]
    guard toggle(app).label == hideList, list.exists, field.exists else { return false }
    return list.frame.maxX <= field.frame.minX + 1
  }

  /// The session's part of the window beside the list's column, between the header and the message field.
  @MainActor
  private func sessionFrame(_ app: XCUIApplication) throws -> CGRect {
    let list = element(app, "session.list")
    let field = app.textViews["composer.field"]
    let window = app.windows.firstMatch.frame
    let left = list.exists && toggle(app).label == hideList ? list.frame.maxX : window.minX
    return CGRect(x: left, y: window.minY + 120, width: window.maxX - left, height: field.frame.minY - 140)
  }

  /// Shows or hides the list's column with the header's toggle.
  @MainActor
  private func setList(_ app: XCUIApplication, shown: Bool) {
    let toggle = toggle(app)
    if (toggle.label == hideList) != shown { toggle.tap() }
    XCTAssertTrue(waitLabel(toggle, shown ? hideList : showList), "the list \(shown ? "shown" : "hidden")")
    settle(1)
  }

  @MainActor
  private func openList(_ app: XCUIApplication) throws {
    toggle(app).tap()
    XCTAssertTrue(waitLabel(toggle(app), hideList), "the toggle opens the list's drawer")
    XCTAssertTrue(waitHittable(element(app, "session.list")), "the list in the drawer")
    settle(1)
  }

  @MainActor
  private func openPanel(_ app: XCUIApplication) throws -> XCUIElement {
    let button = element(app, "header.inspector")
    XCTAssertTrue(waitHittable(button), "the panel button")
    button.tap()
    let panel = element(app, "inspector.panel")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10) && waitHittable(panel), "the button opens the panel")
    settle(1)
    return panel
  }

  /// The middle of the dimmed strip of the session beside the open list.
  @MainActor
  private func dimPoint(_ app: XCUIApplication, beside list: XCUIElement) -> CGPoint {
    let window = app.windows.firstMatch.frame
    return CGPoint(x: (list.frame.maxX + window.maxX) / 2, y: window.midY)
  }

  /// A jump pill in reach over the open drawer's list; the list scrolls a step at a time, up and then down, until one
  /// shows. `nil` = none showed.
  @MainActor
  private func jumpPill(_ app: XCUIApplication) -> XCUIElement? {
    let list = element(app, "session.list")
    let pills = [element(app, "list.jump.below"), element(app, "list.jump.above")]
    for step in [0, -200, -200, -200, 200, 200, 200, 200, 200] {
      if step != 0 {
        let start = CGPoint(x: list.frame.minX + 16, y: list.frame.midY - CGFloat(step) / 2)
        drag(app, from: start, by: CGVector(dx: 0, dy: step))
        settle(1)
      }
      if let pill = pills.first(where: { $0.exists && $0.isHittable }) {
        DemoServer.waitUntilStill(pill)
        return pill
      }
    }
    return nil
  }

  /// A session's row in the drawer's list that the pill does not cover, at rest.
  @MainActor
  private func steadyRow(_ app: XCUIApplication, clearOf pill: XCUIElement) -> XCUIElement? {
    let rows = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'session.' AND identifier != 'session.list'"))
      .allElementsBoundByIndex
    guard let row = rows.first(where: { $0.isHittable && !$0.frame.intersects(pill.frame) }) else { return nil }
    DemoServer.waitUntilStill(row)
    return row
  }

  /// The transcript's part above the message field, in reach.
  @MainActor
  private func onTranscript(_ app: XCUIApplication) throws -> CGRect {
    let transcript = app.collectionViews["transcript"]
    XCTAssertTrue(transcript.waitForAppearance(timeout: 10), "the transcript")
    let field = app.textViews["composer.field"]
    let frame = transcript.frame
    return CGRect(x: frame.minX, y: frame.minY + 60, width: frame.width, height: field.frame.minY - frame.minY - 120)
  }

  @MainActor
  private func terminalSurface(_ app: XCUIApplication) throws -> XCUIElement {
    let surface = element(app, "terminal.surface.view")
    XCTAssertTrue(surface.waitForAppearance(timeout: 10), "the terminal's surface")
    return surface
  }

  /// A slow leftward drag from the open drawer bar's `button` moves the drawer and opens no `window`, and the drawer
  /// goes back open. The drawer follows the finger only past its 20 pt start and closes once it is 40 pt out, so a
  /// 52 pt drag takes it some 30 pt out and lets it go back.
  @MainActor
  private func assertShortBarDragOpensNothing(
    _ app: XCUIApplication, button: String, window: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let target = element(app, button)
    XCTAssertTrue(waitHittable(target), "the drawer's \(button)", file: file, line: line)
    drag(app, from: CGPoint(x: target.frame.midX + 10, y: target.frame.midY), by: CGVector(dx: -52, dy: 0))
    settle(1)
    let farthest = Int(element(app, "list.drawer").value as? String ?? "") ?? 0
    XCTAssertGreaterThan(farthest, 5, "\(button): the drawer moved", file: file, line: line)
    XCTAssertFalse(element(app, window).exists, "\(button): \(window) stays closed", file: file, line: line)
    XCTAssertEqual(toggle(app).label, hideList, "\(button): the drawer goes back open", file: file, line: line)
  }

  /// A drag `length` long at `degrees` off the horizontal, rightward, upward or downward.
  private func angled(_ degrees: Double, length: Double, up: Bool) -> CGVector {
    let radians = degrees * .pi / 180
    return CGVector(dx: length * cos(radians), dy: (up ? -1 : 1) * length * sin(radians))
  }

  /// A slow drag from `start` (window points) by `vector`, lifted at once.
  @MainActor
  private func drag(_ app: XCUIApplication, from start: CGPoint, by vector: CGVector) {
    let origin = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: start.x, dy: start.y))
    origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(vector), withVelocity: slow, thenHoldForDuration: 0)
  }

  @MainActor
  private func toggle(_ app: XCUIApplication) -> XCUIElement {
    element(app, "header.listToggle")
  }

  @MainActor
  private func waitHittable(_ view: XCUIElement, timeout: TimeInterval = 5) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
      if view.exists, view.isHittable { return true }
      settle(0.25)
    } while Date() < deadline
    return false
  }

  private func waitLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 10) -> Bool {
    let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
    return XCTWaiter.wait(for: [state], timeout: timeout) == .completed
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func settle(_ seconds: TimeInterval) {
    Thread.sleep(forTimeInterval: seconds)
  }

  private func shot(_ name: String) {
    guard let dir = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else { return }
    try? XCUIScreen.main.screenshot().pngRepresentation.write(
      to: URL(fileURLWithPath: dir).appending(path: "swipe-\(name).png"))
  }
}
