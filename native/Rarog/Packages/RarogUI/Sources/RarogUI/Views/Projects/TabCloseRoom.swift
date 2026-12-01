#if os(iOS)
import SwiftUI

// The room for the "×" after the label of the current tab. Owner: projects and tabs.

/// The room after a tab's label for the "×": open on the current session or terminal tab (`TabTokens.closeSpace`
/// wider than the tab as a sibling), closed to nothing on the others. Its width follows the bar's animation of a
/// change of the current tab, and the plate under the tab (`ProjectTabButton`) takes the tab's width as it moves; its
/// content comes and goes at once, and the room clips the "×" while it opens, so the "×" never lies over the next
/// tab.
struct TabCloseRoom<Content: View>: View {
  let open: Bool
  @ViewBuilder let content: Content

  var body: some View {
    ZStack(alignment: .leading) {
      content
    }
      .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .leading)
      .clipped()
      // The group takes the animated frame from the bar and lays the "×" out in it, so a "×" that comes in on a tab
      // that moves stands at the tab's current place, not at its final one.
      .geometryGroup()
      .frame(width: open ? TabTokens.closeTarget : 0)
  }
}
#endif
