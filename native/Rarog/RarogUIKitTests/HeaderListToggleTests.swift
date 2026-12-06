@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The list toggle's badge capsule over a closed drawer (an unfolded phone in portrait): the real capsule at its widest
/// (three "99+" counts) and at the largest text the app supports, beside a long project name. The title gives up the
/// capsule's overhang, so the toggle, the capsule, the title and the three icons of the right corner fit the bar's
/// row; the long title truncates in what is left. This checks the header's budget with the real views; whether the
/// system bar keeps its icons out of the overflow "⋯" at that budget is checked on the simulator (`HeaderMetrics`
/// documents the bar's spacing measured there).
@MainActor
final class HeaderListToggleTests: XCTestCase {
  /// The split view's width of an unfolded phone in portrait, where the list is a drawer.
  private let column: CGFloat = 669

  func testWidestBadgeAtLargestTextKeepsTheIconsAndTruncatesTheTitle() throws {
    let largest = try overhang(.accessibilityExtraExtraExtraLarge)
    let ceiling = try overhang(.extraExtraLarge)
    XCTAssertEqual(largest, ceiling, accuracy: 0.5, "the capsule stops growing at the header's text ceiling")
    XCTAssertGreaterThan(largest, ListToggleBadge.reach, "three counts reach past the circle: \(largest)")

    let maxWidth = try XCTUnwrap(
      HeaderMetrics.titleMaxWidth(columnWidth: column, toggle: true, badgeOverhang: largest))
    let long = String(repeating: "a-very-long-project-name-", count: 6)
    let title = UIHostingController(rootView: HeaderLeadingTitle(
      title: long, subtitle: "~/Projects/\(long)", maxWidth: maxWidth))
    let width = title.sizeThatFits(in: .zero).width
    XCTAssertEqual(width, maxWidth, accuracy: 0.5, "the long title stops at its ceiling and truncates there")

    let row = HeaderMetrics.iconTarget + largest + HeaderMetrics.titleSpacing + width + HeaderMetrics.titleTrailingGap
      + HeaderMetrics.trailingIconsWidth
    XCTAssertLessThanOrEqual(row, column - 2 * HeaderMetrics.barSideInset + 0.5, "the row fits beside the icons")
  }

  func testNoCountsLeaveThePlainToggle() throws {
    XCTAssertEqual(try overhang(.large, counts: .init()), 0, "no capsule, the title keeps its place")
  }

  /// The overhang the toggle reports for its capsule at `size`.
  private func overhang(
    _ size: UIContentSizeCategory,
    counts: ListToggleBadge.Counts = .init(finished: 120, waiting: 300, working: 999)
  ) throws -> CGFloat {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.noteListPlacement(.drawer)
    navigation.selectSession("a")
    XCTAssertTrue(navigation.listHidden, "a session opens with the drawer closed")
    var reported: CGFloat = -1
    let host = UIHostingController(rootView: HeaderListToggle(
      navigation: navigation, counts: counts, overhang: { reported = $0 }))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
    window.traitOverrides.preferredContentSizeCategory = size
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    for _ in 0..<6 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    XCTAssertGreaterThanOrEqual(reported, 0, "the toggle reported its overhang")
    let fitted = host.sizeThatFits(in: CGSize(width: 400, height: 200)).width
    XCTAssertEqual(fitted, HeaderMetrics.iconTarget + reported, accuracy: 0.5, "the toggle takes the overhang as room")
    return reported
  }
}
