import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import UIKit
import XCTest

/// The fold tap guard at the touch actions that send (`FoldTapGuard`): while the guard holds, the message field's
/// button, the session's permission and dialog card buttons, the Inbox's decisions and its reply ↑ send nothing, and
/// the same tap with the guard at rest does. Return from the keyboard and Esc on a card are never dropped.
/// Owner: app shell.
@MainActor
final class FoldTapGuardEntryTests: XCTestCase {
  typealias Recorder = InboxScreenTests.Recorder
  typealias Rig = InboxScreenTests.Rig

  override func setUp() async throws {
    try await super.setUp()
    addTeardownBlock { @MainActor in FoldTapGuard.shared.reset() }
  }

  /// The hinge has just left its rest, and the clock stands still: every guarded tap is dropped until ``rest()``.
  private func fold() {
    let now = ContinuousClock().now
    let guardian = FoldTapGuard.shared
    guardian.clock = { now }
    guardian.hingeChanged(FoldHinge(status: .fullyOpen, angle: .pi))
    guardian.hingeChanged(FoldHinge(status: .partiallyOpen, angle: 2.5))
    XCTAssertFalse(guardian.allowsTap(), "the guard holds")
  }

  /// A device without a hinge again: no tap is dropped.
  private func rest() {
    FoldTapGuard.shared.reset()
  }

  private static func settle(_ seconds: TimeInterval = 0.3) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
  }

  // MARK: - Message field

  /// "Send" tapped during a fold sends nothing; Return from the keyboard sends the same text; with the guard at rest
  /// the button sends.
  func testComposerButtonDroppedReturnSends() throws {
    let fixture = try CommandSuggestionsKeysTests.Fixture(state: "waiting-input")
    defer { fixture.close() }
    let button = try XCTUnwrap(Self.sendButton(in: fixture.composer))
    fixture.composer.textView.insertText("Fold")
    fold()
    button.sendActions(for: .primaryActionTriggered)
    Self.settle()
    XCTAssertEqual(fixture.calls.read(\.sends), [], "the tap during the fold sent nothing")
    XCTAssertEqual(fixture.composer.textView.text, "Fold", "the text stays in the field")

    fixture.composer.textView.onHardwareReturn?()
    fixture.wait("Return sends during the fold") { fixture.calls.read(\.sends) == ["Fold"] }

    rest()
    fixture.composer.textView.insertText("Open")
    button.sendActions(for: .primaryActionTriggered)
    fixture.wait("the tap at rest sends") { fixture.calls.read(\.sends) == ["Fold", "Open"] }
  }

  private static func sendButton(in view: UIView) -> UIButton? {
    if let button = view as? UIButton, button.accessibilityIdentifier == "composer.send" { return button }
    return view.subviews.lazy.compactMap { sendButton(in: $0) }.first
  }

  // MARK: - Session cards

  /// The permission card's Allow tapped during a fold sends no decision; Esc from the keyboard (the controller's
  /// `decide`) is not guarded; with the guard at rest the tap allows.
  func testSessionPermissionCardTapDropped() async throws {
    let sent = Recorder()
    let fixture = try CommandSuggestionsKeysTests.Fixture(state: "waiting-permission") {
      $0.onDecidePermission = { body in await sent.add(body.decision.rawValue) }
    }
    defer { fixture.close() }
    try Self.frame(fixture.store, #"""
      {"type":"transcript-snapshot","sessionId":"s1","messages":[],"pendingPermissions":[
       {"permId":"p1","sessionId":"s1","toolName":"Shell","displayText":"npm test","risk":"normal",
        "cwd":"/Users/demo/project","createdAt":"2026-10-17T10:00:00.000Z","canAllow":true}],
       "pendingQuestions":[]}
      """#, source: .session("s1"))
    let rows = TranscriptRows.build(state: fixture.store.state, sessionId: "s1", ui: fixture.controller.ui)
    let card = try XCTUnwrap(rows.compactMap { if case let .permission(card) = $0 { card } else { nil } }.first)
    XCTAssertNotNil(card.primaryDecision, "the card allows")
    let view = try XCTUnwrap(fixture.controller.permissionCardView(card) as Any as? PermissionCardView)

    fold()
    view.decide(.allow)
    view.decide(.deny)
    try await Task.sleep(for: .milliseconds(300))
    let dropped = await sent.values
    XCTAssertEqual(dropped, [], "the taps during the fold sent no decision")
    XCTAssertTrue(fixture.store.state.transcripts["s1"]?.decisions.isEmpty ?? true)

    rest()
    view.decide(.allow)
    let allowed = await InboxScreenTests.waitUntil { await sent.values == ["allow"] }
    let values = await sent.values
    XCTAssertTrue(allowed, "the tap at rest allows: \(values)")
  }

  /// The dialog card's Deny tapped during a fold sends nothing; Esc from the keyboard (the controller's
  /// `decideDialog`) goes out during the fold; with the guard at rest the tap goes out.
  func testSessionDialogCardTapDroppedEscapeSends() async throws {
    let sent = Recorder()
    let fixture = try CommandSuggestionsKeysTests.Fixture(state: "waiting-permission") {
      $0.onDecideDialog = { sessionId, body in await sent.add("\(sessionId):\(body.decision.rawValue)") }
    }
    defer { fixture.close() }
    try Self.frame(fixture.store, #"""
      {"type":"transcript-snapshot","sessionId":"s1","messages":[],"pendingPermissions":[],"pendingQuestions":[]}
      """#, source: .session("s1"))
    let later = Date().addingTimeInterval(60)
    let card = try XCTUnwrap(
      HerdrDialogCards.make(state: fixture.store.state, sessionId: "s1", ui: nil, locked: nil, now: later),
      "the pane dialog card")
    let view = try XCTUnwrap(fixture.controller.herdrDialogView(card) as Any as? HerdrDialogCardView)

    fold()
    view.decide(.deny)
    try await Task.sleep(for: .milliseconds(300))
    let dropped = await sent.values
    XCTAssertEqual(dropped, [], "the tap during the fold sent nothing")

    fixture.controller.decideDialog(card, .deny)
    let escaped = await InboxScreenTests.waitUntil { await sent.values == ["s1:deny"] }
    XCTAssertTrue(escaped, "Esc from the keyboard goes out during the fold")

    rest()
    fixture.controller.ui.dialog = nil
    let again = try XCTUnwrap(
      HerdrDialogCards.make(state: fixture.store.state, sessionId: "s1", ui: nil, locked: nil, now: later))
    let restView = try XCTUnwrap(fixture.controller.herdrDialogView(again) as Any as? HerdrDialogCardView)
    restView.decide(.deny)
    let tapped = await InboxScreenTests.waitUntil { await sent.values == ["s1:deny", "s1:deny"] }
    let values = await sent.values
    XCTAssertTrue(tapped, "the tap at rest goes out: \(values)")
  }

  /// A key of the live dialog card tapped during a fold, on the session screen and on the Inbox card, sends nothing;
  /// Esc from the keyboard (the controller's `decideDialog`) goes out; at rest the taps go out.
  func testLiveDialogKeyTapDropped() async throws {
    let keys = Recorder()
    var transport = UIKitTransport()
    // A refusal before any key: the request is recorded, and the live card stays for the next key.
    transport.onPressDialogKey = { _, body throws(TransportError) in
      await keys.add(body.key.rawValue)
      throw .http(APIFailure(status: 409))
    }
    let sid = "herdr-w9-p22"
    let store = RarogStore(
      transport: transport, rules: MutationRules(),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clientBuild: 1)
    store.dispatch(.loggedIn)
    store.dispatch(.streamOpened(.global, resumedWithCursor: false))
    try Self.frame(store, #"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#, source: .global)
    let golden = try String(contentsOf: LiveDialogCardViewTests.golden, encoding: .utf8)
    try Self.frame(store, golden, source: .global)
    store.dispatch(.viewSession(sid))
    store.dispatch(.streamOpened(.session(id: sid), resumedWithCursor: false))
    try Self.frame(store, #"""
      {"type":"transcript-snapshot","sessionId":"\#(sid)","messages":[],"pendingPermissions":[],"pendingQuestions":[]}
      """#, source: .session(sid))
    let controller = SessionViewController(store: store, sessionId: sid, drafts: ComposerDrafts())
    controller.navigation = RarogNavigation(prefs: MemoryPreferences())
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = controller
    window.isHidden = false
    controller.view.layoutIfNeeded()
    defer { window.isHidden = true }
    let card = try XCTUnwrap(TranscriptRows.build(state: store.state, sessionId: sid, ui: controller.ui).compactMap {
      if case let .herdrDialog(card) = $0 { card } else { nil }
    }.first)
    let live = try XCTUnwrap(card.live, "the dialog card carries the live card")
    XCTAssertTrue(live.enabled(.escape))
    let view = try XCTUnwrap(controller.herdrDialogView(card) as Any as? HerdrDialogCardView)
    let inbox = InboxDecisionHost()

    fold()
    view.press(.escape)
    inbox.pressLiveKey(live, .escape, store: store)
    try await Task.sleep(for: .milliseconds(300))
    let dropped = await keys.values
    XCTAssertEqual(dropped, [], "the taps during the fold sent no key")

    controller.decideDialog(card, .deny)
    let escaped = await InboxScreenTests.waitUntil { await keys.values == ["escape"] }
    XCTAssertTrue(escaped, "Esc from the keyboard goes out during the fold")
    // One key at a time: the next waits until the refusal settled the previous one.
    let settled = { await InboxScreenTests.waitUntil { store.state.liveDialogWait(for: sid) == nil } }
    _ = await settled()

    rest()
    view.press(.escape)
    let session = await InboxScreenTests.waitUntil { await keys.values.count == 2 }
    XCTAssertTrue(session, "the session card's key at rest goes out")
    _ = await settled()
    inbox.pressLiveKey(live, .escape, store: store)
    let fromInbox = await InboxScreenTests.waitUntil { await keys.values.count == 3 }
    let values = await keys.values
    XCTAssertTrue(fromInbox, "the Inbox card's key at rest goes out: \(values)")
  }

  private static func frame(_ store: RarogStore, _ json: String, source: FrameSource) throws {
    let event = try EventDecoder.decode(Data(json.utf8)).get().event
    store.dispatch(.frame(event, source: source, cursor: nil))
  }

  // MARK: - Inbox

  /// Allow on an Inbox permission card tapped during a fold sends no decision and holds no card; at rest it allows.
  func testInboxDecisionTapDropped() async throws {
    let sent = Recorder()
    let rig = try Rig(
      cards: [Rig.Card("a", minute: 1, kind: "decision", state: "waiting-permission",
                       dialog: #"{"kind":"permission","requestId":"p1"}"#)],
      transport: UIKitTransport(onDecidePermission: { body in await sent.add(body.decision.rawValue) }))
    try rig.pendingPermission("a")
    let window = rig.screenWindow()
    defer { window.isHidden = true }
    let read = await InboxScreenTests.waitUntil { rig.store.state.inboxItems.first?.card != nil }
    XCTAssertTrue(read, "the card text came")
    guard case let .permission(request, _)? = rig.store.state.inboxDecision("a") else {
      return XCTFail("no permission decision on the card")
    }
    let host = rig.decisions(in: window)
    let model = try XCTUnwrap(host.permissionCard(request, state: rig.store.state))

    fold()
    host.decide(model, .allow, store: rig.store)
    try await Task.sleep(for: .milliseconds(300))
    let dropped = await sent.values
    XCTAssertEqual(dropped, [], "the tap during the fold sent no decision")
    XCTAssertNil(rig.store.state.inbox.held["a"], "no card held for a dropped tap")

    rest()
    host.decide(model, .allow, store: rig.store)
    let allowed = await InboxScreenTests.waitUntil { await sent.values == ["allow"] }
    let values = await sent.values
    XCTAssertTrue(allowed, "the tap at rest allows: \(values)")
  }

  /// ↑ of an Inbox reply tapped during a fold sends nothing and keeps the text in the field; at rest it sends.
  func testInboxReplyTapDropped() async throws {
    let sent = Recorder()
    let rig = try Rig(
      cards: [Rig.Card("a", minute: 1)],
      transport: UIKitTransport(onSend: { sessionId, upload throws(TransportError) in
        let body = try? JSONSerialization.jsonObject(with: InboxScreenTests.data(upload)) as? [String: Any]
        await sent.add("\(sessionId):\(body?["text"] as? String ?? "?")")
        return nil
      }))
    let window = rig.screenWindow()
    defer { window.isHidden = true }
    let host = rig.replies(in: window)
    host.edit(try rig.card("a"), "Ship it")

    fold()
    host.send(try rig.card("a"), store: rig.store)
    try await Task.sleep(for: .milliseconds(300))
    let dropped = await sent.values
    XCTAssertEqual(dropped, [], "the tap during the fold sent nothing")
    XCTAssertEqual(host.field(try rig.card("a")).text, "Ship it", "the text stays in the field")

    rest()
    host.send(try rig.card("a"), store: rig.store)
    let delivered = await InboxScreenTests.waitUntil { await sent.values == ["a:Ship it"] }
    let values = await sent.values
    XCTAssertTrue(delivered, "the tap at rest sends: \(values)")
  }
}
