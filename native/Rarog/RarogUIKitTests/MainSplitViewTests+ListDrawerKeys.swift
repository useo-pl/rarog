import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import Synchronization
import SwiftUI
import UIKit
import XCTest

/// The open list drawer holds the hardware keyboard over the screen it covers at a compact width: the covered
/// session's message field, its decision card and a terminal get no keys, Esc closes the drawer and does nothing
/// else, and whoever held the keys before gets them back when the drawer closes. Owner: app shell.
extension MainSplitViewTests {
  /// A working session's message field with a draft under the open drawer: the field gives up the keys, Return and
  /// letters reach nothing of the session, Esc closes the drawer without interrupting the turn or sending, and the
  /// field gets its focus back. The bug it catches: the field stays the first responder under the drawer, so its Esc
  /// interrupts the turn and Return sends the hidden draft.
  func testOpenListDrawerTakesTheKeysFromTheMessageField() throws {
    let sends = Calls(), interrupts = Calls()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: Self.keysTransport(sends, interrupts))
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "running")
    let field = session.composer.textView
    XCTAssertTrue(field.becomeFirstResponder(), "the caret in the message field")
    field.insertText("draft")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")
    Self.assertKeysOffTheScreen(rig, session, "message field")
    // Return stops at the drawer and the focus keys go on up from it: no key command of the covered session takes one.
    let inputs = ["\r", "\t", " ", UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow,
                  UIKeyCommand.inputRightArrow]
    for input in inputs {
      let target = SessionSearchUIKitTests.keyTarget(input, in: rig.window)?.responder
      XCTAssertFalse(target === field || target === session, "\(input.debugDescription) reaches nothing of the session")
    }

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerOpen, "Esc closes the drawer")
    XCTAssertTrue(field.isFirstResponder, "the field gets its focus back")
    XCTAssertEqual(interrupts.ids.withLock { $0 }, [], "the turn works on")
    XCTAssertEqual(sends.ids.withLock { $0 }, [], "nothing sent")
    XCTAssertEqual(session.composer.text, "draft", "the draft stays")
  }

  /// A session waiting on a decision card, the screen holding the keys (the field is out while the card stands): the
  /// open drawer takes the keys, and Esc closes the drawer without denying the card. The screen's own Esc, the safety
  /// net behind the drawer's responder, closes the drawer too while it covers the screen.
  func testOpenListDrawerTakesTheKeysFromTheDecisionCard() throws {
    let decisions = Calls()
    var transport = UIKitTransport()
    transport.onDecidePermission = { body throws(TransportError) in
      decisions.ids.withLock { $0.append(body.decision.rawValue) }
    }
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: transport)
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "waiting-permission", permission: true)
    XCTAssertTrue(session.becomeFirstResponder(), "the screen holds the keys for its card")
    let isEscape: (UIKeyCommand) -> Bool = { $0.input == UIKeyCommand.inputEscape && $0.modifierFlags.isEmpty }
    let cardEscape = try XCTUnwrap(session.cardKeyCommands.first(where: isEscape)?.action)

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the card")
    Self.assertKeysOffTheScreen(rig, session, "card")
    XCTAssertTrue(session.canPerformAction(cardEscape, withSender: nil), "the screen takes Esc for the drawer")
    session.perform(cardEscape)
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerOpen, "the screen's Esc closes the drawer")
    EscapeGrace.reset()

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open again")
    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.navigation.drawerOpen, "Esc closes the drawer")
    XCTAssertTrue(session.isFirstResponder, "the screen gets the keys back")
    XCTAssertEqual(decisions.ids.withLock { $0 }, [], "no decision went out")
  }

  /// The search window opened from the open drawer (its magnifier) takes the keys and the typing; closed, it gives
  /// the keys back to the drawer, not to the covered message field, and the drawer's Esc then gives the field its
  /// focus back.
  func testSearchFromTheOpenListDrawerTypesAndGivesTheKeysBackToTheDrawer() throws {
    let sends = Calls(), interrupts = Calls()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: Self.keysTransport(sends, interrupts))
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "running")
    let field = session.composer.textView
    XCTAssertTrue(field.becomeFirstResponder(), "the caret in the message field")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")

    SessionSearchHost.openGlobal(
      search: rig.search, store: rig.store, navigation: rig.navigation, keyboard: true, blocked: { false })
    rig.spin()
    let query = try XCTUnwrap(
      Self.keyHolder(in: rig.window) as? SessionSearchTextField, "the search field has the caret")
    // The test process has no `UIApplication` to route `.editingChanged`, so the test calls the field's target.
    query.insertText("atl")
    query.textEdited()
    XCTAssertEqual(rig.search.machine.query.text, "atl", "typing goes into the search")
    XCTAssertEqual(session.composer.text, "", "and not into the covered field")

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.search.windowShown, "Esc closes the search window")
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer stays")
    Self.assertKeysOffTheScreen(rig, session, "after the search")

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.navigation.drawerOpen, "Esc closes the drawer")
    XCTAssertTrue(field.isFirstResponder, "the field gets its focus back")
    XCTAssertEqual(interrupts.ids.withLock { $0 }, [], "the turn works on")
  }

  /// A terminal holding the keys under the open drawer: it gives them up, Esc closes the drawer without a byte for
  /// the program, and the terminal gets the keys back.
  func testOpenListDrawerTakesTheKeysFromTheTerminal() throws {
    let surface = FakeSurface()
    surface.takesKeys = true
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, terminalSurfaces: TerminalSurfaceFactory { _ in surface })
    defer { rig.close() }
    let screen = try Self.openTerminal(rig, surface)
    XCTAssertTrue(surface.becomeFirstResponder(), "the terminal holds the keys")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the terminal")
    Self.assertKeysOffTheScreen(rig, screen, "terminal")

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.navigation.drawerOpen, "Esc closes the drawer")
    XCTAssertTrue(surface.isFirstResponder, "the terminal gets the keys back")
  }

  /// A fold and an unfold with the drawer open make the covered screens disappear and appear again; with a hardware
  /// keyboard their entry focus must not take the keys back from the drawer: the session's message field and the
  /// terminal's surface stay without them.
  func testScreensThatReappearUnderTheOpenListDrawerLeaveItTheKeys() throws {
    let surface = FakeSurface()
    surface.takesKeys = true
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, terminalSurfaces: TerminalSurfaceFactory { _ in surface })
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "waiting-input")
    session.hardwareKeyboard = { true }
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")
    for (width, height, horizontal) in Self.fold {
      rig.resize(width: width, height: height, horizontal: horizontal, vertical: .regular)
      XCTAssertTrue(rig.navigation.drawerOpen, "\(width): the drawer stays open")
      Self.assertKeysOffTheScreen(rig, session, "session at \(width)")
    }
    rig.navigation.toggleList()
    rig.spin()

    let screen = try Self.openTerminal(rig, surface)
    screen.hardwareKeyboard = { true }
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the terminal")
    for (width, height, horizontal) in Self.fold {
      rig.resize(width: width, height: height, horizontal: horizontal, vertical: .regular)
      XCTAssertTrue(rig.navigation.drawerOpen, "\(width): the drawer stays open")
      Self.assertKeysOffTheScreen(rig, screen, "terminal at \(width)")
    }
  }

  /// A queue take-back tapped before the drawer opened and answered under it: the texts and the cursor come back to the
  /// covered field and reach its draft, but the field does not take the keys from the drawer. The bug it catches: the
  /// take-back's focus put the caret back into the hidden field, and the next Return sent the taken texts.
  func testAQueueTakeBackAnsweredUnderTheOpenListDrawerLeavesItTheKeys() throws {
    let sends = Calls(), answer = Gate()
    let entry = OutboxEntry(sessionId: "a", text: "queued", createdAt: Date())
    var transport = Self.keysTransport(sends, Calls())
    transport.onTakeBackQueue = { _, _ throws(TransportError) in
      while answer.held { try? await Task.sleep(for: .milliseconds(10)) }
      let body = #"{"items":[{"text":"queued","clientMessageId":"\#(entry.clientMessageId)"}]}"#
      do {
        return try JSONDecoder().decode(QueueTakeBackResponse.self, from: Data(body.utf8))
      } catch {
        throw .invalidResponse("take-back body: \(error)")
      }
    }
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: transport)
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "running")
    rig.store.dispatch(.outboxEnqueued(entry))
    rig.store.dispatch(.outboxQueued(entry.id, at: Date()))
    session.composer.text = "draft"

    session.takeBackQueue(tapped: entry.id)
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")
    answer.release()
    XCTAssertTrue(Self.until { rig.store.state.outbox.isEmpty }, "the draft took the texts, so the bubble went")

    XCTAssertEqual(session.composer.text, "queued\ndraft", "the taken text stands before the draft")
    XCTAssertEqual(
      session.composer.textView.selectedRange, NSRange(location: 6, length: 0), "the cursor after the tapped text")
    Self.assertKeysOffTheScreen(rig, session, "after the take-back")
    let returnKey = SessionSearchUIKitTests.keyTarget("\r", in: rig.window)?.responder
    XCTAssertFalse(
      returnKey === session.composer.textView || returnKey === session, "Return reaches nothing of the covered session")
    XCTAssertEqual(sends.ids.withLock { $0 }, [], "nothing sent")
  }

  /// A send of a blank field from outside the field (the voice conversation's prompt, a Send from outside the screens)
  /// under the open drawer: nothing goes out, and the field does not take the keys from the drawer, as it does after a
  /// blank send of its own.
  func testABlankSendUnderTheOpenListDrawerLeavesItTheKeys() async throws {
    let sends = Calls()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: Self.keysTransport(sends, Calls()))
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "waiting-input")
    session.composer.text = "  "
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")

    _ = await session.sendField().value
    rig.spin()
    XCTAssertEqual(sends.ids.withLock { $0 }, [], "nothing sent")
    Self.assertKeysOffTheScreen(rig, session, "after a blank send")
  }

  /// A rename in the open drawer, begun with the caret in the covered message field or without it, types into its own
  /// field; once it ends with Return the drawer takes the keys back, so they stay off the covered session and Esc closes
  /// the drawer. The field gets its caret back then only if it had it before the drawer.
  func testARenameInTheOpenListDrawerLeavesTheDrawerItsKeys() throws {
    for caret in [true, false] {
      let sends = Calls(), interrupts = Calls()
      let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: Self.keysTransport(sends, interrupts))
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "waiting-input")
      // The simulator reports the Mac's keyboard at some moment of the test process, and the session's entry focus
      // then puts the caret into the field on its own: the reading is pinned and the caret set by the test.
      session.hardwareKeyboard = { false }
      let message = session.composer.textView
      if caret {
        XCTAssertTrue(message.becomeFirstResponder(), "the caret in the message field")
      } else {
        message.resignFirstResponder()
      }
      XCTAssertEqual(message.isFirstResponder, caret, "\(caret): the caret before the drawer")
      rig.navigation.toggleList()
      rig.spin()
      XCTAssertTrue(rig.navigation.drawerOpen, "\(caret): the drawer is open over the session")
      let click = try XCTUnwrap(
        ProjectTreeListTests.views(RenameDoubleClickView.self, in: rig.window).first, "the agent row's double click")
      click.onDoubleClick?()
      rig.spin()
      let field = try XCTUnwrap(
        ProjectTreeListTests.views(RenameTextFieldView.self, in: rig.window).first, "the agent's rename field")
      XCTAssertTrue(field.isFirstResponder, "\(caret): the rename field takes the keys")
      field.insertText("renamed")
      XCTAssertEqual(field.text, "renamed", "\(caret): typing goes into the rename field")
      _ = field.textFieldShouldReturn(field)
      rig.spin()

      XCTAssertTrue(rig.navigation.drawerOpen, "\(caret): the drawer stays open after the rename")
      Self.assertKeysOffTheScreen(rig, session, "\(caret): after the rename")
      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(rig.navigation.drawerOpen, "\(caret): Esc closes the drawer")
      XCTAssertEqual(message.isFirstResponder, caret, "\(caret): the field gets the caret back only if it had it")
      XCTAssertEqual(interrupts.ids.withLock { $0 }, [], "\(caret): no interrupt")
    }
  }

  /// The search window opened over the drawer above a terminal (Cmd+S) closes with the scene (Cmd+Tab) and gives the keys
  /// to nobody. When the scene comes back the open drawer takes them, so Esc closes it, and the terminal that held them
  /// before the drawer gets them back.
  func testTheOpenListDrawerTakesTheKeysBackWhenTheSceneComesBack() throws {
    let surface = FakeSurface()
    surface.takesKeys = true
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, terminalSurfaces: TerminalSurfaceFactory { _ in surface })
    defer { rig.close() }
    let screen = try Self.openTerminal(rig, surface)
    XCTAssertTrue(surface.becomeFirstResponder(), "the terminal holds the keys")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the terminal")
    SessionSearchHost.openGlobal(
      search: rig.search, store: rig.store, navigation: rig.navigation, keyboard: true, focus: .window,
      blocked: { false })
    rig.spin()
    XCTAssertTrue(Self.keyHolder(in: rig.window) is SessionSearchKeyResponder, "the search window holds the keys")

    rig.search.cancel(.sceneInactive)
    rig.spin()
    XCTAssertFalse(rig.search.windowShown, "the window closes with the scene")
    XCTAssertNil(Self.keyHolder(in: rig.window), "and gives the keys to nobody")
    NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)
    rig.spin()
    Self.assertKeysOffTheScreen(rig, screen, "after the scene came back")

    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertFalse(rig.navigation.drawerOpen, "Esc closes the drawer")
    XCTAssertTrue(surface.isFirstResponder, "the terminal gets the keys back")
  }

  /// On a touch phone under the dictation-first rule either drawer takes the keys from the message field that had the
  /// keyboard up, and the field gets its focus back when the drawer closes, without the keyboard: the give-back is
  /// focus from code and the keyboard's request lasted one focus. The bug it catches: the system keyboard raised over
  /// the session after a drawer that was only looked at.
  func testDrawersGiveTheFieldItsFocusBackWithoutTheKeyboardOnATouchPhone() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "waiting-input")
    session.traitOverrides.userInterfaceIdiom = .phone
    session.updateTraitsIfNeeded()
    session.hardwareKeyboard = { false }
    session.keyboardRuleChanged()
    let field = session.composer.textView
    let drawers: [(name: String, open: () -> Void, isOpen: () -> Bool)] = [
      ("list", { rig.navigation.toggleList() }, { rig.navigation.drawerOpen }),
      (
        "panel", { rig.navigation.pressInspectorButton(rig.store.state, phone: true) },
        { rig.navigation.inspectorSheetSession(rig.store.state) != nil }
      ),
    ]
    for drawer in drawers {
      session.composer.toggleKeyboard()
      XCTAssertTrue(field.isFirstResponder, "\(drawer.name): the field has focus")
      XCTAssertNil(field.inputView, "\(drawer.name): with the keyboard asked for")
      drawer.open()
      rig.spin()
      XCTAssertTrue(drawer.isOpen(), "\(drawer.name): the drawer is open")
      XCTAssertFalse(field.isFirstResponder, "\(drawer.name): the drawer takes the keys")
      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(drawer.isOpen(), "\(drawer.name): Esc closes the drawer")
      XCTAssertTrue(field.isFirstResponder, "\(drawer.name): the field gets its focus back")
      XCTAssertNotNil(field.inputView, "\(drawer.name): without the keyboard")
    }
  }

  /// One drawer opened over the other at an unfolded phone's width (Cmd+B, then Cmd+I, and the reverse) closes it in
  /// the same change: the opening drawer takes over the responder the closing one kept, so Esc gives the message field
  /// its caret back, with the drawers' motion and under Reduce Motion. The bug it catches: the new drawer kept the
  /// closing drawer as the one to give the keys back to, and the field lost its caret.
  func testOneDrawerOpenedOverTheOtherGivesTheFieldItsCaretBack() throws {
    let orders = [(Self.drawers[0], Self.drawers[1]), (Self.drawers[1], Self.drawers[0])]
    for reduceMotion in [false, true] {
      for (first, second) in orders {
        let name = "\(first.name), then \(second.name)\(reduceMotion ? ", Reduce Motion" : "")"
        let rig = try Rig(width: 669, height: 951, reduceMotion: reduceMotion)
        defer { rig.close() }
        let session = try Self.openSession(rig, state: "waiting-input")
        // The entry focus must not put the caret back on its own (the simulator reports the Mac's keyboard).
        session.hardwareKeyboard = { false }
        let field = session.composer.textView
        XCTAssertTrue(field.becomeFirstResponder(), "\(name): the caret in the message field")
        first.open(rig)
        rig.spin()
        XCTAssertTrue(first.isOpen(rig), "\(name): the \(first.name)'s drawer opens")
        XCTAssertFalse(second.isOpen(rig), "\(name): the \(second.name)'s drawer stays closed")
        second.open(rig)
        rig.spin()
        XCTAssertTrue(second.isOpen(rig), "\(name): the \(second.name)'s drawer opens over it")
        XCTAssertFalse(first.isOpen(rig), "\(name): and closes the \(first.name)'s drawer")
        Self.assertKeysOffTheScreen(rig, session, name)

        SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
        rig.spin()
        EscapeGrace.reset()
        XCTAssertFalse(rig.navigation.drawerOpen, "\(name): the list's drawer is closed")
        XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name): the panel's drawer is closed")
        XCTAssertTrue(field.isFirstResponder, "\(name): the field gets its caret back")
      }
    }
  }

  /// The caret in the message field, the panel's drawer (Cmd+I) with the caret moved into its file search field, then
  /// the list's drawer (Cmd+B), which closes the panel's in the same change: the list's drawer takes over the field
  /// from before the panel, not the search field that leaves with the panel, so Esc gives the message field its caret
  /// back, with the drawers' motion and under Reduce Motion. The bug it catches: the list's drawer kept the panel's
  /// search field as the one to give the keys back to, and the message field lost its caret.
  func testAFieldInTheClosingDrawerLeavesTheNextDrawerTheCaretFromBefore() throws {
    for reduceMotion in [false, true] {
      let name = reduceMotion ? "Reduce Motion" : "motion"
      var transport = Self.keysTransport(Calls(), Calls())
      transport.onSessionFiles = { _, dir throws(TransportError) in
        FileListing(
          dir: dir, entries: [FileEntry(name: "README.txt", kind: .file, size: 10)], truncated: false,
          maxBytes: 1_048_576)
      }
      let rig = try Rig(width: 669, height: 951, transport: transport, reduceMotion: reduceMotion)
      defer { rig.close() }
      let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","capabilities":["files"]}"#
      rig.store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
      let session = try Self.openSession(rig, state: "waiting-input")
      // The entry focus must not put the caret back on its own (the simulator reports the Mac's keyboard).
      session.hardwareKeyboard = { false }
      let message = session.composer.textView
      XCTAssertTrue(message.becomeFirstResponder(), "\(name): the caret in the message field")
      let shortcuts = RarogShortcutContext.live(
        store: rig.store, navigation: rig.navigation, search: rig.search, blocked: { false })
      shortcuts.perform(.toggleInspector)
      rig.spin()
      XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name): the panel's drawer is open")
      XCTAssertTrue(
        Self.until { !ProjectTreeListTests.views(FileSearchTextFieldView.self, in: rig.window).isEmpty },
        "\(name): the panel shows its file search")
      let files = try XCTUnwrap(ProjectTreeListTests.views(FileSearchTextFieldView.self, in: rig.window).first)
      XCTAssertTrue(files.becomeFirstResponder(), "\(name): the caret in the panel's file search")

      shortcuts.perform(.toggleList)
      rig.spin()
      XCTAssertTrue(rig.navigation.drawerOpen, "\(name): the list's drawer opens")
      XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name): and closes the panel's")
      Self.assertKeysOffTheScreen(rig, session, name)

      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(rig.navigation.drawerOpen, "\(name): Esc closes the list's drawer")
      XCTAssertTrue(message.isFirstResponder, "\(name): the message field gets its caret back")
    }
  }

  /// A session picked in the open drawer takes the place of the screen whose decision card held the keys before the
  /// drawer. That screen's controller is off the window, and the closing drawer gives it no keys. UIKit itself refuses
  /// the first responder to a controller outside a window, so this guards the rule rather than catching a bug of today.
  func testASessionPickedInTheDrawerGivesNoKeysToTheScreenThatLeft() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "waiting-permission", permission: true)
    XCTAssertTrue(session.becomeFirstResponder(), "the screen holds the keys for its card")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the card")
    try Rig.frame(rig.store, #"""
      {"type":"sessions-snapshot","sessions":[{"id":"a","cwd":"/Users/demo/atlas","title":"atlas",
       "label":"session a","state":"waiting-permission","seen":true,"stateSince":"2026-10-06T10:00:00.000Z",
       "createdAt":"2026-10-06T09:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"},
       {"id":"b","cwd":"/Users/demo/atlas","title":"atlas","label":"session b","state":"idle","seen":true,
       "stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T09:00:00.000Z",
       "lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
      """#)

    rig.navigation.selectSession("b")
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerOpen, "the pick closes the drawer")
    XCTAssertNil(session.viewIfLoaded?.window, "the card's screen left the window")
    XCTAssertFalse(session.isFirstResponder, "the screen that left takes no keys")
  }

  /// A transport answer held until the test lets it go.
  final class Gate: Sendable {
    private let closed = Mutex(true)
    var held: Bool { closed.withLock { $0 } }
    func release() { closed.withLock { $0 = false } }
  }

  /// `condition` comes true within 3 s of the main loop running.
  static func until(_ condition: () -> Bool) -> Bool {
    for _ in 0..<30 where !condition() {
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    return condition()
  }

  /// A fold to the drawer's regular width and back to a compact width.
  private static let fold: [(CGFloat, CGFloat, UIUserInterfaceSizeClass)] = [
    (669, 951, .regular), (402, 874, .compact),
  ]

  /// The terminal `00000000000000a1` open on the screen with `surface`.
  static func openTerminal(_ rig: Rig, _ surface: FakeSurface) throws -> TerminalScreenViewController {
    let terminal = "00000000000000a1"
    let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","termEnabled":true}"#
    rig.store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    let entry = try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
      {"id":"\#(terminal)","cwd":"/Users/demo/atlas","live":true,"slot":1,"proc":"zsh","role":"shell"}
      """#.utf8))
    rig.store.dispatch(.terminals(.loaded([entry], at: Date())))
    rig.navigation.detail = .terminal(terminal)
    rig.spin()
    XCTAssertNotNil(surface.window, "the terminal screen stands with its surface")
    var next = surface.next
    while let current = next, !(current is TerminalScreenViewController) { next = current.next }
    return try XCTUnwrap(next as? TerminalScreenViewController, "the terminal screen")
  }

  /// The keys are held off the covered screen: someone outside it holds them, not a text input, and Esc goes to no
  /// part of it.
  static func assertKeysOffTheScreen(
    _ rig: Rig, _ screen: UIViewController, _ name: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let covered: (UIResponder?) -> Bool = { responder in
      responder === screen || ((responder as? UIView)?.isDescendant(of: screen.view) ?? false)
    }
    guard let holder = keyHolder(in: rig.window) else {
      return XCTFail("\(name): someone holds the keys", file: file, line: line)
    }
    XCTAssertFalse(covered(holder), "\(name): the keys are not the covered screen's: \(holder)", file: file, line: line)
    XCTAssertFalse(holder is UIKeyInput, "\(name): letters go into no field: \(holder)", file: file, line: line)
    let escape = SessionSearchUIKitTests.keyTarget(UIKeyCommand.inputEscape, in: rig.window)?.responder
    XCTAssertFalse(
      covered(escape), "\(name): Esc is the drawer's: \(String(describing: escape))", file: file, line: line)
  }

  /// Who holds the keyboard in `view`'s tree: a view, or the controller of a view (the session screen holds the keys
  /// for its cards). The drawers' key responder asks this in the rig, which has no `UIApplication` to ask.
  static func keyHolder(in view: UIView) -> UIResponder? {
    if view.isFirstResponder { return view }
    if let controller = view.next as? UIViewController, controller.isFirstResponder { return controller }
    for subview in view.subviews {
      if let found = keyHolder(in: subview) { return found }
    }
    return nil
  }

  /// Sends and interrupts by session; an interrupt answers a conflict, so a stray one changes nothing else.
  static func keysTransport(_ sends: Calls, _ interrupts: Calls) -> UIKitTransport {
    UIKitTransport(
      onSend: { id, _ throws(TransportError) in
        sends.ids.withLock { $0.append(id) }
        return nil
      },
      onInterrupt: { id throws(TransportError) in
        interrupts.ids.withLock { $0.append(id) }
        throw .http(APIFailure(status: 409, code: "conflict", message: "Test: no interrupt."))
      })
  }

  /// Session `a` in `state` with a loaded transcript (and a permission card), open on the screen.
  static func openSession(_ rig: Rig, state: String, permission: Bool = false) throws -> SessionViewController {
    try Rig.frame(rig.store, #"""
      {"type":"sessions-snapshot","sessions":[{"id":"a","cwd":"/Users/demo/atlas","title":"atlas",
       "label":"session a","state":"\#(state)","seen":true,"stateSince":"2026-10-06T10:00:00.000Z",
       "createdAt":"2026-10-06T09:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
      """#)
    rig.navigation.selectSession("a")
    rig.store.dispatch(.streamOpened(.session(id: "a"), resumedWithCursor: false))
    let pending = permission ? #"""
      {"permId":"p1","sessionId":"a","toolName":"Shell","displayText":"npm test","risk":"normal",
       "cwd":"/Users/demo/atlas","createdAt":"2026-10-06T10:00:00.000Z","canAllow":true}
      """# : ""
    let event = try EventDecoder.decode(Data(#"""
      {"type":"transcript-snapshot","sessionId":"a","messages":[
       {"seq":1,"role":"assistant","at":"2026-10-06T10:00:00.000Z","blocks":[{"type":"text","text":"Working."}]}],
       "pendingPermissions":[\#(pending)],"pendingQuestions":[]}
      """#.utf8)).get().event
    rig.store.dispatch(.frame(event, source: .session("a"), cursor: nil))
    rig.spin()
    return try XCTUnwrap(rig.session, "session a's screen")
  }
}
