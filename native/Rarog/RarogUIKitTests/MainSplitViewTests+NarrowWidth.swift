import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The list as a drawer at a compact width (a phone in portrait, a folded foldable): the collapsed split view keeps the
/// session screen on top with the list toggle in the header and no system Back, the list fills the window while no
/// screen is open, a fold and an unfold keep the same session screen and the same view of an opening terminal, and a
/// dictation runs on under the open drawer until the drawer opens another session. Owner: app shell.
extension MainSplitViewTests {
  /// A session at a compact width: the list is a closed drawer, the session's bar has no Back, the split view's
  /// navigation controllers have no pop gesture that would take the screen off to the empty list column, and the
  /// list toggle's action opens the drawer over the session. The toggle itself is a SwiftUI bar item, which this
  /// host does not expose: `ListDrawerUITests` taps it on a phone.
  func testCompactWidthShowsTheSessionWithTheListToggleAndNoBack() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()

    XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    XCTAssertEqual(rig.layout?.list, .hidden, "a session opens with the drawer closed")
    XCTAssertNotNil(rig.session, "the session screen")
    let split = try XCTUnwrap(rig.split, "the split view")
    XCTAssertTrue(split.isCollapsed, "the split view stays collapsed")
    let stack = try XCTUnwrap(rig.stack, "the collapsed split view's stack")
    XCTAssertEqual(stack.topViewController?.navigationItem.hidesBackButton, true, "no system Back on the session")
    for navigation in SplitPopGestureGuardView.navigationControllers(in: split) {
      XCTAssertEqual(navigation.interactivePopGestureRecognizer?.isEnabled ?? false, false, "the edge pop is off")
      XCTAssertEqual(navigation.interactiveContentPopGestureRecognizer?.isEnabled ?? false, false,
                     "the content pop is off")
    }

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(rig.layout?.list, .drawer(320), "the toggle opens the drawer over the session")
    XCTAssertEqual(rig.navigation.detail, .session("a"), "the session stays under it")
  }

  /// No screen open at a compact width (a launch, the last screen closed): the list fills the window.
  func testCompactWidthWithoutAScreenShowsTheListOnTheWholeWindow() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    XCTAssertEqual(rig.layout?.list, .full)
    let lists = InboxScreenTests.views(UICollectionView.self, in: rig.window)
      .map { $0.convert($0.bounds, to: rig.window) }
    XCTAssertTrue(lists.contains { abs($0.width - 402) < 1 }, "the list takes the window's width: \(lists)")

    rig.navigation.selectSession("a")
    rig.spin()
    rig.navigation.leaveUnknownRoute()
    rig.spin()
    XCTAssertEqual(rig.layout?.list, .full, "the screen went away: the list fills the window again")
  }

  /// A narrow iPad window (compact width) gives the list a drawer, and the window's swipe pulls it out as on a phone:
  /// rightward anywhere on the session opens the drawer on a lift past the threshold. That window has no right panel,
  /// so leftward opens nothing. At a regular width the list is a column again and the swipe stays, now for the
  /// columns (`MainSplitViewTests+PadSwipe.swift`). The bug it catches: the swipe stood on phones only, and a narrow
  /// iPad window lost every way to pull the list by a swipe.
  func testNarrowPadWindowPullsTheListDrawerBySwipe() throws {
    let rig = try Rig(width: 410, height: 1210, horizontal: .compact, phone: false)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    let swipe = try XCTUnwrap(panelSwipe(rig), "the narrow iPad window's swipe")
    let middle = CGPoint(x: 205, y: 600)
    XCTAssertFalse(swipe.begin(at: middle, step: .left), "no right panel in a narrow iPad window")
    XCTAssertTrue(swipe.begin(at: middle, step: .right), "rightward pulls the list")
    swipe.handle(.began, travel: 10)
    swipe.handle(.changed, travel: 80)
    swipe.handle(.ended, travel: ListDrawerPull.opens + 40)
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the lift opens the list's drawer")
    XCTAssertEqual(rig.navigation.detail, .session("a"), "the session stays under it")

    rig.navigation.closeDrawerFromOutside()
    rig.resize(width: 834, height: 1210, horizontal: .regular, vertical: .regular)
    XCTAssertEqual(rig.navigation.listPlacement, .column)
    let regular = try XCTUnwrap(panelSwipe(rig), "a regular iPad width keeps the window's swipe")
    XCTAssertFalse(regular.begin(at: CGPoint(x: 600, y: 600), step: .right), "the list column already stands beside")
  }

  /// A fold and an unfold (402 pt compact ↔ 669 pt regular) keep the same session screen with its draft and its
  /// running dictation, which then ends when the session closes and its screen leaves the window. The window change here also makes the
  /// screen disappear and appear again, so the focus is not part of the promise.
  func testFoldAndUnfoldKeepTheSessionScreen() throws {
    let fakes = SessionVoiceFakes()
    let rig = try dictationRig(fakes)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let screen = try XCTUnwrap(rig.session, "the session screen")
    screen.composer.text = "a draft"
    screen.dictation.toggle()
    let task = try XCTUnwrap(wait(rig) { fakes.speech.task.flatMap { $0.cancelled ? nil : $0 } }, "a recording")

    for step in Self.foldSteps {
      rig.resize(width: step.width, height: step.height, horizontal: step.horizontal, vertical: .regular)
      XCTAssertEqual(rig.navigation.listPlacement, .drawer, "\(step.width): the drawer at both widths")
      XCTAssertTrue(rig.session === screen, "\(step.width): the same session screen")
      XCTAssertEqual(rig.session?.composer.text, "a draft", "\(step.width): the draft stays")
      XCTAssertFalse(task.cancelled, "\(step.width): the recording runs on")
      XCTAssertTrue(fakes.speech.task === task, "\(step.width): the same recognition")
      XCTAssertTrue(screen.dictation.isActive, "\(step.width): the dictation stays on")
    }

    // The session closes on the server: the route still names it, but its screen leaves the window for good.
    try Rig.frame(rig.store, #"""
      {"type":"sessions-snapshot","sessions":[
       {"id":"b","cwd":"/Users/demo/atlas","title":"atlas","label":"session b","state":"waiting-input","seen":true,
        "stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T09:00:00.000Z",
        "lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
      """#)
    rig.spin()
    XCTAssertEqual(rig.navigation.detail, .session("a"), "the route stays on the closed session")
    XCTAssertNil(rig.session, "no session screen")
    XCTAssertNotNil(wait(rig) { task.cancelled ? true : nil }, "the closed session's screen ends the recording")
  }

  /// A terminal still opening (the server's answer held) across a fold and an unfold: its view keeps its claim on
  /// the opening, so it shows the terminal screen and never "not known whether it started".
  func testFoldAndUnfoldKeepTheOpeningTerminalsView() throws {
    // The host exposes SwiftUI's elements only to an accessibility client.
    InboxScreenTests.enableAccessibility()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    // No surface factory here: the route stays an opening, as with the server's answer held.
    rig.navigation.detail = .openingTerminal(TerminalOpening(cwd: "/Users/demo/atlas", slot: .next))
    rig.spin()
    Self.assertOpeningStands(rig, "before the fold")

    for step in Self.foldSteps {
      rig.resize(width: step.width, height: step.height, horizontal: step.horizontal, vertical: .regular)
      Self.assertOpeningStands(rig, "\(step.width): the same view keeps the opening")
    }
  }

  /// The control of the check above: an opening another view claimed first (a view built again before the server's
  /// answer) shows "not known whether it started" with its Retry instead of the terminal screen.
  func testAnOpeningClaimedByAnotherViewShowsTheRetry() throws {
    InboxScreenTests.enableAccessibility()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    let opening = TerminalOpening(cwd: "/Users/demo/atlas", slot: .next)
    XCTAssertTrue(rig.navigation.claimsOpening(opening, view: UUID()), "another view claims the opening")
    rig.navigation.detail = .openingTerminal(opening)
    rig.spin()
    XCTAssertNotNil(InboxScreenTests.element("terminal.unconfirmed.retry", in: rig.window), "the Retry stands")
    XCTAssertNil(InboxScreenTests.element("detail.terminal", in: rig.window), "no terminal screen")
  }

  /// The opening terminal's screen stands, without the Retry of an opening this view does not own.
  private static func assertOpeningStands(
    _ rig: Rig, _ message: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertNotNil(
      InboxScreenTests.element("detail.terminal", in: rig.window), "\(message): the terminal screen", file: file,
      line: line)
    XCTAssertNil(
      InboxScreenTests.element("terminal.unconfirmed.retry", in: rig.window), "\(message): no Retry", file: file,
      line: line)
  }

  /// A dictation runs on while the drawer opens over its session and takes the keyboard from its message field, and
  /// ends when a session picked in the drawer takes the screen.
  func testDictationRunsUnderTheDrawerAndEndsWithAnotherSession() throws {
    let fakes = SessionVoiceFakes()
    let rig = try dictationRig(fakes)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let screen = try XCTUnwrap(rig.session, "session a's screen")
    XCTAssertTrue(screen.composer.textView.becomeFirstResponder(), "the caret in the message field")

    screen.dictation.toggle()
    let task = try XCTUnwrap(wait(rig) { fakes.speech.task.flatMap { $0.cancelled ? nil : $0 } }, "a recording")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")
    XCTAssertFalse(screen.composer.textView.isFirstResponder, "the drawer holds the keys")
    XCTAssertFalse(task.cancelled, "the recording runs on under the drawer")
    XCTAssertTrue(fakes.speech.task === task, "the same recognition")

    rig.navigation.selectSession("b")
    rig.spin()
    XCTAssertEqual(rig.navigation.detail, .session("b"))
    XCTAssertFalse(rig.navigation.drawerOpen, "picking a session closes the drawer")
    XCTAssertFalse(screen.composer.textView.isFirstResponder, "the left session's field does not get the keys back")
    XCTAssertNotNil(wait(rig) { task.cancelled ? true : nil }, "another session's screen ends the recording")
  }

  /// A fold to 402 pt (compact) and an unfold to 669 pt (regular, the drawer's width), twice.
  private static let foldSteps: [(width: CGFloat, height: CGFloat, horizontal: UIUserInterfaceSizeClass)] = [
    (669, 951, .regular), (402, 874, .compact), (669, 951, .regular), (402, 874, .compact),
  ]

  /// A phone-width window whose screens record on `fakes`, with two sessions waiting for input, so each screen has
  /// its message field.
  private func dictationRig(_ fakes: SessionVoiceFakes) throws -> Rig {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, voice: fakes.services())
    let version = #"{"version":"0.1.0","protocolVersion":3,"serverStartId":"test","voiceEnabled":true}"#
    rig.store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    rig.store.attachDictation(.memory(sonioxAllowed: true, choice: .system))
    try Rig.frame(rig.store, #"""
      {"type":"sessions-snapshot","sessions":[
       {"id":"a","cwd":"/Users/demo/atlas","title":"atlas","label":"session a","state":"waiting-input","seen":true,
        "stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T09:00:00.000Z",
        "lastActivityAt":"2026-10-06T10:00:00.000Z"},
       {"id":"b","cwd":"/Users/demo/atlas","title":"atlas","label":"session b","state":"waiting-input","seen":true,
        "stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T09:00:00.000Z",
        "lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
      """#)
    return rig
  }

  /// Runs the main loop until `value` gives something, at most about three seconds.
  private func wait<T>(_ rig: Rig, _ value: () -> T?) -> T? {
    for _ in 0..<30 {
      if let found = value() { return found }
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    return value()
  }
}
