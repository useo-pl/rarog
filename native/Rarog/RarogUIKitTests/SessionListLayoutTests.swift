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
    let slot = CGRect(x: 16, y: 40, width: 78, height: 15)
    let window = Self.window(width: 320)
    defer { window.isHidden = true }
    let host = UIHostingController(rootView: ListHeaderLine(count: 15, columnWidth: 320))
    host.view.backgroundColor = .black
    host.view.frame = slot
    window.rootViewController?.view.addSubview(host.view)
    ProjectTreeListTests.spin()
    let title = ListHeaderTitle.width(count: 15, typeSize: .large, flat: TextStyleScaling.isFlat)
    XCTAssertGreaterThan(
      SessionListMetrics.headerMinWidth(columnWidth: 320, voiceButton: false, titleWidth: title), slot.width,
      "the slot is the narrower one")

    let band = CGRect(x: 0, y: slot.minY - 4, width: 320, height: slot.height + 8)
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
    let scaled = CGRect(
      x: band.minX * image.scale, y: band.minY * image.scale, width: band.width * image.scale,
      height: band.height * image.scale)
    let crop = try XCTUnwrap(image.cgImage?.cropping(to: scaled.integral), "crop")
    let pixels = try XCTUnwrap(RenderedPixels(crop, scale: image.scale), "bitmap")
    let ink = try XCTUnwrap(pixels.ink(rows: 0..<pixels.height, threshold: 40), "the title's ink")
    XCTAssertGreaterThanOrEqual(ink.minX, slot.minX, "AGENTS starts at the slot's leading edge, not past it: \(ink)")
    XCTAssertLessThan(ink.minX, slot.minX + 4, "AGENTS stays at the leading edge: \(ink)")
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

  /// The overlap case on the measured title: a 340 pt column (a Mac), four buttons, 15 sessions, the largest standard
  /// text size. With 44 pt circles the magnifier's target started at 141.5 pt and the title ended at 149.5 pt.
  func testTitleEndsBeforeTheMagnifierAtTheLargestTextIn340Column() {
    for flat in [true, false] {
      let title = ListHeaderTitle.width(count: 15, typeSize: .xxxLarge, flat: flat)
      let bar = SessionListMetrics.headerBar(columnWidth: 340, voiceButton: true, titleWidth: title)
      let end = SessionListMetrics.headerTitleInset + title
      XCTAssertLessThanOrEqual(end, bar.firstTarget(columnWidth: 340), "flat \(flat): \(bar)")
    }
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
