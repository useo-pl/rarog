#if os(iOS)
import RarogCore
import SwiftUI

// The iPad panel's column under the window's swipe (`PanelSwipeHost`): only the panel's box follows the finger, over
// the session, while the split view keeps its widths, so the transcript is laid out once, after the lift. A lift past
// the threshold opens or closes the column (`RarogNavigation.commitPanelSwipe`); the swap hides the list column with
// the list toggle's animation. Owner: panel.

/// The panel's box as the finger holds it: the session it shows, the swipe's action and the box's offset from its
/// place (`nil` = it does not follow, under Reduce Motion).
struct PanelPull: Equatable {
  let sessionId: String
  let action: PanelSwipe.Action
  var offset: CGFloat?

  /// The box's offset from its place for a finger `travel` pt along the swipe, for a box that travels `span` pt to
  /// leave the window: coming in it starts `span` out and comes in with the finger, going out it leaves with it; never
  /// past its place and never past `span`.
  static func offset(_ action: PanelSwipe.Action, travel: CGFloat, span: CGFloat) -> CGFloat {
    let moved = ListDrawerPull.reveal(translation: travel, width: span)
    return action == .closePanel ? moved : span - moved
  }

  /// The session whose box the pull draws where the split view draws none yet: only while it follows the finger.
  var shownSession: String? { offset == nil ? nil : sessionId }
}

/// Lends the panel column's moves to the window's swipe: the box follows the finger before the lift, and the lift
/// commits the action or lets the box go back.
struct PanelColumnSwipe: View {
  let store: RarogStore
  let navigation: RarogNavigation
  let followers: PanelSwipeFollowers
  /// The window's width: the column the swap leaves the panel.
  let window: CGFloat
  @Binding var panel: PanelPlacement
  @Binding var pull: PanelPull?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    PanelSwipeFollow(
      followers: followers, side: .panel, moved: { travel in moved(travel) }, ended: { travel in ended(travel) },
      began: { action in began(action) })
  }

  private var surface: Animation? {
    Motion.animation(for: .surface, reduceMotion: reduceMotion)
  }

  /// How far the box travels to leave the window: its place's width and its shadow.
  private var span: CGFloat {
    CGFloat(navigation.inspector.displayedWidth + InspectorDrawerMotion.shadowReach)
  }

  private func began(_ action: PanelSwipe.Action) {
    guard let id = navigation.inspectorSession(store.state) else { return pull = nil }
    let offset = reduceMotion ? nil : PanelPull.offset(action, travel: 0, span: span)
    withTransaction(Transaction(animation: nil)) { pull = PanelPull(sessionId: id, action: action, offset: offset) }
  }

  private func moved(_ travel: CGFloat) {
    guard var held = pull, held.offset != nil else { return }
    held.offset = PanelPull.offset(held.action, travel: travel, span: span)
    withTransaction(Transaction(animation: nil)) { pull = held }
  }

  /// The finger lifted after `travel` (`nil` = the swipe was cancelled): past the threshold the action commits and the
  /// box settles from where it stands, into its place or out of the window; shorter, it goes back where it started.
  /// The split view's padding takes the new width at once, as the button's move does (`PanelMotion`).
  private func ended(_ travel: CGFloat?) {
    guard let held = pull else { return }
    let state = store.state
    let lifts = travel.map(ListDrawerPull.opensOnRelease(translation:)) ?? false
    var committed = false
    if lifts, navigation.inspectorSession(state) == held.sessionId {
      withAnimation(surface) {
        committed = navigation.commitPanelSwipe(held.action, state: state, window: Double(window))
      }
    }
    guard committed, held.offset != nil else {
      // Nothing moved under Reduce Motion: a commit goes through `PanelMotion` like the button's.
      return withAnimation(surface) { pull = nil }
    }
    let target = PanelPlacement.target(navigation: navigation, state: store.state)
    withTransaction(Transaction(animation: nil)) { panel.reserve = target.reserve }
    withAnimation(surface) {
      panel.sessionId = target.sessionId
      pull = nil
    }
  }
}
#endif
