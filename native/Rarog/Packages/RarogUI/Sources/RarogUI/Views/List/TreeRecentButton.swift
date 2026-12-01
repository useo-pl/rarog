#if os(iOS)
import SwiftUI

// The Recent Sessions clock in a project header of the tree. Owner: list and projects.

/// Recent Sessions of the project as a circle in the project header, before the note (`TreeHeaderCircleStyle`).
struct TreeRecentButton: View {
  let name: String
  var width: CGFloat = SessionListMetrics.treeButtonWidth
  var reach: CGFloat = 0
  var ground: ControlGround = .box
  let open: () -> Void

  static let symbol = "clock.arrow.circlepath"

  var body: some View {
    Button(action: open) {
      Image(systemName: Self.symbol)
    }
    .buttonStyle(TreeHeaderCircleStyle(width: width, reach: reach, ground: ground))
    .pointerTip(UICopy.recentSessionsTitle)
    .accessibilityLabel(UICopy.recentSessionsLabel(name))
    .accessibilityIdentifier("tree.recent.\(name)")
  }
}
#endif
