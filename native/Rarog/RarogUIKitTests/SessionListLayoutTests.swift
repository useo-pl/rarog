import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// Geometria listy sesji na rzeczywistych widokach SwiftUI (poprawki wyglądu listy).
@MainActor
final class SessionListLayoutTests: XCTestCase {
  /// Pracująca karta bez aktywności nie ma pustej linii etapu: jest tak wysoka jak karta bezczynna. Zwykłe narzędzie
  /// linii nie daje (inaczej wiersz skakałby wysokością przy każdym kroku agenta), a delegacja dokłada wiersz.
  func testWorkingRowWithoutActivityIsAsTallAsIdleRow() throws {
    let working = SessionRowModel(try Self.summary("running"), ordinal: nil)
    let idle = SessionRowModel(try Self.summary("done"), ordinal: nil)
    let reading = SessionRowModel(
      try Self.summary("running", extra: #""activity":{"kind":"tool","toolName":"Read","summary":"notes.ts"}"#),
      ordinal: nil)
    let delegating = SessionRowModel(
      try Self.summary("running", extra: #""activity":{"kind":"tool","delegation":"agents","summary":"Przegląd"}"#),
      ordinal: nil)
    XCTAssertEqual(Self.height(working), Self.height(idle), accuracy: 0.5, "bez przerwy pod pracującym agentem")
    XCTAssertEqual(Self.height(reading), Self.height(working), accuracy: 0.5, "zwykłe narzędzie: wiersz stoi")
    XCTAssertGreaterThan(Self.height(delegating), Self.height(working) + 8, "linia delegacji to osobny wiersz")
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

  static func summary(_ state: String, extra: String = "") throws -> SessionSummary {
    let json = """
      {"id":"s1","cwd":"/Users/demo/Projects/willow","title":"willow","label":"zapis notatek","state":"\(state)",
       "stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T09:00:00.000Z",
       "lastActivityAt":"2026-10-06T10:00:00.000Z"\(extra.isEmpty ? "" : "," + extra)}
      """
    return try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
  }
}
