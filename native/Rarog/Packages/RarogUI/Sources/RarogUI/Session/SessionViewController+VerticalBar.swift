#if os(iOS)
import UIKit

// The session screen's foot under a vertical bar on the trailing edge: the strip of a folded foldable, where the
// session header's buttons stand (`HeaderStripItems`). Owner: session screen.
extension SessionViewController {
  /// `viewDidLayoutSubviews`: under a trailing vertical bar the screen reaches under the strip (`SessionScreen`) and
  /// the foot runs to the screen's trailing edge, so the message field's card ends under the strip, below its buttons.
  /// The rest of the foot's stack (activity, merge and state cards, the decision dock in dock mode) runs with it: their
  /// hosts take no safe area. The transcript's content, the quote bar and the header keep the safe area. With the keyboard up the foot stands at the
  /// strip's height, where the header's buttons are, so it keeps the safe area's edge then (folded iPhone Duo
  /// simulator, iOS 27.2: the keyboard spans the whole width and the foot above it meets the strip's Pop-Up
  /// Terminal). Elsewhere the foot keeps the safe area's edge.
  func placeFootTrailing() {
    guard let footTrailingInSafeArea, let footTrailingAtEdge else { return }
    let atEdge = !keyboardCoversScreen && VerticalBarSide.of(view.window) == .trailing
    guard footTrailingAtEdge.isActive != atEdge else { return }
    // The field card's sides are its margins, which count from its safe area by default: under the strip that would
    // add the strip's width back and the card would still end before it.
    composer.insetsLayoutMarginsFromSafeArea = !atEdge
    if atEdge {
      footTrailingInSafeArea.isActive = false
      footTrailingAtEdge.isActive = true
    } else {
      footTrailingAtEdge.isActive = false
      footTrailingInSafeArea.isActive = true
    }
  }
}
#endif
