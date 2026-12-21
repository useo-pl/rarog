import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import Synchronization
import SwiftUI
import UIKit
import XCTest

/// The terminals row at the end of an expanded project card on the real list: it says the count and the names, a tap
/// unfolds the terminals under it as rows of the card (no popover), and a rename from a terminal's row reaches the row
/// at once through `PATCH /api/term/<id>`. Collapsed, the card has no row and its terminals fold. SwiftUI builds no
/// accessibility tree in this hostless test process, so the rows are read from the rows the list shows
/// (`RarogNavigation.treeRows`) and the collection's cells; the terminals unfold as the row's button unfolds them
/// (`ProjectTreeRows.toggleTerminals`), and a rename begins through the navigation's state
/// (`RarogNavigation.terminalMenu`). The phone's list on an iPhone, the sidebar beside a screen on an iPad. Pictures of
/// the row and the unfolded terminals with `TEST_RUNNER_RAROG_LIST_SNAPSHOT_DIR`.
@MainActor
final class TreeTerminalsRowTests: XCTestCase {
  static let project = "/Users/demo/p1"
  static let named = "00000000000000a1"
  static let plain = "00000000000000a2"
  static let added = "00000000000000a3"
  /// The card under p1's, and its one terminal.
  static let next = "/Users/demo/p2"
  static let nextTerminal = "00000000000000b1"

  /// The renames the transport received, in order.
  final class RenameLog: Sendable {
    let calls = Mutex<[(id: String, name: String?)]>([])
  }

  /// The terminal closes the transport received, in order; `refusal` answers them instead of a success, and `hold`, when
  /// given, keeps each one waiting until the test releases it.
  final class CloseLog: Sendable {
    let ids = Mutex<[String]>([])
    let refusal = Mutex<TransportError?>(nil)
    let hold: CloseHold?

    init(hold: CloseHold? = nil) {
      self.hold = hold
    }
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

    /// The rows the list has under terminals rows now.
    var unfolded: [ProjectTreeID] { rows.filter(\.isUnfoldedTerminal).map(\.id) }

    /// The tree's collection: the one with as many items as the list has rows.
    func list() throws -> UICollectionView {
      let count = rows.count
      return try XCTUnwrap(
        ProjectTreeListTests.views(UICollectionView.self, in: window).first {
          $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) == count
        }, "the tree's collection with \(count) items")
    }

    /// The terminals row's cell.
    func cell() throws -> UICollectionViewCell {
      try cell(.terminals(TreeTerminalsRowTests.project))
    }

    /// The cell of row `id`.
    func cell(_ id: ProjectTreeID) throws -> UICollectionViewCell {
      let index = try XCTUnwrap(rows.firstIndex { $0.id == id }, "\(id) among the list's rows")
      return try XCTUnwrap(list().cellForItem(at: IndexPath(item: index, section: 0)), "\(id): its cell")
    }

    /// The rename fields standing in the list.
    /// The rename fields standing in the cells of the list's rows on screen.
    func fields() throws -> [RenameTextFieldView] {
      let list = try list()
      return list.indexPathsForVisibleItems.compactMap { list.cellForItem(at: $0) }.flatMap {
        ProjectTreeListTests.views(RenameTextFieldView.self, in: $0)
      }
    }

    /// Every rename field in the collection, also in cells it keeps for reuse.
    func allFields() throws -> [RenameTextFieldView] {
      ProjectTreeListTests.views(RenameTextFieldView.self, in: try list())
    }

    /// What the window presents over the list; `nil` = nothing.
    var presented: UIViewController? {
      func top(_ controller: UIViewController?) -> UIViewController? {
        guard let controller else { return nil }
        if let shown = controller.presentedViewController { return top(shown) ?? shown }
        return controller.children.lazy.compactMap { top($0) }.first
      }
      return top(window.rootViewController)
    }

    /// The server's terminal list now: p1's shell terminals as `(id, slot, proc, name JSON)`, and p2's beside them.
    func load(_ items: [(String, Int, String, String)], next: [(String, Int, String, String)] = []) throws {
      let entries = try [(TreeTerminalsRowTests.project, items), (TreeTerminalsRowTests.next, next)].flatMap {
        cwd, items in
        try items.map { item in
          try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
            {"id":"\#(item.0)","cwd":"\#(cwd)","live":true,"slot":\#(item.1),
             "proc":"\#(item.2)","role":"shell"\#(item.3)}
            """#.utf8))
        }
      }
      store.dispatch(.terminals(.loaded(entries, at: Date())))
      ProjectTreeListTests.spin()
    }
  }

  static let two = [(named, 1, "tail", #","name":"bench-logs""#), (plain, 2, "zsh", "")]

  /// The rows p1's terminals row unfolds, in order.
  static let unfolded: [ProjectTreeID] =
    [.terminal(named), .terminal(plain), .newTerminal(project)]

  private func rig(_ log: RenameLog, closes: CloseLog = CloseLog()) throws -> Rig {
    var transport = UIKitTransport(onRenameTerminal: { id, name throws(TransportError) in
      log.calls.withLock { $0.append((id, name)) }
      let body = name.map { #"{"id":"\#(id)","name":"\#($0)"}"# } ?? #"{"id":"\#(id)"}"#
      do {
        return try JSONDecoder().decode(TerminalRenameResponse.self, from: Data(body.utf8))
      } catch {
        throw .invalidResponse("rename answer")
      }
    })
    transport.onCloseTerminal = { id throws(TransportError) in
      closes.ids.withLock { $0.append(id) }
      if let hold = closes.hold { await hold.pause(id) }
      if let refusal = closes.refusal.withLock({ $0 }) { throw refusal }
    }
    let store = try ProjectTreeListTests.store(transport: transport)
    let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","termEnabled":true}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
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
    let rig = Rig(store: store, navigation: navigation, window: window)
    try rig.load(Self.two)
    return rig
  }

  /// VoiceOver hears whether the row stands unfolded as the value of a disclosure control, never as a selection: the
  /// row alone in a window, folded and unfolded.
  func testRowSaysUnfoldedAsValueNotSelection() throws {
    InboxScreenTests.enableAccessibility()
    let entry = try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
      {"id":"\#(Self.named)","cwd":"\#(Self.project)","live":true,"slot":1,"proc":"zsh","role":"shell"}
      """#.utf8))
    let model = ProjectTerminalsRowModel(cwd: Self.project, project: "p1", entries: [entry])
    for (open, value) in [(false, UICopy.disclosureCollapsed), (true, UICopy.disclosureExpanded)] {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 200))
      defer { window.isHidden = true }
      window.overrideUserInterfaceStyle = .dark
      window.rootViewController = UIHostingController(rootView: AnyView(TreeTerminalsRow(model: model, open: open) {}))
      window.makeKeyAndVisible()
      AppFontTests.settle(window)
      InboxScreenTests.spin()
      let row = try XCTUnwrap(InboxScreenTests.element("tree.terminals.p1", in: window), "open: \(open)")
      XCTAssertEqual(row.accessibilityValue, value, "open: \(open)")
      XCTAssertTrue(row.accessibilityTraits.contains(.button), "open: \(open)")
      XCTAssertFalse(row.accessibilityTraits.contains(.selected), "open: \(open): no selection")
    }
  }

  /// The tap on the terminals row of the card `cwd`, as its button makes it, with motion; the list at rest after it.
  private func tapRow(_ rig: Rig, _ cwd: String = project) {
    toggle(rig, cwd)
    ProjectTreeListTests.spin()
  }

  /// The tap alone: the list animates after it.
  private func toggle(_ rig: Rig, _ cwd: String = project) {
    ProjectTreeRows.toggleTerminals(
      cwd, navigation: rig.navigation, store: rig.store, anchor: TreeListAnchor(), reduceMotion: false)
  }

  /// The row reads "2 terminals" and the labels, the name first, in a cell that keeps the 44 pt target. A tap unfolds
  /// the two terminals and "New terminal" under it, each a list row of its own with the 44 pt target, the terminals
  /// row keeping its cell, with nothing presented over the list; renaming "bench-logs" to an empty name in its row
  /// sends `{"name":null}` and the row shows the process at once; renaming the plain one shows its new name on the row
  /// and on its tab. A second tap folds them: the row stands alone again.
  func testRowUnfoldsTerminalsInCardAndRenames() throws {
    let log = RenameLog()
    let rig = try rig(log)
    defer { rig.window.isHidden = true }
    let terminals = try XCTUnwrap(rig.terminals, "the terminals row of the expanded p1 card")
    XCTAssertEqual(terminals.model.spoken, "2 terminale, bench-logs, zsh")
    let folded = try rig.cell().frame.height
    XCTAssertGreaterThanOrEqual(folded, 44, "the row's target")
    let closed = try ProjectTreeListTests.image(of: rig.list(), item: terminals.index)
    try Self.snapshot(rig.window, "terminals-row")

    tapRow(rig)
    XCTAssertNil(rig.presented, "unfolded inside the card, no popover over the list")
    XCTAssertEqual(rig.unfolded, Self.unfolded, "the terminals and New Terminal under the row")
    XCTAssertEqual(try rig.list().numberOfItems(inSection: 0), rig.rows.count, "each a row of the list")
    for id in Self.unfolded {
      XCTAssertGreaterThanOrEqual(try rig.cell(id).frame.height, 44 - 0.5, "\(id): its own cell, the 44 pt target")
    }
    XCTAssertEqual(try rig.cell().frame.height, folded, accuracy: 0.5, "the terminals row keeps its cell")
    XCTAssertNotEqual(
      try ProjectTreeListTests.image(of: rig.list(), item: terminals.index), closed, "the row draws unfolded")
    XCTAssertTrue(try rig.fields().isEmpty, "no field yet")
    try Self.snapshot(rig.window, "terminals-section")

    try saveName("", of: Self.named, expecting: "bench-logs", rig)
    XCTAssertEqual(log.calls.withLock { $0.map(\.id) }, [Self.named])
    XCTAssertEqual(log.calls.withLock { $0.first.map { $0.name == nil } }, true, "an empty name clears it")
    XCTAssertNil(rig.store.state.terminals.entry(id: Self.named)?.name)
    XCTAssertEqual(rig.terminals?.model.spoken, "2 terminale, tail, zsh", "the row shows the process at once")
    XCTAssertNotNil(rig.navigation.terminalMenu, "the terminals stay unfolded after a rename")
    let renamed = try ProjectTreeListTests.image(of: rig.list(), item: terminals.index)

    try saveName("build", of: Self.plain, expecting: "", rig)
    XCTAssertEqual(rig.store.state.terminals.entry(id: Self.plain)?.name, "build")
    XCTAssertEqual(rig.terminals?.model.spoken, "2 terminale, tail, build")
    XCTAssertNotEqual(try ProjectTreeListTests.image(of: rig.list(), item: terminals.index), renamed, "the row redraws")
    let tabs = rig.store.state.projectTabModels(cwd: Self.project, current: nil)
    XCTAssertEqual(tabs.filter { $0.kind == .terminal }.map(\.label), ["tail", "build"], "the tabs take the name")

    tapRow(rig)
    XCTAssertNil(rig.navigation.terminalMenu, "the second tap folds")
    XCTAssertEqual(rig.unfolded, [], "folded: the row alone again")
    XCTAssertEqual(try rig.list().numberOfItems(inSection: 0), rig.rows.count)
  }

  /// The server's list changes under the unfolded terminals: a new terminal takes its row, and the terminal being
  /// renamed going away takes its row and the field with it, the terminals staying unfolded.
  func testListChangesUnderUnfoldedTerminals() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    tapRow(rig)
    try rig.load(Self.two + [(Self.added, 3, "htop", "")])
    XCTAssertEqual(rig.terminals?.model.entries.count, 3)
    XCTAssertGreaterThanOrEqual(try rig.cell(.terminal(Self.added)).frame.height, 44 - 0.5, "the new terminal's row")

    rig.navigation.terminalMenu?.beginRename(Self.plain)
    ProjectTreeListTests.spin()
    XCTAssertEqual(try rig.fields().count, 1, "the plain terminal's row is the field")
    try rig.load([Self.two[0], (Self.added, 3, "htop", "")])
    XCTAssertTrue(try rig.fields().isEmpty, "its terminal gone: no field")
    XCTAssertNil(rig.navigation.terminalMenu?.renaming, "the edit ended")
    XCTAssertEqual(rig.navigation.terminalMenu?.cwd, Self.project, "the terminals stay unfolded")
    XCTAssertFalse(rig.unfolded.contains(.terminal(Self.plain)), "its row went")
    XCTAssertEqual(try rig.list().numberOfItems(inSection: 0), rig.rows.count)
  }

  /// The terminal being renamed becomes the project's first terminal when the one above it goes: its row now leads the
  /// group for the reader, and the field, with the name typed so far, stays the same field.
  func testRenamedTerminalKeepsDraftWhenItBecomesFirst() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    tapRow(rig)
    rig.navigation.terminalMenu?.beginRename(Self.plain)
    ProjectTreeListTests.spin()
    let field = try XCTUnwrap(rig.fields().first, "the plain terminal's field")
    field.text = "draft"
    try rig.load([Self.two[1]])
    XCTAssertEqual(rig.navigation.terminalMenu?.renaming?.id, Self.plain, "the edit goes on")
    let after = try XCTUnwrap(rig.fields().first, "the field stays")
    XCTAssertTrue(after === field, "the same field, not a new one")
    XCTAssertEqual(after.text, "draft", "the name typed so far stays")
  }

  /// A collapsed card has no terminals row and folds its terminals; expanded again, the row comes back folded.
  func testCollapsedCardFoldsTerminals() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    tapRow(rig)
    let folded = try XCTUnwrap(rig.terminals).index
    XCTAssertNotNil(rig.navigation.terminalMenu)
    ProjectTreeRows.toggle(
      [Self.project], collapse: true, gesture: .project, navigation: rig.navigation, store: rig.store,
      anchor: TreeListAnchor(), reduceMotion: true)
    ProjectTreeListTests.spin()
    XCTAssertNil(rig.terminals, "collapsed: no row")
    XCTAssertEqual(rig.unfolded, [], "and none of its terminals")
    XCTAssertNil(rig.navigation.terminalMenu, "the terminals fold with their card")
    _ = try rig.list()
    ProjectTreeRows.toggle(
      [Self.project], collapse: false, gesture: .project, navigation: rig.navigation, store: rig.store,
      anchor: TreeListAnchor(), reduceMotion: true)
    ProjectTreeListTests.spin()
    XCTAssertEqual(rig.terminals?.index, folded, "expanded: the row is back")
    XCTAssertNil(rig.navigation.terminalMenu, "and folded")
    _ = try rig.list()
  }

  /// A terminal's row action, as the row calls it: it opens that terminal and leaves the terminals unfolded; "New
  /// terminal" is enabled while the terminal is on and nothing is being created.
  func testUnfoldedTerminalOpensAndNewTerminalIsEnabled() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    tapRow(rig)
    let model = try XCTUnwrap(rig.terminals).model
    let actions = ProjectTreeRows.terminalActions(Self.project, navigation: rig.navigation, store: rig.store)
    XCTAssertTrue(actions.newTerminalEnabled, "the terminal is on and nothing is being created")
    actions.open(try XCTUnwrap(model.entries.last))
    XCTAssertEqual(rig.navigation.currentTab(rig.store.state), .terminal(Self.plain), "the terminal opens")
    XCTAssertEqual(rig.navigation.terminalMenu?.cwd, Self.project, "the terminals stay unfolded")
  }

  /// A rename of terminal `id` turns its row in the list into the field with the terminal's name (`expecting`);
  /// `name` typed in its place and Return save it.
  private func saveName(_ name: String, of id: String, expecting: String, _ rig: Rig) throws {
    rig.navigation.terminalMenu?.beginRename(id)
    ProjectTreeListTests.spin()
    let field = try XCTUnwrap(rig.fields().first, "the field in the card")
    XCTAssertEqual(field.text, expecting, "the field starts with the terminal's name")
    field.text = name
    _ = field.textFieldShouldReturn(field)
    ProjectTreeListTests.spin()
    XCTAssertNil(rig.navigation.terminalMenu?.renaming, "Return ends the edit")
    let kept = try rig.allFields().count
    XCTAssertTrue(try rig.fields().isEmpty, "the row is a row again (\(kept) in the collection)")
  }

  /// A rename turns a terminal's row into its field in a cell of the same height, and Return and Esc turn it back,
  /// so the card below never jumps: with and without a hardware keyboard (Cancel beside the field), for a terminal
  /// with a name (two lines: the name and its process) and one without. The field replaced the row with two lines
  /// (the field, then the counter and the keys) in one cell, without animation, so the cards below jumped at once.
  /// Read at every display frame, the next card's header stays where it stood; the field takes the focus and, after
  /// Return or Esc, no field in the collection, also in a cell kept for reuse, holds it. Return keeps the name, so
  /// the row keeps its shape: a first name or a cleared one adds or removes the process line, a change of the data.
  func testRenameKeepsRowHeightAndNextCardInPlace() throws {
    var widths: [Bool: CGFloat] = [:]
    for hardware in [true, false] {
      let variable = hardware ? "RAROG_UI_TEST_HW_KEYBOARD" : "RAROG_UI_TEST_NO_HW_KEYBOARD"
      setenv(variable, "1", 1)
      defer { unsetenv(variable) }
      let rig = try rig(RenameLog())
      defer { rig.window.isHidden = true }
      tapRow(rig)
      let list = try rig.list()
      let next = try header(after: Self.project, rig)
      let headerCell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: next, section: 0)), "the card below")
      let headerTop = headerCell.frame.minY
      let recorder = PlaceRecorder(headerCell)
      recorder.start()
      for id in [Self.named, Self.plain] {
        let height = try rig.cell(.terminal(id)).frame.height
        for end in ["Return", "Esc"] {
          let label = "\(hardware ? "keyboard" : "touch") \(id) \(end)"
          rig.navigation.terminalMenu?.beginRename(id)
          ProjectTreeListTests.spin()
          let field = try XCTUnwrap(rig.fields().first, "\(label): the field")
          XCTAssertEqual(try rig.cell(.terminal(id)).frame.height, height, accuracy: 0.5, "\(label): the field's cell")
          XCTAssertEqual(headerCell.frame.minY, headerTop, accuracy: 0.5, "\(label): the card below with the field")
          XCTAssertTrue(field.isFirstResponder, "\(label): the field takes the focus")
          widths[hardware] = field.bounds.width
          if end == "Return" {
            _ = field.textFieldShouldReturn(field)
          } else {
            let escape = try XCTUnwrap(field.keyCommands?.first?.action, "\(label): Esc")
            _ = field.perform(escape)
          }
          ProjectTreeListTests.spin()
          XCTAssertNil(rig.navigation.terminalMenu?.renaming, "\(label): the edit ended")
          XCTAssertTrue(try rig.fields().isEmpty, "\(label): the row is a row again")
          XCTAssertEqual(try rig.cell(.terminal(id)).frame.height, height, accuracy: 0.5, "\(label): the row's cell")
          XCTAssertEqual(headerCell.frame.minY, headerTop, accuracy: 0.5, "\(label): the card below after")
          XCTAssertFalse(try rig.allFields().contains(where: \.isFirstResponder), "\(label): no field keeps focus")
        }
      }
      recorder.stop()
      XCTAssertEqual(
        recorder.tops.filter { abs($0 - headerTop) > 0.5 }, [], "\(hardware): the card below never moved")
      XCTAssertGreaterThan(recorder.tops.count, 10, "frames sampled")
    }
    let keyboard = try XCTUnwrap(widths[true]), touch = try XCTUnwrap(widths[false])
    XCTAssertLessThan(touch, keyboard - 30, "without a hardware keyboard Cancel stands beside the field")
  }

  // MARK: - Plates

  /// The pointer lights the row under it, each in its own cell. Unfolded, the pointer over a terminal's row and over
  /// "New terminal" lights that row's cell and leaves the terminals row as it is; the new-terminal item's plate starts
  /// under the line above it, which belongs to its row.
  func testPointerLightsEachUnfoldedRowInItsCell() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    tapRow(rig)
    for id in [ProjectTreeID.terminal(Self.named), .newTerminal(Self.project)] {
      let cell = try rig.cell(id)
      let bridge = try XCTUnwrap(ProjectTreeListTests.views(ListCellFocusView.self, in: cell).first, "\(id): bridge")
      bridge.reportHover(false)
      ProjectTreeListTests.spin()
      let rest = try Self.pixels(cell)
      let row = try Self.pixels(try rig.cell())
      bridge.reportHover(true)
      ProjectTreeListTests.spin()
      let lit = try Self.pixels(cell)
      let rowLit = try Self.pixels(try rig.cell())
      bridge.reportHover(false)
      ProjectTreeListTests.spin()
      let all = 0..<rest.height
      XCTAssertGreaterThan(Self.differing(rest, lit, rows: [all]), 1000, "\(id): the pointer lights its row")
      XCTAssertEqual(Self.differing(row, rowLit, rows: [0..<row.height]), 0, "\(id): the terminals row stays")
      if case .newTerminal = id {
        let line = 0..<Int(TreeTerminalsMetrics.separatorBand * rest.scale)
        XCTAssertEqual(Self.differing(rest, lit, rows: [line]), 0, "the line above the new-terminal item stays unlit")
      }
    }
  }

  /// Unfolded, the terminals row draws no selection plate: only its chevron turns. The pointer's plate over a
  /// terminal's row stands where a card row's plate stands in its cell (`TreeCardMetrics.plateInsets` of the row's
  /// slice, from the plate's leading inset). A plate's top and bottom are read along a column through the row's empty
  /// stretch, its sides along the plate's middle line, against the card's fill.
  func testUnfoldedRowHasNoPlateAndPointerPlateMatchesItsCell() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    tapRow(rig)
    func plate(_ cell: UICollectionViewCell, column: CGFloat, _ label: String) throws -> (shown: Plate, cell: Plate) {
      try Self.plate(cell, column: column, label)
    }
    func near(_ a: ClosedRange<Int>, _ b: ClosedRange<Int>, _ scale: Int) -> Bool {
      abs(a.lowerBound - b.lowerBound) <= scale && abs(a.upperBound - b.upperBound) <= scale
    }
    let scale = Int(rig.window.traitCollection.displayScale.rounded())

    let row = try rig.cell()
    XCTAssertLessThanOrEqual(
      RenderedPixels.distance(try Self.plateColour(row), try Self.cardFill(row)), 1, "the unfolded row: no plate")

    let cell = try rig.cell(.terminal(Self.plain))
    let bridge = try XCTUnwrap(ProjectTreeListTests.views(ListCellFocusView.self, in: cell).first, "bridge")
    bridge.reportHover(true)
    ProjectTreeListTests.spin()
    let pointer = try plate(cell, column: 0.6, "pointer")
    bridge.reportHover(false)
    XCTAssertTrue(near(pointer.shown.y, pointer.cell.y, scale), "pointer: top and bottom \(pointer)")
    XCTAssertTrue(near(pointer.shown.x, pointer.cell.x, scale), "pointer: sides \(pointer)")
  }

  // MARK: - Like an agent row

  /// The line above "New terminal" stands inside the card with one margin on both sides: from the card's leading
  /// edge to the line's start as from the line's end to the card's trailing edge. The line started under the
  /// terminals' labels, far deeper than it ended. Read on the rendered new-terminal item's cell along the line: the
  /// card's edges against the column's ground, the line against the card's fill.
  func testSeparatorHasEqualMarginsInsideCard() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    tapRow(rig)
    let pixels = try Self.pixels(try rig.cell(.newTerminal(Self.project)))
    let scale = pixels.scale
    let width = pixels.width
    let ground = pixels.pixel(0, pixels.height / 2)
    func far(_ a: UInt32, _ b: UInt32) -> Bool { RenderedPixels.distance(a, b) > 1 }
    // The line: the first pixel row of the band above the item where most of the width is neither fill nor ground.
    let band = 0..<min(pixels.height, Int((TreeTerminalsMetrics.separatorBand * scale).rounded(.up)))
    let lineY = try XCTUnwrap(band.first { y in
      let fill = pixels.pixel(Int((TreeCardMetrics.leading + 2) * scale), y)
      return (0..<width).filter { far(pixels.pixel($0, y), fill) && far(pixels.pixel($0, y), ground) }.count > width / 2
    }, "the line in the band above the item")
    let row = (0..<width).map { pixels.pixel($0, lineY) }
    let cardStart = try XCTUnwrap(row.indices.first { far(row[$0], ground) }, "the card's leading edge")
    let cardEnd = try XCTUnwrap(row.indices.last { far(row[$0], ground) }, "the card's trailing edge")
    let fill = row[cardStart + Int(2 * scale)]
    let inside = (cardStart + Int(scale))...(cardEnd - Int(scale))
    let lineStart = try XCTUnwrap(inside.first { far(row[$0], fill) }, "the line's start")
    let lineEnd = try XCTUnwrap(inside.last { far(row[$0], fill) }, "the line's end")
    let leading = CGFloat(lineStart - cardStart) / scale, trailing = CGFloat(cardEnd - lineEnd) / scale
    XCTAssertGreaterThan(leading, 1, "the line starts inside the card")
    XCTAssertEqual(leading, trailing, accuracy: 0.5, "the same margin on both sides (\(leading) pt, \(trailing) pt)")
  }

  /// The colour inside a row's plate area, past the plate's leading corner and before any content, at the cell's
  /// middle; the card's fill there when no plate stands.
  private static func plateColour(_ cell: UICollectionViewCell) throws -> UInt32 {
    let pixels = try Self.pixels(cell)
    return pixels.pixel(Int((ProjectTreeRows.agentPlateInset + 3) * pixels.scale), pixels.height / 2)
  }

  /// The colour inside a header's plate area: between the chevron's target and the name, at the cell's middle.
  private static func headerPlateColour(_ cell: UICollectionViewCell) throws -> UInt32 {
    let pixels = try Self.pixels(cell)
    return pixels.pixel(Int((ProjectTreeHeaderRow.chevronTarget - 3) * pixels.scale), pixels.height / 2)
  }

  private static func cardFill(_ cell: UICollectionViewCell) throws -> UInt32 {
    let pixels = try Self.pixels(cell)
    return pixels.pixel(Int((TreeCardMetrics.leading + 2) * pixels.scale), pixels.height / 2)
  }

  /// The terminal open in the detail shows the selection plate on its row, over the cell where a card row's plate
  /// stands, in the colour an open agent's row gets; opening the other terminal moves the plate to its row, and
  /// opening a session takes it off both. The rows of the unfolded terminals had no selection at all.
  func testOpenTerminalRowShowsSelectionPlate() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    tapRow(rig)
    let entries = try XCTUnwrap(rig.terminals).model.entries
    let actions = ProjectTreeRows.terminalActions(Self.project, navigation: rig.navigation, store: rig.store)
    let scale = Int(rig.window.traitCollection.displayScale.rounded())
    func near(_ a: ClosedRange<Int>, _ b: ClosedRange<Int>) -> Bool {
      abs(a.lowerBound - b.lowerBound) <= scale && abs(a.upperBound - b.upperBound) <= scale
    }
    func lit(_ id: String) throws -> Bool {
      let cell = try rig.cell(.terminal(id))
      return RenderedPixels.distance(try Self.plateColour(cell), try Self.cardFill(cell)) > 1
    }
    actions.open(try XCTUnwrap(entries.last))
    ProjectTreeListTests.spin()
    XCTAssertEqual(rig.navigation.currentTab(rig.store.state), .terminal(Self.plain))
    let plate = try Self.plate(try rig.cell(.terminal(Self.plain)), column: 0.6, "the open terminal's plate")
    XCTAssertTrue(near(plate.shown.y, plate.cell.y), "top and bottom \(plate)")
    XCTAssertTrue(near(plate.shown.x, plate.cell.x), "sides \(plate)")
    XCTAssertTrue(try lit(Self.plain), "the open terminal's row")
    XCTAssertFalse(try lit(Self.named), "the other terminal's row")
    let terminalPlate = try Self.plateColour(try rig.cell(.terminal(Self.plain)))

    actions.open(try XCTUnwrap(entries.first))
    ProjectTreeListTests.spin()
    XCTAssertTrue(try lit(Self.named), "the plate moves to the terminal opened now")
    XCTAssertFalse(try lit(Self.plain), "and leaves the one before")

    let session = "p1-a"
    rig.navigation.open(.session(session), state: rig.store.state)
    ProjectTreeListTests.spin()
    XCTAssertFalse(try lit(Self.named), "a session open: no terminal row lit")
    XCTAssertFalse(try lit(Self.plain))
    let agentPlate = try Self.plateColour(try rig.cell(.session(session)))
    XCTAssertLessThanOrEqual(RenderedPixels.distance(agentPlate, terminalPlate), 2, "the plate of an open agent's row")
  }

  /// A terminal on screen whose card's terminals stand folded has no row of its own, so the terminals row holding it
  /// shows the selection plate an open agent's row gets; unfolding the terminals hands the plate to the terminal's row.
  func testFoldedTerminalsRowShowsPlateOfTerminalOnScreen() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    func lit(_ cell: UICollectionViewCell) throws -> Bool {
      RenderedPixels.distance(try Self.plateColour(cell), try Self.cardFill(cell)) > 1
    }
    XCTAssertFalse(try lit(try rig.cell()), "no terminal on screen: the folded row stays plain")
    let entries = try XCTUnwrap(rig.terminals).model.entries
    rig.navigation.open(.terminal(try XCTUnwrap(entries.last).id), state: rig.store.state)
    ProjectTreeListTests.spin()
    XCTAssertEqual(rig.navigation.currentTab(rig.store.state), .terminal(Self.plain))
    XCTAssertTrue(try lit(try rig.cell()), "folded, the terminals row holding the terminal on screen")

    tapRow(rig)
    XCTAssertFalse(try lit(try rig.cell()), "unfolded, the terminals row stays plain")
    XCTAssertTrue(try lit(try rig.cell(.terminal(Self.plain))), "the terminal's own row takes the plate")
  }

  /// A collapsed card has neither the terminals row nor a terminal's row: its header shows the selection plate while
  /// one of its terminals is on screen, and expanding the card hands the plate to the terminals row.
  func testCollapsedCardHeaderShowsPlateOfTerminalOnScreen() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    let header = ProjectTreeID.project(Self.project)
    func fold(_ collapse: Bool) {
      ProjectTreeRows.toggle(
        [Self.project], collapse: collapse, gesture: .project, navigation: rig.navigation, store: rig.store,
        anchor: TreeListAnchor(), reduceMotion: true)
      ProjectTreeListTests.spin()
    }
    func headerLit() throws -> Bool {
      let cell = try rig.cell(header)
      return RenderedPixels.distance(try Self.headerPlateColour(cell), try Self.cardFill(cell)) > 1
    }
    fold(true)
    XCTAssertFalse(try headerLit(), "no terminal on screen: the header stays plain")
    rig.navigation.open(.terminal(Self.plain), state: rig.store.state)
    ProjectTreeListTests.spin()
    XCTAssertTrue(try headerLit(), "collapsed: the header stands for the terminal on screen")

    fold(false)
    XCTAssertFalse(try headerLit(), "expanded: the header gives the plate up")
    let row = try rig.cell()
    XCTAssertTrue(
      RenderedPixels.distance(try Self.plateColour(row), try Self.cardFill(row)) > 1, "to the folded terminals row")
  }

  /// Beside a screen, a double tap or a double click on a terminal's row opens its rename field, as a double click on
  /// an agent row does: the recognizer on the row's cell takes fingers and pointer clicks and holds no touch back, so
  /// a single tap still opens the terminal at once. In the stack the row has none: the first tap already covers the
  /// list with the terminal.
  func testDoubleTapOnTerminalRowStartsRename() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    tapRow(rig)
    let cell = try rig.cell(.terminal(Self.plain))
    let clicks = ProjectTreeListTests.views(RenameDoubleClickView.self, in: cell)
    guard UIDevice.current.userInterfaceIdiom == .pad else {
      XCTAssertEqual(clicks.count, 0, "the stack: no double tap")
      return
    }
    let view = try XCTUnwrap(clicks.first, "the row's double tap")
    let recognizer = try XCTUnwrap(view.recognizer, "attached")
    XCTAssertTrue(recognizer.view === cell, "on the row's cell")
    XCTAssertEqual(recognizer.numberOfTapsRequired, 2)
    XCTAssertEqual(
      Set(recognizer.allowedTouchTypes.map(\.intValue)),
      [UITouch.TouchType.direct.rawValue, UITouch.TouchType.indirectPointer.rawValue], "fingers and pointer clicks")
    XCTAssertFalse(recognizer.cancelsTouchesInView)
    XCTAssertFalse(recognizer.delaysTouchesBegan)
    XCTAssertFalse(recognizer.delaysTouchesEnded)
    XCTAssertTrue(try rig.fields().isEmpty)
    // What the recognizer runs when the second tap ends.
    view.onDoubleClick?()
    ProjectTreeListTests.spin()
    XCTAssertEqual(rig.navigation.terminalMenu?.renaming?.id, Self.plain, "the rename of that terminal")
    XCTAssertEqual(try rig.fields().count, 1, "its row is the field")
  }

  /// A swipe to the left on a terminal's row shows the close as an agent row shows its close, and a tap on it closes
  /// the terminal: one `DELETE /api/term/<id>`, and the row leaves the list with the terminal. "New Terminal" has no
  /// swipe.
  func testSwipeLeftClosesTerminal() throws {
    let closes = CloseLog()
    let rig = try rig(RenameLog(), closes: closes)
    defer { rig.window.isHidden = true }
    tapRow(rig)
    let swipe = try SwipeDriver(list: try rig.list())
    func item(_ id: ProjectTreeID) throws -> Int { try XCTUnwrap(rig.rows.firstIndex { $0.id == id }, "\(id)") }
    for id in [ProjectTreeID.newTerminal(Self.project)] {
      swipe.revealTrailing(try item(id))
      ListSwipeCloseCrashTests.spin(0.5)
      XCTAssertNil(swipe.revealedItem, "\(id): no swipe actions")
    }
    let row = try item(.terminal(Self.plain))
    swipe.revealTrailing(row)
    ListSwipeCloseCrashTests.spin(0.5)
    XCTAssertEqual(swipe.revealedItem, row, "the terminal's close revealed")
    try swipe.tapPrimary()
    ListSwipeCloseCrashTests.spin(1)
    XCTAssertEqual(closes.ids.withLock { $0 }, [Self.plain], "one close of that terminal")
    XCTAssertNil(rig.store.state.terminals.entry(id: Self.plain), "the terminal left the list")
    XCTAssertEqual(rig.unfolded, [.terminal(Self.named), .newTerminal(Self.project)])
    XCTAssertEqual(try rig.list().numberOfItems(inSection: 0), rig.rows.count, "the collection has the tree's rows")
  }

  /// The close of a terminal's row on the terminal open in the detail: the detail leaves the terminal before the
  /// request, where the tab's "×" leaves it after its close, so no view of the route asks for the shell again, and
  /// the row leaves with the terminal. A close that gets no answer keeps the terminal and its row and says so on a
  /// sentence card.
  func testCloseFromRowLeavesTheRouteAndSaysAFailure() throws {
    let closes = CloseLog()
    let rig = try rig(RenameLog(), closes: closes)
    defer { rig.window.isHidden = true }
    tapRow(rig)
    let entries = try XCTUnwrap(rig.terminals).model.entries
    let named = try XCTUnwrap(entries.first), plain = try XCTUnwrap(entries.last)
    let actions = ProjectTreeRows.terminalActions(Self.project, navigation: rig.navigation, store: rig.store)

    closes.refusal.withLock { $0 = .timedOut }
    actions.open(named)
    actions.close(named)
    ListSwipeCloseCrashTests.spin(0.5)
    XCTAssertEqual(closes.ids.withLock { $0 }, [Self.named])
    XCTAssertNotNil(rig.store.state.terminals.entry(id: Self.named), "no answer: the terminal stays")
    XCTAssertTrue(rig.unfolded.contains(.terminal(Self.named)), "and its row")
    XCTAssertEqual(rig.navigation.notice?.text, UICopy.closeFailed, "a sentence card says the close did not go")

    closes.refusal.withLock { $0 = nil }
    actions.open(plain)
    XCTAssertEqual(rig.navigation.currentTab(rig.store.state), .terminal(Self.plain))
    actions.close(plain)
    XCTAssertNotEqual(rig.navigation.currentTab(rig.store.state), .terminal(Self.plain), "the detail leaves at once")
    ListSwipeCloseCrashTests.spin(0.5)
    XCTAssertEqual(closes.ids.withLock { $0 }, [Self.named, Self.plain])
    XCTAssertNil(rig.store.state.terminals.entry(id: Self.plain), "the terminal left the list")
    XCTAssertFalse(rig.unfolded.contains(.terminal(Self.plain)), "and its row")
  }

  /// A close from a terminal's row holds that terminal until the answer: a tap on its row opens nothing and a second
  /// close sends no second `DELETE`. A route on the terminal opened meanwhile another way (its tab) leaves it at the
  /// answer, where the row's close leaves it before the request, so no view of the route asks for the shell again.
  func testRouteOpenedDuringCloseLeavesAtTheAnswer() throws {
    let hold = CloseHold()
    let closes = CloseLog(hold: hold)
    let rig = try rig(RenameLog(), closes: closes)
    defer { rig.window.isHidden = true }
    tapRow(rig)
    let named = try XCTUnwrap(rig.terminals?.model.entries.first)
    let actions = ProjectTreeRows.terminalActions(Self.project, navigation: rig.navigation, store: rig.store)
    var tab: ProjectTabRef? { rig.navigation.currentTab(rig.store.state) }

    actions.open(named)
    actions.close(named)
    ListSwipeCloseCrashTests.spin(0.5)
    XCTAssertEqual(closes.ids.withLock { $0 }, [Self.named])
    XCTAssertNotNil(rig.store.state.terminals.entry(id: Self.named), "the close is in flight: the terminal is listed")
    XCTAssertNotEqual(tab, .terminal(Self.named), "the detail left the terminal before the request")
    actions.open(named)
    XCTAssertNotEqual(tab, .terminal(Self.named), "a tap on the row of the terminal being closed opens nothing")
    actions.close(named)
    ListSwipeCloseCrashTests.spin(0.5)
    XCTAssertEqual(closes.ids.withLock { $0 }, [Self.named], "a second close sends nothing")

    rig.navigation.open(.terminal(Self.named), state: rig.store.state)
    XCTAssertEqual(tab, .terminal(Self.named), "its tab opens it")
    Task { await hold.releaseAll() }
    ListSwipeCloseCrashTests.spin(0.5)
    XCTAssertNil(rig.store.state.terminals.entry(id: Self.named), "the terminal left the list")
    XCTAssertEqual(
      rig.navigation.detail,
      rig.store.state.terminalExitSession(cwd: Self.project, closedTerminal: Self.named).map(RarogNavigation.Detail.session),
      "the route opened during the close leaves the terminal at the answer")
  }

  /// A close answered after a logout and a new login moves nothing: a route on the terminal opened meanwhile stays and
  /// no sentence card says the close failed.
  func testCloseAnsweredForAnEndedLoginLeavesTheRoute() throws {
    let hold = CloseHold()
    let closes = CloseLog(hold: hold)
    let rig = try rig(RenameLog(), closes: closes)
    defer { rig.window.isHidden = true }
    tapRow(rig)
    let named = try XCTUnwrap(rig.terminals?.model.entries.first)
    let actions = ProjectTreeRows.terminalActions(Self.project, navigation: rig.navigation, store: rig.store)
    actions.close(named)
    ListSwipeCloseCrashTests.spin(0.5)
    XCTAssertEqual(closes.ids.withLock { $0 }, [Self.named])
    rig.store.handleUnauthorized()
    rig.store.enterLoggedIn()
    rig.navigation.open(.terminal(Self.named), state: rig.store.state)
    Task { await hold.releaseAll() }
    ListSwipeCloseCrashTests.spin(0.5)
    XCTAssertEqual(
      rig.navigation.currentTab(rig.store.state), .terminal(Self.named), "the answer of the ended login moves no route")
    XCTAssertNil(rig.navigation.notice, "and says nothing")
  }

  /// A plate's extent in a cell's pixels.
  struct Plate: Equatable {
    let x: ClosedRange<Int>
    let y: ClosedRange<Int>
  }

  /// The plate drawn in `cell` (`shown`) and where a card row's plate stands in it (`cell`): its top and bottom read
  /// along a column (`column`, a fraction of the width) through the row's empty stretch, its sides along the plate's
  /// middle line, against the card's fill 2 pt inside its leading edge. Fails when the column finds no plate.
  static func plate(_ cell: UICollectionViewCell, column: CGFloat, _ label: String) throws -> (shown: Plate, cell: Plate) {
    let pixels = try Self.pixels(cell)
    let scale = pixels.scale
    let card = pixels.pixel(Int((TreeCardMetrics.leading + 2) * scale), pixels.height / 2)
    let x = Int(CGFloat(pixels.width) * column)
    let ys = (0..<pixels.height).filter { RenderedPixels.distance(pixels.pixel(x, $0), card) > 1 }
    let top = try XCTUnwrap(ys.first, "\(label): a plate"), bottom = try XCTUnwrap(ys.last, label)
    let middle = (top + bottom) / 2
    let inside = Int((TreeCardMetrics.leading + 1) * scale)..<(pixels.width - Int(scale))
    let xs = inside.filter { RenderedPixels.distance(pixels.pixel($0, middle), card) > 1 }
    let shown = Plate(x: try XCTUnwrap(xs.first, label)...(try XCTUnwrap(xs.last, label)), y: top...bottom)
    let slice = try XCTUnwrap(TreeCardSliceView.sliceView(in: cell)?.slice, "\(label): its slice")
    let insets = TreeCardMetrics.plateInsets(slice)
    func px(_ value: CGFloat) -> Int { Int((value * scale).rounded()) }
    let expected = Plate(
      x: px(max(ProjectTreeRows.agentPlateInset, insets.leading))...(pixels.width - px(insets.trailing) - 1),
      y: px(insets.top)...(pixels.height - px(insets.bottom) - 1))
    return (shown, expected)
  }

  // MARK: - Motion

  /// The top of a cell's presentation frame at every display frame, while it runs. With `list`, also the card
  /// underlay copies (`TreeCardSliceView` among the list's subviews) each frame shows, and how many frames the cell
  /// still stood away from its place.
  final class PlaceRecorder: NSObject {
    let cell: UIView
    let list: UIView?
    private(set) var tops: [CGFloat] = []
    /// One line per frame with an underlay copy: each copy's card and frame.
    private(set) var underlays: [String] = []
    /// Frames in which the cell stood more than a point from its place.
    private(set) var moving = 0
    private var link: CADisplayLink?

    init(_ cell: UIView, list: UIView? = nil) {
      self.cell = cell
      self.list = list
    }

    func start() {
      let link = CADisplayLink(target: self, selector: #selector(tick))
      link.add(to: .main, forMode: .common)
      self.link = link
    }

    func stop() {
      link?.invalidate()
      link = nil
    }

    @objc private func tick() {
      let top = (cell.layer.presentation() ?? cell.layer).frame.minY
      tops.append(top)
      if abs(top - cell.frame.minY) >= 1 { moving += 1 }
      guard let list else { return }
      let copies = list.subviews.compactMap { $0 as? TreeCardSliceView }.filter { !$0.isHidden }
      guard !copies.isEmpty else { return }
      underlays.append(
        "frame \(tops.count): " + copies.map { "\($0.slice.cardID) \($0.frame)" }.joined(separator: ", "))
    }

    /// The places between `start` and `end` (more than a point from both), rounded to points.
    func between(_ start: CGFloat, _ end: CGFloat) -> Set<Int> {
      Set(tops.filter { abs($0 - start) > 1 && abs($0 - end) > 1 }.map { Int($0.rounded()) })
    }
  }

  /// The index of the header of the first card under card `cwd`'s.
  private func header(after cwd: String, _ rig: Rig) throws -> Int {
    let rows = rig.rows
    let own = try XCTUnwrap(rows.firstIndex { $0.id == .project(cwd) }, "\(cwd)'s header")
    return try XCTUnwrap(rows.indices.first { $0 > own && rows[$0].isHeader }, "the card under \(cwd)'s")
  }

  /// Taps the terminals row of card `cwd` and records card `watched`'s header at every display frame until the list
  /// rests. Returns where the header stood, where it rests and the recorder.
  private func moveOf(
    _ watched: Int, tapping cwd: String, _ rig: Rig, _ label: String
  ) throws -> (start: CGFloat, end: CGFloat, recorder: PlaceRecorder) {
    let list = try rig.list()
    let id = rig.rows[watched].id
    let cell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: watched, section: 0)), "\(label): \(id) on screen")
    let start = cell.frame.minY
    let recorder = PlaceRecorder(cell, list: list)
    recorder.start()
    tapRow(rig, cwd)
    recorder.stop()
    let index = try XCTUnwrap(rig.rows.firstIndex { $0.id == id }, label)
    let rest = try XCTUnwrap(try rig.list().cellForItem(at: IndexPath(item: index, section: 0)), label)
    XCTAssertTrue(rest === cell, "\(label): the same cell moved")
    return (start, rest.frame.minY, recorder)
  }

  /// Unfolding and folding a card's terminals moves the cards below with the rows, on the card's fold motion. The
  /// list gave the terminals row's cell its new height at once, so the card below jumped to its new place in one frame
  /// on unfold and on fold. At full speed, read at every display frame, the next card's header passes through places
  /// between where it stood and where it comes to rest.
  func testUnfoldAndFoldMoveCardsBelowInStep() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    for phase in ["unfold", "fold"] {
      let move = try moveOf(try header(after: Self.project, rig), tapping: Self.project, rig, phase)
      XCTAssertGreaterThan(abs(move.end - move.start), 2 * 44, "\(phase): the card below moved by the terminals")
      let between = move.recorder.between(move.start, move.end)
      XCTAssertGreaterThanOrEqual(
        between.count, 4, "\(phase): places on the way \(move.recorder.tops.map { Int($0.rounded()) })")
    }
  }

  /// A tap on another card's terminals row moves the unfolded terminals there: p1's fold and p2's unfold in one motion.
  /// p2's header slides up as p1's rows go, the card under p2's moves by the difference, both through places between,
  /// and the list ends clean: p1's terminals row closes its card again, p2's rows stand under p2's row, and nothing of
  /// the move is left.
  func testMoveToAnotherCardAnimatesBothAndLeavesListClean() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    try rig.load(Self.two, next: [(Self.nextTerminal, 1, "zsh", "")])
    tapRow(rig)
    let list = try rig.list()
    // p1's terminals row at the top of the list, so the card under p2's stands on screen too.
    let row = try XCTUnwrap(rig.terminals?.index)
    let top = try XCTUnwrap(list.layoutAttributesForItem(at: IndexPath(item: row, section: 0))).frame.minY
    list.setContentOffset(CGPoint(x: list.contentOffset.x, y: top - list.adjustedContentInset.top), animated: false)
    list.layoutIfNeeded()
    ProjectTreeListTests.spin()
    let nextHeader = try header(after: Self.project, rig)
    let below = try header(after: Self.next, rig)
    let belowCell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: below, section: 0)), "the third card")
    let belowStart = belowCell.frame.minY
    let belowRecorder = PlaceRecorder(belowCell)
    belowRecorder.start()
    let move = try moveOf(nextHeader, tapping: Self.next, rig, "move")
    belowRecorder.stop()
    XCTAssertEqual(rig.navigation.terminalMenu?.cwd, Self.next, "p2's terminals unfold")
    XCTAssertEqual(
      rig.unfolded, [.terminal(Self.nextTerminal), .newTerminal(Self.next)],
      "only p2's rows")
    XCTAssertLessThan(move.end, move.start - 2 * 44, "p2's header slid up by p1's rows")
    XCTAssertGreaterThanOrEqual(
      move.recorder.between(move.start, move.end).count, 4,
      "p2's header on its way \(move.recorder.tops.map { Int($0.rounded()) })")
    XCTAssertGreaterThanOrEqual(
      belowRecorder.between(belowStart, belowCell.frame.minY).count, 2,
      "the card under p2's on its way \(belowRecorder.tops.map { Int($0.rounded()) })")
    XCTAssertGreaterThanOrEqual(move.recorder.moving, 4, "frames sampled while p2's header moved")
    XCTAssertEqual(move.recorder.underlays, [], "only whole cards move: no card underlay")
    try assertClean(rig, "after the move")
  }

  /// The same move the other way: the unfolded terminals stand in p2's card and the tap is on p1's terminals row,
  /// above it. p1's rows come under p1's row and push p2's header down while p2's rows go, the card under p2's moves
  /// by the difference, both through places between, no frame shows a card underlay (every card only moves whole), and
  /// the list ends clean with only p1's rows unfolded.
  func testMoveToCardAboveAnimatesBothAndLeavesListClean() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    try rig.load(Self.two, next: [(Self.nextTerminal, 1, "zsh", "")])
    tapRow(rig, Self.next)
    XCTAssertEqual(rig.navigation.terminalMenu?.cwd, Self.next, "p2's terminals unfold first")
    let list = try rig.list()
    // p1's terminals row at the top of the list, so the card under p2's stands on screen too.
    let row = try XCTUnwrap(rig.terminals?.index)
    let top = try XCTUnwrap(list.layoutAttributesForItem(at: IndexPath(item: row, section: 0))).frame.minY
    list.setContentOffset(CGPoint(x: list.contentOffset.x, y: top - list.adjustedContentInset.top), animated: false)
    list.layoutIfNeeded()
    ProjectTreeListTests.spin()
    let nextHeader = try header(after: Self.project, rig)
    let below = try header(after: Self.next, rig)
    let belowCell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: below, section: 0)), "the third card")
    let belowStart = belowCell.frame.minY
    let belowRecorder = PlaceRecorder(belowCell, list: list)
    belowRecorder.start()
    let move = try moveOf(nextHeader, tapping: Self.project, rig, "move up")
    belowRecorder.stop()
    XCTAssertEqual(rig.navigation.terminalMenu?.cwd, Self.project, "p1's terminals unfold")
    XCTAssertEqual(rig.unfolded, Self.unfolded, "only p1's rows")
    XCTAssertGreaterThan(move.end, move.start + 2 * 44, "p2's header pushed down by p1's rows")
    XCTAssertGreaterThanOrEqual(
      move.recorder.between(move.start, move.end).count, 4,
      "p2's header on its way \(move.recorder.tops.map { Int($0.rounded()) })")
    XCTAssertGreaterThanOrEqual(
      belowRecorder.between(belowStart, belowCell.frame.minY).count, 2,
      "the card under p2's on its way \(belowRecorder.tops.map { Int($0.rounded()) })")
    XCTAssertGreaterThanOrEqual(move.recorder.moving, 4, "frames sampled while p2's header moved")
    XCTAssertEqual(move.recorder.underlays, [], "only whole cards move: no card underlay")
    try assertClean(rig, "after the move up")
  }

  /// Collapsing a whole card with its terminals unfolded, with motion, while a session of the card is selected and
  /// stays under the folded header: the fold's first step hides the rows under the kept row (the other sessions, the
  /// terminals row and its terminals), the second folds the card and takes the terminals with it. The card below moves
  /// up through places between, and the list ends clean: the header and the kept session, no terminals row, none of
  /// its rows, no fold waiting.
  func testAnimatedCollapseWithTerminalsAndKeptSessionLeavesListClean() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    let kept = "p1-b"
    rig.navigation.detail = .session(kept)
    rig.store.selectListRow(kept)
    ProjectTreeListTests.spin()
    tapRow(rig)
    XCTAssertEqual(rig.unfolded, Self.unfolded, "the terminals unfolded")
    let list = try rig.list()
    let next = try header(after: Self.project, rig)
    let id = rig.rows[next].id
    let cell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: next, section: 0)), "the card below")
    let start = cell.frame.minY
    let recorder = PlaceRecorder(cell)
    recorder.start()
    ProjectTreeRows.toggle(
      [Self.project], collapse: true, gesture: .project, navigation: rig.navigation, store: rig.store,
      anchor: TreeListAnchor(), reduceMotion: false)
    ProjectTreeListTests.spin()
    recorder.stop()
    XCTAssertNil(rig.navigation.terminalMenu, "the terminals fold with their card")
    XCTAssertEqual(rig.unfolded, [], "none of its terminals")
    XCTAssertNil(rig.terminals, "collapsed: no terminals row")
    let own = try XCTUnwrap(rig.rows.firstIndex { $0.id == .project(Self.project) })
    XCTAssertEqual(rig.rows[own + 1].id, .session(kept), "the kept session under the folded header")
    let index = try XCTUnwrap(rig.rows.firstIndex { $0.id == id })
    XCTAssertEqual(index, own + 2, "then the card below")
    let rest = try XCTUnwrap(try rig.list().cellForItem(at: IndexPath(item: index, section: 0)))
    XCTAssertLessThan(rest.frame.minY, start - 2 * 44, "the card below moved up")
    XCTAssertGreaterThanOrEqual(
      recorder.between(start, rest.frame.minY).count, 4,
      "the card below on its way \(recorder.tops.map { Int($0.rounded()) })")
    try assertClean(rig, "after the collapse")
  }

  /// Unfolding and folding again before the unfold's motion ends: the fold waits for no animation, no frame shows a
  /// card underlay (the cards below only move whole), and the list ends as before the unfold, clean, with the card
  /// below back in its place.
  func testFoldDuringUnfoldLeavesListClean() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    let list = try rig.list()
    let next = try header(after: Self.project, rig)
    let before = try XCTUnwrap(list.cellForItem(at: IndexPath(item: next, section: 0))).frame.minY
    for delay in [0.03, 0.12, 0.25] {
      let watched = try XCTUnwrap(try rig.list().cellForItem(at: IndexPath(item: next, section: 0)), "\(delay) s")
      let recorder = PlaceRecorder(watched, list: list)
      recorder.start()
      toggle(rig)
      RunLoop.main.run(until: Date().addingTimeInterval(delay))
      toggle(rig)
      ProjectTreeListTests.spin()
      recorder.stop()
      XCTAssertGreaterThanOrEqual(recorder.moving, 2, "\(delay) s: frames sampled while the card below moved")
      XCTAssertEqual(recorder.underlays, [], "\(delay) s: only whole cards move, no card underlay")
      XCTAssertNil(rig.navigation.terminalMenu, "\(delay) s: folded")
      XCTAssertEqual(rig.unfolded, [], "\(delay) s: no row under the terminals row")
      let cell = try XCTUnwrap(try rig.list().cellForItem(at: IndexPath(item: next, section: 0)), "\(delay) s")
      XCTAssertEqual(cell.frame.minY, before, accuracy: 0.5, "\(delay) s: the card below back in place")
      try assertClean(rig, "\(delay) s")
    }
  }

  /// The list at rest matches its rows: no fold waiting, no card underlay in the collection, each row on screen in one
  /// shown cell whose card slice has the role the layout gives its row, and no other cell shown.
  private func assertClean(_ rig: Rig, _ label: String) throws {
    let list = try rig.list()
    XCTAssertNil(rig.navigation.pendingFold, "\(label): no fold waiting")
    XCTAssertEqual(list.subviews.filter { $0 is TreeCardSliceView && !$0.isHidden }.count, 0, "\(label): no underlay")
    let layouts = ProjectTreeRowLayout.layout(rig.rows)
    var cells: Set<ObjectIdentifier> = []
    for path in list.indexPathsForVisibleItems {
      let cell = try XCTUnwrap(list.cellForItem(at: path), "\(label): cell \(path.item)")
      cells.insert(ObjectIdentifier(cell))
      XCTAssertEqual(
        TreeCardSliceView.sliceView(in: cell)?.slice.role, layouts[path.item].card,
        "\(label): \(rig.rows[path.item].id)'s slice")
    }
    let stray = list.subviews.compactMap { $0 as? UICollectionViewCell }.filter {
      !$0.isHidden && $0.alpha > 0.01 && !cells.contains(ObjectIdentifier($0))
    }
    XCTAssertEqual(stray.count, 0, "\(label): no cell outside the rows")
  }

  static func pixels(_ cell: UIView) throws -> RenderedPixels {
    let format = UIGraphicsImageRendererFormat(for: cell.traitCollection)
    format.preferredRange = .standard
    let image = UIGraphicsImageRenderer(bounds: cell.bounds, format: format)
      .image { cell.layer.render(in: $0.cgContext) }
    return try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: format.scale) }, "bitmap")
  }

  /// The window as PNG into `RAROG_LIST_SNAPSHOT_DIR`, drawn from its layer tree (the test target has no app host, so
  /// a screen capture comes out empty).
  static func snapshot(_ window: UIWindow, _ name: String) throws {
    try ProjectTreeListTests.snapshot(window, name)
  }

  private static func writeFrame(_ image: UIImage, _ name: String) {
    guard let dir = ProcessInfo.processInfo.environment["RAROG_LIST_SNAPSHOT_DIR"] else { return }
    try? image.pngData()?.write(to: URL(filePath: dir, directoryHint: .isDirectory).appending(path: "\(name).png"))
  }

  /// The window's leading `width` points: the list's column, so a frame renders fast enough to sample the animation.
  private static func render(_ window: UIWindow, width: CGFloat, _ name: String) throws -> RenderedPixels {
    let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
    format.preferredRange = .standard
    let bounds = CGRect(x: 0, y: 0, width: width, height: window.bounds.height)
    let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
      (window.layer.presentation() ?? window.layer).render(in: context.cgContext)
    }
    writeFrame(image, name)
    return try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: format.scale) }, "bitmap")
  }

  /// The topmost line of text ink (all channels darker than the light theme's muted inks) in the leading part of
  /// `rect` (window points), in pixels.
  private static func inkTop(_ pixels: RenderedPixels, in rect: CGRect) -> Int? {
    let scale = pixels.scale
    let xs = Int(rect.minX * scale)..<Int((rect.minX + rect.width * 0.6) * scale)
    for y in max(0, Int(rect.minY * scale))..<min(pixels.height, Int(rect.maxY * scale)) {
      for x in xs {
        let rgb = pixels.pixel(x, y)
        if max(rgb >> 16 & 0xFF, rgb >> 8 & 0xFF, rgb & 0xFF) < 110 { return y }
      }
    }
    return nil
  }

  /// How many pixels in rows `rows` differ between two renders by more than 2 per channel.
  private static func differing(_ a: RenderedPixels, _ b: RenderedPixels, rows: [Range<Int>]) -> Int {
    var count = 0
    for range in rows {
      for y in range.clamped(to: 0..<min(a.height, b.height)) {
        for x in 0..<min(a.width, b.width) {
          let p = a.pixel(x, y), q = b.pixel(x, y)
          let d = max(
            abs(Int(p >> 16 & 0xFF) - Int(q >> 16 & 0xFF)), abs(Int(p >> 8 & 0xFF) - Int(q >> 8 & 0xFF)),
            abs(Int(p & 0xFF) - Int(q & 0xFF)))
          if d > 2 { count += 1 }
        }
      }
    }
    return count
  }

  /// A cell's frame on screen in this frame (window points): its presentation frame against the list's presentation
  /// bounds, because the list can scroll with the update.
  private static func shown(_ cell: UIView, in list: UIView) -> CGRect {
    let frame = cell.layer.presentation()?.frame ?? cell.frame
    let scroll = (list.layer.presentation()?.bounds ?? list.bounds).origin
    return list.convert(
      frame.offsetBy(dx: list.bounds.minX - scroll.x, dy: list.bounds.minY - scroll.y), to: list.window)
  }

  /// The gaps between cards a frame shows that are not the list's ground: under every header of a card past `after`
  /// rows on screen, the part of its breath below the card above's bottom padding, across the card's width; and with
  /// `under`, the gap from that rect's bottom plus the card's padding down to the next header's card.
  private static func dirtyGaps(
    _ pixels: RenderedPixels, list: UICollectionView, ground: UInt32, under: (rect: CGRect, header: UIView)? = nil
  ) -> [String] {
    var dirty: [String] = []
    let scale = pixels.scale
    let visible = list.convert(list.bounds, to: list.window).inset(by: list.adjustedContentInset)
    func check(_ top: CGFloat, _ bottom: CGFloat, minX: CGFloat, maxX: CGFloat, _ label: String) {
      let top = max(top, visible.minY), bottom = min(bottom, visible.maxY)
      guard bottom > top else { return }
      for x in stride(from: minX, through: maxX, by: 12) {
        let px = Int(x * scale)
        let bad = (Int(top * scale)..<Int(bottom * scale)).filter {
          RenderedPixels.distance(pixels.pixel(px, $0), ground) > 2
        }
        if !bad.isEmpty { dirty.append("\(label) x=\(Int(x)): \(bad.count) px") }
      }
    }
    for case let cell as UICollectionViewCell in list.subviews where !cell.isHidden {
      guard let slice = TreeCardSliceView.sliceView(in: cell)?.slice, slice.role.roundsTop,
            slice.topInset > SessionListMetrics.cardBottomPadding + 2
      else { continue }
      let frame = shown(cell, in: list)
      let minX = frame.minX + TreeCardMetrics.leading + 3, maxX = frame.maxX - TreeCardMetrics.trailing - 3
      if let under, under.header === cell {
        check(under.rect.maxY + SessionListMetrics.cardBottomPadding + 1, frame.minY + slice.topInset - 1,
              minX: minX, maxX: maxX, "gap under the folding card")
      } else if slice.cardID != TreeTerminalsRowTests.next {
        check(frame.minY + SessionListMetrics.cardBottomPadding + 1, frame.minY + slice.topInset - 1,
              minX: minX, maxX: maxX, "gap above \(slice.cardID)")
      }
    }
    return dirty
  }

  /// Unfolding and folding a card's terminals as a tap on the row does, at full speed, sampled at display frames while
  /// the card below moves. The terminals used to unfold inside the terminals row's cell, which the list resized at
  /// once: the row slid inside it and on a fold the taller content overflowed the shrunk cell over the card below. Now
  /// the cards below must move, so no frame is compared with the rest beyond the row. In every frame the terminals
  /// row's text stands where it rests, the card above it from the header down looks as it does at rest, the gaps
  /// between the cards below p2's stay the list's ground (no row drawn over them, no card underlay trailing a card
  /// that only moves), and on a fold the gap under p1's folding card stays the ground while p2 slides up into it.
  func testUnfoldAndFoldKeepRowInPlaceAndRowsInTheirCells() throws {
    let rig = try rig(RenameLog())
    defer { rig.window.isHidden = true }
    // The light theme: the text ink is the darkest colour on the card.
    rig.window.overrideUserInterfaceStyle = .light
    ProjectTreeListTests.spin()
    let list = try rig.list()
    let window = rig.window
    let item = try XCTUnwrap(rig.terminals?.index, "terminals row in the tree")
    let header = try XCTUnwrap(rig.rows.firstIndex { $0.id == .project(Self.project) }, "project header in the tree")
    let column = list.convert(list.bounds, to: window).maxX
    let ground = PaletteTokens.box.light
    for (phase, open) in [("unfold", true), ("fold", false)] {
      let headerCell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: header, section: 0)), phase)
      let rowCell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: item, section: 0)), phase)
      let next = try XCTUnwrap(list.cellForItem(at: IndexPath(item: try self.header(after: Self.project, rig),
                                                              section: 0)), "\(phase): next card")
      var frames: [(RenderedPixels, [String])] = []
      toggle(rig)
      let start = Date()
      while Date().timeIntervalSince(start) < 0.6 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.004))
        guard abs((next.layer.presentation() ?? next.layer).frame.minY - next.frame.minY) >= 1 else { continue }
        let pixels = try Self.render(window, width: column, "terminals-\(phase)-\(frames.count)")
        let under = open ? nil : (rect: Self.shown(rowCell, in: list), header: next as UIView)
        frames.append((pixels, Self.dirtyGaps(pixels, list: list, ground: ground, under: under)))
      }
      XCTAssertEqual(rig.navigation.terminalMenu != nil, open, phase)
      ProjectTreeListTests.spin()
      let rest = try Self.render(window, width: column, "terminals-\(phase)-rest")
      let cellRect = rowCell.convert(rowCell.bounds, to: window)
      let top = headerCell.convert(headerCell.bounds, to: window).minY
      let scale = rest.scale
      let above = [Int(top * scale)..<Int(cellRect.minY * scale)]
      let restTop = Self.inkTop(rest, in: cellRect)
      XCTAssertNotNil(restTop, "\(phase): the row's text at rest")
      XCTAssertGreaterThan(frames.count, 1, "\(phase): frames sampled during the animation")
      for (index, (frame, dirty)) in frames.enumerated() {
        let label = "\(phase) frame \(index)"
        XCTAssertEqual(Self.inkTop(frame, in: cellRect), restTop, "\(label): the row's text where it rests")
        XCTAssertEqual(Self.differing(frame, rest, rows: above), 0, "\(label): the card above the row stays")
        XCTAssertEqual(dirty, [], "\(label): the gaps stay the ground")
      }
    }
  }
}
