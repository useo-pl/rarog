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
  /// The golden snapshot of live cards: `herdr-w9-p21` a permission with every key, `herdr-w9-p22` a question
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

  /// A store with the golden sessions and `sessionId` on screen; `permission`: its card without an approve action, with
  /// the wire fields `extra` (a consent channel card: its channel and state); `questions`: its pending questions, JSON.
  private static func store(
    _ sent: Sent, sessionId: String, permission: Bool, extra: String = "", questions: String = "",
    onKey: KeyHandler? = nil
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
       "cwd":"/Users/demo/project","createdAt":"2026-10-03T11:00:00.000Z","canAllow":false\#(extra)}
      """# : ""
    try frame(store, Data(#"""
      {"type":"transcript-snapshot","sessionId":"\#(sessionId)","messages":[],
       "pendingPermissions":[\#(pending)],"pendingQuestions":[\#(questions)]}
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

  /// The hardware Esc on a consent channel card that carries the live card after a decision on it went out (the card is
  /// no longer idle, its hook still waits): Esc is the live card's Esc on the key route, as the on-screen Esc, and no
  /// channel decision leaves. Catches the hardware Esc swallowed by the phase of the card the live card replaces.
  func testHardwareEscapeOnChannelCardAfterDecision() async throws {
    let sent = Sent()
    let sid = "herdr-w9-p21"
    let store = try Self.store(
      sent, sessionId: sid, permission: true,
      extra: #","channel":"\#(PermissionChannel.hook.rawValue)","state":"sent""#)
    store.dispatch(.decisionStarted(sessionId: sid, cardId: "q1", choice: PermissionDecision.deny.rawValue))
    let (controller, window) = Self.screen(store, sessionId: sid)
    defer { window.isHidden = true }
    let card = try XCTUnwrap(TranscriptRows.build(state: store.state, sessionId: sid, ui: controller.ui).compactMap {
      if case let .permission(card) = $0 { card } else { nil }
    }.first)
    XCTAssertTrue(card.hookChannel)
    XCTAssertNotEqual(card.phase, .idle, "a decision on the card went out")
    XCTAssertNotNil(card.live)

    controller.escape(on: .permission(card))
    let arrived = await Self.waitUntil { await !sent.keys.isEmpty }
    XCTAssertTrue(arrived, "the hardware Esc reached the key route")
    for _ in 0..<20 { await Task.yield() }
    let keys = await sent.keys
    XCTAssertEqual(keys.map(\.key), [.escape])
    let decisions = await sent.decisions
    XCTAssertEqual(decisions, [], "no channel decision")
  }

  /// A question the phone cannot answer (every option terminal-only, the shape of the pause after an API refusal)
  /// carries the live card: the hardware Esc on it is Esc on the key route. Catches a question carrier whose Esc the
  /// screen keeps, leaving the dialog without a key.
  func testHardwareEscapeOnQuestionCarrier() async throws {
    let sent = Sent()
    let sid = "herdr-w9-p22"
    let pause = #"""
      {"qId":"q1","sessionId":"\#(sid)","createdAt":"2026-10-03T11:00:00.000Z",
       "channel":"\#(QuestionChannel.keys.rawValue)","customAnswer":false,
       "questions":[{"question":"Session paused","header":"Paused","multiSelect":false,
       "options":[{"label":"Stop and wait for a limit reset","terminalOnly":true,"role":"answer"}]}]}
      """#
    let store = try Self.store(sent, sessionId: sid, permission: false, questions: pause)
    let (controller, window) = Self.screen(store, sessionId: sid)
    defer { window.isHidden = true }
    let card = try XCTUnwrap(TranscriptRows.build(state: store.state, sessionId: sid, ui: controller.ui).compactMap {
      if case let .question(card) = $0 { card } else { nil }
    }.first)
    XCTAssertNotNil(card.live)

    controller.escape(on: .question(card))
    let arrived = await Self.waitUntil { await !sent.keys.isEmpty }
    XCTAssertTrue(arrived, "the hardware Esc reached the key route")
    let keys = await sent.keys
    XCTAssertEqual(keys.map(\.key), [.escape])
  }

  /// A consent channel card with the sandbox switched off that carries the live card still shows the sandbox warning
  /// (the error tone), because Enter on the live card approves the request; the same card without the note shows no
  /// error tone. Catches the live card hiding the warning of the card it replaces.
  func testChannelCardKeepsSandboxWarningUnderLiveCard() async throws {
    let sid = "herdr-w9-p21"
    let channel = #","channel":"\#(PermissionChannel.hook.rawValue)","state":"pending""#
    func card(_ extra: String) throws -> PermissionCardModel {
      let store = try Self.store(Sent(), sessionId: sid, permission: true, extra: channel + extra)
      return try XCTUnwrap(TranscriptRows.build(state: store.state, sessionId: sid).compactMap {
        if case let .permission(card) = $0 { card } else { nil }
      }.first)
    }
    let warned = try card(#","notes":["\#(ConsentNote.sandboxDisabled.rawValue)"]"#)
    XCTAssertNotNil(warned.live)
    XCTAssertNotNil(warned.sandboxWarning)
    let plain = try card("")
    XCTAssertNotNil(plain.live)
    let err = PaletteTokens.err.dark
    let shown = try await PermissionCardTileTests.render(warned, name: "live-card-sandbox-warning")
    XCTAssertNotNil(shown.box(of: err, tolerance: 4), "the sandbox warning stands on the live card")
    let quiet = try await PermissionCardTileTests.render(plain, name: "live-card-no-sandbox-warning")
    XCTAssertNil(quiet.box(of: err, tolerance: 4), "no error tone without the note")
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
    XCTAssertTrue([DialogKeyName.escape, .up, .down].allSatisfy(live.enabled), "the golden card takes every key")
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
  private static func withKeys(_ card: LiveDialogCardModel, _ keys: [DialogKeyName]) -> LiveDialogCardModel {
    LiveDialogCardModel(
      sessionId: card.sessionId, live: card.live, title: card.title, since: nil, lead: card.lead,
      enterLine: card.enterLine, lasting: card.lasting, hiddenLine: card.hiddenLine, operation: card.operation,
      refusal: card.refusal, keys: keys, waiting: nil, uncertain: false, note: nil, cursorLine: card.cursorLine)
  }

  /// The live card of `sessionId` in the golden snapshot, as the session screen builds it.
  private static func liveCard(_ sessionId: String, permission: Bool) throws -> LiveDialogCardModel {
    let store = try Self.store(Sent(), sessionId: sessionId, permission: permission)
    let live = TranscriptRows.build(state: store.state, sessionId: sessionId).compactMap { row -> LiveDialogCardModel? in
      switch row {
      case let .herdrDialog(card): card.live
      case let .permission(card): card.live
      default: nil
      }
    }.first
    return try XCTUnwrap(live, "\(sessionId): the live card")
  }

  /// The key row of `card` at a text size.
  private static func keyRow(_ card: LiveDialogCardModel, _ size: DynamicTypeSize) -> some View {
    LiveKeyRow(card: card) { _ in }.environment(\.dynamicTypeSize, size)
  }

  /// The keys drawn in `bitmap`: in each band of rows that holds any key, each run of columns with a pixel that differs
  /// from the background of the render's margin (a column through a label still crosses the key's fill).
  private static func keyBoxes(_ bitmap: PendingMediaRowTests.Bitmap) -> [CGRect] {
    let scale = Double(bitmap.width) / bitmap.size.width
    func pixel(_ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(bitmap.bytes[(y * bitmap.width + x) * 4 + $0]) } }
    let ground = pixel(1, 1)
    func drawn(_ x: Int, _ y: Int) -> Bool { zip(pixel(x, y), ground).contains { abs($0 - $1) > 6 } }
    let rows = (0..<bitmap.height).filter { y in (0..<bitmap.width).contains { drawn($0, y) } }
    var bands: [ClosedRange<Int>] = []
    for y in rows {
      if let last = bands.last, last.upperBound == y - 1 { bands[bands.count - 1] = last.lowerBound...y } else {
        bands.append(y...y)
      }
    }
    return bands.flatMap { band -> [CGRect] in
      var boxes: [CGRect] = []
      var start: Int?
      for x in 0...bitmap.width {
        let on = x < bitmap.width && band.contains { drawn(x, $0) }
        if on, start == nil { start = x }
        if !on, let from = start {
          boxes.append(CGRect(
            x: Double(from) / scale, y: Double(band.lowerBound) / scale, width: Double(x - from) / scale,
            height: Double(band.count) / scale))
          start = nil
        }
      }
      return boxes
    }
  }

  /// The key row on a 375 pt iPhone, at the default text size and at a large accessibility size: a card with the side
  /// keys draws six keys (Esc ↑ ↓ ← → Enter), a card without them the four of before; every key at least 44 × 44 pt,
  /// all of them inside the card's padding, Enter (the waiting tone) the last one, nothing to scroll. Catches side keys
  /// drawn without the server's list, a row that pushes Enter past the card's edge or squeezes a key under the touch
  /// target. The whole card with six keys is rendered once at that width too.
  func testSideKeysFitTheNarrowPhone() async throws {
    let width: CGFloat = 375
    let inner = PermissionCardTileTests.margin + 12
    let form = try Self.liveCard("herdr-w9-p23", permission: false)
    let consent = try Self.liveCard("herdr-w9-p21", permission: true)
    for (card, count) in [(form, 6), (consent, 4)] {
      for size in [DynamicTypeSize.large, .accessibility3] {
        let image = try await PermissionCardTileTests.render(
          view: Self.keyRow(card, size), name: "live-card-\(count)-keys-\(size)", width: width)
        let boxes = Self.keyBoxes(image)
        XCTAssertEqual(boxes.count, count, "\(size): \(count) keys drawn, none cut or merged: \(boxes)")
        for box in boxes {
          XCTAssertGreaterThanOrEqual(box.width, 43.5, "\(size): key \(box) at least 44 pt wide")
          XCTAssertGreaterThanOrEqual(box.height, 43.5, "\(size): key \(box) at least 44 pt tall")
          XCTAssertGreaterThanOrEqual(box.minX, inner - 0.5, "\(size): key \(box) inside the card")
          XCTAssertLessThanOrEqual(box.maxX, width - inner + 0.5, "\(size): key \(box) inside the card")
        }
        let enter = try XCTUnwrap(image.box(of: PaletteTokens.wait.dark), "\(size): Enter drawn")
        XCTAssertLessThanOrEqual(enter.maxX, width - inner + 0.5, "\(size): Enter inside the card")
        XCTAssertEqual(boxes.last.map { $0.intersects(enter) }, true, "\(size): Enter closes the row")
      }
    }
    let whole = try await PermissionCardTileTests.render(
      view: LiveDialogCardView(card: form, press: { _ in }, showOperation: {}), name: "live-card-side-keys-375",
      width: width)
    XCTAssertGreaterThan(whole.height, 200)
  }

  /// The ← key of a question form on the session screen: VoiceOver names it, and a tap sends `left` on the key route
  /// with the card's occurrence and view. Catches a side key that speaks its glyph or leaves as another key.
  func testLeftKeySpeaksAndGoesThroughKeyRoute() async throws {
    InboxScreenTests.enableAccessibility()
    let sent = Sent()
    let sid = "herdr-w9-p23"
    let store = try Self.store(sent, sessionId: sid, permission: false)
    let (_, window) = Self.screen(store, sessionId: sid)
    defer { window.isHidden = true }
    InboxScreenTests.spin()
    let left = try XCTUnwrap(InboxScreenTests.element("liveDialog.key.left", in: window), "the ← key")
    XCTAssertEqual(left.accessibilityLabel, "Strzałka w lewo")
    XCTAssertTrue(left.accessibilityActivate(), "← activates")
    let arrived = await Self.waitUntil { await !sent.keys.isEmpty }
    XCTAssertTrue(arrived, "← reached the key route")
    let keys = await sent.keys
    XCTAssertEqual(keys, [DialogKeyBody(id: "lv:5c1e9a7d2b40", rev: 1, key: .left)])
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
