@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The phone's list under a vertical bar on the trailing edge (the strip of a folded foldable): the project cards run
/// under the strip to the list's margin from the screen's edge, while the rows' content and the project headers' three
/// circles keep the safe area, so the strip's items never cover them. Without the bar the cards keep the safe area.
/// The test window gets the strip as a trailing safe area and the bar through `SessionListView.verticalBarOverride`.
/// Owner: list.
@MainActor
final class SessionListVerticalBarTests: XCTestCase {
  /// The folded iPhone Duo's strip, measured: a 466 pt window whose safe area ends at 382 pt.
  static let strip: CGFloat = 84

  /// Every card slice on screen ends the list's trailing margin from the window's edge, under the strip.
  func testCardsRunUnderTheStrip() throws {
    let h = try ProjectTreeHeaderRowTests.harness(phone: true, trailingInset: Self.strip, verticalBar: .trailing)
    defer { h.close() }
    let edge = h.window.bounds.maxX - SessionListMetrics.listTrailingMargin
    let boxes = try Self.cardBoxes(h)
    for box in boxes {
      XCTAssertEqual(box.maxX, edge, accuracy: 0.5, "the card runs under the strip: \(box)")
    }
  }

  /// Under the strip a row shows only its card (and the list's ground between cards): no text, dot or circle of any
  /// row stands right of the safe area, and the headers' circles keep their fill.
  func testRowContentAndHeaderCirclesKeepTheSafeArea() throws {
    let h = try ProjectTreeHeaderRowTests.harness(phone: true, trailingInset: Self.strip, verticalBar: .trailing)
    defer { h.close() }
    let safeEdge = h.window.bounds.maxX - Self.strip
    let traits = h.window.traitCollection
    let pixels = try Self.render(h.window)
    let allowed = [
      TreeCardMetrics.fill(active: false, besideDetail: false), TreeCardMetrics.fill(active: true, besideDetail: false),
      Palette.listPhone,
    ].map { ProjectTreeHeaderRowTests.rgb($0, traits) }
    let circle = ProjectTreeHeaderRowTests.rgb(ControlGround.phoneList.rest, traits)
    var circles = 0, checked = 0
    let shown = Self.shownList(h)
    for cell in h.list.visibleCells {
      // Whole cells only: the footer's glass edge and the jump pill stand over the rows at the shown part's bottom.
      let frame = cell.convert(cell.bounds, to: h.window)
      guard shown.contains(frame) else { continue }
      checked += 1
      var foreign = 0
      // The card's rounded corners blend with the ground: the corner's radius off the card's end stays out.
      let right = h.window.bounds.maxX - SessionListMetrics.listTrailingMargin - Radius.card
      for y in Self.range(frame.minY, frame.maxY, pixels.scale) {
        for x in Self.range(safeEdge, right, pixels.scale) {
          let pixel = pixels.pixel(x, y)
          if allowed.allSatisfy({ RenderedPixels.distance(pixel, $0) > 3 }) { foreign += 1 }
        }
        for x in Self.range(frame.minX, safeEdge, pixels.scale)
        where RenderedPixels.distance(pixels.pixel(x, y), circle) <= 2 {
          circles += 1
        }
      }
      XCTAssertLessThan(foreign, ProjectTreeHeaderRowTests.stray, "nothing but the card under the strip: \(frame)")
    }
    XCTAssertGreaterThan(checked, 3, "whole rows on screen")
    XCTAssertGreaterThan(circles, 2000, "the headers' circles stand inside the safe area: \(circles) pixels")
  }

  /// With the same trailing safe area and no bar (a phone in landscape), the cards keep the safe area as before.
  func testWithoutTheBarCardsKeepTheSafeArea() throws {
    let h = try ProjectTreeHeaderRowTests.harness(
      phone: true, trailingInset: Self.strip, verticalBar: VerticalBarSide.none)
    defer { h.close() }
    let edge = h.window.bounds.maxX - Self.strip
    for box in try Self.cardBoxes(h) {
      XCTAssertEqual(box.maxX, edge, accuracy: 0.5, "the card keeps the safe area: \(box)")
    }
  }

  // MARK: - Helpers

  /// The clipping boxes of the card slices on screen, in window coordinates.
  private static func cardBoxes(_ h: TreeAnchorHarness) throws -> [CGRect] {
    let slices = ProjectTreeListTests.views(TreeCardSliceView.self, in: h.window).filter { $0.window != nil }
    let shown = shownList(h)
    let boxes = slices.map { $0.box.convert($0.box.bounds, to: h.window) }
      .filter { $0.intersects(shown) && $0.width > 0 }
    XCTAssertGreaterThan(boxes.count, 3, "card slices on screen")
    return boxes
  }

  /// The part of the list rows show in, in window coordinates: under the filter row, above the footer card, which both
  /// stand over the list across the whole window.
  private static func shownList(_ h: TreeAnchorHarness) -> CGRect {
    let insets = h.list.adjustedContentInset
    return h.list.convert(h.list.bounds, to: h.window)
      .inset(by: UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0))
  }

  private static func render(_ window: UIWindow) throws -> RenderedPixels {
    let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
    format.preferredRange = .standard
    let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
      .image { window.layer.render(in: $0.cgContext) }
    return try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: format.scale) }, "bitmap")
  }

  /// The pixel indices of the points from `from` to `to`.
  private static func range(_ from: CGFloat, _ to: CGFloat, _ scale: CGFloat) -> Range<Int> {
    let start = Int((from * scale).rounded(.up)), end = Int((to * scale).rounded(.down))
    return start..<max(start, end)
  }
}
