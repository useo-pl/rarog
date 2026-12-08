#if os(iOS)
import SwiftUI

// The session list as a drawer over the split view (`ListPlacement.drawer`, an unfolded foldable in portrait). Owner:
// app shell.

/// The list where it is a drawer, drawn over the split view, which then stands at the screen alone:
/// - no screen open: the list fills the window, as the stack's list does;
/// - a screen open, the drawer closed: the list waits off the leading edge, hidden and out of reach, so it keeps its
///   scroll position and the rows it built. It stays opaque there, so a close slides the whole box out instead of
///   fading it on the way;
/// - the drawer open: the list in its box at `width` from the leading edge, over a dimmed session. A tap or a leftward
///   swipe on the session closes it, as does VoiceOver's escape gesture; the list is modal for VoiceOver.
/// The list keeps one identity through all three, so the drawer slides instead of building a new list.
///
/// A swipe from the left edge of the window (`DrawerEdgeSwipe`) pulls the closed drawer out under the finger, the
/// dim deepening with it; lifted after ``ListDrawerPull/opens`` it opens, shorter it springs back. Under Reduce Motion
/// the drawer does not follow the finger: it opens once the swipe reaches that length. The swipe rests while the right
/// panel's drawer, a sheet, a popup, a presented controller or the session search window stands over the session.
struct ListDrawer<Content: View>: View {
  let navigation: RarogNavigation
  /// The open drawer's width (`ListDrawerMetrics`).
  let width: CGFloat
  @ViewBuilder let content: Content
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The session search window: the edge swipe rests while it stands (it is an overlay, not a presentation).
  @Environment(SessionSearch.self) private var search: SessionSearch?
  /// How far the closed drawer stands out under a finger swiping from the left edge; `nil` = no swipe.
  @State private var pull: CGFloat?

  /// The dim over the session beside the open drawer.
  static var dim: Double { 0.25 }
  /// A leftward drag on the session at least this long closes the drawer.
  static var closingSwipe: CGFloat { 40 }

  var body: some View {
    let full = navigation.detail == nil
    let open = navigation.drawerOpen && !full
    let shown = full || open
    let pulled = open || full ? nil : pull
    ZStack(alignment: .topLeading) {
      if open || pulled != nil {
        Color.black.opacity(open ? Self.dim : Self.dim * Double((pulled ?? 0) / max(width, 1)))
          .contentShape(Rectangle())
          .onTapGesture { navigation.closeDrawerFromOutside() }
          .gesture(
            DragGesture(minimumDistance: 12).onEnded { drag in
              if drag.translation.width <= -Self.closingSwipe { navigation.closeDrawerFromOutside() }
            }
          )
          // Last, so the gestures extend with the dim: a content shape taken after it covered only the safe area, and
          // a tap or swipe in the window's side or top insets reached the session under the dim.
          .ignoresSafeArea()
          .allowsHitTesting(open)
          .accessibilityHidden(true)
          .transition(.opacity)
      }
      NavigationStack { content }
        .frame(width: full ? nil : width)
        .frame(maxWidth: full ? .infinity : nil, maxHeight: .infinity, alignment: .leading)
        .offset(x: offset(shown: shown, pulled: pulled))
        .opacity(ListDrawerMetrics.opacity(shown: shown, pulled: pulled != nil, reduceMotion: reduceMotion))
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(shown ? .isModal : [])
        .accessibilityAction(.escape) { navigation.closeDrawerFromOutside() }
        .accessibilityIdentifier("list.drawer")
    }
    // The whole overlay, from the leading edge: without the dim the layer would shrink to the drawer's width, the
    // overlay would centre it, and the closed drawer would stand out into the session.
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .animation(Motion.animation(for: .surface, reduceMotion: reduceMotion), value: open)
    .background {
      DrawerEdgeSwipe(
        edge: .left,
        enabled: !full && opensFromEdge,
        blocked: { [weak search] window in InspectorDrawer.edgeBlocked(window: window, search: search) },
        moved: { travel in edgeMoved(travel) },
        ended: { travel in edgeEnded(travel) })
    }
  }

  /// Where the list stands across: in place when shown, off the leading edge with its shadow when closed (in place under
  /// Reduce Motion, where it fades), and as far out as the finger pulled it during an edge swipe.
  private func offset(shown: Bool, pulled: CGFloat?) -> CGFloat {
    if shown || reduceMotion { return 0 }
    guard let pulled else { return ListDrawerMetrics.hiddenOffset(width: width) }
    // A pull counts from the window's edge, so the box's edge stays under the finger.
    return -(width + ControlMetrics.Box.screenInset) + pulled
  }

  /// The swipe from the left edge opens the drawer only over an open screen with the drawer closed and nothing in
  /// front of the session: no right panel drawer, no window or form of the app.
  private var opensFromEdge: Bool {
    navigation.detail != nil && !navigation.drawerOpen && navigation.inspector.sheet == nil
      && navigation.sheet == nil && navigation.popup == nil
  }

  private func edgeMoved(_ travel: CGFloat) {
    guard opensFromEdge else { return }
    if reduceMotion {
      if ListDrawerPull.opensOnRelease(translation: travel) { navigation.setDrawerOpen(true, cause: .edge) }
      return
    }
    pull = ListDrawerPull.reveal(translation: travel, width: width)
  }

  private func edgeEnded(_ travel: CGFloat?) {
    let opens = travel.map(ListDrawerPull.opensOnRelease(translation:)) ?? false
    withAnimation(Motion.animation(for: .surface, reduceMotion: reduceMotion)) {
      if opens, opensFromEdge { navigation.setDrawerOpen(true, cause: .edge) }
      pull = nil
    }
  }
}
#endif
