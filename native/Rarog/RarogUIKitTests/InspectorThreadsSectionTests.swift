import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// THREADS of a coordinator's inspector on a live SwiftUI view: the thread lines and the session's artifact and PR
/// rows under them, read through their accessibility elements; and the whole panel of a coordinator whose closed
/// threads come from a stubbed route (the demo server has no coordination). With
/// `TEST_RUNNER_RAROG_LIST_SNAPSHOT_DIR` the panel test leaves `inspector-threads.png` there. Owner: panel.
@MainActor
final class InspectorThreadsSectionTests: XCTestCase {
  override func setUp() async throws {
    try await super.setUp()
    InboxScreenTests.enableAccessibility()
  }

  /// With the closed threads and their items unfolded: thread lines speak name, state and close time; their items
  /// are the session's rows under the thread's prefix, and a thread with nothing in it is one line.
  func testThreadLinesAndTheirRows() throws {
    let groups = InspectorThreads.groups(
      coordinator: Self.coordinator(), open: [Self.openThread()], closed: try Self.closedThreads())
    XCTAssertEqual(groups.count, 4)
    let section = VStack(alignment: .leading, spacing: 0) {
      InspectorThreadsSection(
        groups: groups, closedExpanded: true, toggleClosed: {}, itemsOpen: Set(groups.map(\.expansionKey)),
        toggleItems: { _ in })
    }
    .padding(.horizontal, 20)
    let window = show(section, width: 360)
    defer { window.isHidden = true }
    let now = Date()
    for group in groups {
      let line = try XCTUnwrap(InboxScreenTests.element("inspector.thread.\(group.id)", in: window), group.id)
      XCTAssertEqual(line.accessibilityLabel, group.spoken(now: now))
      for row in group.artifacts {
        XCTAssertNotNil(InboxScreenTests.element("inspector.artifact.\(row.id)", in: window), row.id)
      }
      for row in group.pullRequests {
        XCTAssertNotNil(InboxScreenTests.element("inspector.pullRequest.\(row.id)", in: window), row.id)
      }
    }
    let title = try XCTUnwrap(InboxScreenTests.element("inspector.threads.title", in: window))
    XCTAssertEqual(title.accessibilityLabel?.lowercased(), UICopy.inspectorThreadsTitle.lowercased())
    let quiet = try XCTUnwrap(groups.last)
    XCTAssertTrue(quiet.isQuiet && quiet.noHistory)
    let quietLine = try XCTUnwrap(InboxScreenTests.element("inspector.thread.\(quiet.id)", in: window))
    XCTAssertTrue(try XCTUnwrap(quietLine.accessibilityLabel).contains(UICopy.threadNoHistory))
  }

  /// Folded by default: the open thread and its items stand, the closed threads hide behind one button at least
  /// 44 pt tall that VoiceOver hears with the collapsed value; unfolded, a closed thread's items wait behind its count
  /// button.
  func testClosedThreadsFoldBehindOneButton() throws {
    let groups = InspectorThreads.groups(
      coordinator: Self.coordinator(), open: [Self.openThread()], closed: try Self.closedThreads())
    let split = InspectorThreads.split(groups)
    let folded = show(
      VStack(alignment: .leading, spacing: 0) {
        InspectorThreadsSection(
          groups: groups, closedExpanded: false, toggleClosed: {}, itemsOpen: [], toggleItems: { _ in })
      }.padding(.horizontal, 20),
      width: 360)
    defer { folded.isHidden = true }
    let open = try XCTUnwrap(split.open.first)
    XCTAssertNotNil(InboxScreenTests.element("inspector.thread.\(open.id)", in: folded))
    for row in open.artifacts {
      XCTAssertNotNil(InboxScreenTests.element("inspector.artifact.\(row.id)", in: folded), row.id)
    }
    let button = try XCTUnwrap(InboxScreenTests.element("inspector.threads.closed", in: folded))
    XCTAssertTrue(button.accessibilityTraits.contains(.button))
    XCTAssertEqual(button.accessibilityValue, UICopy.disclosureCollapsed)
    XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 44)
    for group in split.closed {
      XCTAssertNil(InboxScreenTests.element("inspector.thread.\(group.id)", in: folded), group.id)
    }

    let unfolded = show(
      VStack(alignment: .leading, spacing: 0) {
        InspectorThreadsSection(
          groups: groups, closedExpanded: true, toggleClosed: {}, itemsOpen: [], toggleItems: { _ in })
      }.padding(.horizontal, 20),
      width: 360)
    defer { unfolded.isHidden = true }
    let withItems = try XCTUnwrap(split.closed.first { !$0.isQuiet })
    XCTAssertNotNil(InboxScreenTests.element("inspector.thread.\(withItems.id)", in: unfolded))
    let count = try XCTUnwrap(InboxScreenTests.element("inspector.thread.\(withItems.id).items", in: unfolded))
    XCTAssertTrue(count.accessibilityTraits.contains(.button))
    XCTAssertEqual(count.accessibilityValue, UICopy.disclosureCollapsed)
    for row in withItems.artifacts {
      XCTAssertNil(InboxScreenTests.element("inspector.artifact.\(row.id)", in: unfolded), row.id)
    }
  }

  /// The panel of a coordinator asks the route of its session, shows the open thread on top and the closed ones
  /// after it; the picture is the section's review screenshot.
  func testCoordinatorPanelShowsItsThreads() async throws {
    let asked = Asked()
    let closed = try Self.closedResponse()
    let store = try storeWithCoordinator(UIKitTransport(onClosedThreads: { sessionId in
      await asked.note(sessionId)
      return closed
    }))
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("C")
    let panel = InspectorPanel(store: store, sessionId: "C", gitStale: false).environment(navigation)
    let window = show(panel, width: CGFloat(InspectorModel.defaultWidth), height: 1180)
    defer { window.isHidden = true }
    let loaded = await InboxScreenTests.waitUntil { store.closedThreads.threads("C").count == 3 }
    XCTAssertTrue(loaded, "the closed threads arrived")
    let calls = await asked.calls
    XCTAssertEqual(calls, ["C"])
    InboxScreenTests.spin()
    AppFontTests.settle(window)
    try InboxScreenTests.snapshot(window, "inspector-threads")
  }

  // MARK: - Fixtures

  private actor Asked {
    var calls: [String] = []
    func note(_ sessionId: String) { calls.append(sessionId) }
  }

  nonisolated private static func iso(_ secondsAgo: TimeInterval) -> String {
    Date().addingTimeInterval(-secondsAgo)
      .formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
  }

  nonisolated private static let coordinatorJSON = #"""
    {"id":"C","cwd":"/Users/demo/atlas","title":"atlas","state":"waiting-input",
     "stateSince":"\#(iso(600))","createdAt":"\#(iso(7200))","lastActivityAt":"\#(iso(600))",
     "coordination":{"role":"coordinator","threads":1}}
    """#

  nonisolated private static let openThreadJSON = #"""
    {"id":"R","cwd":"/Users/demo/atlas/.claude/worktrees/checkout-fix","projectRoot":"/Users/demo/atlas",
     "title":"checkout-fix","state":"running","stateSince":"\#(iso(300))","createdAt":"\#(iso(3600))",
     "lastActivityAt":"\#(iso(60))",
     "coordination":{"role":"thread","name":"Checkout fix","coordinatorId":"C"},
     "artifacts":[{"url":"https://claude.ai/artifact/CheckoutFlow03","title":"Checkout flow","publishedAt":"\#(iso(1500))"}]}
    """#

  nonisolated private static func closedJSON() -> String {
    #"""
      {"threads":[
        {"name":"Report layout","state":"merged","closedAt":"\#(iso(7200))","history":"full",
         "artifacts":[{"url":"https://claude.ai/artifact/ReportLayout02","title":"Report layout mockups","publishedAt":"\#(iso(9000))"}],
         "pullRequests":[{"url":"https://github.com/atlas/demo/pull/42","repo":"atlas/demo","number":42,
           "createdAt":"\#(iso(8000))","title":"Report layout","state":"merged"}]},
        {"name":"Widget mockups","state":"abandoned","closedAt":"\#(iso(90000))","history":"partial",
         "artifacts":[{"url":"https://claude.ai/artifact/WidgetDraft04","title":"Widget draft","publishedAt":"\#(iso(95000))","gone":true},
                      {"url":"https://claude.ai/artifact/WidgetMockups05","title":"Widget mockups","publishedAt":"\#(iso(96000))"}],
         "pullRequests":[]},
        {"name":"Old cleanup","state":"merged","history":"none","artifacts":[],"pullRequests":[]}]}
      """#
  }

  private static func coordinator() -> SessionSummary {
    try! JSONDecoder().decode(SessionSummary.self, from: Data(coordinatorJSON.utf8))
  }

  private static func openThread() -> SessionSummary {
    try! JSONDecoder().decode(SessionSummary.self, from: Data(openThreadJSON.utf8))
  }

  nonisolated private static func closedResponse() throws -> ClosedThreadsResponse {
    try JSONDecoder().decode(ClosedThreadsResponse.self, from: Data(closedJSON().utf8))
  }

  private static func closedThreads() throws -> [ClosedThread] { try closedResponse().threads }

  /// A logged-in store online with coordinator `C` and its open thread `R`, on a server with `closed-threads`.
  private func storeWithCoordinator(_ transport: UIKitTransport) throws -> RarogStore {
    let store = RarogStore(
      transport: transport, rules: MutationRules(),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clientBuild: 1)
    store.dispatch(.loggedIn)
    store.dispatch(.streamOpened(.global, resumedWithCursor: false))
    try SessionToastTests.frame(store, #"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#, source: .global)
    try SessionToastTests.frame(
      store, #"{"type":"sessions-snapshot","sessions":[\#(Self.coordinatorJSON),\#(Self.openThreadJSON)]}"#,
      source: .global)
    let version = #"""
      {"version":"1.0.0","protocolVersion":3,"serverStartId":"s","capabilities":["coordination","closed-threads"]}
      """#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    return store
  }

  private func show(_ view: some View, width: CGFloat, height: CGFloat = 900) -> UIWindow {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: AnyView(view))
    window.makeKeyAndVisible()
    AppFontTests.settle(window)
    InboxScreenTests.spin()
    return window
  }
}
