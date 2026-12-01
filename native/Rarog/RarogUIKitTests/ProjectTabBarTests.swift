import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The project tab bar in a session column of a regular width, rendered in a window: with the list and the right panel
/// open on a smaller iPad the column can be too narrow for four terminal tabs beside the session, and the row must
/// fold them into their chip instead of running past the column. Without the app host or the network.
@MainActor
final class ProjectTabBarTests: XCTestCase {
  /// The current session with a sibling and four live terminals of its project, in columns from 342 to 564 pt, at the
  /// default text size and at the largest accessibility size: "+" stays inside the column at every width, the
  /// terminals stand as tabs or behind their chip, never both; the narrow end folds them, the wide end keeps their tabs.
  /// The bar folds by the items' smallest widths, a tab's frame giving up room down to its 44 pt target and the current
  /// tab's label down to the parts that do not shrink; a wider floor would show here as "+" past the column just above
  /// the width where the bar folds.
  func testNarrowColumnFoldsTerminalsInsteadOfRunningPast() throws {
    InboxScreenTests.enableAccessibility()
    for size in [DynamicTypeSize.large, .accessibility5] {
      let folded = try sweep(size).map(\.folded)
      XCTAssertEqual(folded.first, true, "\(size): the narrowest column folds the four terminals")
      XCTAssertEqual(folded.last, false, "\(size): the widest column keeps the terminals' tabs")
    }
  }

  /// A working current session under "Differentiate Without Color" at the largest accessibility size, with the
  /// project's note: the state mark before the label does not shrink, so it counts in the current tab's smallest
  /// width, and "+" stays inside the column at every width around the one where the bar folds.
  func testStateMarkCountsInTheCurrentTabsSmallestWidth() throws {
    InboxScreenTests.enableAccessibility()
    let wide: [CGFloat] = [1000]
    let plain = try sweep(.accessibility5, widths: wide, working: true, note: true)
    let marked = try sweep(.accessibility5, widths: wide, working: true, differentiate: true, note: true)
    XCTAssertGreaterThan(
      marked[0].current, plain[0].current, "the setting draws the state mark: the current tab is wider with it")
    let folded = try sweep(
      .accessibility5, widths: Array(stride(from: CGFloat(342), through: 700, by: 2)), working: true,
      differentiate: true, note: true
    ).map(\.folded)
    XCTAssertEqual(folded.first, true, "the narrowest column folds the four terminals")
    XCTAssertEqual(folded.last, false, "the widest column keeps the terminals' tabs")
  }

  /// A phone column with a long name on the current tab and four terminals folded into their chip: the chip keeps its
  /// whole width, the same as beside a short name, and the current tab's label truncates instead. The first tab's
  /// target starts on the navigation bar's margin, in line with the system back button.
  func testTerminalsChipKeepsItsWidthBesideALongTab() throws {
    InboxScreenTests.enableAccessibility()
    for width: CGFloat in [402, 430] {
      let short = try terminalsChip(title: "rarog", width: width)
      let long = try terminalsChip(title: "Architecture review of the session search window", width: width)
      XCTAssertEqual(long.width, short.width, accuracy: 0.5, "\(width) pt: the terminals chip is not truncated")
    }
  }

  /// A terminal entered from the session `s1` with a long name: the session keeps its tab beside the current terminal
  /// on a phone and in the narrowest and widest iPad columns, at the default and the largest text size. Both tabs and
  /// "+" stay inside the column, and the long name does not squeeze the current terminal under its 44 pt target.
  func testKeptSessionTabBesideTheCurrentTerminal() throws {
    InboxScreenTests.enableAccessibility()
    let long = "Architecture review of the session search window"
    for (width, compact) in [(CGFloat(402), true), (430, true), (342, false), (564, false)] {
      for size in [DynamicTypeSize.large, .accessibility5] {
        try keptSessionBar(title: long, width: width, compact: compact, size: size)
      }
    }
  }

  // MARK: - Helpers

  /// The bar on the terminal `a1` entered from the session `s1` named `title`, in a column `width` wide.
  private func keptSessionBar(title: String, width: CGFloat, compact: Bool, size: DynamicTypeSize) throws {
    let store = try Self.store(title: title)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("s1")
    navigation.noteVisit(store.state)
    navigation.detail = .terminal("00000000000000a1")
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 300))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: Color(uiColor: Palette.background)
      .modifier(HeaderTabsSlot(store: store, selection: nil, terminal: TerminalChrome()))
      .environment(navigation)
      .environment(\.dynamicTypeSize, size)
      .environment(\.horizontalSizeClass, compact ? .compact : .regular))
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    for _ in 0..<3 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let label = "\(size) \(width) pt"
    let terminal = try InboxScreenTests.frame("tab.term.00000000000000a1", in: window)
    let add = try InboxScreenTests.frame("tabs.add", in: window)
    // When even the folded row does not fit (the largest text sizes), the kept session goes behind the siblings chip.
    let lead = try InboxScreenTests.element("tab.s1", in: window) == nil
      ? InboxScreenTests.frame("tabs.siblings", in: window) : InboxScreenTests.frame("tab.s1", in: window)
    print("tab bar on a terminal \(label): kept session or chip \(lead.minX)…\(lead.maxX), "
      + "current terminal \(terminal.minX)…\(terminal.maxX), “+” to \(add.maxX)")
    XCTAssertGreaterThanOrEqual(lead.minX, -0.5, "\(label): the kept session or the chip inside the column")
    XCTAssertGreaterThanOrEqual(terminal.minX, lead.maxX - 0.5, "\(label): the current terminal after it")
    XCTAssertGreaterThanOrEqual(
      terminal.width, HeaderMetrics.tabTarget - 0.5, "\(label): the current terminal keeps its target")
    XCTAssertLessThanOrEqual(add.maxX, width + 0.5, "\(label): “+” inside the column")
  }

  /// The terminals chip's frame on a compact column `width` wide whose current session is named `title`.
  private func terminalsChip(title: String, width: CGFloat) throws -> CGRect {
    let store = try Self.store(title: title)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("s1")
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 300))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: Color(uiColor: Palette.background)
      .modifier(HeaderTabsSlot(store: store, selection: "s1", terminal: TerminalChrome()))
      .environment(navigation)
      .environment(\.horizontalSizeClass, .compact))
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    for _ in 0..<3 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let chip = try InboxScreenTests.frame("tabs.terminals", in: window)
    let add = try InboxScreenTests.frame("tabs.add", in: window)
    let current = try InboxScreenTests.frame("tab.s1", in: window)
    XCTAssertEqual(
      current.minX, HeaderMetrics.phoneBarSideInset(columnWidth: width), accuracy: 0.5,
      "\(width) pt: the first tab's target in line with the back button")
    print("tab bar compact \(width) pt, “\(title)”: terminals chip \(chip.minX)…\(chip.maxX), “+” to \(add.maxX)")
    XCTAssertLessThanOrEqual(add.maxX, width + 0.5, "\(width) pt: “+” inside the column")
    return chip
  }

  private static let widths = Array(stride(from: CGFloat(342), through: 564, by: 6))

  /// The bar at each of `widths` at the text size `size`, in the order of the widths: whether the terminals folded and
  /// the current tab's width. `working`: the current session works (a state mark under the setting); `differentiate`:
  /// the system "Differentiate Without Color"; `note`: the server keeps notes, so the note stands before "+".
  private func sweep(
    _ size: DynamicTypeSize, widths: [CGFloat] = widths, working: Bool = false, differentiate: Bool = false,
    note: Bool = false
  ) throws -> [(folded: Bool, current: CGFloat)] {
    let store = try Self.store(working: working, notes: note)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("s1")
    let notes = ProjectNotes(io: NoteIO(
      fetch: { _ in .loaded(NotesDoc(text: "", updatedAt: 1)) },
      save: { _, _, _ in .saved(2) },
      sleep: { _ in try? await Task.sleep(for: .seconds(3600)) }))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: widths[0], height: 300))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: Color(uiColor: Palette.background)
      .modifier(HeaderTabsSlot(store: store, selection: "s1", terminal: TerminalChrome()))
      .environment(navigation)
      .environment(notes)
      .environment(\.dynamicTypeSize, size)
      .environment(\._accessibilityDifferentiateWithoutColor, differentiate)
      // An iPad column: a window this narrow could otherwise report a compact width and fold on that path.
      .environment(\.horizontalSizeClass, .regular))
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()

    return try widths.map { width in
      window.frame.size.width = width
      for _ in 0..<3 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
      let add = try InboxScreenTests.frame("tabs.add", in: window)
      let current = try InboxScreenTests.frame("tab.s1", in: window)
      let chip = InboxScreenTests.element("tabs.terminals", in: window) != nil
      let tabs = Self.frames(prefix: "tab.term.", in: window).map(\.width)
      let siblings = InboxScreenTests.element("tabs.siblings", in: window)?.accessibilityFrame.width ?? 0
      print("tab bar \(size) \(width) pt: “+” to \(add.maxX), current tab \(current.minX)…\(current.maxX), "
        + "siblings chip \(siblings), terminals chip \(chip), terminal tabs \(tabs)")
      XCTAssertLessThanOrEqual(add.maxX, width + 0.5, "\(size) \(width) pt: “+” inside the column")
      XCTAssertGreaterThanOrEqual(current.minX, -0.5, "\(size) \(width) pt: the current tab inside the column")
      XCTAssertEqual(tabs.count, chip ? 0 : 4, "\(size) \(width) pt: terminal tabs or their chip, not both")
      XCTAssertEqual(
        InboxScreenTests.element("tabs.note", in: window) != nil, note, "\(size) \(width) pt: the note when kept")
      if working, !chip {
        // With the terminals as tabs the current tab has the room of its content: the green state square stands at
        // the label's inset and the state mark ends inside the tab, not run out of a 44 pt frame over the "×".
        let green = try XCTUnwrap(Self.workingInk(in: window, rows: current), "\(width) pt: the state square drawn")
        XCTAssertGreaterThanOrEqual(
          green.lowerBound, current.minX + HeaderMetrics.tabLabelInset - 1, "\(size) \(width) pt: the square's place")
        XCTAssertLessThanOrEqual(green.upperBound, current.maxX + 1, "\(size) \(width) pt: the marks inside the tab")
      }
      if width == 444, size == .large, !working { try InboxScreenTests.snapshot(window, "tab-bar-column-444") }
      return (chip, current.width)
    }
  }

  /// The span, in points, of the columns in which the window draws the working green (`run`, dark theme) within the
  /// rows of `rows`: the current tab's state square and state mark, the only green in the bar. `nil` = no green.
  private static func workingInk(in window: UIWindow, rows: CGRect) throws -> ClosedRange<CGFloat>? {
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
    let pixels = try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: image.scale) }, "the window drawn")
    let run = PaletteTokens.run.dark
    func near(_ a: UInt32, _ b: UInt32, _ shift: UInt32) -> Bool {
      abs(Int(a >> shift & 0xFF) - Int(b >> shift & 0xFF)) <= 24
    }
    let top = max(0, Int(rows.minY * pixels.scale))
    let bottom = min(pixels.height, Int(rows.maxY * pixels.scale))
    var columns: [Int] = []
    for x in 0..<pixels.width {
      let hit = (top..<bottom).contains { y in
        let rgb = pixels.pixel(x, y)
        return near(rgb, run, 16) && near(rgb, run, 8) && near(rgb, run, 0)
      }
      if hit { columns.append(x) }
    }
    guard let first = columns.first, let last = columns.last else { return nil }
    return CGFloat(first) / pixels.scale...CGFloat(last + 1) / pixels.scale
  }

  /// The frames of the elements whose identifier starts with `prefix`, one per identifier.
  private static func frames(prefix: String, in window: UIWindow) -> [CGRect] {
    let getter = #selector(getter: UIAccessibilityIdentification.accessibilityIdentifier)
    var seen: Set<String> = []
    return InboxScreenTests.elements(in: window).compactMap { element -> CGRect? in
      guard element.responds(to: getter), let id = element.value(forKey: "accessibilityIdentifier") as? String,
        id.hasPrefix(prefix), seen.insert(id).inserted else { return nil }
      return element.accessibilityFrame
    }
  }

  /// The session `s1` of `/Users/demo/rarog` with the sibling `s2` and four live shells of the same project, on a
  /// server with the terminal on. `working`: `s1` runs; `notes`: the server keeps project notes.
  private static func store(working: Bool = false, notes: Bool = false, title: String? = nil) throws -> RarogStore {
    let (store, _) = try HeaderChromeTests.store(session: "")
    let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","termEnabled":true,"#
      + #""notesEnabled":\#(notes)}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    if let title {
      try InboxScreenTests.Rig.frame(store, #"""
        {"type":"session-changed","session":{"id":"s1","cwd":"/Users/demo/rarog","title":"rarog","state":"idle",
         "label":"\#(title)","stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T10:00:00.000Z",
         "lastActivityAt":"2026-10-06T10:00:00.000Z"}}
        """#)
    }
    if working {
      try InboxScreenTests.Rig.frame(store, #"""
        {"type":"session-changed","session":{"id":"s1","cwd":"/Users/demo/rarog","title":"rarog","state":"running",
         "stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T10:00:00.000Z",
         "lastActivityAt":"2026-10-06T10:00:00.000Z"}}
        """#)
      XCTAssertEqual(store.state.sessions["s1"]?.statusTone, .working, "the current session works")
    }
    try InboxScreenTests.Rig.frame(store, #"""
      {"type":"session-changed","session":{"id":"s2","cwd":"/Users/demo/rarog","title":"rarog","state":"idle",
       "stateSince":"2026-10-06T09:00:00.000Z","createdAt":"2026-10-06T09:00:00.000Z",
       "lastActivityAt":"2026-10-06T09:00:00.000Z"}}
      """#)
    let entries = try (1...4).map { slot in
      try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
        {"id":"00000000000000a\#(slot)","cwd":"/Users/demo/rarog","live":true,"slot":\#(slot),"proc":"zsh",
         "role":"shell"}
        """#.utf8))
    }
    store.dispatch(.terminals(.loaded(entries, at: Date())))
    XCTAssertNotNil(store.state.sessions["s2"], "the sibling session")
    XCTAssertEqual(store.state.projectTerminals("/Users/demo/rarog").count, 4, "the project's four shells")
    return store
  }
}
