#if os(iOS)
import SwiftUI

// The pop-up terminal circle in a project header of the tree. Owner: list and terminal.

/// The project's shell in the pop-up window (the Cmd+F window), as a circle in the project header before the Recent
/// Sessions clock (`TreeHeaderCircleStyle`). While the project's pop-up window stands open the circle is on: the
/// selected fill with the selection rim and `text` ink, and the reader hears it selected.
struct TreeTerminalButton: View {
  let name: String
  var width: CGFloat = SessionListMetrics.treeButtonWidth
  var reach: CGFloat = 0
  var ground: ControlGround = .box
  /// The project's pop-up window stands open.
  var selected = false
  let open: () -> Void

  static let symbol = "terminal"

  var body: some View {
    Button(action: open) {
      Image(systemName: Self.symbol)
    }
    .buttonStyle(TreeHeaderCircleStyle(width: width, reach: reach, ground: ground, selected: selected))
    .pointerTip(UICopy.shortcutPopupShell)
    .accessibilityLabel(UICopy.treePopupLabel(name))
    .accessibilityIdentifier("tree.terminal.\(name)")
  }
}
#endif
