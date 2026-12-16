import XCTest

/// Tool cards, a series of steps, the Scroll to Bottom bar, the return to the remembered place and the time marker,
/// against the demo server. `demo-data-loader` (done, no turn) has a plan, four tool steps in a row, a file write with
/// a 50-line mini diff and an answer; `demo-willow-parser` has a 31-minute gap before its answer. Where the write card
/// stands depends on the screen: on an iPad it stands with the mini diff's tail at the bottom, on a phone the last
/// answer alone is taller than the transcript above the foot, so the test scrolls toward older to reach the card and
/// its tail.
final class TranscriptToolsUITests: XCTestCase {
  /// The wait after an action. On a phone one look at an element can take about 5 s (the query walks the whole
  /// accessibility tree), so a 5 s wait can end inside its first look, after the screen has already changed.
  static let settle: TimeInterval = 15

  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testToolCardsSeriesJumpBarAndReturn() throws {
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "the session list")
    let row = DemoServer.reveal(app, "demo-data-loader")
    XCTAssertTrue(row.exists, "the data-loader session in the list")
    row.tap()
    DemoServer.hideKeyboard(app)
    let transcript = app.collectionViews["transcript"]
    let jump = app.buttons["transcript.jump"]

    // The session opens at the bottom: the end of the turn's last answer is on screen, and there is no Scroll to
    // Bottom bar.
    let answer = app.textViews.matching(NSPredicate(
      format: "identifier BEGINSWITH 'message.m' AND label CONTAINS %@", "odpalić to samo")).firstMatch
    XCTAssertTrue(answer.waitForAppearance(timeout: 10), "the turn's last answer")
    XCTAssertTrue(
      transcript.frame.contains(CGPoint(x: answer.frame.midX, y: answer.frame.maxY - 1)),
      "the last answer's end at the bottom: \(answer.frame) in \(transcript.frame)")
    XCTAssertFalse(jump.exists, "no bar at the bottom")

    // A file write: the mini diff is open from the start with 12 lines, the rest under a disclosure. The card stands
    // above the last answer: on an iPad near the bottom, on a phone above the visible part of the transcript.
    let edit = button(app, labelPrefix: "Write: src/import/report.ts")
    XCTAssertTrue(scroll(app, transcript, toReveal: edit, up: true), "the write card above the answer")
    XCTAssertTrue(edit.label.contains("50 dodanych linii"), edit.label)
    XCTAssertEqual(edit.value as? String, "rozwinięte")
    let more = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.more'")).firstMatch
    XCTAssertTrue(more.exists, "the mini diff's tail")
    XCTAssertEqual(more.label, "… jeszcze 38 linii")

    // A series: the disclosure stands above the newest step, with the three earlier ones hidden; expanding keeps the
    // disclosure under the finger, so the steps appear ABOVE it.
    let chip = app.buttons["transcript.toolRun"]
    XCTAssertTrue(scroll(app, transcript, toReveal: chip, up: true), "the series disclosure")
    XCTAssertEqual(chip.label, "wcześniejsze kroki (3)")
    let firstStep = button(app, labelPrefix: "Read: data/klienci.csv")
    XCTAssertFalse(firstStep.exists, "the first step hidden")
    chip.tap()
    XCTAssertTrue(wait("label == 'zwiń wcześniejsze kroki'", chip))
    XCTAssertTrue(scroll(app, transcript, toReveal: firstStep, up: true), "the expanded series shows the earlier steps")

    // A plain card: one collapsed line; a tap expands the full input with its path, a second tap collapses it.
    let command = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "npm test -- import")).firstMatch
    XCTAssertTrue(scroll(app, transcript, toReveal: command, up: false), "the series' newest step")
    XCTAssertEqual(command.value as? String, "zwinięte")
    command.tap()
    XCTAssertTrue(wait("value == 'rozwinięte'", command), "the card's value: \(command.value ?? "-")")
    let detail = app.descendants(matching: .any).matching(NSPredicate(format: "identifier ENDSWITH '.detail'")).firstMatch
    XCTAssertTrue(detail.waitForAppearance(timeout: Self.settle), "the full input")
    command.tap()
    XCTAssertTrue(detail.waitForDisappearance(timeout: Self.settle), "collapsed again")

    // The Scroll to Bottom bar stands once the transcript leaves the bottom. Scrolling to the card may have reached
    // the bottom again (the gesture pins), so the test leaves it explicitly.
    transcript.swipeDown(velocity: .fast)
    XCTAssertTrue(jump.waitForAppearance(timeout: Self.settle), "the bar after leaving the bottom")
    XCTAssertEqual(jump.label, "Przewiń na dół")

    // Another session and back, both through the list drawer: the unpinned session returns to its remembered place,
    // so the bar stands again, and a tap on it right after the drawer closes reaches the transcript.
    open(app, session: "demo-willow-parser")
    XCTAssertTrue(jump.waitForDisappearance(timeout: Self.settle), "another session, pinned")
    open(app, session: "demo-data-loader")
    XCTAssertTrue(jump.waitForAppearance(timeout: Self.settle), "the unpinned session came back above the bottom")
    jump.tap()
    XCTAssertTrue(jump.waitForDisappearance(timeout: Self.settle), "the jump to the bottom hides the bar")

    // The mini diff's tail expands in place, and the growing content does not change the pinning. A tail at the
    // bottom (iPad): the pinned transcript expands it and stays at the bottom. A tail above the bottom (phone):
    // scrolling to it unpins, and expanding it does not pull the transcript back to the bottom, so the bar stays.
    let tailAtBottom = more.waitForAppearance(timeout: 5) && wait("hittable == true", more, timeout: 2)
    if !tailAtBottom {
      XCTAssertTrue(scroll(app, transcript, toReveal: more, up: true), "the tail above the bottom")
      XCTAssertTrue(jump.waitForAppearance(timeout: Self.settle), "scrolling to the tail unpins")
    }
    more.tap()
    XCTAssertTrue(more.waitForDisappearance(timeout: Self.settle), "the tail's disclosure disappears")
    let tail = app.descendants(matching: .any).matching(NSPredicate(format: "identifier ENDSWITH '.diffTail'")).firstMatch
    XCTAssertTrue(tail.waitForAppearance(timeout: Self.settle), "the tail expanded")
    if tailAtBottom {
      XCTAssertFalse(jump.exists, "growing content does not unpin")
    } else {
      XCTAssertTrue(jump.exists, "growing content does not pin")
    }
  }

  @MainActor
  func testTimeGapMarker() throws {
    let port = try DemoServer.requirePort()
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "the session list")
    let row = DemoServer.reveal(app, "demo-willow-parser")
    XCTAssertTrue(row.exists, "the parser session in the list")
    row.tap()
    DemoServer.hideKeyboard(app)
    // 31 minutes of silence between the prompt and the answer. The marker stands before the first of two answers:
    // on an iPad both fit over it, on a phone the opening at the bottom leaves it above the screen, so the test
    // scrolls toward older.
    let gap = app.descendants(matching: .any)["transcript.timeGap"]
    let transcript = app.collectionViews["transcript"]
    XCTAssertTrue(transcript.waitForAppearance(timeout: 10), "the transcript")
    XCTAssertTrue(scroll(app, transcript, toReveal: gap, up: true), "the time marker after the gap")
    XCTAssertTrue(gap.label.hasPrefix("Przerwa, dalej od "), gap.label)
  }

  /// Another session from the session list. On the phone the list is a drawer over the session, and the closed
  /// drawer keeps its rows in the tree off screen, so without a row in reach the list toggle opens the drawer first
  /// (`DemoServer.returnToList`).
  @MainActor
  private func open(_ app: XCUIApplication, session id: String) {
    if !DemoServer.listRowInReach(app, timeout: 0) {
      DemoServer.returnToList(app)
    }
    DemoServer.reveal(app, id).tap()
  }

  @MainActor
  private func button(_ app: XCUIApplication, labelPrefix: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", labelPrefix)).firstMatch
  }

  /// Scrolls the transcript (`up` = toward older) until the element stands in reach and still. A fling brings the
  /// element into the tree; once it is there, an exact drag moves it out from under the foot or the top of the list,
  /// because a short transcript's slow fling carried it past the band in reach (from under the foot to above the top).
  /// The foot does not move while the transcript scrolls, so its top is read once per call: on a phone every query
  /// walks the whole tree.
  @MainActor
  private func scroll(_ app: XCUIApplication, _ list: XCUIElement, toReveal element: XCUIElement, up: Bool) -> Bool {
    let bound = footTop(app)
    let top = list.frame.minY
    for _ in 0..<12 {
      if element.exists {
        let frame = element.frame
        // The drag start and target below the list's top leave room for the prompt bar standing over it.
        let fits = frame.height < bound - top - 100
        if fits, frame.maxY > bound, frame.minY < app.frame.maxY {
          drag(app, list, from: bound - 60, by: bound - 60 - frame.maxY, room: bound - top)
          continue
        }
        if fits, frame.minY < top + 50, frame.maxY > app.frame.minY {
          drag(app, list, from: top + 70, by: top + 70 - frame.minY, room: bound - top)
          continue
        }
        if inReach(element, above: bound) {
          DemoServer.waitUntilStill(element)
          if inReach(element, above: bound) { return true }
        }
      }
      if up { list.swipeDown(velocity: .slow) } else { list.swipeUp(velocity: .slow) }
    }
    return inReach(element, above: bound)
  }

  /// An exact drag of the transcript by `delta` (negative = the content moves up), held at the end so no fling
  /// follows; at least 50 pt, because a shorter one lands as a tap on the card under the finger, and at most half of
  /// the `room` between the list's top and the foot at once. The finger goes down a quarter
  /// of the width in, off the column's axis, where the Scroll to Bottom button stands over the foot.
  @MainActor
  private func drag(_ app: XCUIApplication, _ list: XCUIElement, from y: CGFloat, by delta: CGFloat, room: CGFloat) {
    let limit = max(40, room / 2)
    let step = (delta < 0 ? -1 : 1) * min(limit, max(50, abs(delta)))
    let origin = app.coordinate(withNormalizedOffset: .zero)
    let start = origin.withOffset(CGVector(dx: list.frame.minX + list.frame.width / 4, dy: y))
    start.press(
      forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: step)), withVelocity: .slow,
      thenHoldForDuration: 0.3)
  }

  /// The top of the session's foot. The transcript runs under the foot (the message field's card, or the state card
  /// of a finished session), and XCUITest counts a card under it as hittable while a tap there lands on the foot.
  @MainActor
  private func footTop(_ app: XCUIApplication) -> CGFloat {
    let foot = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier == 'composer.card' OR identifier == 'card.state'"))
    return foot.allElementsBoundByIndex.map(\.frame.minY).min() ?? .infinity
  }

  /// On screen, taking a touch and wholly above the foot.
  @MainActor
  private func inReach(_ element: XCUIElement, above bound: CGFloat) -> Bool {
    element.exists && element.isHittable && element.frame.maxY <= bound
  }

  private func wait(
    _ format: String, _ element: XCUIElement, timeout: TimeInterval = TranscriptToolsUITests.settle
  ) -> Bool {
    let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
    return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
  }
}
