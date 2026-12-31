import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import Synchronization
import UIKit
import XCTest

/// The Vertex switch on a real `NewSessionSheet`: where it stands, what it takes off the window and gives back, what
/// Launch sends, and Launch while the server no longer starts sessions through Vertex. With `RAROG_CARD_SNAPSHOT_DIR`
/// (`TEST_RUNNER_RAROG_CARD_SNAPSHOT_DIR` for `xcodebuild`) the last test writes the window as PNG in both themes.
/// Owner: Google Vertex.
@MainActor
final class NewSessionVertexViewTests: XCTestCase {
  typealias D = DecisionDockTests
  typealias Screen = InboxScreenTests

  private static let cwd = "/Users/demo/Projects/atlas"
  private static let ready = ["coordination", "vertex-sessions", "vertex"]

  private struct Sent {
    var ordinary: [CreateSessionBody] = []
    var vertex: [CreateVertexSessionBody] = []
  }

  @MainActor
  private final class Rig {
    let store: RarogStore
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let window: UIWindow
    let sent: SentBox

    init(store: RarogStore, window: UIWindow, sent: SentBox) {
      self.store = store
      self.window = window
      self.sent = sent
    }
  }

  private final class SentBox: Sendable {
    let bodies = Mutex(Sent())
    var ordinary: [CreateSessionBody] { bodies.withLock { $0.ordinary } }
    var vertex: [CreateVertexSessionBody] { bodies.withLock { $0.vertex } }
  }

  override func setUp() {
    super.setUp()
    Screen.enableAccessibility()
  }

  private nonisolated static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws(TransportError) -> T {
    do {
      return try JSONDecoder().decode(type, from: Data(json.utf8))
    } catch {
      throw .invalidResponse("\(error)")
    }
  }

  private static func capabilities(_ store: RarogStore, _ names: [String]) throws {
    let list = names.map { "\"\($0)\"" }.joined(separator: ",")
    let json = #"{"version":"1","protocolVersion":3,"serverStartId":"test","capabilities":[\#(list)]}"#
    store.dispatch(.versionProbed(try decode(VersionInfo.self, json)))
  }

  /// The window over project atlas with a model list and one conversation to resume; `failure` answers every start
  /// through Vertex.
  private func rig(
    _ names: [String] = NewSessionVertexViewTests.ready, failure: TransportError? = nil,
    size: CGSize = CGSize(width: 402, height: 874)
  ) throws -> Rig {
    let sent = SentBox()
    var transport = UIKitTransport()
    transport.onModels = { () throws(TransportError) in
      try Self.decode(ModelList.self, #"""
        {"models":[{"value":"opus[1m]","label":"Opus","effortLevels":["low","high","xhigh"],"ultracode":true}]}
        """#)
    }
    transport.onResumable = { _ throws(TransportError) in
      try Self.decode(ResumableList.self, #"""
        {"sessions":[{"engineSessionId":"e1","cwd":"/Users/demo/Projects/atlas","mtime":"2026-10-06T10:00:00.000Z",
          "firstPrompt":"Popraw koszyk","liveInHerdr":false}]}
        """#)
    }
    transport.onCreateSession = { body throws(TransportError) in
      sent.bodies.withLock { $0.ordinary.append(body) }
      return try Self.decode(CreateSessionResponse.self, #"{"sessionId":"plain","state":"starting"}"#)
    }
    transport.onCreateVertexSession = { body throws(TransportError) in
      sent.bodies.withLock { $0.vertex.append(body) }
      if let failure { throw failure }
      return try Self.decode(CreateSessionResponse.self, #"{"sessionId":"vertex","state":"starting"}"#)
    }
    let store = RarogStore(
      transport: transport, rules: MutationRules(),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clientBuild: 1)
    store.dispatch(.loggedIn)
    store.dispatch(.streamOpened(.global, resumedWithCursor: false))
    try D.frame(store, #"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#, source: .global)
    try D.frame(store, #"{"type":"sessions-snapshot","sessions":[]}"#, source: .global)
    try Self.capabilities(store, names)

    let window = UIWindow(frame: CGRect(origin: .zero, size: size))
    let rig = Rig(store: store, window: window, sent: sent)
    let presenter = NewSessionPresenter(navigation: rig.navigation)
    presenter.openNewSession(cwd: Self.cwd)
    window.rootViewController = UIHostingController(rootView: NewSessionSheet(
      store: store, navigation: rig.navigation, presenter: presenter, request: try XCTUnwrap(presenter.request)
    ).environment(rig.navigation))
    window.makeKeyAndVisible()
    waitForModels(rig)
    D.spin(0.3)
    return rig
  }

  /// The model list is in: the menus stand and the ultracode row with them, at most 5 s.
  private func waitForModels(_ rig: Rig) {
    settle { summary(rig)?.contains("Opus") == true }
  }

  /// Until the window shows it, at most 5 s: rows leave with an animation, which a busy machine stretches.
  private func settle(_ shown: () -> Bool) {
    let limit = Date().addingTimeInterval(5)
    repeat { D.spin(0.1) } while !shown() && Date() < limit
  }

  /// The form's scroll view gives the test process no accessibility elements, so its rows are read as UIKit views: the
  /// switches from the top (Vertex is the first where it stands) and the menu pills.
  private func switches(_ rig: Rig) -> [UISwitch] {
    D.views(of: UISwitch.self, in: rig.window)
      .sorted { $0.convert(CGPoint.zero, to: nil).y < $1.convert(CGPoint.zero, to: nil).y }
  }

  private func menus(_ rig: Rig) -> Int {
    D.views(of: UIButton.self, in: rig.window).filter { $0.menu != nil || $0.showsMenuAsPrimaryAction }.count
  }

  /// The switch's handlers are called straight: `sendActions` goes through the application, which this target has not.
  /// `leaving` is how many switches the window has after it.
  private func flipVertex(_ rig: Rig, leaving count: Int = 1) throws {
    let pills = menus(rig)
    let control = try XCTUnwrap(switches(rig).first, "the Vertex switch")
    control.setOn(!control.isOn, animated: false)
    var handled = false
    control.enumerateEventHandlers { action, target, event, _ in
      guard event.contains(.valueChanged) else { return }
      if let action {
        control.sendAction(action)
        handled = true
      } else if let target, let object = target.0 as? NSObject {
        _ = object.perform(target.1, with: control)
        handled = true
      }
    }
    XCTAssertTrue(handled, "the switch reports its change")
    D.spin(0.6)
    settle { switches(rig).count == count && menus(rig) != pills }
  }

  private func launch(_ rig: Rig) throws {
    try Screen.activate("newSession.launch", in: rig.window)
    D.spin(0.3)
  }

  private func summary(_ rig: Rig) -> String? {
    Screen.element("newSession.launchSummary", in: rig.window)?.accessibilityLabel
  }

  private func launchDisabled(_ rig: Rig) throws -> Bool {
    try XCTUnwrap(Screen.element("newSession.launch", in: rig.window)).accessibilityTraits.contains(.notEnabled)
  }

  // MARK: - The switch

  func testNoSwitchWithoutTheCapability() throws {
    for names in [["coordination"], ["coordination", "vertex-sessions"]] {
      let rig = try rig(names)
      defer { rig.window.isHidden = true }
      XCTAssertEqual(switches(rig).count, 2, "\(names): ultracode and Coordinator")
      XCTAssertEqual(summary(rig), "atlas · Auto · Opus · xhigh", "\(names)")
    }
  }

  func testSwitchHidesWhatVertexDecidesAndGivesItBack() throws {
    let rig = try rig()
    defer { rig.window.isHidden = true }
    XCTAssertEqual(switches(rig).map(\.isOn), [false, false, false], "off at every opening")
    let pills = menus(rig)
    let before = summary(rig)

    try flipVertex(rig)
    XCTAssertEqual(switches(rig).map(\.isOn), [true], "no ultracode and no Coordinator")
    XCTAssertEqual(menus(rig), pills - 1, "no model, effort stays")
    XCTAssertEqual(summary(rig), "atlas · Vertex · Auto · xhigh")

    try flipVertex(rig, leaving: 3)
    XCTAssertEqual(switches(rig).map(\.isOn), [false, false, false])
    XCTAssertEqual(menus(rig), pills)
    XCTAssertEqual(summary(rig), before)
  }

  // MARK: - Launch

  func testLaunchGoesToVertexAndIsNotRemembered() throws {
    let rig = try rig()
    defer { rig.window.isHidden = true }
    try flipVertex(rig)
    try launch(rig)
    XCTAssertEqual(rig.sent.vertex, [CreateVertexSessionBody(cwd: Self.cwd, permissionMode: .auto, effort: .xhigh)])
    XCTAssertEqual(rig.sent.ordinary, [])
    XCTAssertEqual(rig.navigation.newSessionDefaults, NewSessionDefaults())
    XCTAssertEqual(rig.navigation.detail, .session("vertex"))
  }

  func testRefusedLaunchStaysOnVertex() throws {
    let failures: [TransportError] = [
      .http(APIFailure(status: 409, code: "bad-state", message: "Nie.")), .http(APIFailure(status: 404)),
      .offline(.notConnectedToInternet),
    ]
    for failure in failures {
      let rig = try rig(failure: failure)
      defer { rig.window.isHidden = true }
      try flipVertex(rig)
      for attempt in 1...2 {
        try launch(rig)
        XCTAssertEqual(rig.sent.vertex.count, attempt, "\(failure)")
      }
      XCTAssertEqual(rig.sent.ordinary, [], "\(failure)")
      XCTAssertEqual(switches(rig).map(\.isOn), [true], "\(failure)")
      XCTAssertNotNil(rig.navigation.sheet, "\(failure): the window stays")
    }
  }

  func testLostCapabilityBlocksLaunchUntilThePersonDecides() throws {
    let rig = try rig()
    defer { rig.window.isHidden = true }
    try flipVertex(rig)
    XCTAssertFalse(try launchDisabled(rig))

    try Self.capabilities(rig.store, ["coordination", "vertex-sessions"])
    D.spin(0.5)
    XCTAssertEqual(switches(rig).map(\.isOn), [true], "the switch does not turn itself off")
    XCTAssertTrue(try launchDisabled(rig))

    try flipVertex(rig, leaving: 2)
    XCTAssertEqual(switches(rig).count, 2, "turned off, it is gone with the capability")
    XCTAssertFalse(try launchDisabled(rig))
    try launch(rig)
    XCTAssertEqual(
      rig.sent.ordinary, [CreateSessionBody(cwd: Self.cwd, permissionMode: .auto, model: "opus[1m]", effort: .xhigh)])
    XCTAssertEqual(rig.sent.vertex, [])
  }

  // MARK: - Pictures

  func testPictures() throws {
    guard let directory = ProcessInfo.processInfo.environment["RAROG_CARD_SNAPSHOT_DIR"], !directory.isEmpty else {
      throw XCTSkip("RAROG_CARD_SNAPSHOT_DIR not set")
    }
    for (theme, style) in [("dark", UIUserInterfaceStyle.dark), ("light", .light)] {
      for (size, category) in [("", UIContentSizeCategory.large), ("-ax", .accessibilityExtraLarge)] {
        for name in ["none", "off", "on", "blocked"] {
          let rig = try rig(name == "none" ? ["coordination"] : Self.ready)
          defer { rig.window.isHidden = true }
          rig.window.overrideUserInterfaceStyle = style
          rig.window.traitOverrides.preferredContentSizeCategory = category
          D.spin(0.4)
          if name == "on" || name == "blocked" { try flipVertex(rig) }
          if name == "blocked" { try Self.capabilities(rig.store, ["coordination", "vertex-sessions"]) }
          D.spin(0.8)
          try XCTUnwrap(Screen.image(rig.window)).write(
            to: URL(filePath: directory).appending(path: "window-\(name)\(size)-\(theme).png"))
        }
      }
    }
  }
}
