import RarogContract
@testable import RarogCore
@testable import RarogUI
import Synchronization
import SwiftUI
import UIKit
import XCTest

/// What the open list drawer covers at a compact width: the screen under it stays in the window, but a result that
/// ends there is not received until the drawer closes on the same screen, and a session picked in the drawer leaves
/// the covered result unread; a message that comes under the drawer is not read either, so the session's next visit
/// has the NEW line above it. A toast with an action and a refusal posted under the open drawer stand over the list
/// instead of the covered screen. Owner: app shell.
extension MainSplitViewTests {
  /// A session screen: a turn that ends under the open drawer stays unread; closing the drawer receives it.
  func testAResultUnderTheOpenDrawerIsReceivedOnlyOnceTheDrawerCloses() throws {
    let seen = SeenLog()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: seen.transport)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertNotNil(rig.session, "session a's screen")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")

    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"])
    rig.spin()
    XCTAssertEqual(seen.ids, [], "a result under the open drawer stays unread")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(seen.ids, ["a"], "the drawer closed on the session: its result is received")
  }

  /// The panel's drawer covers the transcript the same way: a result that ends under it stays unread until it closes.
  func testAResultUnderTheOpenPanelDrawerIsReceivedOnlyOnceTheDrawerCloses() throws {
    let seen = SeenLog()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: seen.transport)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertNotNil(rig.session, "session a's screen")
    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "the panel's drawer is open")

    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"])
    rig.spin()
    XCTAssertEqual(seen.ids, [], "a result under the open panel drawer stays unread")

    rig.navigation.pressInspectorButton(rig.store.state, phone: true)
    rig.spin()
    XCTAssertNil(rig.navigation.inspectorSheetSession(rig.store.state), "the panel's drawer is closed")
    XCTAssertEqual(seen.ids, ["a"], "the drawer closed on the session: its result is received")
  }

  /// Cmd+I over the open list drawer puts the panel's drawer in its place: the list's closing sends no receipt, as the
  /// screen is still covered; the result is received once the panel's drawer closes too.
  func testAResultStaysUnreadWhileThePanelDrawerReplacesTheListDrawer() throws {
    let seen = SeenLog()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: seen.transport)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
    rig.navigation.selectSession("a")
    rig.spin()
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the list's drawer is open over the session")
    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"])
    rig.spin()
    XCTAssertEqual(seen.ids, [], "a result under the open list drawer stays unread")

    rig.navigation.toggleInspector(rig.store.state)
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerOpen, "the list's drawer closed")
    XCTAssertEqual(rig.navigation.inspectorSheetSession(rig.store.state), "a", "the panel's drawer took its place")
    XCTAssertEqual(seen.ids, [], "the panel's drawer covers the result: it stays unread")

    rig.navigation.toggleInspector(rig.store.state)
    rig.spin()
    XCTAssertEqual(seen.ids, ["a"], "the last drawer closed on the session: its result is received")
  }

  /// A session picked in the drawer takes the screen: the result that ended under the drawer stays unread.
  func testASessionPickedInTheDrawerLeavesTheCoveredResultUnread() throws {
    let seen = SeenLog()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: seen.transport)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
    rig.navigation.selectSession("a")
    rig.spin()
    rig.navigation.toggleList()
    rig.spin()
    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"])
    rig.spin()

    rig.navigation.selectSession("b")
    rig.spin()
    XCTAssertEqual(rig.navigation.detail, .session("b"))
    XCTAssertEqual(seen.ids, [], "the result of a stays unread")
  }

  /// A state-only session (an engine the app shows by its state alone) has no session screen: its result waits under
  /// the drawer the same way.
  func testAStateOnlyResultUnderTheOpenDrawerIsReceivedOnlyOnceTheDrawerCloses() throws {
    let seen = SeenLog()
    // The state-only screen receives its result only in an active scene.
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, transport: seen.transport, activeScene: true)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle"], engine: "codex")
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertNil(rig.session, "a state-only screen, not a session screen")
    rig.navigation.toggleList()
    rig.spin()

    try Self.sessions(rig.store, ["a": "waiting-input"], engine: "codex")
    rig.spin()
    XCTAssertEqual(seen.ids, [], "a result under the open drawer stays unread")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(seen.ids, ["a"], "the drawer closed on the screen: its result is received")
  }

  /// A state-only screen under a drawer on its way open from a lift, before the drawer's open state flips: a result
  /// that ends there stays unread, and once the opening ends with the drawer closed (Esc, a tap) it is received. The
  /// lift's mark is set on the navigation alone, without the flip two frames later that would open the drawer. The bug
  /// it catches: the screen's reporter read only the open state, so it received the result under the opening drawer.
  func testAStateOnlyResultUnderTheOpeningDrawerIsReceivedOnlyOnceTheOpeningEnds() throws {
    let seen = SeenLog()
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, transport: seen.transport, activeScene: true)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle"], engine: "codex")
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertNil(rig.session, "a state-only screen, not a session screen")
    rig.navigation.noteListDrawerOpening()
    XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "the opening covers the screen")

    try Self.sessions(rig.store, ["a": "waiting-input"], engine: "codex")
    rig.spin()
    XCTAssertEqual(seen.ids, [], "a result under the opening drawer stays unread")

    rig.navigation.closeDrawerFromOutside()
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "the opening ended with the drawer closed")
    XCTAssertEqual(seen.ids, ["a"], "the screen uncovered: its result is received")
  }

  /// A session screen with its transcript under the list drawer on its way open from a lift: a turn that ends there
  /// stays unread, and once the opening ends with the drawer closed (a tap, Esc) the screen receives it, once, with no
  /// new frame from the server. The bug it catches: the session screen looked again only when a drawer's open state
  /// changed, and an opening that ends with the drawer closed changes none, so the result waited for the next frame.
  func testASessionResultUnderACancelledOpeningIsReceivedOnceTheOpeningEnds() throws {
    let seen = SeenLog()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: seen.transport)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle", "b": "idle"])
    rig.navigation.selectSession("a")
    try Self.transcript(rig.store, [Self.readAt])
    rig.spin()
    XCTAssertTrue(Self.rows(rig).contains("m1.0"), "session a's screen with its transcript: \(Self.rows(rig))")
    rig.navigation.noteListDrawerOpening()
    XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "the opening covers the screen")

    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"])
    rig.spin()
    XCTAssertEqual(seen.ids, [], "a result under the opening drawer stays unread")

    rig.navigation.closeDrawerFromOutside()
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "the opening ended with the drawer closed")
    XCTAssertEqual(seen.ids, ["a"], "the screen uncovered: its result is received once")
  }

  /// A state-only screen under the list drawer on its way open from a lift, with a result that ended there: the drawer
  /// opens and closes again before SwiftUI draws the screen once more. The screen still receives the result once. The
  /// bug it catches: the screen looked again when the drawer's open state differed from its last render, and an open
  /// and a close between two renders leave it as it was, so the result waited for the next frame.
  func testAStateOnlyResultIsReceivedAfterTheDrawerOpensAndClosesBetweenTwoRenders() throws {
    let seen = SeenLog()
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, transport: seen.transport, activeScene: true)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "idle"], engine: "codex")
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertNil(rig.session, "a state-only screen, not a session screen")
    rig.navigation.noteListDrawerOpening()
    try Self.sessions(rig.store, ["a": "waiting-input"], engine: "codex")
    rig.spin()
    XCTAssertEqual(seen.ids, [], "a result under the opening drawer stays unread")

    // The lift's flip opens the drawer, and a tap closes it before the next render.
    rig.navigation.setDrawerOpen(true, cause: .swipe)
    rig.navigation.closeDrawerFromOutside()
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerCoversScreen(rig.store.state), "no drawer over the screen")
    XCTAssertEqual(seen.ids, ["a"], "the screen uncovered: its result is received once")
  }

  /// The screen received a result; under the open drawer the server acknowledges it and another device marks it unread
  /// again with the same moment. The memory of the receipt is cleared under the drawer, so closing the drawer receives
  /// the result once more.
  func testAResultMarkedUnreadElsewhereUnderTheOpenDrawerIsReceivedAgainOnceTheDrawerCloses() throws {
    let seen = SeenLog()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: seen.transport)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"])
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertNotNil(rig.session, "session a's screen")
    XCTAssertEqual(seen.ids, ["a"], "the open screen receives the result")
    try Self.reReadUnderTheDrawer(rig)
    XCTAssertEqual(seen.ids, ["a"], "the result marked unread under the open drawer stays unread")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(seen.ids, ["a", "a"], "the drawer closed on the session: the result is received again")
  }

  /// The same on a state-only screen, whose receipt goes through its own reporter.
  func testAStateOnlyResultMarkedUnreadElsewhereUnderTheOpenDrawerIsReceivedAgainOnceTheDrawerCloses() throws {
    let seen = SeenLog()
    let rig = try Rig(
      width: 402, height: 874, horizontal: .compact, transport: seen.transport, activeScene: true)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"], engine: "codex")
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertNil(rig.session, "a state-only screen, not a session screen")
    XCTAssertEqual(seen.ids, ["a"], "the open screen receives the result")
    try Self.reReadUnderTheDrawer(rig, engine: "codex")
    XCTAssertEqual(seen.ids, ["a"], "the result marked unread under the open drawer stays unread")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(seen.ids, ["a", "a"], "the drawer closed on the screen: the result is received again")
  }

  /// A result marked unread on this device from the drawer's row stays unread when the drawer closes on its screen.
  func testAResultMarkedUnreadInTheDrawerStaysUnreadOnceTheDrawerCloses() throws {
    let seen = SeenLog()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact, transport: seen.transport)
    defer { rig.close() }
    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"])
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(seen.ids, ["a"], "the open screen receives the result")
    rig.navigation.toggleList()
    rig.spin()
    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"], seen: true)
    rig.spin()

    rig.store.setResultRead("a", read: false)
    try Self.sessions(rig.store, ["a": "waiting-input", "b": "idle"])
    rig.spin()
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(seen.ids, ["a"], "the result marked unread by hand stays unread")
  }

  /// A message drawn only under the open drawer was not read: a session picked in the drawer leaves the device's
  /// "read up to" on the message before the drawer, and the next visit has the NEW line above the covered message.
  func testAMessageUnderTheOpenDrawerStaysNewAfterAnotherSessionIsPicked() throws {
    let memory = isolateReadingMemory()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    try Self.messageUnderTheDrawer(rig)

    rig.navigation.selectSession("b")
    rig.spin()
    XCTAssertEqual(rig.navigation.detail, .session("b"))
    XCTAssertEqual(LastSeenMemory.load(from: memory).seenAt("a"), Self.readAt, "read up to the message before the drawer")

    rig.navigation.selectSession("a")
    try Self.transcript(rig.store, [Self.readAt, Self.coveredAt])
    rig.spin()
    let rows = Self.rows(rig)
    let line = try XCTUnwrap(rows.firstIndex(of: "new"), "the NEW line: \(rows)")
    XCTAssertEqual(rows[line + 1], "m2.0", "above the message that came under the drawer: \(rows)")
  }

  /// The background with the drawer open over the screen leaves "read up to" on the message before the drawer.
  func testAMessageUnderTheOpenDrawerStaysNewAfterTheBackground() throws {
    let memory = isolateReadingMemory()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    try Self.messageUnderTheDrawer(rig)

    NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    defer { NotificationCenter.default.post(name: TranscriptAppPhase.foreground, object: nil) }
    XCTAssertEqual(LastSeenMemory.load(from: memory).seenAt("a"), Self.readAt, "read up to the message before the drawer")
  }

  /// The drawer closing on the screen shows what came under it: leaving the screen afterwards counts it as read.
  func testAMessageShownOnceTheDrawerClosesIsRead() throws {
    let memory = isolateReadingMemory()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    try Self.messageUnderTheDrawer(rig)

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertFalse(rig.navigation.drawerOpen, "the drawer closed on the session")
    rig.navigation.selectSession("b")
    rig.spin()
    XCTAssertEqual(rig.navigation.detail, .session("b"))
    XCTAssertEqual(LastSeenMemory.load(from: memory).seenAt("a"), Self.coveredAt, "read up to the message shown last")
  }

  /// Session a's screen with a message read at `readAt`, the drawer opened over it, and a message at `coveredAt` that
  /// the screen draws under the drawer.
  private static func messageUnderTheDrawer(_ rig: Rig) throws {
    try sessions(rig.store, ["a": "idle", "b": "idle"])
    rig.navigation.selectSession("a")
    try transcript(rig.store, [readAt])
    rig.spin()
    XCTAssertTrue(rows(rig).contains("m1.0"), "the read message on the screen: \(rows(rig))")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")
    let message = #"{"seq":2,"role":"assistant","at":"\#(coveredAt)","blocks":[{"type":"text","text":"Covered."}]}"#
    try SessionToastTests.frame(
      rig.store, #"{"type":"message","sessionId":"a","message":\#(message)}"#, source: .session("a"))
    rig.spin()
    XCTAssertTrue(rows(rig).contains("m2.0"), "the screen under the drawer draws the new message: \(rows(rig))")
  }

  private static let readAt = "2026-10-06T10:00:00.000Z"
  private static let coveredAt = "2026-10-06T10:05:00.000Z"

  /// Session a's full transcript from the server: an agent message at each of `times`, `seq` from 1.
  private static func transcript(_ store: RarogStore, _ times: [String]) throws {
    store.dispatch(.streamOpened(.session(id: "a"), resumedWithCursor: false))
    let body = times.enumerated().map { index, at in
      #"{"seq":\#(index + 1),"role":"assistant","at":"\#(at)","blocks":[{"type":"text","text":"Reply \#(index + 1)."}]}"#
    }.joined(separator: ",")
    try SessionToastTests.frame(store, #"""
      {"type":"transcript-snapshot","sessionId":"a","messages":[\#(body)],"pendingPermissions":[],"pendingQuestions":[]}
      """#, source: .session("a"))
  }

  /// The rows of the session screen in the window, in order.
  private static func rows(_ rig: Rig) -> [String] {
    rig.session?.dataSource.snapshot().itemIdentifiers ?? []
  }

  /// Opens the drawer over the open screen; the server then acknowledges the received result, and another device
  /// marks it unread again with the same moment.
  private static func reReadUnderTheDrawer(_ rig: Rig, engine: String? = nil) throws {
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the screen")
    try sessions(rig.store, ["a": "waiting-input", "b": "idle"], engine: engine, seen: true)
    rig.spin()
    try sessions(rig.store, ["a": "waiting-input", "b": "idle"], engine: engine)
    rig.spin()
  }

  /// A toast with an action posted while the drawer is open (Undo after a note cleared from the drawer's project menu)
  /// stands over the list, once: the session screen under the drawer draws no copy of it. Closed, the drawer gives it
  /// back to the session screen.
  func testAnActionToastUnderTheOpenDrawerStandsOverTheList() throws {
    InboxScreenTests.enableAccessibility()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    let screen = try XCTUnwrap(rig.session, "session a's screen")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")

    rig.toasts.notice("Note cleared.", action: ToastAction(label: "Undo", identifier: "toast.undo"), perform: {})
    rig.spin()
    let drawer = try XCTUnwrap(InboxScreenTests.element("list.drawer", in: rig.window), "the drawer")
    XCTAssertNotNil(InboxScreenTests.element("toast.undo", in: drawer), "the toast stands over the list")
    XCTAssertNil(InboxScreenTests.element("toast.undo", in: screen.view), "no copy in the session screen")
    XCTAssertEqual(Self.count("toast.undo", in: rig.window), 1, "one toast in the window")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertNotNil(InboxScreenTests.element("toast.undo", in: screen.view), "closed: the session screen shows it")
    XCTAssertEqual(Self.count("toast.undo", in: rig.window), 1, "still one toast in the window")
  }

  /// A refusal posted while the drawer is open (New Session from the drawer's project menu at the pane limit) stands
  /// over the list, once: the session header under the drawer draws no copy of it.
  func testARefusalUnderTheOpenDrawerStandsOverTheList() throws {
    InboxScreenTests.enableAccessibility()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertNotNil(rig.session, "session a's screen")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertTrue(rig.navigation.drawerOpen, "the drawer is open over the session")

    rig.navigation.post("No free pane for a new session.", lifetime: 30)
    rig.spin()
    let drawer = try XCTUnwrap(InboxScreenTests.element("list.drawer", in: rig.window), "the drawer")
    XCTAssertNotNil(InboxScreenTests.element("tabs.notice", in: drawer), "the notice stands over the list")
    XCTAssertEqual(Self.count("tabs.notice", in: rig.window), 1, "one notice in the window")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(Self.count("tabs.notice", in: rig.window), 1, "closed: the header shows it, once")
  }

  /// With no screen open the drawer's list fills the window over the empty detail column, which stays in the window
  /// under it: a toast with an action and a refusal each stand once, over the list.
  func testAToastAndARefusalWithTheListFillingTheWindowStandOnce() throws {
    InboxScreenTests.enableAccessibility()
    let rig = try Rig(width: 402, height: 874, horizontal: .compact)
    defer { rig.close() }
    XCTAssertEqual(rig.navigation.listPlacement, .drawer, "the list is a drawer")
    XCTAssertNil(rig.navigation.detail, "no screen is open")

    rig.toasts.notice("Note cleared.", action: ToastAction(label: "Undo", identifier: "toast.undo"), perform: {})
    rig.navigation.post("No free pane for a new session.", lifetime: 30)
    rig.spin()
    let drawer = try XCTUnwrap(InboxScreenTests.element("list.drawer", in: rig.window), "the list")
    XCTAssertNotNil(InboxScreenTests.element("toast.undo", in: drawer), "the toast stands over the list")
    XCTAssertEqual(Self.count("toast.undo", in: rig.window), 1, "one toast in the window")
    XCTAssertNotNil(InboxScreenTests.element("tabs.notice", in: drawer), "the notice stands over the list")
    XCTAssertEqual(Self.count("tabs.notice", in: rig.window), 1, "one notice in the window")
  }

  /// How many accessibility elements under `root` carry `identifier`.
  static func count(_ identifier: String, in root: NSObject) -> Int {
    let getter = #selector(getter: UIAccessibilityIdentification.accessibilityIdentifier)
    return InboxScreenTests.elements(in: root).count { element in
      element.responds(to: getter) && element.value(forKey: "accessibilityIdentifier") as? String == identifier
    }
  }

  /// The sessions of the list, each in its state with a result that is not received yet (`seen`: received); a waiting
  /// session's result stands since a later moment than an idle one's.
  static func sessions(
    _ store: RarogStore, _ states: [String: String], engine: String? = nil, seen: Bool = false
  ) throws {
    let rows = states.keys.sorted().map { id in
      let state = states[id] ?? "idle"
      let since = state == "waiting-input" ? "2026-10-06T11:00:00.000Z" : "2026-10-06T10:00:00.000Z"
      let engineField = engine.map { #""engine":"\#($0)","# } ?? ""
      return #"""
        {"id":"\#(id)","cwd":"/Users/demo/atlas","title":"atlas","label":"session \#(id)","state":"\#(state)",
         \#(engineField)"seen":\#(seen),"stateSince":"\#(since)","createdAt":"2026-10-06T09:00:00.000Z",
         "lastActivityAt":"\#(since)"}
        """#
    }
    try Rig.frame(store, #"{"type":"sessions-snapshot","sessions":["# + rows.joined(separator: ",") + "]}")
  }
}

/// The sessions whose result the app reported as received (`POST …/seen`), in order.
final class SeenLog: Sendable {
  private let calls = Mutex<[String]>([])

  var ids: [String] { calls.withLock { $0 } }

  /// A transport that records every receipt and accepts it.
  var transport: UIKitTransport {
    UIKitTransport(onMarkSeen: { [self] sessionId in calls.withLock { $0.append(sessionId) } })
  }
}
