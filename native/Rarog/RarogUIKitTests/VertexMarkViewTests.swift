import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import Synchronization
import UIKit
import XCTest

/// Google Vertex on a real `SessionViewController`: the outline and the label of the message field, the room the label
/// takes, the closed field with the warning card over it and what still works there. With `RAROG_CARD_SNAPSHOT_DIR`
/// (`TEST_RUNNER_RAROG_CARD_SNAPSHOT_DIR` for `xcodebuild`) the last tests write the field and the list as PNG in both
/// themes. Owner: Google Vertex.
@MainActor
final class VertexMarkViewTests: XCTestCase {
  typealias D = DecisionDockTests
  private static let on = #","vertex":true,"vertexProcess":true"#
  private static let off = #","vertex":true,"vertexProcess":false"#

  /// `s1` off Vertex on a store with `transport`.
  private func fixture(transport: UIKitTransport) throws -> D.Fixture {
    let store = RarogStore(
      transport: transport, rules: MutationRules(),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clientBuild: 1)
    store.dispatch(.loggedIn)
    store.dispatch(.streamOpened(.global, resumedWithCursor: false))
    try D.frame(store, #"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#, source: .global)
    let session = D.session(state: "waiting-input", since: 0)
    try D.frame(store, #"{"type":"sessions-snapshot","sessions":[\#(session)]}"#, source: .global)
    store.dispatch(.viewSession("s1"))
    store.dispatch(.streamOpened(.session(id: "s1"), resumedWithCursor: false))
    try D.frame(store, #"""
      {"type":"transcript-snapshot","sessionId":"s1","messages":[],"pendingPermissions":[],"pendingQuestions":[]}
      """#, source: .session("s1"))
    let fixture = DecisionInTranscriptTests.host(store, size: D.phone)
    fixture.controller.installVertexCard()
    fixture.controller.withoutFloatingRow()
    try Self.change(fixture, Self.off)
    settle(fixture)
    return fixture
  }

  /// Later than every change of the shared fixtures: the reducer drops a change older than the one it knows.
  private static var serial = 10_000

  private func fixture(_ extra: String = "", state: String = "waiting-input", messages: Int = 3) throws -> D.Fixture {
    let fixture = try DecisionInTranscriptTests.make(size: D.phone, messages: messages)
    fixture.controller.installVertexCard()
    fixture.controller.withoutFloatingRow()
    try Self.change(fixture, extra, state: state)
    settle(fixture)
    return fixture
  }

  private static func change(_ fixture: D.Fixture, _ extra: String, state: String = "waiting-input") throws {
    serial += 1
    let json = D.session(state: state, since: serial).trimmingCharacters(in: .whitespacesAndNewlines).dropLast()
    try D.frame(fixture.store, #"{"type":"session-changed","session":\#(json)\#(extra)}}"#, source: .global)
  }

  /// The server starts sessions through Vertex, or has only its protection on.
  private static func capability(_ store: RarogStore, ready: Bool) throws {
    let names = ready ? #""vertex-sessions","vertex""# : #""vertex-sessions""#
    let version = #"{"version":"1","protocolVersion":3,"serverStartId":"test","capabilities":[\#(names)]}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
  }

  private func settle(_ fixture: D.Fixture) {
    D.spin(0.4)
    fixture.window.layoutIfNeeded()
  }

  private func frame(_ view: UIView) -> CGRect { view.convert(view.bounds, to: nil) }

  // MARK: - The mark

  func testMarkFollowsTheSessionAndLeavesNoTrace() throws {
    let fixture = try fixture()
    defer { fixture.window.isHidden = true }
    let composer = fixture.controller.composer
    let plain = frame(composer.card)
    let label = composer.textView.accessibilityLabel
    XCTAssertTrue(composer.vertexBadge.isHidden)
    XCTAssertNil(composer.outline.strokeColor)

    try Self.change(fixture, Self.on)
    settle(fixture)
    XCTAssertFalse(composer.vertexBadge.isHidden)
    XCTAssertNil(composer.outline.lineDashPattern, "a solid outline: the field takes text")
    XCTAssertTrue(composer.isEditable)
    XCTAssertEqual(composer.textView.accessibilityLabel, "\(label ?? ""), Vertex")
    XCTAssertTrue(fixture.controller.vertexCardSlot.isHidden, "no warning")

    try Self.change(fixture, #","vertex":true"#)
    settle(fixture)
    XCTAssertTrue(composer.isEditable, "an unknown process is not a warning")
    XCTAssertTrue(fixture.controller.vertexCardSlot.isHidden)

    try Self.change(fixture, "")
    settle(fixture)
    XCTAssertTrue(composer.vertexBadge.isHidden)
    XCTAssertNil(composer.outline.strokeColor)
    XCTAssertEqual(frame(composer.card), plain, "without the mark the card is where it was")
    XCTAssertEqual(composer.textView.accessibilityLabel, label)
  }

  /// The label stands on the card's edge and the text under it, whatever the text size and the length of the draft.
  func testLabelNeverCoversTheText() throws {
    for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
      for state in ["waiting-input", "running"] {
        for extra in [Self.on, Self.off] {
          let fixture = try fixture(extra, state: state)
          defer { fixture.window.isHidden = true }
          let composer = fixture.controller.composer
          fixture.window.traitOverrides.preferredContentSizeCategory = category
          composer.text = Array(repeating: "Przeczytaj umowy i wypisz terminy.", count: 12).joined(separator: "\n")
          settle(fixture)
          let name = "\(category.rawValue), \(state), \(extra)"
          let badge = frame(composer.vertexBadge)
          XCTAssertFalse(badge.intersects(frame(composer.textView)), "\(name): \(badge), \(frame(composer.textView))")
          XCTAssertFalse(badge.intersects(frame(composer.activitySlot)), "\(name): the activity row")
          XCTAssertTrue(frame(composer).contains(badge), "\(name): the field gives the label its room")
          XCTAssertLessThan(badge.minY, frame(composer.card).minY, "\(name): on the edge")
        }
      }
    }
  }

  // MARK: - Off Vertex

  func testOffVertexClosesTheFieldKeepsTheDraftAndWarns() throws {
    let fixture = try fixture(Self.on)
    defer { fixture.window.isHidden = true }
    let controller = fixture.controller
    controller.composer.text = "szkic"
    try Self.change(fixture, Self.off)
    D.waitRender(fixture) { !$0.vertexCardSlot.isHidden }
    settle(fixture)
    let send = try XCTUnwrap(controller.composer.sendButtonView as? UIButton)
    XCTAssertFalse(controller.composer.textView.isEditable)
    XCTAssertFalse(send.isEnabled)
    XCTAssertNotNil(controller.composer.outline.lineDashPattern, "a dashed outline")
    XCTAssertEqual(controller.composer.text, "szkic")
    XCTAssertGreaterThan(controller.vertexCardSlot.bounds.height, 40)
    XCTAssertLessThanOrEqual(frame(controller.vertexCardSlot).maxY, frame(controller.composer).minY + 0.5)

    try Self.change(fixture, Self.on)
    D.waitRender(fixture) { $0.vertexCardSlot.isHidden }
    XCTAssertTrue(controller.composer.textView.isEditable)
    XCTAssertTrue(send.isEnabled)
    XCTAssertEqual(controller.composer.text, "szkic", "the draft comes back with the field")
  }

  /// The card's button brings a live session back: one restart, busy until the list shows its end, the draft in place.
  func testResumeThroughVertexRestartsOnceAndKeepsTheDraft() throws {
    InboxScreenTests.enableAccessibility()
    let restarts = Mutex<[String]>([])
    var transport = UIKitTransport()
    transport.onRestartSession = { id throws(TransportError) in
      restarts.withLock { $0.append(id) }
      do {
        return try JSONDecoder().decode(RestartResponse.self, from: Data(#"{"sessionId":"s1"}"#.utf8))
      } catch {
        throw .invalidResponse("\(error)")
      }
    }
    let fixture = try fixture(transport: transport)
    defer { fixture.window.isHidden = true }
    fixture.controller.composer.text = "szkic"
    func button() throws -> NSObject {
      try XCTUnwrap(InboxScreenTests.element("vertex.resume", in: fixture.controller.vertexCardSlot), "the button")
    }

    try Self.capability(fixture.store, ready: false)
    settle(fixture)
    XCTAssertTrue(try button().accessibilityTraits.contains(.notEnabled), "Vertex has to be checked first")
    XCTAssertNotNil(InboxScreenTests.element("vertex.note", in: fixture.controller.vertexCardSlot))

    try Self.capability(fixture.store, ready: true)
    settle(fixture)
    XCTAssertNil(InboxScreenTests.element("vertex.note", in: fixture.controller.vertexCardSlot))
    XCTAssertTrue(try button().accessibilityActivate())
    settle(fixture)
    XCTAssertEqual(restarts.withLock { $0 }, ["s1"])
    XCTAssertTrue(try button().accessibilityTraits.contains(.notEnabled), "a restart is on its way")
    XCTAssertEqual(fixture.controller.composer.text, "szkic")

    try Self.change(fixture, Self.off, state: "starting")
    try Self.change(fixture, Self.on)
    D.waitRender(fixture) { $0.vertexCardSlot.isHidden }
    XCTAssertTrue(fixture.controller.composer.textView.isEditable)
    XCTAssertEqual(fixture.controller.composer.text, "szkic")
  }

  func testStopWorksOffVertexAlsoWithADraft() throws {
    let fixture = try fixture(Self.on, state: "running")
    defer { fixture.window.isHidden = true }
    fixture.controller.composer.text = "szkic"
    try Self.change(fixture, Self.off, state: "running")
    settle(fixture)
    XCTAssertEqual(fixture.controller.composer.primaryAction, .stop(enabled: true))
    XCTAssertEqual((fixture.controller.composer.sendButtonView as? UIButton)?.isEnabled, true)
  }

  /// A permission is answered on its card: the field is hidden, and so is the warning about the field.
  func testDecisionStandsWithoutTheWarning() throws {
    let fixture = try fixture(Self.off)
    defer { fixture.window.isHidden = true }
    XCTAssertFalse(fixture.controller.vertexCardSlot.isHidden)
    try Self.change(fixture, Self.off, state: "waiting-permission")
    try D.permission(fixture, "p1", state: nil)
    D.waitRender(fixture) { $0.composer.isHidden }
    XCTAssertTrue(fixture.controller.vertexCardSlot.isHidden)
    let foot = FootContent.make(state: fixture.store.state, sessionId: "s1", ui: fixture.controller.ui)
    guard case let .decision(queue) = foot else { return XCTFail("the permission takes the foot: \(foot)") }
    XCTAssertTrue(queue.hasCard(for: .waitingPermission))
  }

  // MARK: - Pictures

  func testFieldPictures() throws {
    try skipWithoutDirectory()
    let sizes: [(String, UIContentSizeCategory)] = [("", .large), ("-ax", .accessibilityExtraLarge)]
    for (theme, style) in [("dark", UIUserInterfaceStyle.dark), ("light", .light)] {
      for (size, category) in sizes {
        for (name, extra, state) in [
          ("vertex", Self.on, "waiting-input"), ("vertex-running", Self.on, "running"), ("warning", Self.off, "waiting-input"),
          ("warning-unavailable", Self.off, "waiting-input"),
        ] {
          let fixture = try fixture(extra, state: state)
          defer { fixture.window.isHidden = true }
          let warns = name.hasPrefix("warning")
          try Self.capability(fixture.store, ready: name == "warning")
          fixture.window.overrideUserInterfaceStyle = style
          fixture.window.traitOverrides.preferredContentSizeCategory = category
          if name != "vertex-running" { fixture.controller.composer.text = "Sprawdź jeszcze aneksy i wypisz, które z nich zmieniają okres wypowiedzenia." }
          settle(fixture)
          let controller = fixture.controller
          XCTAssertEqual(controller.vertexCardSlot.isHidden, !warns, name)
          try write(
            fixture.window, "field-\(name)\(size)-\(theme)",
            views: (controller.collectionView?.visibleCells ?? []) + controller.vertexCardSlot.subviews
              .filter { _ in warns } + [controller.composer])
        }
      }
    }
  }

  func testListPictures() throws {
    try skipWithoutDirectory()
    for (theme, style) in [("dark", UIUserInterfaceStyle.dark), ("light", .light)] {
      for (size, category) in [("", UIContentSizeCategory.large), ("-ax", .accessibilityExtraLarge)] {
        let store = try D.makeStore(messages: 0, state: "waiting-input")
        let rows = [("s1", Self.on), ("s2", Self.off), ("s3", ""), ("s4", #","engine":"codex""#)].enumerated().map { index, row in
          ProjectTreeListTests.summary(row.0, "atlas", minute: index)
            // The first two unread: a read row is dimmed, and the tag with it.
            .replacingOccurrences(of: #""seen":true"#, with: #""seen":\#(index > 1)"#)
            .trimmingCharacters(in: .whitespacesAndNewlines).dropLast() + row.1 + "}"
        }
        try D.frame(store, #"{"type":"sessions-snapshot","sessions":[\#(rows.joined(separator: ","))]}"#, source: .global)
        let navigation = RarogNavigation(prefs: MemoryPreferences())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.overrideUserInterfaceStyle = style
        window.traitOverrides.preferredContentSizeCategory = category
        window.rootViewController = UIHostingController(rootView: NavigationStack {
          SessionListView(store: store, navigation: navigation, memory: ConnectionMemory(), besideDetail: false)
        })
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        ProjectTreeListTests.spin()
        try write(window, "list\(size)-\(theme)", views: [window])
      }
    }
  }

  /// The layer tree, not `drawHierarchy`: the test target has no app host and the screen capture comes out empty. The
  /// glass is drawn without its blur. Rendering the field's glass wipes what the context already holds, so each view
  /// is rendered into an image of its own and drawn at its place on the screen.
  private func write(_ window: UIWindow, _ name: String, views: [UIView]) throws {
    let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
    let layers = views.map { view in
      let origin = view.convert(CGPoint.zero, to: nil)
      return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
        context.cgContext.translateBy(x: origin.x, y: origin.y)
        view.layer.render(in: context.cgContext)
      }
    }
    let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
      Palette.background.resolvedColor(with: window.traitCollection).setFill()
      context.fill(window.bounds)
      for layer in layers { layer.draw(at: .zero) }
    }
    try XCTUnwrap(image.pngData()).write(
      to: URL(filePath: try XCTUnwrap(Self.directory)).appending(path: "\(name).png"))
  }

  private static var directory: String? {
    ProcessInfo.processInfo.environment["RAROG_CARD_SNAPSHOT_DIR"].flatMap { $0.isEmpty ? nil : $0 }
  }

  private func skipWithoutDirectory() throws {
    if Self.directory == nil { throw XCTSkip("RAROG_CARD_SNAPSHOT_DIR not set") }
  }
}
