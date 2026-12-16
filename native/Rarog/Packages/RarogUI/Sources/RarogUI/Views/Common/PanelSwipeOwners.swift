#if os(iOS)
import UIKit

// The window's swipe reads what stands under its start (`PanelSwipe.startsAtMotionOwner`): the views from the touched
// one up to the window, each with its claim on horizontal motion. Owner: app shell.

/// A view that tells the window's swipe whether a move that starts on it is its own: the terminal's key bar, the
/// terminal with a selection, a list whose rows have swipe actions. RarogUI declares it, so the terminal's package
/// can adopt it.
@MainActor
public protocol PanelSwipeMotionOwner: UIView {
  /// The claim for a touch that went down at `point` (in this view's coordinates); `nil` = none.
  func panelSwipeClaim(at point: CGPoint) -> PanelSwipe.MotionClaim?
}

extension PanelSwipe {
  /// How far around selected text a start still counts as on it: the selection's handles reach out of its rects.
  static let selectionReach: CGFloat = 22

  /// The claims of the views from `view` up to its window, for a touch that went down at `point` (window points).
  @MainActor
  static func claims(from view: UIView?, at point: CGPoint) -> [MotionClaim] {
    var claims: [MotionClaim] = []
    var current = view
    while let item = current, !(item is UIWindow) {
      let local = item.convert(point, from: nil)
      if let owner = item as? any PanelSwipeMotionOwner, let claim = owner.panelSwipeClaim(at: local) {
        claims.append(claim)
      }
      if let text = item as? UITextView, onSelection(text, at: local) {
        claims.append(.owner)
      }
      if let scroll = item as? UIScrollView, scroll.isScrollEnabled {
        let inset = scroll.adjustedContentInset
        claims.append(.scroll(
          contentWidth: Double(scroll.contentSize.width + inset.left + inset.right), width: Double(scroll.bounds.width)))
      }
      current = item.superview
    }
    return claims
  }

  /// The touch went down on the text view's selected text or next to it, where its handles stand.
  @MainActor
  private static func onSelection(_ text: UITextView, at point: CGPoint) -> Bool {
    guard let range = text.selectedTextRange, !range.isEmpty else { return false }
    return text.selectionRects(for: range).contains { rect in
      rect.rect.insetBy(dx: -selectionReach, dy: -selectionReach).contains(point)
    }
  }
}
#endif
