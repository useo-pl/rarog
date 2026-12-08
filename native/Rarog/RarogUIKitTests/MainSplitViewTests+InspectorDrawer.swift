import RarogContract
import RarogTransport
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The real split view on an unfolded phone, in landscape (the list a column) and in portrait (the list a drawer): the
/// right panel opens as a drawer over the session, which keeps its width, no popover stands, and the list stays as it
/// was. The swipe from the right edge is a recognizer on the window, on only while the drawer can open. Owner: panel.
extension MainSplitViewTests {
  func testPanelOpensAsDrawerOverTheSessionInBothOrientations() throws {
    for (width, height) in [(951.0, 669.0), (669.0, 951.0)] {
      let rig = try Rig(width: width, height: height)
      defer { rig.close() }
      rig.navigation.selectSession("a")
      rig.spin()
      let list = rig.layout?.list, bar = rig.layout?.bar
      XCTAssertNotNil(bar, "\(width) pt: the session column stands")
      XCTAssertEqual(edgeSwipe(rig)?.isEnabled, true, "\(width) pt: the right edge opens the drawer")

      rig.navigation.pressInspectorButton(rig.store.state, phone: true)
      rig.spin()

      XCTAssertEqual(rig.navigation.inspectorPresentation(phone: true), .drawer, "\(width) pt")
      XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "\(width) pt: the drawer is open")
      XCTAssertFalse(rig.navigation.inspectorVisible(rig.store.state), "\(width) pt: no column")
      XCTAssertNil(rig.window.rootViewController?.presentedViewController, "\(width) pt: no popover or sheet")
      XCTAssertEqual(rig.layout?.list, list, "\(width) pt: the list stays as it was")
      XCTAssertEqual(rig.layout?.bar, bar, "\(width) pt: the session keeps its width under the drawer")
      XCTAssertEqual(edgeSwipe(rig)?.isEnabled, false, "\(width) pt: the edge rests while the drawer is open")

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

  /// Under Reduce Motion no box follows the swipe from the right edge: the drawer opens at the step that reaches 40 pt,
  /// or at the lift when the last step fell short of it (before, such a lift opened nothing), and a lift after an
  /// opening step does not close it again; a lift short of 40 pt opens nothing.
  func testEdgeSwipeOpensUnderReduceMotion() throws {
    let opens = ListDrawerPull.opens
    for (steps, lift, open) in [([2, opens - 10], opens + 10, true), ([2, opens + 10], opens + 20, true),
                                ([2, opens - 20], opens - 10, false)] {
      let rig = try Rig(width: 669, height: 951, reduceMotion: true)
      defer { rig.close() }
      rig.navigation.selectSession("a")
      rig.spin()
      let view = try XCTUnwrap(edgeSwipe(rig)?.delegate as? DrawerEdgeSwipeView)
      view.handle(.began, travel: steps[0])
      for step in steps.dropFirst() { view.handle(.changed, travel: step) }
      rig.spin()
      view.handle(.ended, travel: lift)
      rig.spin()
      XCTAssertEqual(
        rig.navigation.inspectorSheetSession(rig.store.state) != nil, open, "steps \(steps), lift at \(lift)")
    }
  }

  /// The iPad has no edge swipe for the panel: its panel stands beside the transcript.
  func testPadHasNoPanelEdgeSwipe() throws {
    let rig = try Rig(width: 1180, height: 820, phone: false)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertNil(edgeSwipe(rig))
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

  /// The edge swipe neither begins nor opens the drawer while a controller the navigation does not know is presented
  /// in the window (the model pill's popover is presented by the session screen, a child of the root) or while the
  /// session search window stands; before, it opened the drawer under the popover.
  func testEdgeSwipeRestsUnderPresentations() throws {
    let calls = DrawerCalls()
    let (rig, session) = try workingSession(calls)
    defer { rig.close() }
    let recognizer = try XCTUnwrap(edgeSwipe(rig))
    XCTAssertEqual(recognizer.delegate?.gestureRecognizerShouldBegin?(recognizer), true, "nothing in front")

    let search = SessionSearch()
    XCTAssertFalse(InspectorDrawer.edgeBlocked(window: rig.window, search: search))
    search.openScoped(keyboard: false, entries: SessionSearchUIKitTests.entries("a"), current: .session("a"))
    XCTAssertTrue(InspectorDrawer.edgeBlocked(window: rig.window, search: search), "the search window stops it")

    session.present(UIViewController(), animated: false)
    rig.spin()
    XCTAssertNotNil(session.presentedViewController, "a popover over the session")
    XCTAssertEqual(recognizer.isEnabled, true, "the navigation does not know the popover")
    XCTAssertEqual(
      recognizer.delegate?.gestureRecognizerShouldBegin?(recognizer), false, "the popover stops the swipe")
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

  /// A working session `a` with a loaded transcript, open on an unfolded phone in landscape (the list a column).
  private func workingSession(_ calls: DrawerCalls) throws -> (Rig, SessionViewController) {
    let transport = UIKitTransport(
      onSend: { _, _ throws(TransportError) in
        calls.record { $0.sends += 1 }
        return nil
      },
      onInterrupt: { sessionId throws(TransportError) in
        calls.record { $0.interrupts.append(sessionId) }
        throw .http(APIFailure(status: 409, code: "conflict", message: "Test: no interrupt."))
      })
    let rig = try Rig(width: 951, height: 669, transport: transport)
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

  private func edgeSwipe(_ rig: Rig) -> UIScreenEdgePanGestureRecognizer? {
    rig.window.gestureRecognizers?
      .compactMap { $0 as? UIScreenEdgePanGestureRecognizer }
      .first { $0.edges == .right }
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
