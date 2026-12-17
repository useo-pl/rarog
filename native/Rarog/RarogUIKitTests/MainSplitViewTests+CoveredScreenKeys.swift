import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import Synchronization
import SwiftUI
import UIKit
import XCTest

/// A screen under an open drawer, the list's or the right panel's, takes no keys from code and acts on none: a question
/// card that comes under the list's drawer, a queue take-back answered under the panel's drawer, and keys that reach
/// the covered screen anyway neither send nor answer until the drawer closes. Owner: app shell.
extension MainSplitViewTests {
  /// The search window opened over the drawer closes with the scene and gives the keys to nobody; a question card
  /// renders while the app comes back. The covered screen does not take the keys for its card, so the drawer takes them
  /// back when the scene is active again, and a digit and Return answer nothing. The bug it catches: the screen took
  /// the keys for its card first, the drawer then found them held and left them, a digit picked an option and Return
  /// sent the answer.
  func testAQuestionCardThatComesUnderTheOpenListDrawerTakesNoKeys() throws {
    let answers = AnswerLog()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: answers.transport(Calls()))
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "running")
    session.hardwareKeyboard = { true }
    session.currentResponder = { [weak window = rig.window] in window.flatMap(Self.keyHolder(in:)) }
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")
    SessionSearchHost.openGlobal(
      search: rig.search, store: rig.store, navigation: rig.navigation, keyboard: true, focus: .window,
      blocked: { false })
    rig.spin()
    rig.search.cancel(.sceneInactive)
    rig.spin()
    XCTAssertNil(Self.keyHolder(in: rig.window), "the search window gave the keys to nobody")

    try Self.askQuestion(rig)
    rig.spin()
    XCTAssertTrue(session.hasFocusableCard, "the question card stands")
    NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)
    rig.spin()
    Self.assertKeysOffTheScreen(rig, session, "with the card")
    for key in ["1", "\r"] {
      if let start = Self.keyHolder(in: rig.window), let target = InboxScreenTests.keyTarget(key, from: start),
        let action = target.command.action
      {
        target.responder.perform(action, with: target.command)
      }
    }
    rig.spin()
    XCTAssertEqual(answers.sent, [], "no answer went out under the drawer")
  }

  /// A digit and Return that reach the covered screen's card anyway (some future path hands the screen the keys) pick
  /// nothing and answer nothing while either drawer covers it; once the drawer closes, Return sends the option picked
  /// before it opened, without the one a digit tried to add under it.
  func testACardsKeysUnderADrawerAnswerNothing() throws {
    for drawer in Self.drawers {
      let answers = AnswerLog()
      let rig = try Rig(width: 669, height: 951, transport: answers.transport(Calls()))
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "running")
      session.hardwareKeyboard = { false }
      session.currentResponder = { [weak window = rig.window] in window.flatMap(Self.keyHolder(in:)) }
      try Self.askQuestion(rig)
      rig.spin()
      let keys = session.answerKeyCommands
      let one = try XCTUnwrap(keys.first { $0.input == "1" }, "\(drawer.name): the card's digit")
      let two = try XCTUnwrap(keys.first { $0.input == "2" }, "\(drawer.name): the card's digit")
      let enter = try XCTUnwrap(keys.first { $0.input == "\r" }, "\(drawer.name): the card's Return")
      session.perform(try XCTUnwrap(one.action), with: one)

      drawer.open(rig)
      rig.spin()
      XCTAssertTrue(drawer.isOpen(rig), "\(drawer.name): the drawer is open over the card")
      session.perform(try XCTUnwrap(two.action), with: two)
      session.perform(try XCTUnwrap(enter.action), with: enter)
      rig.spin()
      XCTAssertEqual(answers.sent, [], "\(drawer.name): nothing answered under the drawer")

      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(drawer.isOpen(rig), "\(drawer.name): Esc closes the drawer")
      session.perform(try XCTUnwrap(enter.action), with: enter)
      XCTAssertTrue(Self.until { !answers.sent.isEmpty }, "\(drawer.name): Return answers once the drawer is gone")
      XCTAssertEqual(answers.sent, [[["Unit"]]], "\(drawer.name): the option picked before the drawer, alone")
    }
  }

  /// Return that reaches the covered message field anyway sends nothing while either drawer covers the screen; once
  /// the drawer closes, the field has its caret back and Return sends the draft.
  func testReturnInTheCoveredMessageFieldSendsNothing() throws {
    for drawer in Self.drawers {
      let sends = Calls()
      let rig = try Rig(width: 669, height: 951, transport: Self.keysTransport(sends, Calls()))
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "waiting-input")
      session.hardwareKeyboard = { false }
      let field = session.composer.textView
      XCTAssertTrue(field.becomeFirstResponder(), "\(drawer.name): the caret in the message field")
      field.insertText("draft")
      let send = try XCTUnwrap(SessionSearchUIKitTests.keyTarget("\r", in: rig.window), "\(drawer.name): Return")
      XCTAssertTrue(send.responder === field, "\(drawer.name): Return is the field's")

      drawer.open(rig)
      rig.spin()
      XCTAssertTrue(drawer.isOpen(rig), "\(drawer.name): the drawer is open over the session")
      field.perform(try XCTUnwrap(send.command.action), with: send.command)
      rig.spin()
      XCTAssertEqual(sends.ids.withLock { $0 }, [], "\(drawer.name): nothing sent under the drawer")
      XCTAssertEqual(session.composer.text, "draft", "\(drawer.name): the draft stays")

      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(drawer.isOpen(rig), "\(drawer.name): Esc closes the drawer")
      XCTAssertTrue(field.isFirstResponder, "\(drawer.name): the field gets its caret back")
      SessionSearchUIKitTests.press("\r", in: rig.window)
      XCTAssertTrue(Self.until { sends.ids.withLock { $0 } == ["a"] }, "\(drawer.name): Return sends the draft")
    }
  }

  /// A queue take-back tapped before the right panel's drawer opened, through the list's drawer (Cmd+B, then Cmd+I)
  /// or alone, and answered under it: the taken text reaches the hidden field, but the field takes no keys from the
  /// drawer and Return sends nothing. The bug it catches: only the list's drawer held the field's focus, so under the
  /// panel's drawer the take-back put the caret into the hidden field and Return sent the taken text.
  func testAQueueTakeBackAnsweredUnderThePanelDrawerLeavesItTheKeys() throws {
    let list = Self.drawers[0], panel = Self.drawers[1]
    for opens in [[list, panel], [panel]] {
      let name = opens.map(\.name).joined(separator: ", then ")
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
      let rig = try Rig(width: 669, height: 951, transport: transport)
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "running")
      session.hardwareKeyboard = { false }
      rig.store.dispatch(.outboxEnqueued(entry))
      rig.store.dispatch(.outboxQueued(entry.id, at: Date()))
      session.composer.text = "draft"

      session.takeBackQueue(tapped: entry.id)
      for drawer in opens {
        drawer.open(rig)
        rig.spin()
        XCTAssertTrue(drawer.isOpen(rig), "\(name): the \(drawer.name)'s drawer opens")
      }
      XCTAssertFalse(list.isOpen(rig), "\(name): the list's drawer is closed")
      answer.release()
      XCTAssertTrue(Self.until { rig.store.state.outbox.isEmpty }, "\(name): the draft took the texts")
      rig.spin()

      XCTAssertEqual(session.composer.text, "queued\ndraft", "\(name): the taken text stands before the draft")
      Self.assertKeysOffTheScreen(rig, session, "\(name): after the take-back")
      let returnKey = SessionSearchUIKitTests.keyTarget("\r", in: rig.window)?.responder
      XCTAssertFalse(
        returnKey === session.composer.textView || returnKey === session,
        "\(name): Return reaches nothing of the covered session")
      SessionSearchUIKitTests.press("\r", in: rig.window)
      rig.spin()
      XCTAssertEqual(sends.ids.withLock { $0 }, [], "\(name): nothing sent")
    }
  }

  /// Esc that reaches the covered screen while a window stands over the drawer, which leaves Esc to that window: the
  /// message field's Esc and the screen's interrupt nothing. The bug it catches: with a window over it the drawer no
  /// longer took Esc for the screen, and the field's Esc went on to interrupt the turn under the drawer.
  func testEscUnderADrawerWithAWindowOverItInterruptsNothing() throws {
    for drawer in Self.drawers {
      let interrupts = Calls()
      let rig = try Rig(width: 669, height: 951, transport: Self.keysTransport(Calls(), interrupts))
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "running")
      session.hardwareKeyboard = { false }
      let field = session.composer.textView
      XCTAssertTrue(field.becomeFirstResponder(), "\(drawer.name): the caret in the message field")
      let fieldEscape = try XCTUnwrap(
        field.keyCommands?.first { $0.input == UIKeyCommand.inputEscape }?.action, "\(drawer.name): the field's Esc")
      let screenEscape = try XCTUnwrap(session.interruptKeyCommands.first?.action, "\(drawer.name): the screen's Esc")

      drawer.open(rig)
      rig.spin()
      XCTAssertTrue(drawer.isOpen(rig), "\(drawer.name): the drawer is open over the session")
      let window = UIViewController()
      rig.window.rootViewController?.present(window, animated: false)
      rig.spin()
      XCTAssertTrue(session.overlayPresented, "\(drawer.name): a window stands over the drawer")
      field.perform(fieldEscape)
      session.perform(screenEscape)
      rig.spin()
      XCTAssertEqual(interrupts.ids.withLock { $0 }, [], "\(drawer.name): the turn works on")
      XCTAssertTrue(drawer.isOpen(rig), "\(drawer.name): the drawer stays under the window")
      window.dismiss(animated: false)
      rig.spin()
      EscapeGrace.reset()
    }
  }

  /// A question card that comes while a drawer holds the keys: once the drawer closes, the screen takes the keys for
  /// its card, and a digit and Return answer it, whether the message field had the caret before the drawer (it hides
  /// for the card meanwhile) or nobody held the keys. The bug it catches: the screen's claim for the card was refused
  /// under the drawer and never made again, so the keys went back to the hidden field or to nobody and the card took
  /// no key.
  func testACardThatCameUnderADrawerTakesTheKeysWhenTheDrawerCloses() throws {
    for drawer in Self.drawers {
      for fieldBefore in [true, false] {
        let name = "\(drawer.name), \(fieldBefore ? "the field" : "nobody") before"
        let answers = AnswerLog()
        let rig = try Rig(width: 669, height: 951, transport: answers.transport(Calls()))
        defer { rig.close() }
        let session = try Self.openSession(rig, state: "running")
        session.hardwareKeyboard = { true }
        session.currentResponder = { [weak window = rig.window] in window.flatMap(Self.keyHolder(in:)) }
        let field = session.composer.textView
        if fieldBefore {
          XCTAssertTrue(field.becomeFirstResponder(), "\(name): the caret in the message field")
        } else {
          // The field's resignation hands the keys to the screen; the screen gives them up too.
          _ = field.resignFirstResponder()
          _ = session.resignFirstResponder()
          XCTAssertNil(Self.keyHolder(in: rig.window), "\(name): nobody holds the keys")
        }

        drawer.open(rig)
        rig.spin()
        XCTAssertTrue(drawer.isOpen(rig), "\(name): the drawer is open over the session")
        try Self.askQuestion(rig)
        rig.spin()
        XCTAssertTrue(session.hasFocusableCard, "\(name): the question card stands")
        Self.assertKeysOffTheScreen(rig, session, "\(name): with the card")

        SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
        rig.spin()
        EscapeGrace.reset()
        XCTAssertFalse(drawer.isOpen(rig), "\(name): Esc closes the drawer")
        XCTAssertTrue(Self.until { session.isFirstResponder }, "\(name): the screen takes the keys for its card")
        for key in ["1", "\r"] {
          guard let start = Self.keyHolder(in: rig.window), let target = InboxScreenTests.keyTarget(key, from: start),
            let action = target.command.action
          else {
            XCTFail("\(name): \(key) reaches no one")
            continue
          }
          target.responder.perform(action, with: target.command)
        }
        XCTAssertTrue(Self.until { !answers.sent.isEmpty }, "\(name): the card answers")
        XCTAssertEqual(answers.sent, [[["Unit"]]], "\(name): the option the digit picked")
      }
    }
  }

  /// A question card that comes under a drawer on its way open from a lift, the list's or the panel's, before its open
  /// state flips: the screen takes no keys for it then, and once the opening ends with the drawer closed (a tap beside
  /// it) the screen takes the keys for its card. The lift's mark is set on the navigation alone. The bug it catches:
  /// the drawer never opened, so no key responder left the window to hand the card the keys, and the screen looked
  /// again only for its result.
  func testACardThatCameUnderACancelledOpeningTakesTheKeys() throws {
    let openings: [(String, @MainActor (Rig) -> Void, @MainActor (Rig) -> Void)] = [
      ("list", { $0.navigation.noteListDrawerOpening() }, { $0.navigation.closeDrawerFromOutside() }),
      ("panel", { $0.navigation.noteInspectorDrawerOpening() }, { $0.navigation.closeInspectorSheet() }),
    ]
    for (name, open, close) in openings {
      let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: AnswerLog().transport(Calls()))
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "running")
      session.hardwareKeyboard = { true }
      session.currentResponder = { [weak window = rig.window] in window.flatMap(Self.keyHolder(in:)) }
      // The field's resignation hands the keys to the screen; the screen gives them up too.
      _ = session.composer.textView.resignFirstResponder()
      _ = session.resignFirstResponder()
      XCTAssertNil(Self.keyHolder(in: rig.window), "\(name): nobody holds the keys")

      open(rig)
      XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "\(name): the opening covers the screen")
      try Self.askQuestion(rig)
      rig.spin()
      XCTAssertTrue(session.hasFocusableCard, "\(name): the question card stands")
      XCTAssertFalse(session.isFirstResponder, "\(name): the covered screen takes no keys for its card")

      close(rig)
      rig.spin()
      XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "\(name): the opening ended, drawer closed")
      XCTAssertTrue(Self.until { session.isFirstResponder }, "\(name): the screen takes the keys for its card")
    }
  }

  /// The list's drawer opens over a terminal that holds the keys. The drawer takes them only after the render, so the
  /// surface still holds them at that moment, and it already reads the cover: what the user types meanwhile stays on
  /// it. The bug it catches: the letters, arrows and Home/End the surface encodes itself reached the program until the
  /// drawer took the keys.
  func testTheTerminalUnderTheOpeningListDrawerHoldsItsKeysAtOnce() throws {
    let surface = FakeSurface()
    surface.takesKeys = true
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, terminalSurfaces: TerminalSurfaceFactory { _ in surface })
    defer { rig.close() }
    _ = try Self.openTerminal(rig, surface)
    XCTAssertTrue(surface.becomeFirstResponder(), "the terminal holds the keys")
    XCTAssertEqual(surface.keysHeld?(), false, "nothing covers the terminal yet")

    rig.navigation.toggleList()
    XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "the drawer covers the terminal at once")
    XCTAssertTrue(surface.isFirstResponder, "the surface holds the keys until the drawer takes them")
    XCTAssertEqual(surface.keysHeld?(), true, "the surface holds back what the user types")
  }

  /// From a swipe's lift that sends the list's drawer open, before its open state flips two frames later, the screen
  /// under it is covered: Return in the message field sends nothing and Esc closes the drawer without interrupting the
  /// turn. The bug it catches: the cover counted only from the flip, so Return in those frames sent the draft and Esc
  /// interrupted the turn under the drawer.
  func testTheMessageFieldsKeysActOnNothingFromTheLiftThatOpensTheDrawer() throws {
    let sends = Calls(), interrupts = Calls()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: Self.keysTransport(sends, interrupts))
    defer { rig.close() }
    let session = try Self.openSession(rig, state: "running")
    session.hardwareKeyboard = { false }
    let field = session.composer.textView
    XCTAssertTrue(field.becomeFirstResponder(), "the caret in the message field")
    field.insertText("draft")
    let send = try XCTUnwrap(SessionSearchUIKitTests.keyTarget("\r", in: rig.window), "Return")
    XCTAssertTrue(send.responder === field, "Return is the field's")

    try liftSwipeOpen(rig)
    XCTAssertFalse(rig.navigation.drawerOpen, "the open state still waits for its frames")
    field.perform(try XCTUnwrap(send.command.action), with: send.command)
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer opens")
    XCTAssertEqual(sends.ids.withLock { $0 }, [], "nothing sent")
    XCTAssertEqual(session.composer.text, "draft", "the draft stays")
    rig.navigation.toggleList()
    rig.spin()

    XCTAssertTrue(field.isFirstResponder, "the field has its caret back")
    try liftSwipeOpen(rig)
    XCTAssertFalse(rig.navigation.drawerOpen, "the open state still waits for its frames")
    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    EscapeGrace.reset()
    XCTAssertEqual(interrupts.ids.withLock { $0 }, [], "the turn works on")
    XCTAssertFalse(rig.navigation.drawerOpen, "Esc closes the drawer")
    XCTAssertEqual(sends.ids.withLock { $0 }, [], "nothing sent")
  }

  /// A swipe's lift sends the list's drawer open over a terminal that holds the keys: from the lift on, before the
  /// open state flips, the surface reads the cover and holds back what the user types. The bug it catches: the cover
  /// counted only from the flip, so letters typed in those frames reached the program.
  func testTheTerminalHoldsItsKeysFromTheLiftThatOpensTheDrawer() throws {
    let surface = FakeSurface()
    surface.takesKeys = true
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, terminalSurfaces: TerminalSurfaceFactory { _ in surface })
    defer { rig.close() }
    _ = try Self.openTerminal(rig, surface)
    XCTAssertTrue(surface.becomeFirstResponder(), "the terminal holds the keys")
    XCTAssertEqual(surface.keysHeld?(), false, "nothing covers the terminal yet")

    try liftSwipeOpen(rig)
    XCTAssertFalse(rig.navigation.drawerOpen, "the open state still waits for its frames")
    XCTAssertEqual(surface.keysHeld?(), true, "the surface holds back what the user types")
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer opens")
  }

  /// Cmd+X that reaches the covered screen arms no close of its tab while either drawer covers it: two presses would
  /// close the session the user cannot see. Once the drawer closes, Cmd+X is the screen's close again.
  func testCmdXUnderADrawerClosesNoTab() throws {
    for drawer in Self.drawers {
      let rig = try Rig(width: 669, height: 951, transport: Self.keysTransport(Calls(), Calls()))
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "waiting-input")
      let closes = Calls()
      let observer = NotificationCenter.default.addObserver(
        forName: .rarogCloseTabShortcut, object: nil, queue: nil
      ) { note in
        let id = note.object as? String ?? "?"
        closes.ids.withLock { $0.append(id) }
      }
      defer { NotificationCenter.default.removeObserver(observer) }
      let command = try XCTUnwrap(session.tabKeyCommands.first, "\(drawer.name): Cmd+X")
      let action = try XCTUnwrap(command.action)

      drawer.open(rig)
      rig.spin()
      XCTAssertTrue(drawer.isOpen(rig), "\(drawer.name): the drawer is open over the session")
      XCTAssertFalse(session.canPerformAction(action, withSender: command), "\(drawer.name): Cmd+X is not the screen's")
      session.perform(action, with: command)
      session.perform(action, with: command)
      XCTAssertEqual(closes.ids.withLock { $0 }, [], "\(drawer.name): no close under the drawer")

      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(drawer.isOpen(rig), "\(drawer.name): Esc closes the drawer")
      XCTAssertTrue(session.canPerformAction(action, withSender: command), "\(drawer.name): Cmd+X is the screen's again")
      session.perform(action, with: command)
      XCTAssertEqual(closes.ids.withLock { $0 }, ["a"], "\(drawer.name): Cmd+X asks to close the tab uncovered")
    }
  }

  /// The dictation shortcut that reaches the covered screen starts nothing while either drawer covers it (with no
  /// dictation choice yet it would open the Dictation sheet over the drawer); once the drawer closes, it does.
  func testTheDictationShortcutUnderADrawerStartsNothing() throws {
    for drawer in Self.drawers {
      let rig = try Rig(width: 669, height: 951, transport: Self.keysTransport(Calls(), Calls()))
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "waiting-input")
      XCTAssertEqual(rig.store.dictationRoute, .ask(.noChoice), "\(drawer.name): the first press asks")
      let command = try XCTUnwrap(session.voiceKeyCommands.first, "\(drawer.name): the dictation shortcut")
      let action = try XCTUnwrap(command.action)

      drawer.open(rig)
      rig.spin()
      XCTAssertTrue(drawer.isOpen(rig), "\(drawer.name): the drawer is open over the session")
      XCTAssertFalse(
        session.canPerformAction(action, withSender: command), "\(drawer.name): the shortcut is not the screen's")
      session.perform(action, with: command)
      rig.spin()
      XCTAssertNil(rig.navigation.dictationSheet, "\(drawer.name): no Dictation sheet under the drawer")
      XCTAssertFalse(session.dictation.isActive, "\(drawer.name): nothing records")

      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(drawer.isOpen(rig), "\(drawer.name): Esc closes the drawer")
      XCTAssertTrue(session.canPerformAction(action, withSender: command), "\(drawer.name): the shortcut is back")
      session.perform(action, with: command)
      XCTAssertNotNil(rig.navigation.dictationSheet, "\(drawer.name): the shortcut opens the Dictation sheet uncovered")
    }
  }

  /// A drawer the tests open from the keyboard's paths: the list's (Cmd+B) and the right panel's (Cmd+I).
  struct Drawer {
    let name: String
    let open: @MainActor (Rig) -> Void
    let isOpen: @MainActor (Rig) -> Bool
  }

  /// The list's drawer and the right panel's drawer, both drawers at an unfolded phone's width.
  static let drawers = [
    Drawer(name: "list", open: { $0.navigation.toggleList() }, isOpen: { $0.navigation.drawerOpen }),
    Drawer(
      name: "panel", open: { $0.navigation.pressInspectorButton($0.store.state, phone: true) },
      isOpen: { $0.navigation.inspectorSheetSession($0.store.state) != nil }),
  ]

  /// The answers of question cards the transport received, in order.
  final class AnswerLog: Sendable {
    private let answers = Mutex<[[[String]]]>([])
    var sent: [[[String]]] { answers.withLock { $0 } }

    /// The keys' transport (`keysTransport`) that also records the answers.
    @MainActor func transport(_ sends: Calls) -> UIKitTransport {
      var transport = MainSplitViewTests.keysTransport(sends, Calls())
      transport.onAnswerQuestion = { [self] _, _, body throws(TransportError) in
        self.answers.withLock { $0.append(body.answers) }
      }
      return transport
    }
  }

  /// Session `a` waits on a question card with one question of two options, more than one of which may be picked: a
  /// digit picks an option and Return sends the picked ones.
  static func askQuestion(_ rig: Rig) throws {
    try Rig.frame(rig.store, #"""
      {"type":"sessions-snapshot","sessions":[{"id":"a","cwd":"/Users/demo/atlas","title":"atlas",
       "label":"session a","state":"waiting-question","seen":true,"stateSince":"2026-10-06T10:00:00.000Z",
       "createdAt":"2026-10-06T09:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
      """#)
    let event = try EventDecoder.decode(Data(#"""
      {"type":"question-pending","request":{"qId":"q1","sessionId":"a","createdAt":"2026-10-06T10:00:00.000Z",
       "questions":[{"question":"Which tests run?","header":"Tests","multiSelect":true,"options":[
        {"label":"Unit"},{"label":"UI"}]}]}}
      """#.utf8)).get().event
    rig.store.dispatch(.frame(event, source: .session("a"), cursor: nil))
  }
}
