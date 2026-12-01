import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The live dialog card on the session screen: Esc (the card's Deny, the hardware Esc) leaves only through the key
/// route, never the permission or dialog route; a key the card does not take sends nothing. The render at the iPhone
/// width of a question and a permission card writes PNGs to `RAROG_CARD_SNAPSHOT_DIR` when set. Owner: cards.
@MainActor
final class LiveDialogCardViewTests: XCTestCase {
  /// The golden snapshot with two live cards: `herdr-w9-p21` a permission with every key, `herdr-w9-p22` a question
  /// without Enter.
  static let golden = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "shared/fixtures/sse/sessions-snapshot.live-dialog.json")

  /// Requests the screen sent, in order: the key route and the two decision routes.
  actor Sent {
    private(set) var keys: [DialogKeyBody] = []
    private(set) var decisions: [String] = []
    func key(_ body: DialogKeyBody) { keys.append(body) }
    func decision(_ route: String) { decisions.append(route) }
  }

  /// The key route's answer in a test: by default a 200 without a next card.
  typealias KeyHandler = @Sendable (_ body: DialogKeyBody) async throws(TransportError) -> DialogKeyResponse

  /// A store with the golden sessions and `sessionId` on screen; `permission`: its card without an approve action.
  private static func store(
    _ sent: Sent, sessionId: String, permission: Bool, onKey: KeyHandler? = nil
  ) throws -> RarogStore {
    var transport = UIKitTransport()
    transport.onPressDialogKey = { _, body throws(TransportError) in
      await sent.key(body)
      if let onKey { return try await onKey(body) }
      return try! JSONDecoder().decode(DialogKeyResponse.self, from: Data(#"{"live":null}"#.utf8))
    }
    transport.onDecidePermission = { _ in await sent.decision("permission") }
    transport.onDecideDialog = { _, _ in await sent.decision("dialog") }
    let store = RarogStore(
      transport: transport, rules: MutationRules(),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clientBuild: 1)
    store.dispatch(.loggedIn)
    store.dispatch(.streamOpened(.global, resumedWithCursor: false))
    try frame(store, Data(#"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#.utf8), source: .global)
    try frame(store, Data(contentsOf: golden), source: .global)
    store.dispatch(.viewSession(sessionId))
    store.dispatch(.streamOpened(.session(id: sessionId), resumedWithCursor: false))
    let pending = permission ? #"""
      {"permId":"q1","sessionId":"\#(sessionId)","toolName":"Edit","displayText":"src/config.ts","risk":"normal",
       "cwd":"/Users/demo/project","createdAt":"2026-10-03T11:00:00.000Z","canAllow":false}
      """# : ""
    try frame(store, Data(#"""
      {"type":"transcript-snapshot","sessionId":"\#(sessionId)","messages":[],
       "pendingPermissions":[\#(pending)],"pendingQuestions":[]}
      """#.utf8), source: .session(sessionId))
    return store
  }

  private static func frame(_ store: RarogStore, _ data: Data, source: FrameSource) throws {
    let event = try EventDecoder.decode(data).get().event
    store.dispatch(.frame(event, source: source, cursor: nil))
  }

  private static func screen(_ store: RarogStore, sessionId: String, announcer: Announcer = .shared)
    -> (SessionViewController, UIWindow)
  {
    let controller = SessionViewController(
      store: store, sessionId: sessionId, drafts: ComposerDrafts(), announcer: announcer)
    controller.navigation = RarogNavigation(prefs: MemoryPreferences())
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = controller
    window.isHidden = false
    controller.view.layoutIfNeeded()
    return (controller, window)
  }

  private static func waitUntil(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<200 {
      if await condition() { return true }
      try? await Task.sleep(for: .milliseconds(10))
    }
    return false
  }

  /// The dialog in the terminal card of the question: Deny (the hardware Esc path) is Esc on the key route with the
  /// card's occurrence and view; Enter, which the card does not take, sends nothing.
  func testDialogCardEscapeGoesThroughKeyRoute() async throws {
    let sent = Sent()
    let sid = "herdr-w9-p22"
    let store = try Self.store(sent, sessionId: sid, permission: false)
    let (controller, window) = Self.screen(store, sessionId: sid)
    defer { window.isHidden = true }
    let card = try XCTUnwrap(TranscriptRows.build(state: store.state, sessionId: sid, ui: controller.ui).compactMap {
      if case let .herdrDialog(card) = $0 { card } else { nil }
    }.first)
    let live = try XCTUnwrap(card.live)
    XCTAssertTrue(CardKeys.escapeDenies(.herdrDialog(card)))

    controller.pressLiveKey(live, .enter)
    controller.decideDialog(card, .deny)
    let arrived = await Self.waitUntil { await !sent.keys.isEmpty }
    XCTAssertTrue(arrived, "Esc reached the key route")
    for _ in 0..<20 { await Task.yield() }
    let keys = await sent.keys
    XCTAssertEqual(keys, [DialogKeyBody(id: "lv:8d2b5e0f1a63", rev: 0, key: .escape)], "only Esc, never Enter")
    let decisions = await sent.decisions
    XCTAssertEqual(decisions, [], "no dialog decision")
  }

  /// A permission card without an approve action carries the live card: Deny is Esc on the key route, never a
  /// permission decision.
  func testPermissionCardEscapeGoesThroughKeyRoute() async throws {
    let sent = Sent()
    let sid = "herdr-w9-p21"
    let store = try Self.store(sent, sessionId: sid, permission: true)
    let (controller, window) = Self.screen(store, sessionId: sid)
    defer { window.isHidden = true }
    let card = try XCTUnwrap(TranscriptRows.build(state: store.state, sessionId: sid, ui: controller.ui).compactMap {
      if case let .permission(card) = $0 { card } else { nil }
    }.first)
    XCTAssertNotNil(card.live)

    controller.decide(card, .deny)
    let arrived = await Self.waitUntil { await !sent.keys.isEmpty }
    XCTAssertTrue(arrived, "Esc reached the key route")
    let keys = await sent.keys
    XCTAssertEqual(keys.map(\.key), [.escape])
    let decisions = await sent.decisions
    XCTAssertEqual(decisions, [], "no permission decision")
  }

  private static let questionSession = "herdr-w9-p22"
  private static let questionOccurrence = "lv:8d2b5e0f1a63"

  /// The golden snapshot again with the question's live card under the occurrence `id`: the same wait (`stateSince`),
  /// another dialog.
  private static func occurrence(_ store: RarogStore, _ id: String) throws {
    let text = try String(contentsOf: golden, encoding: .utf8)
    try frame(store, Data(text.replacingOccurrences(of: questionOccurrence, with: id).utf8), source: .global)
  }

  /// The sentence under the live card of the question session as the session screen draws it.
  private static func screenNote(_ store: RarogStore, _ controller: SessionViewController) -> String? {
    TranscriptRows.build(state: store.state, sessionId: questionSession, ui: controller.ui).compactMap {
      if case let .herdrDialog(card) = $0 { card.live } else { nil }
    }.first?.note
  }

  /// A key held on the route until the test releases it; `done` once the route answered the first key.
  actor KeyHold {
    private(set) var reached = false
    private(set) var done = false
    private var waiting: CheckedContinuation<Void, Never>?
    func pause() async {
      reached = true
      await withCheckedContinuation { waiting = $0 }
    }
    func release() {
      waiting?.resume()
      waiting = nil
    }
    func finish() { done = true }
  }

  /// The sentence after a refused key belongs to the occurrence it was aimed at: another occurrence of the same wait
  /// starts without it, even when no frame without a card came in between.
  func testNoteGoesWithItsOccurrence() async throws {
    let sid = Self.questionSession
    let store = try Self.store(Sent(), sessionId: sid, permission: false) { _ throws(TransportError) in
      throw .http(APIFailure(status: 410))
    }
    let (controller, window) = Self.screen(store, sessionId: sid)
    defer { window.isHidden = true }
    let card = try XCTUnwrap(LiveDialogCards.make(state: store.state, sessionId: sid, note: nil, locked: nil))

    controller.pressLiveKey(card, .down)
    let noted = await Self.waitUntil { Self.screenNote(store, controller) == UICopy.liveDialogExpired }
    XCTAssertTrue(noted, "the refusal puts its sentence on the card it was aimed at")

    try Self.occurrence(store, "lv:0000000b0b0b")
    XCTAssertEqual(store.state.liveDialog(for: sid)?.id, "lv:0000000b0b0b")
    let cleared = await Self.waitUntil { Self.screenNote(store, controller) == nil }
    XCTAssertTrue(cleared, "another occurrence starts without the sentence of the previous one")
  }

  /// A late answer to a key on one occurrence neither puts its sentence on the next occurrence nor says it.
  func testLateAnswerStaysWithItsOccurrence() async throws {
    let sid = Self.questionSession
    let hold = KeyHold()
    let store = try Self.store(Sent(), sessionId: sid, permission: false) { _ throws(TransportError) in
      await hold.pause()
      await hold.finish()
      throw .http(APIFailure(status: 410))
    }
    var said: [String] = []
    let announcer = Announcer(sink: { said.append($0.text) }, now: Date.init)
    let (controller, window) = Self.screen(store, sessionId: sid, announcer: announcer)
    defer { window.isHidden = true }
    let card = try XCTUnwrap(LiveDialogCards.make(state: store.state, sessionId: sid, note: nil, locked: nil))

    controller.pressLiveKey(card, .down)
    let reached = await Self.waitUntil { await hold.reached }
    XCTAssertTrue(reached, "the key reached the route")
    try Self.occurrence(store, "lv:0000000b0b0b")
    await hold.release()
    let done = await Self.waitUntil { await hold.done }
    XCTAssertTrue(done, "the route answered")
    try await Task.sleep(for: .milliseconds(200))
    XCTAssertNil(Self.screenNote(store, controller), "the late sentence does not land on the next occurrence")
    XCTAssertFalse(said.contains(UICopy.liveDialogExpired), "the late sentence is not said")
  }

  /// The Inbox keeps the same rule: the sentence after a key goes with its occurrence within one wait, and a late
  /// answer for a previous occurrence is dropped.
  func testInboxNoteGoesWithItsOccurrence() async throws {
    let sid = Self.questionSession
    let hold = KeyHold()
    let store = try Self.store(Sent(), sessionId: sid, permission: false) { _ throws(TransportError) in
      if await !hold.done {
        await hold.finish()
      } else {
        await hold.pause()
      }
      throw .http(APIFailure(status: 410))
    }
    var said: [String] = []
    let host = InboxDecisionHost(announcer: Announcer(sink: { said.append($0.text) }, now: Date.init))
    func note() -> String? { host.dialogCard(sid, state: store.state)?.live?.note }
    let card = try XCTUnwrap(host.dialogCard(sid, state: store.state)?.live)

    host.pressLiveKey(card, .down, store: store)
    let noted = await Self.waitUntil { note() == UICopy.liveDialogExpired }
    XCTAssertTrue(noted, "the refusal puts its sentence on the card it was aimed at")
    try Self.occurrence(store, "lv:0000000b0b0b")
    XCTAssertNil(note(), "another occurrence of the same wait starts without the sentence")

    // A key on the new occurrence, answered after yet another occurrence came.
    let second = try XCTUnwrap(host.dialogCard(sid, state: store.state)?.live)
    said = []
    host.pressLiveKey(second, .down, store: store)
    let reached = await Self.waitUntil { await hold.reached }
    XCTAssertTrue(reached, "the second key reached the route")
    try Self.occurrence(store, "lv:0000000c0c0c")
    await hold.release()
    try await Task.sleep(for: .milliseconds(200))
    XCTAssertNil(note(), "the late sentence does not land on the next occurrence")
    XCTAssertFalse(said.contains(UICopy.liveDialogExpired), "the late sentence is not said")
  }

  /// In the dock under a low ceiling the live card stays within it, and the footer (the Enter line and the filled
  /// Enter) stays pinned at the bottom of the frame while the region scrolls above it.
  func testDockedLiveCardKeepsKeysInFrame() async throws {
    let consent = try Self.store(Sent(), sessionId: "herdr-w9-p21", permission: true)
    let permission = try XCTUnwrap(TranscriptRows.build(state: consent.state, sessionId: "herdr-w9-p21").compactMap {
      if case let .permission(card) = $0 { card } else { nil }
    }.first)
    XCTAssertNotNil(permission.live)
    let view = PermissionCardView(card: permission, decide: { _ in })
    let free = try await CardDockLayoutTests.render(view, ceiling: nil, name: nil)
    XCTAssertGreaterThan(free.size.height, 300, "without the ceiling the card is taller than 300 pt")
    let docked = try await CardDockLayoutTests.render(view, ceiling: 300, name: "karta-na-zywo-dok-ciemny")
    XCTAssertLessThanOrEqual(docked.size.height, 300.5, "the card stays under the ceiling")
    // The waiting tone spans the header down to the filled Enter at the bottom of the frame.
    let amber = try XCTUnwrap(docked.box(of: PaletteTokens.wait.dark), "header and Enter in the frame")
    XCTAssertLessThan(amber.minY, 40, "header at the top")
    XCTAssertGreaterThan(amber.maxY, docked.size.height - 70, "Enter pinned at the bottom")
    XCTAssertLessThan(amber.maxY, docked.size.height, "Enter inside the frame")
  }

  /// The keys Esc ↑ ↓ stand on the field card's control fill (the quiet `sec` look of the decision cards) while the
  /// card takes them, in both themes; with no key to take they lose the fill and keep only the rim, because the muted
  /// label must not stand on the control fill. Catches a key drawn as a bare outline again, or a disabled key that
  /// keeps the fill under its muted label.
  func testKeysStandOnTheFieldControlFill() async throws {
    let store = try Self.store(Sent(), sessionId: "herdr-w9-p21", permission: true)
    let permission = try XCTUnwrap(TranscriptRows.build(state: store.state, sessionId: "herdr-w9-p21").compactMap {
      if case let .permission(card) = $0 { card } else { nil }
    }.first)
    let live = try XCTUnwrap(permission.live)
    XCTAssertTrue([DialogLiveKey.escape, .up, .down].allSatisfy(live.enabled), "the golden card takes every key")
    let idle = Self.withKeys(live, [])
    for style in [UIUserInterfaceStyle.dark, .light] {
      let theme = style == .dark ? "dark" : "light"
      let pair = PaletteTokens.ctlField
      let fill = style == .dark ? pair.dark : pair.light
      let on = try await PermissionCardTileTests.render(
        view: Self.liveView(live, style), name: "live-card-keys-\(theme)")
      let keys = try XCTUnwrap(Self.fillBox(on, fill), "\(theme): the keys on the control fill")
      XCTAssertGreaterThan(keys.width, 150, "\(theme): Esc, ↑ and ↓ all filled")
      XCTAssertGreaterThan(keys.minY, on.size.height - 80, "\(theme): the fill stands in the key row")
      let off = try await PermissionCardTileTests.render(
        view: Self.liveView(idle, style), name: "live-card-keys-off-\(theme)")
      XCTAssertNil(Self.fillBox(off, fill), "\(theme): a key the card does not take has no fill")
    }
  }

  /// A key's fill beside or above its label: `hex` filled over at least 40 pt (`ConsentCardViewTests.fillBox`).
  private static func fillBox(_ bitmap: PendingMediaRowTests.Bitmap, _ hex: UInt32) -> CGRect? {
    ConsentCardViewTests.fillBox(bitmap, hex, width: 40)
  }

  private static func liveView(_ card: LiveDialogCardModel, _ style: UIUserInterfaceStyle) -> some View {
    LiveDialogCardView(card: card, press: { _ in }, showOperation: {})
      .environment(\.colorScheme, style == .dark ? .dark : .light)
  }

  /// `card` with only `keys` on (none: every key off, as while a key waits for its answer, without the waiting line).
  private static func withKeys(_ card: LiveDialogCardModel, _ keys: [DialogLiveKey]) -> LiveDialogCardModel {
    LiveDialogCardModel(
      sessionId: card.sessionId, live: card.live, title: card.title, since: nil, lead: card.lead,
      enterLine: card.enterLine, lasting: card.lasting, hiddenLine: card.hiddenLine, operation: card.operation,
      refusal: card.refusal, keys: keys, waiting: nil, uncertain: false, note: nil, cursorLine: card.cursorLine)
  }

  /// One render each of the question card and the permission card at the iPhone width, dark theme.
  func testRendersQuestionAndPermissionCards() async throws {
    let sent = Sent()
    let question = try Self.store(sent, sessionId: "herdr-w9-p22", permission: false)
    let dialog = try XCTUnwrap(TranscriptRows.build(state: question.state, sessionId: "herdr-w9-p22").compactMap {
      if case let .herdrDialog(card) = $0 { card } else { nil }
    }.first)
    XCTAssertNotNil(dialog.live)
    let questionImage = try await PermissionCardTileTests.render(
      view: HerdrDialogCardView(card: dialog, decide: { _ in }), name: "karta-na-zywo-pytanie-ciemny")
    XCTAssertGreaterThan(questionImage.height, 200)

    let consent = try Self.store(sent, sessionId: "herdr-w9-p21", permission: true)
    let permission = try XCTUnwrap(TranscriptRows.build(state: consent.state, sessionId: "herdr-w9-p21").compactMap {
      if case let .permission(card) = $0 { card } else { nil }
    }.first)
    XCTAssertNotNil(permission.live)
    let permissionImage = try await PermissionCardTileTests.render(permission, name: "karta-na-zywo-zgoda-ciemny")
    XCTAssertGreaterThan(permissionImage.height, 200)
  }
}
