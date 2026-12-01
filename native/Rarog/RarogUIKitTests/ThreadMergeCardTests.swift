import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import Synchronization
import UIKit
import XCTest

/// The ready card of a coordinator's thread on the session screen: it stands over the message field, the field hides
/// while the coordinator merges (the draft stays), and a merged thread gets the MERGED card in place of the field.
/// The rules are tested in `MergeCardModelTests`; here the foot shows them. With `RAROG_CARD_SNAPSHOT_DIR` the tests
/// write their screenshots there; a foot with the message field renders white through `layer.render` (the field's
/// glass), so the ready card has no screenshot here.
@MainActor
final class ThreadMergeCardTests: XCTestCase {
  typealias D = DecisionDockTests

  private nonisolated static let head = String(repeating: "a", count: 40)

  /// The branch list the server answers for Show Changes: two commits, two files.
  private nonisolated static let branchList = #"""
    {"files":[{"path":"cart/total.ts","status":"M","linesAdded":4,"linesDeleted":1},
              {"path":"cart/total.test.ts","status":"A","linesAdded":20,"linesDeleted":0}],
     "truncated":false,
     "commits":[{"hash":"\#(String(repeating: "c", count: 40))","subject":"Add the coupon removal test","at":"2026-10-06T10:20:00.000Z"},
                {"hash":"\#(String(repeating: "b", count: 40))","subject":"Recalculate the discount after a coupon is removed","at":"2026-10-06T10:10:00.000Z"}],
     "base":{"branch":"main"},"head":"\#(head)"}
    """#

  /// Thread `s1` in `state` with a merge `merge` (`nil` = none) under coordinator `C` in `coordinator`.
  private static func sessions(merge: String?, state: String = "waiting-input", coordinator: String = "waiting-input",
                               since: Int) -> String {
    let time = String(format: "2026-10-06T10:%02d:%02d.000Z", since / 60 % 60, since % 60)
    let mergeField = merge.map { #","merge":{"state":"\#($0)","commits":3,"files":6,"since":"\#(time)"}"# } ?? ""
    return #"""
      {"id":"s1","cwd":"/Users/demo/atlas/.claude/worktrees/fix-checkout","projectRoot":"/Users/demo/atlas",
       "title":"atlas","label":"Fix checkout","state":"\#(state)","stateSince":"\#(time)",
       "createdAt":"2026-10-06T10:00:00.000Z","lastActivityAt":"\#(time)",
       "coordination":{"role":"thread","name":"Fix checkout","coordinatorId":"C"\#(mergeField)}},
      {"id":"C","cwd":"/Users/demo/atlas","title":"atlas","label":"Coordinator","state":"\#(coordinator)",
       "stateSince":"\#(time)","createdAt":"2026-10-06T09:00:00.000Z","lastActivityAt":"\#(time)",
       "coordination":{"role":"coordinator","threads":1}}
      """#
  }

  private var serial = 1

  private func list(_ store: RarogStore, merge: String?, state: String = "waiting-input",
                    coordinator: String = "waiting-input") throws {
    serial += 1
    let frame = #"{"type":"sessions-snapshot","sessions":[\#(Self.sessions(merge: merge, state: state, coordinator: coordinator, since: serial))]}"#
    try D.frame(store, frame, source: .global)
  }

  private func makeFixture(merge: String?, state: String = "waiting-input", coordinator: String = "waiting-input")
    throws -> D.Fixture
  {
    var transport = UIKitTransport()
    transport.onBranchDiffFiles = { _ in
      Self.branchCalls.withLock { $0 += 1 }
      return try! JSONDecoder().decode(BranchDiffFileList.self, from: Data(Self.branchList.utf8))
    }
    let store = RarogStore(
      transport: transport, rules: MutationRules(),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clientBuild: 1)
    store.dispatch(.loggedIn)
    store.dispatch(.streamOpened(.global, resumedWithCursor: false))
    try D.frame(store, #"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#, source: .global)
    let version = #"{"version":"1","protocolVersion":3,"serverStartId":"test","capabilities":["coordination"]}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    try list(store, merge: merge, state: state, coordinator: coordinator)
    store.dispatch(.viewSession("s1"))
    store.dispatch(.streamOpened(.session(id: "s1"), resumedWithCursor: false))
    try D.frame(store, #"""
      {"type":"transcript-snapshot","sessionId":"s1","messages":[
        {"seq":1,"role":"user","at":"2026-10-06T10:00:00.000Z","blocks":[{"type":"text","text":"The checkout total ignores the discount after a coupon is removed. Fix it and add a test."}]},
        {"seq":2,"role":"assistant","at":"2026-10-06T10:20:00.000Z","blocks":[{"type":"text","text":"Fixed in `cart/total.ts`; the coupon test covers removal. Done, over to the coordinator."}]}],
       "pendingPermissions":[],"pendingQuestions":[]}
      """#, source: .session("s1"))
    let fixture = D.host(store, size: D.pad)
    fixture.controller.decisionMode = DecisionDock.mode
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    fixture.controller.installStateCard(navigation: navigation)
    fixture.controller.installMergeCard(navigation: navigation)
    fixture.controller.scheduleRender()
    return fixture
  }

  func testReadyCardStandsOverTheField() throws {
    InboxScreenTests.enableAccessibility()
    let fixture = try makeFixture(merge: "ready")
    defer { fixture.window.isHidden = true }
    D.waitRender(fixture) { !$0.mergeCardSlot.isHidden && !$0.composer.isHidden }
    fixture.window.layoutIfNeeded()
    let controller = fixture.controller
    XCTAssertGreaterThan(controller.mergeCardSlot.bounds.height, 40, "the ready card takes room in the foot")
    XCTAssertLessThanOrEqual(
      controller.mergeCardSlot.convert(controller.mergeCardSlot.bounds, to: controller.view).maxY,
      controller.composer.convert(controller.composer.bounds, to: controller.view).minY + 0.5,
      "the field stands under the card")
    // The card's own surface, not the slot: the slot ends on the field's edge, the card must stand above it with air.
    let card = try InboxScreenTests.frame("card.merge", in: fixture.window)
    let field = controller.composer.convert(controller.composer.bounds, to: nil)
    let cardBottom = fixture.window.convert(card, from: nil).maxY
    XCTAssertGreaterThan(field.minY - cardBottom, 0.5, "air between the card and the field: card \(cardBottom), field \(field)")
    XCTAssertTrue(controller.stateCardSlot.isHidden)
  }

  func testMutedMergeWhileTheCoordinatorWaitsForPermission() throws {
    let fixture = try makeFixture(merge: "ready", coordinator: "waiting-permission")
    defer { fixture.window.isHidden = true }
    D.waitRender(fixture) { !$0.mergeCardSlot.isHidden && !$0.composer.isHidden }
    XCTAssertEqual(MergeCards.make(state: fixture.store.state, sessionId: "s1")?.mergeMuted, true)
  }

  func testMergingHidesTheFieldAndKeepsTheDraft() throws {
    let fixture = try makeFixture(merge: "ready")
    defer { fixture.window.isHidden = true }
    D.waitRender(fixture) { !$0.composer.isHidden }
    fixture.controller.composer.text = "a draft for later"
    try list(fixture.store, merge: "merging")
    D.waitRender(fixture) { $0.composer.isHidden && !$0.mergeCardSlot.isHidden }
    Self.snapshot(fixture.window, name: "thread-merging-ipad")
    try list(fixture.store, merge: "ready")
    D.waitRender(fixture) { !$0.composer.isHidden }
    XCTAssertEqual(fixture.controller.composer.text, "a draft for later", "the draft stays in the field")
  }

  func testMergedThreadGetsTheMergedCardInPlaceOfTheField() throws {
    let fixture = try makeFixture(merge: "merged", state: "done")
    defer { fixture.window.isHidden = true }
    D.waitRender(fixture) { !$0.stateCardSlot.isHidden }
    XCTAssertTrue(fixture.controller.mergeCardSlot.isHidden)
    XCTAssertTrue(fixture.controller.composer.isHidden)
    Self.snapshot(fixture.window, name: "thread-merged-ipad")
  }

  func testClosedCoordinatorTakesTheCardAwayAndTheFieldComesBack() throws {
    let fixture = try makeFixture(merge: "merging")
    defer { fixture.window.isHidden = true }
    D.waitRender(fixture) { $0.composer.isHidden && !$0.mergeCardSlot.isHidden }
    serial += 1
    let thread = Self.sessions(merge: "merging", since: serial).components(separatedBy: "},\n")[0] + "}"
    try D.frame(fixture.store, #"{"type":"sessions-snapshot","sessions":[\#(thread)]}"#, source: .global)
    D.waitRender(fixture) { !$0.composer.isHidden && $0.mergeCardSlot.isHidden }
  }

  /// Show Changes: the branch window with the base line, the commits and the files.
  func testBranchDiffSheet() throws {
    Self.branchCalls.withLock { $0 = 0 }
    let fixture = try makeFixture(merge: "ready")
    defer { fixture.window.isHidden = true }
    let sheet = DiffSheet(
      store: fixture.store, request: DiffRequest(sessionId: "s1", path: nil, branch: true), windowWidth: D.pad.width)
    let host = UIHostingController(rootView: sheet)
    let window = UIWindow(frame: CGRect(origin: .zero, size: D.pad))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }
    // The session routes refuse in this transport, so a window on them would show a failure, not the files.
    for _ in 0..<300 where Self.branchCalls.withLock({ $0 }) == 0 { D.spin(0.01) }
    XCTAssertEqual(Self.branchCalls.withLock { $0 }, 1, "the window asks the branch route once")
    Self.snapshot(window, name: "thread-branch-diff-ipad")
  }

  private nonisolated static let branchCalls = Mutex(0)

  private static func snapshot(_ window: UIWindow, name: String) {
    window.layoutIfNeeded()
    D.spin(0.3)
    let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
    let image = renderer.image { context in window.layer.render(in: context.cgContext) }
    let attachment = XCTAttachment(image: image)
    attachment.name = name
    attachment.lifetime = .keepAlways
    XCTContext.runActivity(named: name) { $0.add(attachment) }
    guard let dir = ProcessInfo.processInfo.environment["RAROG_CARD_SNAPSHOT_DIR"], !dir.isEmpty,
      let data = image.pngData()
    else { return }
    try? data.write(to: URL(filePath: dir).appending(path: "\(name).png"))
  }
}
