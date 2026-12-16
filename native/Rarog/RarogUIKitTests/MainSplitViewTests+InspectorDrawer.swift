import RarogContract
import RarogTransport
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The real split view on a phone, unfolded in landscape (the list a column) and in portrait (the list a drawer), and an
/// ordinary phone at a compact width or height: the right panel opens as a drawer over the session, which keeps its
/// width, no popover stands, and the list stays as it was. The window's leftward swipe opens it only while it is
/// closed. Owner: panel.
extension MainSplitViewTests {
  func testPanelOpensAsDrawerOverTheSessionInBothOrientations() throws {
    for (width, height) in [(951.0, 669.0), (669.0, 951.0)] {
      let rig = try Rig(width: width, height: height)
      defer { rig.close() }
      rig.navigation.selectSession("a")
      rig.spin()
      let list = rig.layout?.list, bar = rig.layout?.bar
      XCTAssertNotNil(bar, "\(width) pt: the session column stands")
      let swipe = try XCTUnwrap(panelSwipe(rig), "\(width) pt: the window's swipe")
      let middle = CGPoint(x: width / 2, y: height / 2)
      XCTAssertTrue(swipe.begin(at: middle, step: .left), "\(width) pt: a leftward swipe opens the drawer")
      swipe.handle(.cancelled, travel: 0)

      rig.navigation.pressInspectorButton(rig.store.state, phone: true)
      rig.spin()

      XCTAssertEqual(rig.navigation.inspectorPresentation(phone: true), .drawer, "\(width) pt")
      XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "\(width) pt: the drawer is open")
      XCTAssertFalse(rig.navigation.inspectorVisible(rig.store.state), "\(width) pt: no column")
      XCTAssertNil(rig.window.rootViewController?.presentedViewController, "\(width) pt: no popover or sheet")
      XCTAssertEqual(rig.layout?.list, list, "\(width) pt: the list stays as it was")
      XCTAssertEqual(rig.layout?.bar, bar, "\(width) pt: the session keeps its width under the drawer")
      XCTAssertFalse(swipe.begin(at: middle, step: .left), "\(width) pt: no swipe opens it while it is open")

      rig.navigation.toggleInspector(rig.store.state)
      rig.spin()
      XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(width) pt: Cmd+I closes it")
      XCTAssertEqual(rig.layout?.list, list)
    }
  }

  /// The dim takes a tap anywhere beside the drawer, also in the window's safe-area insets (a phone in landscape has
  /// them at both sides): with its content shape taken before it extended into the insets, a tap there went to the
  /// session under the dim and the drawer stayed open.
  func testDimTakesTapsInTheSafeAreaInsets() throws {
    let rig = try Rig(width: 956, height: 440)
    defer { rig.close() }
    rig.window.rootViewController?.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
    rig.navigation.selectSession("a")
    rig.spin()
    let middle = CGPoint(x: 300, y: 220)
    let session = try XCTUnwrap(rig.window.hitTest(middle, with: nil), "the session under the closed drawer")
    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "the drawer is open")
    let dim = try XCTUnwrap(rig.window.hitTest(middle, with: nil), "the dim beside the drawer")
    XCTAssertFalse(dim === session || dim.isDescendant(of: session), "the dim stands over the session")

    for point in [CGPoint(x: 5, y: 220), CGPoint(x: 40, y: 220), CGPoint(x: 300, y: 5), CGPoint(x: 300, y: 435)] {
      XCTAssertTrue(rig.window.hitTest(point, with: nil) === dim, "\(point): the dim takes the tap")
    }
  }

  /// Every phone opens the panel as the drawer, also at a compact width or height (an iPhone in portrait and in
  /// landscape, a 375 pt phone, a large phone in landscape): no popover or sheet stands, and a strip of the session
  /// stays beside the drawer. The dim over that strip takes a tap where the session's foot (the message field and the
  /// cards) and its header stand under it, so the tap closes the drawer and reaches nothing of the covered screen.
  func testEveryPhoneOpensTheDrawerWithADimThatTakesTapsBesideIt() throws {
    let windows: [(CGFloat, CGFloat, UIUserInterfaceSizeClass, UIUserInterfaceSizeClass)] = [
      (402, 874, .compact, .regular), (874, 402, .compact, .compact), (375, 667, .compact, .regular),
      (956, 440, .regular, .compact)]
    for (width, height, horizontal, vertical) in windows {
      let rig = try Rig(width: width, height: height, horizontal: horizontal, vertical: vertical)
      defer { rig.close() }
      rig.navigation.selectSession("a")
      rig.spin()
      let session = try XCTUnwrap(rig.session?.view, "\(width) pt: the session screen")
      // A large phone in landscape shows the list column at the leading side, so the points stand in the session.
      let frame = session.convert(session.bounds, to: rig.window)
      let foot = CGPoint(x: frame.minX + 12, y: frame.maxY - 60), header = CGPoint(x: frame.minX + 30, y: 30)
      let under = try XCTUnwrap(rig.window.hitTest(foot, with: nil), "\(width) pt: the foot under the closed drawer")
      XCTAssertTrue(under.isDescendant(of: session), "\(width) pt: the session's foot takes the tap: \(under)")

      rig.navigation.pressInspectorButton(rig.store.state, phone: true)
      rig.spin()
      XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "\(width) pt: the drawer is open")
      XCTAssertNil(rig.window.rootViewController?.presentedViewController, "\(width) pt: no popover or sheet")
      XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "\(width) pt: the drawer covers the screen")
      let dim = try XCTUnwrap(rig.window.hitTest(CGPoint(x: 5, y: height / 2), with: nil), "\(width) pt: the dim")
      XCTAssertFalse(dim === session || dim.isDescendant(of: session), "\(width) pt: the dim stands over the session")
      for point in [foot, header] {
        XCTAssertTrue(rig.window.hitTest(point, with: nil) === dim, "\(width) pt, \(point): the dim takes the tap")
      }
    }
  }

  /// A tap on the session beside the panel right after the drawer closes reaches the session. The bug it catches: the
  /// dim beside the drawer left with an opacity transition and kept taking touches until the transition ended, about
  /// 0.45 s after the close, so a tap there went to the dim's own tap, which closes a drawer already closed.
  func testATapRightAfterThePanelDrawerClosesReachesTheSession() throws {
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let session = try XCTUnwrap(rig.session?.view, "the session screen")
    let frame = session.convert(session.bounds, to: rig.window)
    let beside = CGPoint(x: frame.minX + 12, y: frame.midY)
    let before = try XCTUnwrap(rig.window.hitTest(beside, with: nil), "the session under the closed drawer")
    XCTAssertTrue(before.isDescendant(of: session), "the session takes the tap: \(before)")

    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "the drawer is open")
    let dim = rig.window.hitTest(beside, with: nil)
    XCTAssertFalse(dim.map { $0.isDescendant(of: session) } ?? true, "the dim stands over the session")

    rig.navigation.closeInspectorSheet()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    let hit = rig.window.hitTest(beside, with: nil)
    // The root's hosting view, when a SwiftUI view over the split view takes the touch; its full name runs long.
    let taker = hit.map { String(String(describing: type(of: $0)).prefix(40)) } ?? "nothing"
    XCTAssertTrue(
      hit.map { $0.isDescendant(of: session) } ?? false,
      "a tap 0.1 s after the close reaches the session, not \(taker)")
  }

  /// Under Reduce Motion no drawer follows the window's swipe, rightward the list's and leftward the panel's, and
  /// nothing opens while the finger is down: the lift at least 40 pt in opens the drawer, also after a last step short
  /// of it; a swipe cancelled after passing 40 pt (a window coming on top) and a finger brought back short of it
  /// before the lift leave it closed. The bug it catches: the drawer opened at the step that passed 40 pt, so the
  /// cancel and the finger brought back left it open.
  func testUnderReduceMotionOnlyTheLiftOpensADrawer() throws {
    let opens = ListDrawerPull.opens
    // The steps while the finger is down, then the lift's travel (`nil` = the swipe is cancelled).
    let cases: [([CGFloat], CGFloat?, Bool)] = [
      ([2, opens + 10], opens + 20, true), ([2, opens - 10], opens + 10, true), ([2, opens + 10], nil, false),
      ([2, opens + 10], opens - 10, false), ([2, opens - 20], opens - 10, false)]
    for step in [PanelSwipe.Step.right, .left] {
      for (steps, lift, open) in cases {
        let name = "\(step), steps \(steps), lift \(lift.map { "at \($0)" } ?? "cancelled")"
        let rig = try Rig(width: 669, height: 951, reduceMotion: true)
        defer { rig.close() }
        rig.navigation.selectSession("a")
        rig.spin()
        let view = try XCTUnwrap(panelSwipe(rig), "the window's swipe")
        XCTAssertTrue(view.begin(at: CGPoint(x: 330, y: 475), step: step), "\(name): the swipe begins")
        view.handle(.began, travel: steps[0])
        for travel in steps.dropFirst() { view.handle(.changed, travel: travel) }
        rig.spin()
        XCTAssertFalse(drawerOpen(rig, step), "\(name): nothing opens while the finger is down")
        if let lift { view.handle(.ended, travel: lift) } else { view.handle(.cancelled, travel: 0) }
        rig.spin()
        XCTAssertEqual(drawerOpen(rig, step), open, name)
      }
    }
  }

  /// The drawer a swipe in `step`'s direction opens: rightward the list's, leftward the panel's.
  private func drawerOpen(_ rig: Rig, _ step: PanelSwipe.Step) -> Bool {
    step == .right ? rig.navigation.drawerOpen : rig.navigation.inspectorSheetSession(rig.store.state) != nil
  }

  /// The open drawer takes the keyboard from the covered session's message field: Esc closes the drawer and does not
  /// interrupt the working turn, and Return and typing go nowhere near the field. Before, the field stayed the first
  /// responder under the drawer, so its own Esc interrupted the turn and Return sent the hidden draft.
  func testDrawerTakesTheKeysFromTheMessageField() throws {
    let calls = DrawerCalls()
    let (rig, session) = try workingSession(calls)
    defer { rig.close() }
    let field = session.composer.textView
    XCTAssertTrue(field.becomeFirstResponder(), "the caret in the message field")
    field.insertText("draft")

    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "the drawer is open")
    XCTAssertFalse(field.isFirstResponder, "the field gives up the keyboard to the drawer")
    let holder = try XCTUnwrap(SessionSearchUIKitTests.firstResponder(in: rig.window), "someone holds the keys")
    XCTAssertFalse(
      (holder as? UIView)?.isDescendant(of: session.view) ?? false, "the keys are not the covered session's: \(holder)")

    let returnKey = SessionSearchUIKitTests.keyTarget("\r", in: rig.window)?.responder
    XCTAssertFalse(returnKey === field || returnKey === session, "Return reaches nothing of the covered session")
    let escape = try XCTUnwrap(SessionSearchUIKitTests.keyTarget(UIKeyCommand.inputEscape, in: rig.window))
    XCTAssertFalse(
      escape.responder === field || escape.responder === session, "Esc is the drawer's: \(escape.responder)")
    SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
    rig.spin()
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "Esc closes the drawer")
    XCTAssertEqual(calls.interrupts, [], "the turn works on")
    XCTAssertEqual(calls.sends, 0, "nothing sent")
    XCTAssertEqual(session.composer.text, "draft", "the draft stays")
  }

  /// An ordinary iPhone in portrait and in landscape: the open drawer takes the keys from the message field the same
  /// way, so Esc closes the drawer without interrupting the turn and the draft stays.
  func testDrawerTakesTheKeysOnACompactPhone() throws {
    for (width, height, vertical) in [(CGFloat(402), CGFloat(874), UIUserInterfaceSizeClass.regular),
                                      (874, 402, .compact)] {
      let calls = DrawerCalls()
      let (rig, session) = try workingSession(
        calls, width: width, height: height, horizontal: .compact, vertical: vertical)
      defer { rig.close() }
      let field = session.composer.textView
      XCTAssertTrue(field.becomeFirstResponder(), "\(width) pt: the caret in the message field")
      field.insertText("draft")

      rig.navigation.pressInspectorButton(rig.store.state, phone: true)
      rig.spin()
      XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(width) pt: the drawer is open")
      XCTAssertFalse(field.isFirstResponder, "\(width) pt: the field gives up the keyboard to the drawer")
      let escape = try XCTUnwrap(SessionSearchUIKitTests.keyTarget(UIKeyCommand.inputEscape, in: rig.window))
      XCTAssertFalse(escape.responder === field || escape.responder === session,
                     "\(width) pt: Esc is the drawer's: \(escape.responder)")
      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(width) pt: Esc closes the drawer")
      XCTAssertEqual(calls.interrupts, [], "\(width) pt: the turn works on")
      XCTAssertEqual(calls.sends, 0, "\(width) pt: nothing sent")
      XCTAssertEqual(session.composer.text, "draft", "\(width) pt: the draft stays")
    }
  }

  /// Esc on the session screen's own key commands (a decision card's focus, the screen holding the keys) while the
  /// drawer covers the screen closes the drawer and neither dismisses a card nor interrupts the turn: the safety net
  /// behind the drawer's responder, as the session search has.
  func testEscapeOnTheCoveredScreenClosesTheDrawer() throws {
    let calls = DrawerCalls()
    let (rig, session) = try workingSession(calls)
    defer { rig.close() }
    let isEscape: (UIKeyCommand) -> Bool = { $0.input == UIKeyCommand.inputEscape && $0.modifierFlags.isEmpty }
    let cardEscape = try XCTUnwrap(session.cardKeyCommands.first(where: isEscape)?.action)
    let turnEscape = try XCTUnwrap(session.interruptKeyCommands.first(where: isEscape)?.action)
    XCTAssertFalse(session.canPerformAction(cardEscape, withSender: nil), "no drawer and no card: not the card's Esc")

    for (name, action) in [("card", cardEscape), ("turn", turnEscape)] {
      EscapeGrace.reset()
      rig.navigation.pressInspectorButton(rig.store.state, phone: true)
      rig.spin()
      XCTAssertNotNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name): the drawer is open")
      XCTAssertTrue(session.canPerformAction(action, withSender: nil), "\(name): the screen takes Esc for the drawer")
      session.perform(action)
      rig.spin()
      XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "\(name): Esc closes the drawer")
    }
    EscapeGrace.reset()
    XCTAssertEqual(calls.interrupts, [], "the turn works on")
  }

  /// The window's swipe does not begin while a controller the navigation does not know is presented in the window (the
  /// model pill's popover is presented by the session screen, a child of the root) or while the session search window
  /// stands: it would open the drawer under the popover.
  func testSwipeRestsUnderPresentations() throws {
    let calls = DrawerCalls()
    let (rig, session) = try workingSession(calls)
    defer { rig.close() }
    let swipe = try XCTUnwrap(panelSwipe(rig), "the window's swipe")
    let middle = CGPoint(x: 600, y: 330)
    XCTAssertTrue(swipe.begin(at: middle, step: .left), "nothing in front")
    swipe.handle(.cancelled, travel: 0)

    let search = SessionSearch()
    XCTAssertFalse(InspectorDrawer.edgeBlocked(window: rig.window, search: search))
    search.openScoped(keyboard: false, entries: SessionSearchUIKitTests.entries("a"), current: .session("a"))
    XCTAssertTrue(InspectorDrawer.edgeBlocked(window: rig.window, search: search), "the search window stops it")

    session.present(UIViewController(), animated: false)
    rig.spin()
    XCTAssertNotNil(session.presentedViewController, "a popover over the session")
    XCTAssertNil(rig.navigation.popup, "the navigation does not know the popover")
    XCTAssertFalse(swipe.begin(at: middle, step: .left), "the popover stops the swipe")
    session.dismiss(animated: false)
  }

  /// The drawer's key responder, with the current first responder given by the test: it takes the keyboard on entering
  /// a window and gives it back to the responder from before when it leaves, unless somebody else took it meanwhile;
  /// it never gives the field a focus the field did not have.
  func testDrawerKeyResponderGivesTheKeyboardBack() async throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    let root = UIViewController()
    window.rootViewController = root
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let field = UITextField(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
    let other = UITextField(frame: CGRect(x: 0, y: 60, width: 200, height: 40))
    root.view.addSubview(field)
    root.view.addSubview(other)
    let current: @MainActor () -> UIResponder? = { [weak window] in
      window.flatMap(SessionSearchUIKitTests.firstResponder(in:))
    }
    func drawer() -> InspectorDrawerKeyResponder {
      let view = InspectorDrawerKeyResponder()
      view.currentResponder = current
      return view
    }

    XCTAssertTrue(field.becomeFirstResponder())
    var keys = drawer()
    root.view.addSubview(keys)
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertTrue(keys.isFirstResponder, "the drawer takes the keyboard")
    keys.removeFromSuperview()
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertTrue(field.isFirstResponder, "the field gets its focus back")

    keys = drawer()
    root.view.addSubview(keys)
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertTrue(other.becomeFirstResponder(), "somebody else takes the keyboard")
    keys.removeFromSuperview()
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertTrue(other.isFirstResponder, "the drawer does not take it from them")

    XCTAssertTrue(other.resignFirstResponder())
    keys = drawer()
    root.view.addSubview(keys)
    try await Task.sleep(for: .milliseconds(80))
    keys.removeFromSuperview()
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertNil(current(), "no focus before the drawer: none after it")
  }

  /// The drawer's key responder lets the keyboard focus keys go on up the chain, where the focus system moves over the
  /// drawer's rows (Tab, Shift+Tab, the arrows) and activates the focused one (Space), together with Esc and the keys
  /// with Cmd; Return, keypad Enter, letters and digits stop at it, so no blind Return reaches the session under the
  /// drawer. The bug it catches: the responder kept Tab, the arrows and Space too, so the open list drawer could not be
  /// walked with the keyboard.
  func testDrawerKeyResponderPassesTheFocusKeysAndKeepsReturn() {
    let parent = PressRecorder(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    let keys = InspectorDrawerKeyResponder()
    parent.addSubview(keys)
    let passed: [(String, UIKeyboardHIDUsage, UIKeyModifierFlags, String)] = [
      ("Tab", .keyboardTab, [], "\t"), ("Shift+Tab", .keyboardTab, .shift, "\t"),
      ("up", .keyboardUpArrow, [], UIKeyCommand.inputUpArrow),
      ("down", .keyboardDownArrow, [], UIKeyCommand.inputDownArrow),
      ("left", .keyboardLeftArrow, [], UIKeyCommand.inputLeftArrow),
      ("right", .keyboardRightArrow, [], UIKeyCommand.inputRightArrow), ("Space", .keyboardSpacebar, [], " "),
      ("Esc", .keyboardEscape, [], UIKeyCommand.inputEscape), ("Cmd+K", .keyboardK, .command, "k"),
    ]
    let kept: [(String, UIKeyboardHIDUsage, UIKeyModifierFlags, String)] = [
      ("Return", .keyboardReturnOrEnter, [], "\r"), ("Shift+Return", .keyboardReturnOrEnter, .shift, "\r"),
      ("keypad Enter", .keypadEnter, [], "\r"), ("a", .keyboardA, [], "a"), ("1", .keyboard1, [], "1"),
    ]
    for (name, code, modifiers, characters) in passed + kept {
      parent.began = 0
      parent.ended = 0
      let press = KeyPress(code, modifiers, characters)
      keys.pressesBegan([press], with: nil)
      keys.pressesEnded([press], with: nil)
      let goesOn = passed.contains { $0.0 == name }
      XCTAssertEqual(parent.began, goesOn ? 1 : 0, "\(name): the press \(goesOn ? "goes on" : "stops at the drawer")")
      XCTAssertEqual(parent.ended, goesOn ? 1 : 0, "\(name): its end follows the press")
    }
  }

  /// A working session `a` with a loaded transcript, by default open on an unfolded phone in landscape (the list a
  /// column).
  private func workingSession(
    _ calls: DrawerCalls, width: CGFloat = 951, height: CGFloat = 669,
    horizontal: UIUserInterfaceSizeClass = .regular, vertical: UIUserInterfaceSizeClass = .regular
  ) throws -> (Rig, SessionViewController) {
    let transport = UIKitTransport(
      onSend: { _, _ throws(TransportError) in
        calls.record { $0.sends += 1 }
        return nil
      },
      onInterrupt: { sessionId throws(TransportError) in
        calls.record { $0.interrupts.append(sessionId) }
        throw .http(APIFailure(status: 409, code: "conflict", message: "Test: no interrupt."))
      })
    let rig = try Rig(width: width, height: height, horizontal: horizontal, vertical: vertical, transport: transport)
    try Rig.frame(rig.store, #"""
      {"type":"sessions-snapshot","sessions":[{"id":"a","cwd":"/Users/demo/atlas","title":"atlas",
       "label":"session a","state":"running","seen":true,"stateSince":"2026-10-06T10:00:00.000Z",
       "createdAt":"2026-10-06T09:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
      """#)
    rig.navigation.selectSession("a")
    rig.store.dispatch(.streamOpened(.session(id: "a"), resumedWithCursor: false))
    let event = try EventDecoder.decode(Data(#"""
      {"type":"transcript-snapshot","sessionId":"a","messages":[
       {"seq":1,"role":"assistant","at":"2026-10-06T10:00:00.000Z","blocks":[{"type":"text","text":"Working."}]}],
       "pendingPermissions":[],"pendingQuestions":[]}
      """#.utf8)).get().event
    rig.store.dispatch(.frame(event, source: .session("a"), cursor: nil))
    rig.spin()
    let session = try XCTUnwrap(Self.sessionController(rig.window.rootViewController), "the session screen")
    return (rig, session)
  }

  private static func sessionController(_ controller: UIViewController?) -> SessionViewController? {
    guard let controller else { return nil }
    if let session = controller as? SessionViewController { return session }
    return controller.children.lazy.compactMap { sessionController($0) }.first
  }
}

/// What the drawer tests saw of the transport: interrupts by session and sends.
private final class DrawerCalls: @unchecked Sendable {
  struct Calls {
    var interrupts: [String] = []
    var sends = 0
  }

  private let lock = NSLock()
  private var calls = Calls()

  func record(_ change: (inout Calls) -> Void) { lock.withLock { change(&calls) } }
  var interrupts: [String] { lock.withLock { calls.interrupts } }
  var sends: Int { lock.withLock { calls.sends } }
}

/// Counts the presses that come up the responder chain to it.
private final class PressRecorder: UIView {
  var began = 0
  var ended = 0

  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) { began += presses.count }
  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { ended += presses.count }
}

/// A hardware key press. `UIPress` and `UIKey` have no initializer for a given key, so the test subclasses both.
private final class KeyPress: UIPress {
  private let pressed: UIKey

  init(_ code: UIKeyboardHIDUsage, _ modifiers: UIKeyModifierFlags, _ characters: String) {
    pressed = PressedKey(code, modifiers, characters)
    super.init()
  }

  override var key: UIKey? { pressed }
}

private final class PressedKey: UIKey {
  private let code: UIKeyboardHIDUsage
  private let modifiers: UIKeyModifierFlags
  private let text: String

  init(_ code: UIKeyboardHIDUsage, _ modifiers: UIKeyModifierFlags, _ characters: String) {
    self.code = code
    self.modifiers = modifiers
    text = characters
    super.init()
  }

  required init?(coder: NSCoder) { nil }

  override var keyCode: UIKeyboardHIDUsage { code }
  override var modifierFlags: UIKeyModifierFlags { modifiers }
  override var characters: String { text }
  override var charactersIgnoringModifiers: String { text }
}
