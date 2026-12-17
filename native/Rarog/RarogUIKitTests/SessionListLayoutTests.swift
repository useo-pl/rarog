import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// Geometria listy sesji na rzeczywistych widokach SwiftUI (poprawki wyglądu listy).
@MainActor
final class SessionListLayoutTests: XCTestCase {
  /// Catches a calm row growing a second line or standing off the list's minimum row, and a two-line row changing
  /// height: idle, working, an unread result and your turn are one line, 44 pt with the cell's insets, their content
  /// centred; an ordinary tool gives no line, so the row does not jump at every step of the agent. A delegation, a
  /// decision's detail and a failure make the second line, 52 pt.
  func testOneLineRowFillsTheListMinimumAndTwoLineRowStays52() throws {
    let insets = 2 * SessionListMetrics.rowVerticalInset
    let oneLine = [
      ("idle", try Self.summary("waiting-input", extra: #""seen":true"#)),
      ("done", try Self.summary("done")),
      ("working", try Self.summary("running")),
      ("ordinary tool", try Self.summary("running", extra: #""activity":{"kind":"tool","toolName":"Read","summary":"a.ts"}"#)),
      ("unread result", try Self.summary("waiting-input")),
      ("your turn", try Self.summary("waiting-input", extra: #""seen":true,"ownerTurn":true"#)),
    ]
    for (name, session) in oneLine {
      let row = SessionRowModel(session, ordinal: nil)
      XCTAssertNil(row.secondLine(), name)
      XCTAssertEqual(Self.height(row) + insets, SessionListMetrics.listMinRowHeight, accuracy: 0.5, name)
    }
    let twoLine = [
      ("delegation", try Self.summary(
        "running", extra: #""activity":{"kind":"tool","delegation":"agents","summary":"Przegląd"}"#)),
      ("decision", try Self.summary(
        "waiting-permission", extra: #""waitingFor":{"kind":"permission","tool":"Shell","text":"pnpm test"}"#)),
      ("failure", try Self.summary("error")),
    ]
    for (name, session) in twoLine {
      XCTAssertEqual(Self.height(SessionRowModel(session, ordinal: nil)) + insets, 52, accuracy: 0.5, name)
    }
  }

  /// Catches the workflow bar pressed against the bottom edge of the row's plate: the bar is part of the row's content,
  /// so the row grows by it and keeps its padding under it. Lowest on the row is the bar's ink, the state's green.
  func testWorkflowBarKeepsTheRowPaddingUnderIt() throws {
    let row = SessionRowModel(try Self.summary("running", extra: Self.workflowActivity), ordinal: nil)
    XCTAssertNotNil(row.progress, "a workflow bar stands")
    XCTAssertNotNil(row.secondLine()?.stage, "the stage over it")
    let plain = SessionRowModel(
      try Self.summary("running", extra: #""activity":{"kind":"tool","delegation":"agents","summary":"Review"}"#),
      ordinal: nil)
    let height = Self.height(row)
    XCTAssertGreaterThan(height, Self.height(plain), "the bar does not stand in the row's margin")
    let pixels = try Self.render(SessionRow(row: row, selected: false), width: 300, height: height, canvas: 300)
    // Past the dot: it has the same green.
    let text = try XCTUnwrap(pixels.crop(fromX: StatusDot.size + SessionRow.dotGap))
    let run = Palette.run.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
    let under = Int(SessionListMetrics.agentRowPadding * text.scale)
    XCTAssertGreaterThan(text.count(rows: 0..<text.height, near: run), 20, "the bar is drawn inside the row")
    XCTAssertEqual(text.count(rows: (text.height - under + 1)..<text.height, near: run), 0, "the padding under the bar")
  }

  static let workflowActivity =
    #""activity":{"kind":"tool","toolName":"Spawn","delegation":"workflow","workflow":"refactor","agents":4,"agentsDone":1}"#

  /// Catches the row's end pushing past a narrow column, or its clock ending in an ellipsis, with everything a first
  /// line can carry: a 320 pt column, the largest standard and the largest accessibility size, Differentiate Without
  /// Color (the state word before the clock), a state-only engine's tag and the scheduled-task clock, the Polish and
  /// the English state word. The process's copy language is Polish, so the English word comes in by hand; the Polish
  /// clock is the wider one. The clock is checked by its ink: the line's end in the unread colour holds as many
  /// pixels on the row as the same words drawn alone, so no letter of it was cut.
  func testRowEndStaysInsideA320ColumnWithTheClockWhole() throws {
    let width = Self.treeRowWidth(column: 320)
    let cron = #""scheduledTasks":[{"id":"c","cron":"*/5 * * * *","recurring":true,"prompt":"check","#
      + #""nextFireAt":"2099-01-01T00:00:00.000Z"}]"#
    let base = SessionRowModel(
      try Self.summary("waiting-input", extra: #""engine":"codex","# + cron, activityAgo: 180), ordinal: nil,
      showsProject: false)
    XCTAssertNotNil(base.engineLabel, "a state-only row")
    XCTAssertEqual(base.lineInk(quiet: false), .state(.unread), "the line's end in a colour of its own")
    let ink = Palette.dynamic(PaletteTokens.rowLineState(.unread))
      .resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
    for language in [CopyLanguage.pl, .en] {
      var row = base
      row.status = RowStatus(
        text: RarogUI.L("list.stateLabel.waitingInput", language: language), tone: base.status.tone, staysOnRow: false)
      let tail = row.lineTail(now: Date(), words: true)
      let words = try XCTUnwrap(tail.word, "\(language): the state word before the clock")
      for size: DynamicTypeSize in [.xxxLarge, .accessibility5] {
        let name = "\(language), \(size)"
        let view = SessionRow(row: row, selected: false, wordsOverride: true).environment(\.dynamicTypeSize, size)
        let fits = UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 2_000))
        XCTAssertLessThanOrEqual(fits.width, width + 0.5, "\(name): the row stays inside the column")
        let pixels = try Self.render(view, width: width, height: fits.height, canvas: width + 120)
        let outside = try XCTUnwrap(pixels.crop(fromX: width + 1))
        XCTAssertNil(outside.ink(rows: 0..<outside.height, threshold: 40), "\(name): no ink past the column")
        // Past the dot and its gap: the dot has the unread colour too.
        let text = try XCTUnwrap(pixels.crop(fromX: StatusDot.size + SessionRow.dotGap))
        let alone = try Self.render(
          Text(UICopy.list([words, tail.clock], .dot)).appFont(.caption.monospaced().monospacedDigit())
            .foregroundStyle(Color(uiColor: ink)).fixedSize().environment(\.dynamicTypeSize, size),
          width: 1_000, height: 400, canvas: 1_000)
        let onRow = text.count(rows: 0..<text.height, near: ink)
        let drawn = alone.count(rows: 0..<alone.height, near: ink)
        XCTAssertGreaterThan(drawn, 20, "\(name): the words alone draw ink")
        XCTAssertEqual(Double(onRow), Double(drawn), accuracy: Double(drawn) * 0.12, "\(name): the clock stands whole")
      }
    }
  }

  /// Catches a long stage hiding a folded coordinator's aggregate: the second line ended in one ellipsis, so a
  /// subagent's long description pushed the dot and the count of a failed thread off the row. The aggregate is the
  /// only thing on the row in the failed colour past the coordinator's hub, so its ink must be there.
  func testFoldedCoordinatorKeepsItsAggregateBesideALongStage() throws {
    let stage = String(repeating: "review the whole capability map ", count: 4)
    func session(_ id: String, _ state: String, _ extra: String) throws -> SessionSummary {
      let json = """
        {"id":"\(id)","cwd":"/Users/demo/Projects/willow","title":"willow","label":"\(id)","state":"\(state)",
         "stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T09:00:00.000Z",
         "lastActivityAt":"2026-10-06T10:00:00.000Z",\(extra)}
        """
      return try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
    }
    var state = AppState(clientBuild: 1)
    for item in [
      try session("C", "running", #""coordination":{"role":"coordinator","threads":1},"#
        + #""activity":{"kind":"tool","delegation":"agents","summary":"\#(stage)"}"#),
      try session("A", "error", #""coordination":{"role":"thread","name":"A","coordinatorId":"C"}"#),
    ] { state.sessions[item.id] = item }
    state.sessionsLoaded = true
    let rows = state.projectTreeRows(
      collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil, filter: .all, expanded: ExpandedCoordinators()
    ).coordinated(state, expanded: ExpandedCoordinators())
    let row = try XCTUnwrap(rows.lazy.compactMap { if case let .session(model) = $0, model.id == "C" { model } else { nil } }.first)
    let line = try XCTUnwrap(row.secondLine())
    XCTAssertNotNil(line.stage, "the delegation's stage")
    XCTAssertEqual(line.dots.first?.group, .failed, "the folded thread's failure ends the line")
    let width = Self.treeRowWidth(column: 320)
    let view = SessionRow(row: row, selected: false, wordsOverride: false)
    let fits = UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 2_000))
    let pixels = try Self.render(view, width: width, height: fits.height, canvas: width)
    let failed = Palette.tone(.failed).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
    // Past the hub, whose colour is the group's most urgent tone, the failed one too.
    let text = try XCTUnwrap(pixels.crop(fromX: StatusDot.size + SessionRow.dotGap + 8))
    XCTAssertGreaterThan(text.count(rows: 0..<text.height, near: failed), 20, "the failed thread's dot and count")
  }

  /// Catches "AGENTS (N)" cut at the column's left edge ("GENTS (15)" on iPad): the list bar can keep the header
  /// line's slot narrower than the line's minimum (78 pt against 134 pt in a 320 pt column, measured on an iPad Pro
  /// 13" with iOS 27). A line centred in that slot overflowed it on both sides, so the title started 28 pt left of
  /// the slot, past the column's edge.
  func testListHeaderLineKeepsItsLeadingEdgeInASlotNarrowerThanItsMinimum() throws {
    try assertTitleStart(boxInset: 0)
  }

  /// Catches "AGENTS (N)" standing in front of the list box beside a session: the bar keeps the column's width while
  /// the box starts one screen inset in, so the title moves by that inset to stand as far inside the box as the
  /// stacked list's title stands inside the column.
  func testListHeaderLineMovesIntoTheListBox() throws {
    try assertTitleStart(boxInset: ControlMetrics.Box.screenInset)
  }

  /// Renders the header line in the narrow slot and checks that the title's ink starts `boxInset` past the slot's
  /// leading edge, within the letter's side bearing.
  private func assertTitleStart(boxInset: CGFloat) throws {
    let slot = CGRect(x: 16, y: 40, width: 78, height: 15)
    let window = Self.window(width: 320)
    defer { window.isHidden = true }
    let title = UICopy.listTitle(count: 15)
    let line = ListHeaderLine(
      title: ListHeaderTitleText(shown: title, spoken: title, sizing: title),
      mode: ListModeMenu(hidesIdle: false, total: 15, active: 15, choose: { _ in }),
      columnWidth: 320, boxInset: boxInset)
    let host = UIHostingController(rootView: line)
    host.view.backgroundColor = .black
    host.view.frame = slot
    window.rootViewController?.view.addSubview(host.view)
    ProjectTreeListTests.spin()
    let width = ListHeaderTitle.width(count: 15, typeSize: .large, flat: TextStyleScaling.isFlat)
    XCTAssertGreaterThan(
      SessionListMetrics.headerMinWidth(columnWidth: 320, voiceButton: false, titleWidth: width, boxInset: boxInset),
      slot.width,
      "the slot is the narrower one")

    let band = CGRect(x: 0, y: slot.minY - 4, width: 320, height: slot.height + 8)
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
    let scaled = CGRect(
      x: band.minX * image.scale, y: band.minY * image.scale, width: band.width * image.scale,
      height: band.height * image.scale)
    let crop = try XCTUnwrap(image.cgImage?.cropping(to: scaled.integral), "crop")
    let pixels = try XCTUnwrap(RenderedPixels(crop, scale: image.scale), "bitmap")
    let ink = try XCTUnwrap(pixels.ink(rows: 0..<pixels.height, threshold: 40), "the title's ink")
    let start = slot.minX + boxInset
    XCTAssertGreaterThanOrEqual(ink.minX, start, "AGENTS starts at the slot's leading edge, not past it: \(ink)")
    XCTAssertLessThan(ink.minX, start + 4, "AGENTS stays at the leading edge: \(ink)")
  }

  /// Catches the list bar sizing its circles by a title width other than the one drawn: the measuring function
  /// (`ListHeaderTitle.width`) against the rendered "AGENTS (15)" at the default and the largest standard text size,
  /// on the standard path (iPad) and the flat one (Mac).
  func testTitleWidthMatchesTheRenderedTitle() {
    for flat in [false, true] {
      for size: DynamicTypeSize in [.large, .xxxLarge] {
        let host = UIHostingController(
          rootView: ListHeaderTitle(count: 15).environment(\.dynamicTypeSize, size).environment(\.textStyleFlat, flat))
        let rendered = host.sizeThatFits(in: CGSize(width: 1_000, height: 200)).width
        let measured = ListHeaderTitle.width(count: 15, typeSize: size, flat: flat)
        XCTAssertEqual(measured, rendered, accuracy: 0.5, "\(size), flat \(flat)")
      }
    }
  }

  /// Catches the bar placing the menu's chevron by a width other than the one drawn: the chevron fits only where the
  /// title, the gap and the measured chevron keep the slack before the first target (`headerChevronFits`).
  func testChevronWidthMatchesTheRenderedChevron() {
    for flat in [false, true] {
      for size: DynamicTypeSize in [.large, .xxxLarge] {
        let host = UIHostingController(
          rootView: ListHeaderTitle.Chevron().environment(\.dynamicTypeSize, size).environment(\.textStyleFlat, flat))
        let rendered = host.sizeThatFits(in: CGSize(width: 1_000, height: 200)).width
        let measured = ListHeaderTitle.chevronWidth(typeSize: size, flat: flat)
        XCTAssertEqual(measured, rendered, accuracy: 0.5, "\(size), flat \(flat)")
      }
    }
  }

  /// The measured title in a 340 pt column (a Mac), four buttons, 15 sessions, the largest standard text size. In
  /// the stack it ends before the magnifier's target. Beside a session it stands one screen inset further in and
  /// overlaps the target by a few points even with compact circles at the least margin: an accepted overlap, since it
  /// occurs only at the largest standard text size in the narrowest column, where the circles keep their least size,
  /// gap and margin and the column keeps its width.
  func testTitleAgainstTheMagnifierAtTheLargestTextIn340Column() {
    let compact = SessionListMetrics.headerCircleCompact
    let leastMargin = SessionListMetrics.headerGearCentreMin - compact / 2
    for flat in [true, false] {
      let title = ListHeaderTitle.width(count: 15, typeSize: .xxxLarge, flat: flat)
      let stack = SessionListMetrics.headerBar(columnWidth: 340, voiceButton: true, titleWidth: title, boxInset: 0)
      let stackEnd = SessionListMetrics.headerTitleInset + title
      XCTAssertLessThanOrEqual(stackEnd, stack.firstTarget(columnWidth: 340), "flat \(flat): \(stack)")

      let inset = ControlMetrics.Box.screenInset
      let box = SessionListMetrics.headerBar(columnWidth: 340, voiceButton: true, titleWidth: title, boxInset: inset)
      XCTAssertEqual(box.circle, compact, "flat \(flat): \(box)")
      XCTAssertEqual(box.gearMargin, leastMargin, accuracy: 0.01, "flat \(flat): \(box)")
      let overlap = inset + stackEnd - box.firstTarget(columnWidth: 340)
      XCTAssertGreaterThan(overlap, 0, "flat \(flat): the known overlap beside a session")
      XCTAssertLessThan(overlap, 6, "flat \(flat): a few points only")
    }
  }

  /// Catches the Settings gear standing nearer the list box's edge than the Inbox circle right under it beside a
  /// session (iPad): the full-size circles gave the gear's margin away to keep the title's slack, down to 2.5 pt in
  /// a 332 pt column with four buttons beside "AGENTS (32)". Wherever compact circles keep the slack at the full
  /// margin, the gear's circle ends where the filter row's Inbox circle ends: `ListFilterBar.glassEdge` before the
  /// box's trailing edge, which is the column's. The gear's end follows the group's shift from where the iPad's bar
  /// ends its item.
  func testListBarGearEndsInLineWithTheInboxCircleBesideASession() {
    let inset = ControlMetrics.Box.screenInset
    let barInset = SessionListMetrics.headerBarTrailingInset
    let compact = SessionListMetrics.headerCircleCompact
    var checked: [String] = []
    for count in [9, 15, 32] {
      let title = ListHeaderTitle.width(count: count, typeSize: .large, flat: TextStyleScaling.isFlat)
      for column: CGFloat in [320, 332, 340, 402, 460] {
        for voiceButton in [false, true] {
          let bar = SessionListMetrics.headerBar(
            columnWidth: column, voiceButton: voiceButton, titleWidth: title, boxInset: inset)
          let compactAtFullMargin = SessionListMetrics.HeaderBar(
            circle: compact, gearMargin: ListFilterBar.glassEdge, buttons: bar.buttons)
          let titleEnd = inset + SessionListMetrics.headerTitleInset + title + SessionListMetrics.headerTitleSlack
          guard compactAtFullMargin.firstTarget(columnWidth: column) >= titleEnd else { continue }
          let gearEnd = column - barInset + bar.shift(barInset: barInset) - SessionListMetrics.headerCircleGap / 2
          let inboxEnd = column - ListFilterBar.glassEdge
          XCTAssertEqual(
            gearEnd, inboxEnd, accuracy: 1, "\(column) pt, \(count) sessions, voice \(voiceButton): \(bar)")
          checked.append("\(Int(column))/\(count)/\(voiceButton)")
        }
      }
    }
    XCTAssertTrue(
      checked.contains("332/32/true"), "a 332 pt column, 32 sessions and four buttons are checked: \(checked)")
  }

  /// A black window of `width` pt with an empty root view, for hosting one view at a fixed frame.
  static func window(width: CGFloat) -> UIWindow {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
    window.frame = CGRect(x: 0, y: 0, width: width, height: 200)
    window.overrideUserInterfaceStyle = .dark
    let root = UIViewController()
    root.view.backgroundColor = .black
    window.rootViewController = root
    window.makeKeyAndVisible()
    return window
  }

  static func height(_ row: SessionRowModel) -> CGFloat {
    let host = UIHostingController(rootView: SessionRow(row: row, selected: false))
    return host.sizeThatFits(in: CGSize(width: 300, height: 1_000)).height
  }

  /// The width an agent row's content gets in the project tree in a column `column` pt wide: the list's margins and
  /// the agent row's insets come off.
  static func treeRowWidth(column: CGFloat) -> CGFloat {
    column - SessionListMetrics.listLeadingMargin - SessionListMetrics.listTrailingMargin
      - (SessionListMetrics.rowSideInset + ProjectTreeRows.agentIndent) - ProjectTreeRows.agentTrailingInset
  }

  /// `view` at `width` × `height` pt from the leading edge of a black dark canvas `canvas` pt wide, so ink past the
  /// view's width shows on the canvas.
  static func render(_ view: some View, width: CGFloat, height: CGFloat, canvas: CGFloat) throws -> RenderedPixels {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: canvas, height: height))
    window.overrideUserInterfaceStyle = .dark
    let root = UIViewController()
    root.view.backgroundColor = .black
    window.rootViewController = root
    window.isHidden = false
    defer { window.isHidden = true }
    let host = UIHostingController(rootView: view)
    host.view.backgroundColor = .clear
    host.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
    root.view.addSubview(host.view)
    ProjectTreeListTests.spin()
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
    return try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: image.scale) }, "bitmap")
  }

  static func summary(_ state: String, extra: String = "", activityAgo: TimeInterval? = nil) throws -> SessionSummary {
    let activity = activityAgo.map {
      Date().addingTimeInterval(-$0).formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
    } ?? "2026-10-06T10:00:00.000Z"
    let json = """
      {"id":"s1","cwd":"/Users/demo/Projects/willow","title":"willow","label":"zapis notatek","state":"\(state)",
       "stateSince":"\(activity)","createdAt":"2026-10-06T09:00:00.000Z",
       "lastActivityAt":"\(activity)"\(extra.isEmpty ? "" : "," + extra)}
      """
    return try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
  }
}

extension RenderedPixels {
  /// The part of the bitmap from `x` pt to its trailing edge; `nil` when nothing is left.
  func crop(fromX x: CGFloat) -> RenderedPixels? {
    let left = Int((x * scale).rounded(.up))
    guard left < width, let part = image.cropping(to: CGRect(x: left, y: 0, width: width - left, height: height)) else {
      return nil
    }
    return RenderedPixels(part, scale: scale)
  }
}
