#if os(iOS)
import RarogUI
import UIKit

// The window's swipe over the terminal (`PanelSwipe`): without a selection the surface has no use for a horizontal
// move, so a rightward swipe on it brings in the session list; with a selection the finger extends the selection.
// Owner: terminal.

extension SwiftTermSurface: PanelSwipeMotionOwner {
  public func panelSwipeClaim(at point: CGPoint) -> PanelSwipe.MotionClaim? {
    hasActiveSelection ? .owner : nil
  }
}
#endif
