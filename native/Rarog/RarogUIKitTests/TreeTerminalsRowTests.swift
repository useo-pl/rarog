import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import Synchronization
import SwiftUI
import UIKit
import XCTest

/// The terminals row at the end of an expanded project card on the real list: it says the count and the names, the
/// menu stands under it, and a rename from the menu reaches the row at once through `PATCH /api/term/<id>`.
/// Collapsed, the card has no row. SwiftUI builds no accessibility tree in this hostless test process, so the row is
/// read from the rows the list shows (`RarogNavigation.treeRows`) and the collection's cells, and the menu is opened
/// and its pencil pressed through the navigation's menu state (`RarogNavigation.terminalMenu`), which the row's button
/// and the pencil set; the popover's content is drawn on a window of its own (`stage`). The phone's list on an iPhone,
/// the sidebar beside a screen on an iPad. Pictures of the row and the open menu with
/// `TEST_RUNNER_RAROG_LIST_SNAPSHOT_DIR` (the menu on the glass's Reduce Transparency color, without the blur).
@MainActor
final class TreeTerminalsRowTests: XCTestCase {
  static let project = "/Users/demo/p1"
  static let named = "00000000000000a1"
  static let plain = "00000000000000a2"

  /// The renames the transport received, in order.
  final class RenameLog: Sendable {
    let calls = Mutex<[(id: String, name: String?)]>([])
  }

  @MainActor
  struct Rig {
    let store: RarogStore
    let navigation: RarogNavigation
    let window: UIWindow

    var rows: [ProjectTreeRow] { navigation.treeRows(store.state, openCwd: nil, jumpCwd: nil) }

    /// The index of p1's terminals row in the list and its model; `nil` = the list has none.
    var terminals: (index: Int, model: ProjectTerminalsRowModel)? {
      for (index, row) in rows.enumerated() {
        if case let .terminals(model) = row, model.cwd == TreeTerminalsRowTests.project { return (index, model) }
      }
      return nil
    }

    /// The tree's collection: the one with as many items as the list has rows.
    func list() throws -> UICollectionView {
      let count = rows.count
      return try XCTUnwrap(
        ProjectTreeListTests.views(UICollectionView.self, in: window).first {
          $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) == count
        }, "the tree's collection with \(count) items")
    }

    /// What the window presents over the list: the menu's popover.
    var presented: UIViewController? {
      func top(_ controller: UIViewController?) -> UIViewController? {
        guard let controller else { return nil }
        if let shown = controller.presentedViewController { return top(shown) ?? shown }
        return controller.children.lazy.compactMap { top($0) }.first
      }
      return top(window.rootViewController)
    }
  }

  private func rig(_ log: RenameLog) throws -> Rig {
    let transport = UIKitTransport(onRenameTerminal: { id, name throws(TransportError) in
      log.calls.withLock { $0.append((id, name)) }
      let body = name.map { #"{"id":"\#(id)","name":"\#($0)"}"# } ?? #"{"id":"\#(id)"}"#
      do {
        return try JSONDecoder().decode(TerminalRenameResponse.self, from: Data(body.utf8))
      } catch {
        throw .invalidResponse("rename answer")
      }
    })
    let store = try ProjectTreeListTests.store(transport: transport)
    let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","termEnabled":true}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    let entries = try [(Self.named, 1, "tail", #","name":"bench-logs""#), (Self.plain, 2, "zsh", "")].map { item in
      try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
        {"id":"\#(item.0)","cwd":"\#(Self.project)","live":true,"slot":\#(item.1),"proc":"\#(item.2)",
         "role":"shell"\#(item.3)}
        """#.utf8))
    }
    store.dispatch(.terminals(.loaded(entries, at: Date())))
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let pad = UIDevice.current.userInterfaceIdiom == .pad
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: pad ? 1024 : 402, height: pad ? 768 : 874))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController =
      if pad {
        UIHostingController(rootView: AnyView(NavigationSplitView {
          SessionListView(store: store, navigation: navigation, memory: ConnectionMemory(), besideDetail: true)
        } detail: {
          Color.black
        }))
      } else {
        UIHostingController(rootView: AnyView(NavigationStack {
          SessionListView(store: store, navigation: navigation, memory: ConnectionMemory(), besideDetail: false)
        }))
      }
    window.makeKeyAndVisible()
    ProjectTreeListTests.spin()
    return Rig(store: store, navigation: navigation, window: window)
  }

  /// The row reads "2 terminals" and the labels, the name first, in a cell that keeps the 44 pt target. The menu
  /// opens under it and the row draws open; renaming "bench-logs" to an empty name sends `{"name":null}` and the row
  /// shows the process at once; renaming the plain one shows its new name on the row and on its tab.
  func testRowNamesTerminalsAndMenuRenames() throws {
    let log = RenameLog()
    let rig = try rig(log)
    defer { rig.window.isHidden = true }
    let terminals = try XCTUnwrap(rig.terminals, "the terminals row of the expanded p1 card")
    XCTAssertEqual(terminals.model.spoken, "2 terminale, bench-logs, zsh")
    let list = try rig.list()
    let cell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: terminals.index, section: 0)), "the row's cell")
    XCTAssertGreaterThanOrEqual(cell.frame.height, 44, "the row's target")
    let closed = try ProjectTreeListTests.image(of: list, item: terminals.index)
    try Self.snapshot([rig.window], "terminals-row")

    rig.navigation.terminalMenu = TerminalMenuState(cwd: Self.project)
    ProjectTreeListTests.spin()
    let menu = try XCTUnwrap(rig.presented, "the menu's popover")
    XCTAssertEqual(menu.modalPresentationStyle, .popover, "a popover, also on the phone")
    let popover = try XCTUnwrap(menu.popoverPresentationController)
    let compact = UITraitCollection(horizontalSizeClass: .compact)
    XCTAssertEqual(
      popover.delegate?.adaptivePresentationStyle?(for: popover, traitCollection: compact), UIModalPresentationStyle.none,
      "kept a popover in the compact width, so its platform takes the glass treatment")
    XCTAssertNotEqual(
      try ProjectTreeListTests.image(of: list, item: terminals.index), closed, "the row draws open under its menu")
    let stage = try Self.stage(menu, under: cell, of: rig.window)
    defer { stage.isHidden = true }
    XCTAssertTrue(ProjectTreeListTests.views(RenameTextFieldView.self, in: menu.view).isEmpty, "no field yet")
    XCTAssertEqual(popover.backgroundColor, .clear, "the glass: no system glass or arrow color under it")
    try Self.snapshot([rig.window, stage], "terminals-menu")

    try saveName("", of: Self.named, expecting: "bench-logs", rig)
    XCTAssertEqual(log.calls.withLock { $0.map(\.id) }, [Self.named])
    XCTAssertEqual(log.calls.withLock { $0.first.map { $0.name == nil } }, true, "an empty name clears it")
    XCTAssertNil(rig.store.state.terminals.entry(id: Self.named)?.name)
    XCTAssertEqual(rig.terminals?.model.spoken, "2 terminale, tail, zsh", "the row shows the process at once")
    XCTAssertNotNil(rig.navigation.terminalMenu, "the menu stays after a rename")
    let renamed = try ProjectTreeListTests.image(of: rig.list(), item: terminals.index)

    try saveName("build", of: Self.plain, expecting: "", rig)
    XCTAssertEqual(rig.store.state.terminals.entry(id: Self.plain)?.name, "build")
    XCTAssertEqual(rig.terminals?.model.spoken, "2 terminale, tail, build")
    XCTAssertNotEqual(try ProjectTreeListTests.image(of: rig.list(), item: terminals.index), renamed, "the row redraws")
    let tabs = rig.store.state.projectTabModels(cwd: Self.project, current: nil)
    XCTAssertEqual(tabs.filter { $0.kind == .terminal }.map(\.label), ["tail", "build"], "the tabs take the name")

    let open = try ProjectTreeListTests.image(of: rig.list(), item: terminals.index)
    rig.navigation.terminalMenu = nil
    ProjectTreeListTests.spin()
    XCTAssertNotEqual(try ProjectTreeListTests.image(of: rig.list(), item: terminals.index), open, "closed again")
  }

  /// A collapsed card has no terminals row; expanded again, it comes back.
  func testCollapsedCardHasNoRow() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    XCTAssertNotNil(rig.terminals)
    _ = try rig.list()
    let present = Set(rig.store.state.projectGroups().map(\.cwd))
    XCTAssertTrue(rig.navigation.setProjectsCollapsed([Self.project], collapsed: true, present: present))
    ProjectTreeListTests.spin()
    XCTAssertNil(rig.terminals, "collapsed: no row")
    _ = try rig.list()
    XCTAssertTrue(rig.navigation.setProjectsCollapsed([Self.project], collapsed: false, present: present))
    ProjectTreeListTests.spin()
    XCTAssertNotNil(rig.terminals, "expanded: the row is back")
    _ = try rig.list()
  }

  /// The pencil of terminal `id` opens the field in the menu with the terminal's name (`expecting`); `name` typed in
  /// its place and Return save it.
  private func saveName(_ name: String, of id: String, expecting: String, _ rig: Rig) throws {
    rig.navigation.terminalMenu?.beginRename(id)
    ProjectTreeListTests.spin()
    let menu = try XCTUnwrap(rig.presented, "the menu's popover")
    let field = try XCTUnwrap(ProjectTreeListTests.views(RenameTextFieldView.self, in: menu.view).first, "the field")
    XCTAssertEqual(field.text, expecting, "the field starts with the terminal's name")
    field.text = name
    _ = field.textFieldShouldReturn(field)
    ProjectTreeListTests.spin()
    XCTAssertNil(rig.navigation.terminalMenu?.renaming, "Return ends the edit")
  }

  /// The popover's own content on a window of its own over the list, where the row's popover would stand. This
  /// hostless test process never lays a presented popover out (its view stays out of every window), so the content
  /// the list handed the popover, with the list's own actions, is drawn here: the rename field, Return and the save
  /// are the app's. Behind it the popover glass's color as Reduce Transparency draws it, at the popover's corner.
  static func stage(_ menu: UIViewController, under cell: UIView, of window: UIWindow) throws -> UIWindow {
    let row = cell.convert(cell.bounds, to: window)
    let stage = UIWindow(frame: window.frame)
    stage.overrideUserInterfaceStyle = .dark
    stage.backgroundColor = .clear
    stage.isHidden = false
    let glass = PopoverGlassMaterial(reduceTransparency: true)
    let plate = UIView()
    plate.backgroundColor = Palette.dynamic(
      dark: glass.color.dark, light: glass.color.light, darkAlpha: glass.alpha.dark, lightAlpha: glass.alpha.light)
    plate.layer.cornerRadius = Radius.popover
    plate.layer.cornerCurve = .continuous
    plate.clipsToBounds = true
    let content = try XCTUnwrap(menu.view)
    let host = try XCTUnwrap(menu as? UIHostingController<AnyView>, "the popover hosts the menu")
    let size = host.sizeThatFits(in: CGSize(width: row.width, height: .infinity))
    plate.frame = CGRect(x: row.midX - size.width / 2, y: row.maxY + 4, width: size.width, height: size.height)
    content.frame = plate.bounds
    plate.addSubview(content)
    stage.addSubview(plate)
    ProjectTreeListTests.spin()
    return stage
  }

  /// The windows, one over the other, as PNG into `RAROG_LIST_SNAPSHOT_DIR`, drawn from their layer trees (the test
  /// target has no app host, so a screen capture comes out empty).
  static func snapshot(_ windows: [UIWindow], _ name: String) throws {
    guard let dir = ProcessInfo.processInfo.environment["RAROG_LIST_SNAPSHOT_DIR"], !dir.isEmpty,
      let first = windows.first
    else { return }
    let image = UIGraphicsImageRenderer(bounds: first.bounds).image { context in
      for window in windows { window.layer.render(in: context.cgContext) }
    }
    try XCTUnwrap(image.pngData(), "\(name): PNG").write(to: URL(filePath: dir).appending(path: "\(name).png"))
  }
}
