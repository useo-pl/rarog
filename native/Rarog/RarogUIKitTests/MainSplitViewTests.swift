import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import Synchronization
import SwiftUI
import UIKit
import XCTest

/// The real split view (`MainSplitView`) in a phone window with trait overrides. A list the owner hid and the session
/// on screen survive the size classes the system flips for its snapshot while the app is in the background, and a
/// compact transient while the app is active (a fold): each collapse to the stack writes the list as shown, and that
/// write stored as the owner's choice brought the list back. The owner's own writes still count: the edge gesture at
/// a stable compact height (a phone in landscape). Each case checks the stored choice, the route and what the split
/// view lays out. Those cases stand at a column's width (840 pt and wider); narrower, a phone at regular size classes
/// and every compact width get the drawer (`ListPlacement`), which the last cases and
/// `MainSplitViewTests+NarrowWidth.swift` check.
@MainActor
final class MainSplitViewTests: XCTestCase {
  /// The background snapshot flips the width to compact and back.
  func testBackgroundCompactWidthFlipKeepsHiddenListAndSession() throws {
    let rig = try Rig(width: 900, height: 950, listHidden: true)
    defer { rig.close() }

    rig.app.active = false
    rig.flip(horizontal: .compact, vertical: .regular)
    rig.flip(horizontal: .regular, vertical: .regular)
    rig.app.active = true
    rig.spin()

    rig.assertHiddenWithSession()
  }

  /// The background snapshot flips the height to compact and back.
  func testBackgroundCompactHeightFlipKeepsHiddenListAndSession() throws {
    let rig = try Rig(width: 900, height: 950, listHidden: true)
    defer { rig.close() }

    rig.app.active = false
    rig.flip(horizontal: .regular, vertical: .compact)
    rig.flip(horizontal: .regular, vertical: .regular)
    rig.app.active = true
    rig.spin()

    rig.assertHiddenWithSession()
  }

  /// A fold passes through both size classes compact while the app is active.
  func testBothCompactTransientWhileActiveKeepsHiddenList() throws {
    let rig = try Rig(width: 900, height: 950, listHidden: true)
    defer { rig.close() }

    rig.flip(horizontal: .compact, vertical: .compact)
    rig.flip(horizontal: .regular, vertical: .regular)

    rig.assertHiddenWithSession()
  }

  /// A regular width at a stable compact height: the split view's own hide (the owner's edge gesture) is stored.
  func testEdgeGestureAtStableCompactHeightIsStored() throws {
    let rig = try Rig(width: 900, height: 400, vertical: .compact)
    defer { rig.close() }
    rig.navigation.selectSession("a")
    rig.spin()
    guard case .beside = rig.layout?.list else {
      return XCTFail("the list stands beside: \(String(describing: rig.layout?.line))")
    }

    try XCTUnwrap(rig.split, "the split view").hide(.primary)
    rig.spin()

    XCTAssertTrue(rig.navigation.listCollapsed, "the split view's hide is the owner's choice")
    XCTAssertTrue(rig.prefs.bool(forKey: NavigationPreferences.listCollapsed), "and it is stored")
    XCTAssertEqual(rig.layout?.list, .hidden)
  }

  /// An unfolded phone in portrait: the split view stands at the session alone and the list is a drawer over it, closed
  /// when a session opens; the toggle opens it at the column's width over the full-width session and closes it, and
  /// the stored choice of the column stays as it was.
  func testNarrowRegularPhoneOpensListAsDrawer() throws {
    let rig = try Rig(width: 669, height: 951)
    defer { rig.close() }
    XCTAssertEqual(rig.layout?.list, .full, "no session: the list fills the window")
    rig.navigation.selectSession("a")
    rig.spin()
    XCTAssertEqual(rig.navigation.listPlacement, .drawer)
    XCTAssertEqual(rig.layout?.list, .hidden, "a session opens with the drawer closed")
    XCTAssertEqual(rig.layout?.bar, 669, "the session takes the whole width")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(rig.layout?.list, .drawer(320), "the drawer at the column's width")
    XCTAssertEqual(rig.layout?.bar, 669, "over the session, which keeps its width")

    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(rig.layout?.list, .hidden)
    XCTAssertFalse(rig.navigation.listCollapsed, "the drawer does not write the column's stored choice")
  }

  /// A rename begun in the open drawer ends when the drawer closes, as Esc ends it: the field leaves the hidden list
  /// and gives up the keyboard, and a later Return sends nothing. The list keeps its collection. An agent's row closed
  /// with the toggle, a terminal's row with the toggle and with the window leaving the drawer.
  func testClosingTheDrawerEndsARenameInIt() throws {
    let sends = Calls(), renames = Calls()
    var transport = UIKitTransport()
    transport.onSend = { id, _ throws(TransportError) in
      sends.ids.withLock { $0.append(id) }
      return nil
    }
    transport.onRenameTerminal = { id, _ throws(TransportError) in
      renames.ids.withLock { $0.append(id) }
      throw .invalidResponse("rename answer")
    }
    let rig = try Rig(width: 669, height: 951, transport: transport)
    defer { rig.close() }
    let cwd = "/Users/demo/atlas", terminal = "00000000000000a1"
    let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","termEnabled":true}"#
    rig.store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    let entry = try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
      {"id":"\#(terminal)","cwd":"\#(cwd)","live":true,"slot":1,"proc":"zsh","role":"shell"}
      """#.utf8))
    rig.store.dispatch(.terminals(.loaded([entry], at: Date())))
    // An idle session takes no message, so its row offers no rename; one waiting for input does.
    try Rig.frame(rig.store, #"""
      {"type":"sessions-snapshot","sessions":[{"id":"a","cwd":"\#(cwd)","title":"atlas",
       "label":"session a","state":"waiting-input","seen":true,"stateSince":"2026-10-06T10:00:00.000Z",
       "createdAt":"2026-10-06T09:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
      """#)
    rig.navigation.selectSession("a")
    rig.spin()
    let fields = { ProjectTreeListTests.views(RenameTextFieldView.self, in: rig.window) }

    // An agent's row, the drawer closed with the toggle.
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(rig.layout?.list, .drawer(320))
    let click = try XCTUnwrap(
      ProjectTreeListTests.views(RenameDoubleClickView.self, in: rig.window).first, "the agent row's double click")
    click.onDoubleClick?()
    rig.spin()
    let field = try XCTUnwrap(fields().first, "the agent's rename field")
    XCTAssertTrue(field.isFirstResponder, "the field takes the focus")
    let list = try XCTUnwrap(collection(holding: field), "the list's collection")
    rig.navigation.toggleList()
    rig.spin()
    XCTAssertEqual(rig.layout?.list, .hidden)
    XCTAssertFalse(fields().contains(where: \.isFirstResponder), "no field keeps the focus in the hidden list")
    field.text = "renamed"
    _ = field.textFieldShouldReturn(field)
    rig.spin()
    XCTAssertEqual(sends.ids.withLock { $0 }, [], "Return in the field of the closed drawer sends nothing")
    XCTAssertTrue(ProjectTreeListTests.views(UICollectionView.self, in: rig.window).contains { $0 === list },
      "the list keeps its collection")

    // A terminal's row: the drawer closed with the toggle, then the window leaving the drawer.
    for leave in [false, true] {
      renames.ids.withLock { $0.removeAll() }
      rig.navigation.toggleList()
      rig.spin()
      XCTAssertEqual(rig.layout?.list, .drawer(320))
      rig.navigation.terminalMenu = TerminalMenuState(cwd: cwd)
      rig.navigation.terminalMenu?.beginRename(terminal)
      rig.spin()
      let field = try XCTUnwrap(fields().first(where: \.isFirstResponder), "\(leave): the terminal's focused field")
      if leave {
        rig.resize(width: 900, height: 951, horizontal: .regular, vertical: .regular)
        XCTAssertEqual(rig.navigation.listPlacement, .column)
      } else {
        rig.navigation.toggleList()
        rig.spin()
        XCTAssertEqual(rig.layout?.list, .hidden)
      }
      XCTAssertNil(rig.navigation.terminalMenu?.renaming, "\(leave): the edit ended")
      XCTAssertFalse(fields().contains(where: \.isFirstResponder), "\(leave): no field keeps the focus")
      field.text = "renamed"
      _ = field.textFieldShouldReturn(field)
      rig.spin()
      XCTAssertEqual(renames.ids.withLock { $0 }, [], "\(leave): Return sends nothing")
    }
  }

  /// The ids a transport route received, in order.
  final class Calls: Sendable {
    let ids = Mutex<[String]>([])
  }

  /// The collection view `view` stands in.
  private func collection(holding view: UIView) -> UICollectionView? {
    var next = view.superview
    while let current = next {
      if let collection = current as? UICollectionView { return collection }
      next = current.superview
    }
    return nil
  }

  /// The same phone at a column's width (unfolded in landscape) and an iPad at the drawer's width keep the column.
  func testColumnWhereTheWindowOrDeviceDoesNotTakeTheDrawer() throws {
    let phone = try Rig(width: 900, height: 600)
    phone.navigation.selectSession("a")
    phone.spin()
    XCTAssertEqual(phone.navigation.listPlacement, .column)
    guard case .beside = phone.layout?.list else {
      phone.close()
      return XCTFail("the list stands beside: \(String(describing: phone.layout?.line))")
    }
    phone.close()

    let pad = try Rig(width: 669, height: 951, phone: false)
    defer { pad.close() }
    pad.navigation.selectSession("a")
    pad.spin()
    XCTAssertEqual(pad.navigation.listPlacement, .column)
  }

  /// Whether the app counts as active for the split view's writes; the test flips it.
  @MainActor
  final class AppActivity {
    var active = true
  }

  @MainActor
  struct Rig {
    let store: RarogStore
    let navigation: RarogNavigation
    let prefs: MemoryPreferences
    let window: UIWindow
    let app = AppActivity()
    /// The app's toasts, as the root view reads them from its environment.
    let toasts = ToastCenter()
    /// The session search window over the split view, as the root view hosts it.
    let search = SessionSearch()

    /// `listHidden`: the app starts with the list hidden and session `a` open, as after a relaunch. `prefs`: the
    /// device preferences, shared by a second rig as a relaunch. `reduceMotion`: the system's Reduce Motion.
    /// `voice`: the dictation's services of the session screens (`nil`: the app's own). `activeScene`: the views read
    /// an active scene (the test host's window has no scene, so SwiftUI's views see none otherwise).
    /// `terminalSurfaces`: the terminal screens' surfaces (`nil`: a terminal screen says it is unavailable).
    init(
      width: CGFloat, height: CGFloat, horizontal: UIUserInterfaceSizeClass = .regular,
      vertical: UIUserInterfaceSizeClass = .regular, listHidden: Bool = false, phone: Bool = true,
      transport: UIKitTransport = UIKitTransport(), prefs: MemoryPreferences = MemoryPreferences(),
      reduceMotion: Bool = false, voice: VoiceServices? = nil, activeScene: Bool = false,
      terminalSurfaces: TerminalSurfaceFactory? = nil
    ) throws {
      self.prefs = prefs
      if listHidden { prefs.set(true, forKey: NavigationPreferences.listCollapsed) }
      navigation = RarogNavigation(prefs: prefs)
      store = RarogStore(
        transport: transport, rules: MutationRules(),
        outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clientBuild: 1)
      store.dispatch(.loggedIn)
      store.dispatch(.streamOpened(.global, resumedWithCursor: false))
      try Self.frame(store, #"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#)
      try Self.frame(store, #"""
        {"type":"sessions-snapshot","sessions":[{"id":"a","cwd":"/Users/demo/atlas","title":"atlas",
         "label":"session a","state":"idle","seen":true,"stateSince":"2026-10-06T10:00:00.000Z",
         "createdAt":"2026-10-06T09:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
        """#)
      if listHidden { navigation.selectSession("a") }
      window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
      window.traitOverrides.horizontalSizeClass = horizontal
      window.traitOverrides.verticalSizeClass = vertical
      let app = app
      let host = window
      let search = search
      window.rootViewController = UIHostingController(rootView: MainSplitView(
        store: store, navigation: navigation, memory: ConnectionMemory(),
        transcriptLink: TranscriptConnectionMemory(), drafts: ComposerDrafts(), appIsActive: { app.active },
        phone: phone
      ).modifier(SessionSearchHost(store: store, navigation: navigation, search: search))
        .environment(navigation).environment(toasts).environment(search)
        .environment(\._accessibilityReduceMotion, reduceMotion)
        .environment(\.voiceServices, voice)
        .environment(\.terminalSurfaceFactory, terminalSurfaces)
        .environment(\.firstResponderLookup, { [weak host] in host.flatMap(MainSplitViewTests.keyHolder(in:)) })
        .transformEnvironment(\.scenePhase) { if activeScene { $0 = .active } })
      window.makeKeyAndVisible()
      spin()
      if listHidden { XCTAssertEqual(layout?.list, .hidden, "the list starts hidden") }
    }

    func close() { window.isHidden = true }

    func spin() {
      for _ in 0..<6 { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
    }

    func flip(horizontal: UIUserInterfaceSizeClass, vertical: UIUserInterfaceSizeClass) {
      window.traitOverrides.horizontalSizeClass = horizontal
      window.traitOverrides.verticalSizeClass = vertical
      spin()
    }

    /// The window as a fold, an unfold or a turn leaves it: its size and both size classes.
    func resize(
      width: CGFloat, height: CGFloat, horizontal: UIUserInterfaceSizeClass, vertical: UIUserInterfaceSizeClass
    ) {
      window.frame = CGRect(x: 0, y: 0, width: width, height: height)
      window.traitOverrides.horizontalSizeClass = horizontal
      window.traitOverrides.verticalSizeClass = vertical
      window.layoutIfNeeded()
      spin()
    }

    /// The session screen in the window.
    var session: SessionViewController? {
      Self.controllers(window.rootViewController).compactMap { $0 as? SessionViewController }.first
    }

    func assertHiddenWithSession(file: StaticString = #filePath, line: UInt = #line) {
      XCTAssertEqual(navigation.detail, .session("a"), "the session stays open", file: file, line: line)
      XCTAssertTrue(navigation.listCollapsed, "the list stays hidden", file: file, line: line)
      XCTAssertTrue(
        prefs.bool(forKey: NavigationPreferences.listCollapsed), "the stored choice stays", file: file, line: line)
      XCTAssertEqual(layout?.list, .hidden, "the split view lays the list out hidden", file: file, line: line)
      XCTAssertNotNil(layout?.bar, "the session column stands", file: file, line: line)
    }

    /// The layout line as the app writes it: the split view's columns, and the list the root view draws where it is
    /// a drawer (the probe's input).
    var layout: LayoutTrace? {
      LayoutTraceProbeView.snapshot(window: window, splitWidth: window.bounds.width, drawn: probe?.drawn)
    }

    private var probe: LayoutTraceProbeView? {
      var views: [UIView] = [window]
      while let view = views.popLast() {
        if let probe = view as? LayoutTraceProbeView { return probe }
        views.append(contentsOf: view.subviews)
      }
      return nil
    }

    var split: UISplitViewController? {
      Self.controllers(window.rootViewController).compactMap { $0 as? UISplitViewController }.first
    }

    var stack: UINavigationController? {
      Self.controllers(window.rootViewController).compactMap { $0 as? UINavigationController }
        .max { $0.viewControllers.count < $1.viewControllers.count }
    }

    private static func controllers(_ controller: UIViewController?) -> [UIViewController] {
      guard let controller else { return [] }
      return [controller] + controller.children.flatMap { controllers($0) }
    }

    static func frame(_ store: RarogStore, _ json: String) throws {
      let event = try EventDecoder.decode(Data(json.utf8)).get().event
      store.dispatch(.frame(event, source: .global, cursor: nil))
    }
  }
}
