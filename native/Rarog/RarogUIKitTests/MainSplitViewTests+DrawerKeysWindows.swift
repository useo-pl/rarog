import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The open drawers' keyboard with a window over them or one that closes as a drawer opens: the session search window
/// and the terminal window. The drawer leaves the keys to the window while it stands, takes them back when the window
/// goes and nobody else can, and keeps the responder it gives them back to when it closes. Owner: app shell.
extension MainSplitViewTests {
  /// The search window opened over either open drawer: its field losing the focus to nobody (the on-screen keyboard's
  /// hide key) leaves the window standing, with its receiver holding the keys. The bug it catches: the drawer took the
  /// keys back as the field ended its editing, before the search's own refocus, and the search closed as if somebody
  /// had taken them.
  func testTheSearchOverAnOpenDrawerStaysWhenItsFieldLosesTheFocusToNobody() throws {
    for drawer in Self.drawers {
      let rig = try Rig(width: 669, height: 951)
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "waiting-input")
      session.hardwareKeyboard = { false }
      drawer.open(rig)
      rig.spin()
      XCTAssertTrue(drawer.isOpen(rig), "\(drawer.name): the drawer is open over the session")
      SessionSearchHost.openGlobal(
        search: rig.search, store: rig.store, navigation: rig.navigation, keyboard: true, blocked: { false })
      rig.spin()
      let query = try XCTUnwrap(
        Self.keyHolder(in: rig.window) as? SessionSearchTextField, "\(drawer.name): the search field has the caret")

      XCTAssertTrue(query.resignFirstResponder(), "\(drawer.name): the field lets go of the caret")
      rig.spin()
      XCTAssertTrue(rig.search.windowShown, "\(drawer.name): the search window stays")
      XCTAssertEqual(rig.search.machine.focus, .window, "\(drawer.name): the window holds the focus")
      XCTAssertTrue(
        Self.keyHolder(in: rig.window) is SessionSearchKeyResponder, "\(drawer.name): the window's receiver has the keys")
      XCTAssertTrue(drawer.isOpen(rig), "\(drawer.name): the drawer stays open under it")
    }
  }

  /// The caret in the message field, the search window (Cmd+K), then Cmd+I or Cmd+B: the command closes the window and
  /// opens a drawer over the session in one go. The drawer takes over the field the window held the keys for, so the
  /// field stays without them under the drawer and Esc gives it its caret back. The bug it catches: the window gave
  /// the keys back on the next turn to the field the drawer already covered, the field refused them, and the drawer had
  /// nobody to give them back to.
  func testACommandThatClosesTheSearchAndOpensADrawerGivesTheFieldItsCaretBack() throws {
    for shortcut in [RarogShortcut.toggleInspector, .toggleList] {
      let rig = try Rig(width: 669, height: 951)
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "waiting-input")
      // The entry focus must not put the caret back on its own (the simulator reports the Mac's keyboard).
      session.hardwareKeyboard = { false }
      let field = session.composer.textView
      XCTAssertTrue(field.becomeFirstResponder(), "\(shortcut): the caret in the message field")
      let shortcuts = RarogShortcutContext.live(
        store: rig.store, navigation: rig.navigation, search: rig.search, blocked: { false })
      shortcuts.search()
      rig.spin()
      XCTAssertTrue(
        Self.keyHolder(in: rig.window) is SessionSearchTextField, "\(shortcut): the search field has the caret")

      shortcuts.perform(shortcut)
      rig.spin()
      XCTAssertFalse(rig.search.windowShown, "\(shortcut): the command closes the search window")
      XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "\(shortcut): and opens a drawer")
      Self.assertKeysOffTheScreen(rig, session, "\(shortcut)")

      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "\(shortcut): Esc closes the drawer")
      XCTAssertTrue(field.isFirstResponder, "\(shortcut): the field gets its caret back")
      XCTAssertEqual(session.composer.text, "", "\(shortcut): nothing typed into the field")
    }
  }

  /// A rename in the open list drawer, then the terminal window (Cmd+F) over it: the window takes the keys (itself, or
  /// its terminal does), and losing them ends the rename. When the window goes, the field it remembered as the holder
  /// under it takes no keys back, so the drawer takes them: Esc closes it and the message field gets its caret back.
  /// The bug it catches: the window's give-back went nowhere, and the drawer stayed open without the keys. The window
  /// stands as a child of the root here, since the test process presents no sheet; its going is the removal and
  /// `dismantle`, as SwiftUI does it.
  func testTheTerminalWindowOpenedDuringARenameLeavesTheDrawerItsKeys() throws {
    for surfaceKeys in [false, true] {
      let name = surfaceKeys ? "terminal holds the keys" : "window holds the keys"
      let rig = try Rig(width: 402, height: 874, horizontal: .compact)
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "waiting-input")
      session.hardwareKeyboard = { false }
      let message = session.composer.textView
      XCTAssertTrue(message.becomeFirstResponder(), "\(name): the caret in the message field")
      rig.navigation.toggleList()
      rig.spin()
      XCTAssertTrue(rig.navigation.drawerOpen, "\(name): the drawer is open over the session")
      let click = try XCTUnwrap(
        ProjectTreeListTests.views(RenameDoubleClickView.self, in: rig.window).first, "the agent row's double click")
      click.onDoubleClick?()
      rig.spin()
      let rename = try XCTUnwrap(
        ProjectTreeListTests.views(RenameTextFieldView.self, in: rig.window).first, "the agent's rename field")
      XCTAssertTrue(rename.isFirstResponder, "\(name): the rename field takes the keys")

      let surface = FakeSurface()
      surface.takesKeys = surfaceKeys
      let (popup, screen) = try Self.terminalWindow(surface)
      defer { screen.shutdown() }
      popup.currentResponder = { [weak window = rig.window] in window.flatMap(Self.keyHolder(in:)) }
      let root = try XCTUnwrap(rig.window.rootViewController)
      let sheet = TerminalPopupController.window(popup)
      root.addChild(sheet)
      sheet.view.frame = root.view.bounds
      root.view.addSubview(sheet.view)
      sheet.didMove(toParent: root)
      XCTAssertTrue(
        Self.until { surfaceKeys ? surface.isFirstResponder : popup.isFirstResponder }, "\(name): the window has the keys")
      rig.spin()
      XCTAssertFalse(rename.isFirstResponder, "\(name): the rename field gave the keys up")

      sheet.willMove(toParent: nil)
      sheet.view.removeFromSuperview()
      sheet.removeFromParent()
      popup.dismantle()
      rig.spin()
      XCTAssertTrue(rig.navigation.drawerOpen, "\(name): the drawer stays open")
      Self.assertKeysOffTheScreen(rig, session, "\(name): after the window")

      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(rig.navigation.drawerOpen, "\(name): Esc closes the drawer")
      XCTAssertTrue(message.isFirstResponder, "\(name): the field gets its caret back")
    }
  }

  /// A rename in the open list drawer, then the search window (Cmd+K) with its keyboard hidden, then Esc: the window
  /// closes, and the rename field it held the keys for ended when the window took them, so the drawer takes them back.
  /// Esc then closes the drawer without a tap, and the message field gets its caret back. The bug it catches: the
  /// window's give-back went to the field that had left, and the drawer stayed open with nobody holding the keys.
  func testTheSearchClosedOverARenameLeavesTheDrawerItsKeys() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "waiting-input")
    session.hardwareKeyboard = { false }
    let message = session.composer.textView
    XCTAssertTrue(message.becomeFirstResponder(), "the caret in the message field")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")
    let click = try XCTUnwrap(
      ProjectTreeListTests.views(RenameDoubleClickView.self, in: rig.window).first, "the agent row's double click")
    click.onDoubleClick?()
    rig.spin()
    let rename = try XCTUnwrap(
      ProjectTreeListTests.views(RenameTextFieldView.self, in: rig.window).first, "the agent's rename field")
    XCTAssertTrue(rename.isFirstResponder, "the rename field takes the keys")

    RarogShortcutContext.live(store: rig.store, navigation: rig.navigation, search: rig.search, blocked: { false })
      .search()
    rig.spin()
    let query = try XCTUnwrap(
      Self.keyHolder(in: rig.window) as? SessionSearchTextField, "the search field has the caret")
    XCTAssertTrue(query.resignFirstResponder(), "the keyboard hidden: the field lets go of the caret")
    rig.spin()
    XCTAssertTrue(Self.keyHolder(in: rig.window) is SessionSearchKeyResponder, "the window's receiver has the keys")

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.search.windowShown, "Esc closes the search window")
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer stays open")
    Self.assertKeysOffTheScreen(rig, session, "after the search")

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.navigation.drawerOpen, "Esc closes the drawer")
    XCTAssertTrue(message.isFirstResponder, "the field gets its caret back")
  }

  /// A responder over the open list drawer holds the keys (as a rename field in it does), then the search window
  /// (Cmd+K) takes them and its keyboard is hidden, and that responder leaves the window and is freed before the search
  /// closes (the rename field that losing the keys ended, gone with its row). No field ends its editing at the close.
  /// Esc closes the window and the drawer takes the keys back, so Esc then closes the drawer and the message field gets
  /// its caret back. The bug it catches: the window had nobody to give the keys back to, skipped the drawer, and left it
  /// open with nobody holding the keys until a tap.
  func testTheSearchClosedAfterItsPreviousResponderWasFreedLeavesTheDrawerItsKeys() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "waiting-input")
    session.hardwareKeyboard = { false }
    let message = session.composer.textView
    XCTAssertTrue(message.becomeFirstResponder(), "the caret in the message field")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")
    weak var previous: UIView?
    autoreleasepool {
      let responder = KeyTaker(frame: CGRect(x: 40, y: 200, width: 200, height: 30))
      rig.window.addSubview(responder)
      XCTAssertTrue(responder.becomeFirstResponder(), "a responder over the drawer takes the keys")
      previous = responder
    }

    RarogShortcutContext.live(store: rig.store, navigation: rig.navigation, search: rig.search, blocked: { false })
      .search()
    rig.spin()
    let query = try XCTUnwrap(
      Self.keyHolder(in: rig.window) as? SessionSearchTextField, "the search field has the caret")
    XCTAssertTrue(query.resignFirstResponder(), "the keyboard hidden: the field lets go of the caret")
    autoreleasepool { previous?.removeFromSuperview() }
    rig.spin()
    XCTAssertNil(previous, "the responder from before the search is freed")
    XCTAssertTrue(Self.keyHolder(in: rig.window) is SessionSearchKeyResponder, "the window's receiver has the keys")

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.search.windowShown, "Esc closes the search window")
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer stays open")
    XCTAssertTrue(
      Self.keyHolder(in: rig.window) is InspectorDrawerKeyResponder,
      "the drawer's responder holds the keys: \(String(describing: Self.keyHolder(in: rig.window)))")

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.navigation.drawerOpen, "Esc closes the drawer")
    XCTAssertTrue(message.isFirstResponder, "the field gets its caret back")
  }

  /// A view that takes the keys and nothing else.
  private final class KeyTaker: UIView {
    override var canBecomeFirstResponder: Bool { true }
  }

  /// The terminal window (Cmd+F) of a project with `surface`, not yet shown.
  private static func terminalWindow(
    _ surface: FakeSurface
  ) throws -> (TerminalPopupController, TerminalScreenViewController) {
    let cwd = "/Users/demo/atlas"
    let target = try XCTUnwrap(TerminalTarget.popup(cwd: cwd, role: .popup))
    let session = TerminalSession(
      target: target, transport: FakeWire(), timing: TerminalTiming(backoff: [.milliseconds(20)]))
    let screen = TerminalScreenViewController(session: session, surface: surface) { _ in .closed }
    screen.hardwareKeyboard = { true }
    screen.sceneIsActive = { true }
    return (TerminalPopupController(screen: screen, request: TerminalPopupRequest(cwd: cwd, role: .popup)), screen)
  }
}
