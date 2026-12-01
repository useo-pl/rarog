#if os(iOS)
import SwiftUI

// The "+" circle in a project header of the tree. Owner: list and projects.

/// New Session in the project as the first circle of the project header (`TreeHeaderCircleStyle`): the quick start
/// in the header's directory, the same as New Session in the header's context menu, without the form. Dimmed while a
/// start is under way.
struct TreeNewSessionButton: View {
  let name: String
  var width: CGFloat = SessionListMetrics.treeButtonWidth
  var reach: CGFloat = 0
  var ground: ControlGround = .box
  /// A start is under way (`RarogNavigation.creating`).
  var creating = false
  let start: () -> Void

  var body: some View {
    Button(action: start) {
      Image(systemName: "plus")
    }
    .buttonStyle(TreeHeaderCircleStyle(width: width, reach: reach, ground: ground))
    .disabled(creating)
    .pointerTip(UICopy.newSessionTitle)
    .accessibilityLabel(UICopy.newSessionTitle)
    .accessibilityIdentifier("tree.new.\(name)")
  }
}
#endif
