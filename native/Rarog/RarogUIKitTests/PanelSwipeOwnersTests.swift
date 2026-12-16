@testable import RarogUI
import UIKit
import XCTest

/// What the window's swipe reads from real views under its start (`PanelSwipe.claims(from:at:)`): a plain view inside
/// a scroll view makes the start an owner of horizontal motion only while that scroll view can scroll sideways now.
/// The views here are plain UIKit, none of them a `PanelSwipeMotionOwner`, so only the scroll view can claim.
@MainActor
final class PanelSwipeOwnersTests: XCTestCase {
  private var window: UIWindow?

  override func tearDown() {
    window?.isHidden = true
    window = nil
    super.tearDown()
  }

  /// Content wider than the scroll view: a sideways start on a view inside it is the scroll view's, both ways.
  func testWideContentOwnsASidewaysStart() {
    let (_, row) = scene(contentWidth: 600)
    XCTAssertTrue(atOwner(row, step: .right), "a rightward start on content that scrolls")
    XCTAssertTrue(atOwner(row, step: .left), "a leftward start on content that scrolls")
  }

  /// Content as wide as the scroll view, or narrower: nothing to scroll, so the start owns nothing.
  func testFittingContentOwnsNothing() {
    for width: CGFloat in [300, 200] {
      let (_, row) = scene(contentWidth: width)
      XCTAssertFalse(atOwner(row, step: .right), "content \(width) pt wide in a scroll view 300 pt wide")
    }
  }

  /// Horizontal insets count with the content: 290 pt of content with 5 pt each side fit a scroll view 300 pt wide,
  /// with 20 pt each side they run past it and scroll.
  func testInsetsCountWithTheContent() {
    let (fitting, fittingRow) = scene(contentWidth: 290)
    fitting.contentInset = UIEdgeInsets(top: 0, left: 5, bottom: 0, right: 5)
    XCTAssertFalse(atOwner(fittingRow, step: .right), "insets that leave nothing to scroll")
    let (wide, wideRow) = scene(contentWidth: 290)
    wide.contentInset = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)
    XCTAssertTrue(atOwner(wideRow, step: .right), "insets that make the content scroll")
  }

  /// A scroll view with scrolling turned off owns nothing, however wide its content.
  func testDisabledScrollingOwnsNothing() {
    let (scroll, row) = scene(contentWidth: 600)
    scroll.isScrollEnabled = false
    XCTAssertFalse(atOwner(row, step: .right))
  }

  /// A vertical first step reaches no owner, even on content that scrolls sideways.
  func testVerticalStepOwnsNothing() {
    let (_, row) = scene(contentWidth: 600)
    XCTAssertFalse(atOwner(row, step: .vertical))
  }

  // MARK: - Steps

  /// A window 400 × 400 with a scroll view 300 × 100 at (50, 150), away from the window's edges and its safe area,
  /// and inside it a plain row as wide as the content.
  private func scene(contentWidth: CGFloat) -> (UIScrollView, UIView) {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
    let root = UIView(frame: window.bounds)
    window.addSubview(root)
    let scroll = UIScrollView(frame: CGRect(x: 50, y: 150, width: 300, height: 100))
    scroll.contentInsetAdjustmentBehavior = .never
    scroll.contentSize = CGSize(width: contentWidth, height: 100)
    root.addSubview(scroll)
    let row = UIView(frame: CGRect(x: 0, y: 0, width: contentWidth, height: 100))
    scroll.addSubview(row)
    window.isHidden = false
    self.window = window
    return (scroll, row)
  }

  /// The window's swipe starts at an owner when its touch goes down in the middle of the scroll view's visible part.
  private func atOwner(_ view: UIView, step: PanelSwipe.Step) -> Bool {
    let start = CGPoint(x: 200, y: 200)
    return PanelSwipe.startsAtMotionOwner(PanelSwipe.claims(from: view, at: start), step: step)
  }
}
