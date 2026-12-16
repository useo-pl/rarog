// Whether the window's swipe starts at an owner of horizontal motion (`PanelSwipe.Input.startAtMotionOwner`): what
// each view from the touched one up to the window claims, and the first step's direction. Logic without UIKit, tested
// on macOS; the chain is read in `Views/Common/PanelSwipeOwners`. Owner: app shell.

extension PanelSwipe {
  /// What one view between the touched view and the window says about horizontal motion.
  public enum MotionClaim: Sendable, Equatable {
    /// A scroll view that scrolls: its content's width with the horizontal insets, and its own width.
    case scroll(contentWidth: Double, width: Double)
    /// A view that keeps every horizontal move that starts on it: the terminal's key bar with its arrows, selected
    /// text or a selection's handle, the terminal with a selection.
    case owner
    /// A row with swipe actions: `right` when a rightward swipe shows actions, `left` when a leftward one does.
    case rowActions(right: Bool, left: Bool)
  }

  /// The swipe starts at an owner of horizontal motion when any view on the chain claims a move in the step's
  /// direction: a scroll view that can scroll across now (by more than 1 pt), an owner, or a row with actions on
  /// that side. A vertical step reaches no owner: it scrolls anyway.
  public static func startsAtMotionOwner(_ claims: [MotionClaim], step: Step) -> Bool {
    guard step != .vertical else { return false }
    return claims.contains { claim in
      switch claim {
      case .scroll(let contentWidth, let width): contentWidth > width + 1
      case .owner: true
      case .rowActions(let right, let left): step == .right ? right : left
      }
    }
  }
}
