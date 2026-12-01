import UIKit
import XCTest

/// The iPad popovers keep their content the same distance from the popover's edges. The popover keeps a safe-area
/// inset on the edge toward its source (no arrow is drawn), and a scroll view insets its content by it, so a padding
/// that ignores it leaves a wider band on that edge. Each test opens one popover against the demo server and measures
/// the gaps between the popover's frame and its content: the top of the first text, the sides of the texts and icons,
/// and the bottom of the last element. The gaps are compared with the side gap, not with fixed numbers: a pinned
/// footer row stands flush with the bottom edge, and its label stands in line with the content above it. The model
/// popover has its own test (`HeaderUITests.testModelWindowInsetIsEven`). Popovers exist only on iPad.
final class PopoverInsetUITests: XCTestCase {
  /// How a gap relates to the side gap.
  private enum Gap {
    /// The same as the side gap.
    case side
    /// Below the side gap: the background popover's header stands closer to the top than the content to the sides.
    case belowSide
    /// Zero: a pinned footer row at the bottom edge.
    case flush
    /// Not checked: the last row carries its own vertical padding.
    case any

    func holds(_ gap: CGFloat, side: CGFloat) -> Bool {
      switch self {
      case .side: abs(gap - side) <= 1
      case .belowSide: gap < side - 1
      case .flush: abs(gap) <= 1
      case .any: true
      }
    }
  }

  override func setUp() {
    continueAfterFailure = false
  }

  /// The git popover from the status line: the first row as far from the top as the content from the sides, the Diff
  /// footer flush with the bottom.
  @MainActor
  func testGitPopoverInsetIsEven() async throws {
    try requirePad()
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let id = try await control.create("idle", label: "Tidy the parser")
    addTeardownBlock { try? await control.reset() }
    let app = launch(port: port)
    openSession(app, id)
    let git = element(app, "header.git")
    try await control.emitGitStatus(sessionId: id) { git.exists }
    DemoServer.hideKeyboard(app)
    git.tap()
    let panel = element(app, "header.git.panel")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "git popover")
    let footer = element(app, "header.git.diff")
    XCTAssertTrue(footer.waitForAppearance(timeout: 10), "Diff")
    XCTAssertTrue(element(app, "header.git.file.src/notes.ts").waitForAppearance(timeout: 10), "file rows")
    assertInsets(app, "git", panel: panel, top: .side, bottom: .flush, footer: footer)
  }

  /// The background popover from its pill: its header stands closer to the top (16 pt) than the content to the sides
  /// (20 pt). Without the footer (the side panel does not fit) the last task row carries its own vertical padding, so
  /// the bottom gap is left unchecked; the popover's inset stands on the top edge, toward the pill.
  @MainActor
  func testBackgroundPopoverInsetIsEven() async throws {
    try requirePad()
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    let id = try await control.create("standby", label: "Tidy the parser")
    addTeardownBlock { try? await control.reset() }
    let app = launch(port: port)
    openSession(app, id)
    let pill = element(app, "header.background")
    XCTAssertTrue(pill.waitForAppearance(timeout: 15), "background pill")
    DemoServer.hideKeyboard(app)
    pill.tap()
    let panel = element(app, "header.background.panel")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "background popover")
    let footer = element(app, "header.background.openPanel")
    let hasFooter = footer.exists
    assertInsets(
      app, "background", panel: panel, top: .belowSide, bottom: hasFooter ? .flush : .any,
      footer: hasFooter ? footer : nil)
  }

  /// The note popover from the tab bar icon: the meta row as far from the top as the content from the sides, the Edit
  /// footer flush with the bottom and in line with the text.
  @MainActor
  func testNotePopoverInsetIsEven() async throws {
    try requirePad()
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    addTeardownBlock { try? await control.reset() }
    let app = launch(port: port)
    DemoServer.reveal(app, "demo-data-loader").tap()
    XCTAssertTrue(element(app, "tab.demo-data-loader").waitForAppearance(timeout: 10), "session open")
    DemoServer.hideKeyboard(app)
    let icon = element(app, "tabs.note")
    XCTAssertTrue(icon.waitForAppearance(timeout: 10), "note icon in the tab bar")
    icon.tap()
    try assertNotePopover(app, "note")
  }

  /// The note popover from the "⋯" menu of the project header in the tree: the popover stands beside the sidebar and
  /// keeps its own inset on the leading edge (33 pt against 20 at the trailing one on iPadOS 27.2). The content lays
  /// out inside that inset rather than in a safe area it could take off, so the band stays, recorded as an expected
  /// failure; the text and the Edit footer stay in line, and the top and bottom match the other popovers.
  @MainActor
  func testNoteTreePopoverInsetIsEven() async throws {
    try requirePad()
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    try await control.reset()
    addTeardownBlock { try? await control.reset() }
    let app = launch(port: port)
    DemoServer.hideKeyboard(app)
    XCTAssertTrue(DemoServer.revealProject(app, "data-loader").waitForAppearance(timeout: 10), "project header")
    let note = DemoServer.headerMoreItem(
      app, project: "data-loader", item: "note", label: "Notatka projektu, jest treść")
    XCTAssertTrue(note.waitForAppearance(timeout: 10), "Project Note in the header's \"⋯\" menu")
    note.tap()
    try assertNotePopover(
      app, "note-tree", sideBand: "the popover beside the tree keeps a 13 pt band on its leading edge")
  }

  /// The Limits popover at Send (`/usage`): the content as far from the top and the bottom as from the sides.
  @MainActor
  func testUsagePopoverInsetIsEven() async throws {
    try requirePad()
    let port = try DemoServer.requirePort()
    let app = launch(port: port)
    DemoServer.reveal(app, "demo-rarog").tap()
    let field = app.textViews["composer.field"]
    XCTAssertTrue(field.waitForAppearance(timeout: 15), "message field")
    field.tap()
    field.typeText("/usage")
    app.buttons["composer.send"].tap()
    let panel = element(app, "usage.sheet")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "Limits popover")
    XCTAssertTrue(element(app, "usage.sheet.machine").waitForAppearance(timeout: 10), "machine section")
    DemoServer.hideKeyboard(app)
    assertInsets(app, "usage", panel: panel, top: .side, bottom: .side)
  }

  // MARK: - Helpers

  @MainActor
  private func assertNotePopover(_ app: XCUIApplication, _ name: String, sideBand: String? = nil) throws {
    let panel = element(app, "note.panel")
    XCTAssertTrue(panel.waitForAppearance(timeout: 10), "note popover")
    XCTAssertTrue(element(app, "note.reader").waitForAppearance(timeout: 10), "note text")
    let footer = element(app, "note.panel.edit")
    XCTAssertTrue(footer.waitForAppearance(timeout: 10), "Edit")
    assertInsets(app, name, panel: panel, top: .side, bottom: .flush, footer: footer, sideBand: sideBand)
  }

  /// Gaps between the popover's frame and its content once the popover stops growing. Top: the highest text. Sides:
  /// the outermost texts and icons. Bottom: the lowest text, icon, button or text view (a pinned footer row's button
  /// spans the footer). `footer`: the footer row's button; its label's leading gap is compared with the content's
  /// above it. All gaps go into one message, so a failure reports every edge. `sideBand`: a known wider band on one
  /// side, recorded as an expected failure of the side check.
  @MainActor
  private func assertInsets(
    _ app: XCUIApplication, _ name: String, panel: XCUIElement, top: Gap, bottom: Gap, footer: XCUIElement? = nil,
    sideBand: String? = nil
  ) {
    DemoServer.waitUntilStill(panel)
    Thread.sleep(forTimeInterval: 0.8)
    let window = panel.frame
    let within = { (frame: CGRect) in !frame.isEmpty && window.insetBy(dx: -0.5, dy: -0.5).contains(frame) }
    let marks = { (root: XCUIElement) in
      [XCUIElement.ElementType.staticText, .image]
        .flatMap { root.descendants(matching: $0).allElementsBoundByIndex.map(\.frame) }
        .filter { within($0) && $0.width < window.width - 1 }
    }
    let texts = panel.descendants(matching: .staticText).allElementsBoundByIndex.map(\.frame)
      .filter { within($0) && $0.width < window.width - 1 }
    let all = marks(panel)
    // Leaves only: a container (the scroll view) can stop short of the band the safe area adds.
    let leaves = [XCUIElement.ElementType.staticText, .image, .button, .textView, .segmentedControl]
      .flatMap { panel.descendants(matching: $0).allElementsBoundByIndex.map(\.frame) }
      .filter(within)
    let footerTop = footer?.frame.minY ?? .infinity
    let content = all.filter { $0.maxY <= footerTop + 0.5 }
    guard let firstTop = texts.map(\.minY).min(), let contentSide = content.map(\.minX).min(),
      let lastBottom = leaves.map(\.maxY).max(), let lastSide = all.map(\.maxX).max()
    else {
      return XCTFail("\(name): no content inside the popover \(window)")
    }
    let side = contentSide - window.minX
    let gaps = (top: firstTop - window.minY, bottom: window.maxY - lastBottom, trailing: window.maxX - lastSide)
    // A footer button that VoiceOver reads as one element has no texts inside; a button narrower than the popover
    // starts where its label starts (the Edit button), a full-width one (Diff) gives no label edge.
    let footerSide = footer.flatMap { button in
      marks(button).map(\.minX).min() ?? (button.frame.width < window.width - 1 ? button.frame.minX : nil)
    }.map { $0 - window.minX }
    var report = "\(name) popover \(window): top \(gaps.top), leading \(side), bottom \(gaps.bottom), "
      + "trailing \(gaps.trailing)"
    if let footerSide { report += ", footer leading \(footerSide)" }
    report += "; expected top \(top), bottom \(bottom) against the side"
    print("INSET \(report)")
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = "inset-\(name)"
    shot.lifetime = .keepAlways
    add(shot)
    // Top and bottom against the narrower side: a side band (`sideBand`) widens only its own edge.
    let reference = min(side, gaps.trailing)
    let even = top.holds(gaps.top, side: reference) && bottom.holds(gaps.bottom, side: reference)
      // The footer's symbol draws up to 2.5 pt inside its frame's edge; the fault is 13 pt.
      && footerSide.map { abs($0 - side) <= 3 } ?? true
    XCTAssertTrue(even, report)
    let sides = { XCTAssertTrue(Gap.side.holds(gaps.trailing, side: side), "sides: \(report)") }
    guard let sideBand else { return sides() }
    // The last check: an expected failure that stops the async test hangs it until the time allowance.
    continueAfterFailure = true
    XCTExpectFailure(sideBand, failingBlock: sides)
  }

  private func requirePad() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else {
      throw XCTSkip("phone: these windows are sheets with a title bar, the popovers exist only on iPad")
    }
  }

  @MainActor
  private func launch(port: Int) -> XCUIApplication {
    let app = DemoServer.launch(port: port)
    addTeardownBlock { @MainActor in app.terminate() }
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    return app
  }

  /// The test's own session from the list; the folded "rarog" project unfolds on a tap of its header.
  @MainActor
  private func openSession(_ app: XCUIApplication, _ id: String) {
    DemoServer.hideKeyboard(app)
    DemoServer.openRow(app, id, project: "rarog")
    XCTAssertTrue(app.textViews["composer.field"].waitForAppearance(timeout: 15), "session open")
    DemoServer.hideKeyboard(app)
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }
}
