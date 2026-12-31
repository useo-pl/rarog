import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

// The session search window over a real screen: the overlay with its text field and key receiver hosted over the
// session screen (or a terminal screen), the entries as the scene's command menu calls them
// (`RarogShortcutContext.live`), the focus between the message field, the receiver and the search field, and the
// terminal list poll. A file of its own beside `SessionSearchUIKitTests.swift`; the key lookup is shared. Owner:
// shortcuts.

/// A focusable stand-in for the SwiftTerm view: a subview of the container, like the real surface.
private final class TerminalFocusStandIn: UIView {
  override var canBecomeFirstResponder: Bool { true }
}

@MainActor
extension SessionSearchUIKitTests {
  /// The session screen `s1` (a draft in the message field, the caret in it) with a second session `s2` of the same
  /// project, the search overlay hosted over it and the scene's shortcuts as the root view builds them.
  @MainActor
  struct Hosted {
    let screen: CommandSuggestionsKeysTests.Fixture
    let navigation: RarogNavigation
    let search: SessionSearch
    let shortcuts: RarogShortcutContext
    let receiver: SessionSearchKeyResponder
    let opened: OpenLog

    var window: UIWindow { screen.window }
    var composer: ComposerTextView { screen.composer.textView }
    /// The window's text field while the window stands.
    var field: SessionSearchTextField? { ProjectTreeListTests.views(SessionSearchTextField.self, in: window).first }
  }

  final class OpenLog {
    var tabs: [ProjectTabRef] = []
  }

  final class WindowBox {
    weak var window: UIWindow?
  }

  /// `routes`: extra transport routes a test needs.
  func hosted(
    state: String = "waiting-input", routes: (inout UIKitTransport) -> Void = { _ in },
    blocked: @escaping @MainActor () -> Bool = { false }
  ) throws -> Hosted {
    let screen = try CommandSuggestionsKeysTests.Fixture(state: state, routes: routes)
    addTeardownBlock { @MainActor in screen.close() }
    try Self.addSession(screen.store, id: "s2", cwd: "/Users/demo/project")
    screen.composer.textView.insertText("szkic")
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("s1")
    let search = SessionSearch()
    let opened = OpenLog()
    search.onOpen = { tab in
      opened.tabs.append(tab)
      return true
    }
    screen.controller.search = search
    let host = UIHostingController(
      rootView: SessionSearchOverlay(store: screen.store, navigation: navigation, search: search))
    host.view.backgroundColor = .clear
    screen.controller.addChild(host)
    host.view.frame = screen.controller.view.bounds
    screen.controller.view.addSubview(host.view)
    host.didMove(toParent: screen.controller)
    ProjectTreeListTests.spin()
    let receiver = try XCTUnwrap(
      ProjectTreeListTests.views(SessionSearchKeyResponder.self, in: screen.window).first, "the overlay's receiver")
    receiver.currentResponder = { [weak window = screen.window] in window.flatMap(Self.firstResponder) }
    XCTAssertTrue(screen.composer.textView.isFirstResponder, "the caret in the message field")
    let shortcuts = RarogShortcutContext.live(
      store: screen.store, navigation: navigation, search: search, blocked: blocked)
    return Hosted(
      screen: screen, navigation: navigation, search: search, shortcuts: shortcuts, receiver: receiver, opened: opened)
  }

  static func addSession(_ store: RarogStore, id: String, cwd: String) throws {
    let summary = #"""
      {"id":"\#(id)","cwd":"\#(cwd)","title":"project","label":"\#(id)","state":"waiting-input",
       "stateSince":"2026-10-17T10:00:00.000Z","createdAt":"2026-10-17T10:00:00.000Z",
       "lastActivityAt":"2026-10-17T09:00:00.000Z"}
      """#
    let event = try EventDecoder.decode(Data(#"{"type":"session-changed","session":\#(summary)}"#.utf8)).get().event
    store.dispatch(.frame(event, source: .global, cursor: nil))
  }

  /// Up to 3 s for the condition, the main loop running meanwhile (SwiftUI passes, deferred blocks).
  func waitFor(_ what: String, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(3)
    while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    XCTAssertTrue(condition(), "waited in vain: \(what)")
  }

  /// The table's key command of the search field for a key.
  func fieldCommand(_ field: SessionSearchTextField, _ input: String) throws -> UIKeyCommand {
    try XCTUnwrap(field.keyCommands?.first { $0.input == input && $0.modifierFlags.isEmpty })
  }

  // MARK: - Cmd+K and the focus

  /// Cmd+K from the menu takes the caret from the message field at once (before the field is drawn), then the search
  /// field has it and typing filters. Esc on a text clears it and the window stays; Esc on the empty field closes the
  /// window and gives the caret back to the message field with its draft untouched.
  func testCommandSTakesFocusAndEscapeGivesItBack() throws {
    let h = try hosted()
    h.shortcuts.search()
    XCTAssertTrue(h.search.windowShown)
    XCTAssertFalse(h.composer.isFirstResponder, "the message field lost the caret at once")
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    let field = try XCTUnwrap(h.field)
    XCTAssertEqual(h.search.machine.focus, .field)
    XCTAssertTrue(h.search.windowShown, "the move from the receiver to the field did not close the window")
    // Typing: the keyboard's text, then the field's change event. The test process has no `UIApplication` to route
    // `.editingChanged`, so the test calls the field's target of that event.
    field.insertText("s2")
    XCTAssertTrue(field.allTargets.contains(field))
    field.textEdited()
    XCTAssertEqual(h.search.machine.query.text, "s2", "typing filters")
    XCTAssertEqual(h.search.machine.rows, [.session("s2")])

    XCTAssertTrue(Self.press(UIKeyCommand.inputEscape, in: h.window) === field, "Esc to the search field")
    XCTAssertTrue(h.search.windowShown, "Esc on a text only clears it")
    XCTAssertEqual(field.text, "", "the field shows the cleared query")
    XCTAssertEqual(h.search.machine.query.text, "")
    XCTAssertTrue(Self.press(UIKeyCommand.inputEscape, in: h.window) === field)
    XCTAssertFalse(h.search.windowShown, "Esc on the empty field closes")
    waitFor("the caret back in the message field") { h.composer.isFirstResponder }
    XCTAssertEqual(h.composer.text, "szkic", "the draft is untouched")
    XCTAssertEqual(h.screen.calls.read(\.sends), [])
    XCTAssertTrue(h.opened.tabs.isEmpty)
  }

  /// A second Cmd+K through the scene's command path closes the window — not a close and a new opening — and gives
  /// the caret back. Another menu shortcut closes the window too and does its own thing.
  func testSecondCommandSClosesWindow() throws {
    let h = try hosted()
    h.shortcuts.search()
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    h.shortcuts.search()
    XCTAssertFalse(h.search.windowShown, "the second Cmd+K closes")
    XCTAssertEqual(h.search.machine.opening, 1, "no second opening")
    waitFor("the caret back in the message field") { h.composer.isFirstResponder }
    XCTAssertEqual(h.composer.text, "szkic")

    h.shortcuts.search()
    XCTAssertTrue(h.search.windowShown)
    XCTAssertEqual(h.search.machine.opening, 2)
    h.shortcuts.perform(.toggleList)
    XCTAssertFalse(h.search.windowShown, "another menu shortcut closes the window")
    XCTAssertEqual(h.search.machine.opening, 2)
  }

  /// Anything presented: Cmd+K and the magnifier do not open the window, and the caret stays where it was.
  func testWindowDoesNotOpenOverPresentedSheet() throws {
    let gate = WindowBox()
    let h = try hosted(blocked: { SessionSearchPresentationGate.isBlocked(gate.window) })
    gate.window = h.window
    h.screen.controller.present(UIViewController(), animated: false)
    XCTAssertTrue(SessionSearchPresentationGate.isBlocked(h.window), "a sheet stands")
    h.shortcuts.search()
    XCTAssertFalse(h.search.windowShown, "Cmd+K is silent under the sheet")
    SessionSearchHost.openGlobal(
      search: h.search, store: h.screen.store, navigation: h.navigation, keyboard: false,
      blocked: { SessionSearchPresentationGate.isBlocked(h.window) })
    XCTAssertFalse(h.search.windowShown, "the magnifier is silent under the sheet")
    XCTAssertEqual(h.search.machine.opening, 0)
    h.screen.controller.dismiss(animated: false)
  }

  /// The search field's own keys: Ctrl+N and Ctrl+P (also with Cmd) move the selection, Tab — hardware or the
  /// on-screen keyboard's — scopes the window and empties the field, Backspace in the empty field drops the scope.
  func testFieldKeysMoveScopeAndDropScope() throws {
    let h = try hosted()
    try Self.addSession(h.screen.store, id: "o1", cwd: "/Users/demo/other")
    h.shortcuts.search()
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    let field = try XCTUnwrap(h.field)
    let rows = h.search.machine.rows
    XCTAssertEqual(rows.count, 3)
    let start = try XCTUnwrap(h.search.machine.selected)
    let index = try XCTUnwrap(rows.firstIndex(of: start))
    XCTAssertTrue(Self.press("n", .control, in: h.window) === field)
    XCTAssertEqual(h.search.machine.selected, rows[(index + 1) % 3], "Ctrl+N")
    XCTAssertTrue(Self.press("p", [.control, .command], in: h.window) === field)
    XCTAssertEqual(h.search.machine.selected, start, "Cmd+Ctrl+P")

    field.insertText("o1")
    field.textEdited()
    XCTAssertEqual(h.search.machine.selected, .session("o1"))
    XCTAssertTrue(Self.press("\t", in: h.window) === field, "Tab to the search field")
    XCTAssertEqual(h.search.machine.scope, "/Users/demo/other", "Tab scopes to the selected row's project")
    XCTAssertEqual(field.text, "", "the field empties at once")
    field.deleteBackward()
    XCTAssertNil(h.search.machine.scope, "Backspace in the empty field drops the scope")
    XCTAssertTrue(h.search.windowShown)

    h.search.key(.down)
    XCTAssertFalse(field.textField(field, shouldChangeCharactersIn: NSRange(location: 0, length: 0), replacementString: "\t"))
    XCTAssertNotNil(h.search.machine.scope, "the on-screen keyboard's Tab scopes too")
    XCTAssertEqual(field.text, "")
  }

  /// The search field giving the focus up to nobody (the on-screen keyboard's hide key) leaves the window standing,
  /// the invisible receiver holding the focus; another responder taking it closes the window.
  func testFieldLosingFocusToNobodyKeepsWindow() throws {
    let h = try hosted()
    h.shortcuts.search()
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    XCTAssertTrue(try XCTUnwrap(h.field).resignFirstResponder())
    waitFor("the receiver holds the focus") { h.receiver.isFirstResponder }
    XCTAssertTrue(h.search.windowShown, "the window stays")
    XCTAssertEqual(h.search.machine.focus, .window)

    XCTAssertTrue(try XCTUnwrap(h.field).becomeFirstResponder(), "a tap on the field")
    XCTAssertEqual(h.search.machine.focus, .field)
    XCTAssertTrue(h.composer.becomeFirstResponder(), "code under the window takes the caret")
    waitFor("the window closes") { !h.search.windowShown }
    XCTAssertTrue(h.composer.isFirstResponder)
  }

  // MARK: - Return and Esc never reach the screen under the window

  /// The window opens with the selection on the session on screen: Return there only closes the window and gives the
  /// caret back to the message field, with no jump and no message — the draft stays. Down, then Return opens the next
  /// row and sends nothing either. The on-screen keyboard's Return goes the same way.
  func testReturnInWindowDoesNotSendMessage() throws {
    for onScreenKeyboard in [false, true] {
      let h = try hosted()
      let pressReturn = { (field: SessionSearchTextField) in
        if onScreenKeyboard {
          XCTAssertFalse(field.textFieldShouldReturn(field))
        } else {
          XCTAssertTrue(Self.press("\r", in: h.window) === field, "Return to the search field")
        }
      }
      h.shortcuts.search()
      waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
      XCTAssertEqual(h.search.machine.selected, .session("s1"), "the selection on the session on screen")
      pressReturn(try XCTUnwrap(h.field))
      XCTAssertTrue(h.opened.tabs.isEmpty, "Return on the session on screen: no jump")
      XCTAssertFalse(h.search.windowShown, "on-screen keyboard: \(onScreenKeyboard)")
      waitFor("the caret back in the message field") { h.composer.isFirstResponder }

      h.shortcuts.search()
      waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
      let rows = h.search.machine.rows
      let here = try XCTUnwrap(rows.firstIndex(of: .session("s1")))
      h.search.key(.down)
      let next = rows[(here + 1) % rows.count]
      XCTAssertEqual(h.search.machine.selected, next)
      pressReturn(try XCTUnwrap(h.field))
      XCTAssertEqual(h.opened.tabs, [next], "down, then Return: the next row opens")
      XCTAssertFalse(h.search.windowShown)
      ProjectTreeListTests.spin()
      XCTAssertEqual(h.screen.calls.read(\.sends), [], "no message went")
      XCTAssertEqual(h.composer.text, "szkic", "the draft stays")
    }
  }

  /// Esc while the turn runs: the window's Esc, never the turn's — from the search field and, as the safety net, from
  /// the session screen's own Esc command while the window stands.
  func testEscapeDuringRunningTurnDoesNotInterrupt() throws {
    let h = try hosted(state: "running")
    h.shortcuts.search()
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    XCTAssertTrue(Self.press(UIKeyCommand.inputEscape, in: h.window) === h.field, "Esc to the search field")
    XCTAssertFalse(h.search.windowShown)

    h.shortcuts.search()
    let controller = h.screen.controller
    let turnEscape = try XCTUnwrap(controller.interruptKeyCommands.first {
      $0.input == UIKeyCommand.inputEscape && $0.modifierFlags.isEmpty
    })
    let action = try XCTUnwrap(turnEscape.action)
    XCTAssertTrue(controller.canPerformAction(action, withSender: turnEscape))
    controller.perform(action, with: turnEscape)
    XCTAssertFalse(h.search.windowShown, "the screen's Esc closed the window")
    ProjectTreeListTests.spin()
    XCTAssertEqual(h.screen.calls.read(\.interrupts), [], "the turn runs on")
  }

  /// While a character is being composed, Return belongs to the composition: the window's Return command steps
  /// aside, the on-screen keyboard's Return picks nothing, and the window stays.
  func testReturnDuringCompositionPicksNoRow() throws {
    let h = try hosted()
    h.shortcuts.search()
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    let field = try XCTUnwrap(h.field)
    field.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    XCTAssertNotNil(field.markedTextRange, "a composition stands")
    for input in ["\r", UIKeyCommand.inputEscape, UIKeyCommand.inputDownArrow] {
      let command = try fieldCommand(field, input)
      XCTAssertFalse(field.canPerformAction(try XCTUnwrap(command.action), withSender: command), "\(input)")
    }
    XCTAssertFalse(Self.keyTarget("\r", in: h.window)?.responder === field, "Return is not the window's")
    _ = field.textFieldShouldReturn(field)
    XCTAssertTrue(h.search.windowShown, "the window stays")
    XCTAssertTrue(h.opened.tabs.isEmpty, "no row picked")
    field.unmarkText()
    field.text = ""
    field.textEdited()
    // The selection starts on the session on screen; down to the next row, which Return then opens.
    h.search.key(.down)
    XCTAssertTrue(Self.press("\r", in: h.window) === field, "after the composition Return is the window's again")
    XCTAssertEqual(h.opened.tabs, [.session("s2")])
  }

  // MARK: - A tap on the siblings chip without a hardware keyboard

  /// Without a hardware keyboard a tap on the siblings chip gives the caret to the window's invisible receiver, not
  /// the search field (the on-screen keyboard hides); a tap on the search field then gives it the caret, and the
  /// move does not close the window. Esc gives the caret back to the message field with its draft.
  func testTapWithoutKeyboardThenTapOnField() throws {
    let h = try hosted()
    h.search.openScoped(
      keyboard: false, entries: h.navigation.searchEntries(h.screen.store.state), current: .session("s1"))
    ProjectTreeListTests.spin()
    let field = try XCTUnwrap(h.field)
    XCTAssertTrue(h.receiver.isFirstResponder, "the receiver holds the caret")
    XCTAssertFalse(field.isFirstResponder, "not the search field")
    XCTAssertFalse(h.composer.isFirstResponder, "not the message field")
    XCTAssertEqual(h.search.machine.focus, .window)

    XCTAssertTrue(field.becomeFirstResponder(), "a tap on the search field")
    XCTAssertTrue(h.search.windowShown, "the move to the field does not close the window")
    XCTAssertEqual(h.search.machine.focus, .field)
    XCTAssertTrue(Self.press(UIKeyCommand.inputEscape, in: h.window) === field)
    XCTAssertFalse(h.search.windowShown)
    waitFor("the caret back in the message field") { h.composer.isFirstResponder }
    XCTAssertEqual(h.composer.text, "szkic")
  }

  /// The terminal under a window opened by a tap without a hardware keyboard: the receiver takes the caret from the
  /// terminal, so the on-screen keyboard has no terminal to type into, and Return and Tab are the window's keys —
  /// not a byte reaches the program. Return on the current tab closes the window and gives the caret back to the
  /// terminal.
  func testTapWithoutKeyboardKeepsReturnAndTabFromTerminal() async throws {
    let h = try TerminalScreenTests.harness(in: self)
    for _ in 0..<300 where h.wire.sockets.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
    let socket = try XCTUnwrap(h.wire.sockets.last)
    socket.emit(.opened)
    for _ in 0..<300 where h.session.phase != .live { try? await Task.sleep(for: .milliseconds(10)) }
    let terminal = TerminalFocusStandIn(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
    h.screen.container.addSubview(terminal)
    XCTAssertTrue(terminal.becomeFirstResponder(), "the terminal holds the caret")
    let search = SessionSearch()
    h.screen.search = search
    let receiver = SessionSearchKeyResponder()
    receiver.currentResponder = { [weak window = h.window] in window.flatMap(Self.firstResponder) }
    h.window.rootViewController?.view.addSubview(receiver)
    receiver.attach(to: search)

    search.openScoped(keyboard: false, entries: Self.entries("cur", "a"), current: .session("cur"))
    XCTAssertTrue(receiver.isFirstResponder, "the window's receiver holds the caret")
    XCTAssertFalse(terminal.isFirstResponder, "the terminal does not: the on-screen keyboard cannot type into it")
    XCTAssertFalse(receiver is UIKeyInput, "the receiver takes no text")
    XCTAssertEqual(search.machine.focus, .window)
    XCTAssertTrue(Self.press("\t", in: h.window) === receiver, "Tab to the window")
    XCTAssertTrue(search.windowShown, "Tab scopes, the window stays")
    XCTAssertTrue(Self.press("\r", in: h.window) === receiver, "Return to the window")
    XCTAssertFalse(search.windowShown, "Return on the current tab closes")
    for _ in 0..<300 where !terminal.isFirstResponder { try? await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(terminal.isFirstResponder, "the caret back in the terminal")
    let inputs = socket.sent.compactMap { if case let .input(text) = $0 { text } else { nil } }
    XCTAssertEqual(inputs, [], "not a byte reached the program")
  }

  // MARK: - Window position

  /// On the iPad the window's top edge, and with it the search field, stays in place while typing narrows the rows:
  /// only the bottom edge moves, so the field being typed into does not slide away.
  func testNarrowingResultsKeepsFieldInPlace() throws {
    try XCTSkipIf(SessionSearchOverlay.fieldAtBottom, "the phone keeps the field at the bottom above the keyboard")
    let h = try hosted()
    for index in 1...7 { try Self.addSession(h.screen.store, id: "x\(index)", cwd: "/Users/demo/project") }
    h.shortcuts.search()
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    XCTAssertGreaterThan(h.search.machine.rows.count, SessionSearchOverlay.maxRows, "more rows than fit")
    let before = try settledFieldTop(h)
    let field = try XCTUnwrap(h.field)
    field.insertText("s2")
    field.textEdited()
    XCTAssertLessThanOrEqual(h.search.machine.rows.count, 2, "the query narrows the rows")
    let after = try settledFieldTop(h)
    XCTAssertEqual(after, before, accuracy: 1, "the field's top edge stays in place")
  }

  /// Opened from the tab bar the window stands under the bar's anchor, 340 pt wide, with the field at the top on
  /// every device; Esc closes it and gives the caret back to the message field. Cmd+K after it opens the window
  /// centred again (on the iPad; the phone keeps its field at the bottom).
  func testWindowFromTheBarStandsUnderItAndEscGivesCaretBack() throws {
    let h = try hosted()
    let bar = CGRect(x: 10, y: 90, width: 300, height: 44)
    h.search.openScoped(
      keyboard: true, entries: h.navigation.searchEntries(h.screen.store.state), current: .session("s1"),
      scope: "/Users/demo/project", anchor: bar)
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    let field = try settledFieldFrame(h)
    XCTAssertGreaterThan(field.minY, bar.maxY, "under the bar: \(field)")
    XCTAssertLessThan(field.minY, bar.maxY + 40, "right under the bar: \(field)")
    XCTAssertGreaterThan(field.minX, bar.minX, "after the anchor's leading edge: \(field)")
    // The field ends at the window's trailing edge less the field row's 14 pt padding: the window starts on the
    // anchor's leading edge and is 340 pt wide (clamped by the 8 pt margin in a narrow window).
    let trailing = min(bar.minX + SessionSearchPlacement.anchoredWidth, h.window.bounds.width - 8)
    XCTAssertEqual(field.maxX, trailing - 14, accuracy: 3, "the window's trailing edge: \(field)")

    let text = try XCTUnwrap(h.field)
    XCTAssertTrue(Self.press(UIKeyCommand.inputEscape, in: h.window) === text, "Esc to the search field")
    XCTAssertFalse(h.search.windowShown, "Esc on the empty field closes")
    waitFor("the caret back in the message field") { h.composer.isFirstResponder }
    XCTAssertEqual(h.composer.text, "szkic", "the draft is untouched")
    XCTAssertTrue(h.opened.tabs.isEmpty, "no jump")

    guard !SessionSearchOverlay.fieldAtBottom else { return }
    h.shortcuts.search()
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    let centred = try settledFieldFrame(h)
    // The field ends 14 pt before the trailing edge of the centred window, min(560, width − 32) wide.
    let window = min(SessionSearchOverlay.maxWidth, h.window.bounds.width - 32)
    XCTAssertEqual(centred.maxX, (h.window.bounds.width + window) / 2 - 14, accuracy: 3, "Cmd+K: centred again")
  }

  /// The search field's frame in window coordinates once two readings across main-loop passes agree.
  private func settledFieldFrame(_ h: Hosted) throws -> CGRect {
    var last = CGRect.null
    for _ in 0..<50 {
      ProjectTreeListTests.spin()
      h.window.layoutIfNeeded()
      let field = try XCTUnwrap(h.field)
      let frame = field.convert(field.bounds, to: nil)
      if abs(frame.minY - last.minY) < 0.5, abs(frame.minX - last.minX) < 0.5 { return frame }
      last = frame
    }
    XCTFail("the field's position did not settle")
    return last
  }

  /// The search field's top edge in window coordinates once two readings across main-loop passes agree.
  private func settledFieldTop(_ h: Hosted) throws -> CGFloat {
    var last = CGFloat.nan
    for _ in 0..<50 {
      ProjectTreeListTests.spin()
      h.window.layoutIfNeeded()
      let field = try XCTUnwrap(h.field)
      let top = field.convert(field.bounds, to: nil).minY
      if abs(top - last) < 0.5 { return top }
      last = top
    }
    XCTFail("the field's position did not settle")
    return last
  }

  // MARK: - Terminal list poll

  /// One owner of the terminal list poll: a project screen, the list or the open window. On the phone (compact width)
  /// the window opened over the Inbox starts the poll and its close stops it; closed over a project screen, it leaves
  /// the screen's poll running.
  func testClosingWindowOverProjectKeepsTerminalPoll() throws {
    let store = try ProjectTreeListTests.store()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    // The phone keeps the list in its drawer; the split view tells the navigation so, and there is none here.
    navigation.noteListPlacement(.drawer)
    navigation.detail = .inbox
    let search = SessionSearch()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
    window.rootViewController = UIHostingController(
      rootView: Color.clear.modifier(TerminalListWatch(store: store, navigation: navigation, search: search))
        .environment(\.horizontalSizeClass, .compact))
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    XCTAssertFalse(store.terminalArea.watching, "the phone's Inbox with the list's drawer closed: no poll")

    search.openGlobal(keyboard: false, entries: navigation.searchEntries(store.state), current: nil)
    ProjectTreeListTests.spin()
    XCTAssertTrue(store.terminalArea.watching, "the open window polls")
    search.cancel(.outside)
    ProjectTreeListTests.spin()
    XCTAssertFalse(store.terminalArea.watching, "closed over the Inbox: no poll")

    navigation.detail = .session("p1-a")
    ProjectTreeListTests.spin()
    XCTAssertTrue(store.terminalArea.watching, "a project screen polls")
    search.openGlobal(
      keyboard: false, entries: navigation.searchEntries(store.state), current: navigation.currentTab(store.state))
    ProjectTreeListTests.spin()
    search.cancel(.outside)
    ProjectTreeListTests.spin()
    XCTAssertTrue(store.terminalArea.watching, "closed over the project screen: the poll runs on")

    // The list alone (no screen open, the list fills the window) shows the terminals rows of its cards.
    navigation.detail = nil
    ProjectTreeListTests.spin()
    XCTAssertTrue(store.terminalArea.watching, "the list alone polls")
  }

  /// In a regular-width window the list stands beside the Inbox with its terminals rows: the poll runs, and stops
  /// when the list is collapsed.
  func testInboxBesideListKeepsTerminalPoll() throws {
    let store = try ProjectTreeListTests.store()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .inbox
    let search = SessionSearch()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
    window.rootViewController = UIHostingController(
      rootView: Color.clear.modifier(TerminalListWatch(store: store, navigation: navigation, search: search))
        .environment(\.horizontalSizeClass, .regular))
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    XCTAssertTrue(store.terminalArea.watching, "the list beside the Inbox polls")

    navigation.setListCollapsed(true)
    ProjectTreeListTests.spin()
    XCTAssertFalse(store.terminalArea.watching, "the list collapsed beside the Inbox: no poll")
  }
}
