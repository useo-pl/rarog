import RarogContract
import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The PR row of the inspector on a live SwiftUI view: the review mark at the trailing edge of the second line on an
/// iPhone-wide row, the line truncating before it, and the row's single VoiceOver element. Owner: panel.
@MainActor
final class PullRequestRowViewTests: XCTestCase {
  override func setUp() async throws {
    try await super.setUp()
    InboxScreenTests.enableAccessibility()
  }

  /// A long secondary line with a mark keeps to one line and the mark is still drawn at the trailing edge; the same
  /// line without a review wraps as before.
  func testLongLineTruncatesBeforeTheMark() async throws {
    let longRepo = "acme/" + String(repeating: "widget-", count: 12) + "docs"
    let shortMarked = try await DecisionPendingViewTests.render(
      PullRequestRowView(row: Self.row(repo: "acme/widget", review: .approved)), name: "pull-request-row-short")
    let longMarked = try await DecisionPendingViewTests.render(
      PullRequestRowView(row: Self.row(repo: longRepo, review: .approved)), name: "pull-request-row-long")
    let longPlain = try await DecisionPendingViewTests.render(
      PullRequestRowView(row: Self.row(repo: longRepo, review: nil)), name: "pull-request-row-long-plain")
    XCTAssertEqual(longMarked.size.height, shortMarked.size.height, accuracy: 0.5, "a marked line stays one line")
    XCTAssertGreaterThan(longPlain.size.height, longMarked.size.height + 4, "without a mark the line wraps as before")
    // The render pads the row by 16 pt on each side; the mark stands in the last 40 pt before that padding.
    for (name, bitmap) in [("short", shortMarked), ("long", longMarked)] {
      let trailing = CGRect(x: bitmap.size.width - 16 - 40, y: 0, width: 40, height: bitmap.size.height)
      let green = bitmap.count(of: PullRequestReviewTokens.approved.dark, in: trailing)
      XCTAssertGreaterThan(green, 5, "\(name): the approved mark at the trailing edge (\(green) px)")
    }
    let plainTrailing = CGRect(x: longPlain.size.width - 16 - 40, y: 0, width: 40, height: longPlain.size.height)
    XCTAssertEqual(longPlain.count(of: PullRequestReviewTokens.approved.dark, in: plainTrailing), 0, "no review, no mark")
  }

  /// The mark is hidden from VoiceOver: the row stays one element whose label is the spoken row with the review word,
  /// without a second copy of the word as a hint.
  func testRowSpeaksTheReviewOnce() throws {
    let row = Self.row(repo: "acme/widget", review: .reviewed, state: .draft)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 200))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: PullRequestRowView(row: row).padding(.horizontal, 16))
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    AppFontTests.settle(window)
    InboxScreenTests.spin()
    let element = try XCTUnwrap(InboxScreenTests.element("inspector.pullRequest.\(row.id)", in: window))
    let label = try XCTUnwrap(element.accessibilityLabel)
    XCTAssertEqual(label, row.spoken(now: Date()))
    XCTAssertTrue(label.contains(", draft, po review, "), label)
    XCTAssertTrue(element.accessibilityHint?.isEmpty ?? true, element.accessibilityHint ?? "")
  }

  private static func row(
    repo: String, review: PullRequestReview?, state: PullRequestState = .open
  ) -> PullRequestRow {
    let createdAt = Date().addingTimeInterval(-7200)
      .formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
    let pr = SessionPullRequest(
      url: "https://github.com/acme/widget/pull/42", repo: repo, number: 42, createdAt: createdAt,
      title: "Add CSV export", state: state, review: review)
    return PullRequestRows.rows([pr])[0]
  }
}
