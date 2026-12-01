#if os(iOS)
import SwiftUI

// The pop-up terminal circle in a project header of the tree. Owner: list and terminal.

/// The project's shell in the pop-up window (the Cmd+F window), as the middle circle of the project header, between
/// "+" and "⋯" (`TreeHeaderCircleStyle`). It stands also with the terminal off on the server; the tap then says why
/// (`RarogNavigation.togglePopup`). The circle has no on state: with the project's pop-up window open it looks like
/// "+" and "⋯".
struct TreeTerminalButton: View {
  let name: String
  var width: CGFloat = SessionListMetrics.treeButtonWidth
  var reach: CGFloat = 0
  var ground: ControlGround = .box
  let open: () -> Void

  static let symbol = "terminal"

  var body: some View {
    Button(action: open) {
      Image(systemName: Self.symbol)
    }
    .buttonStyle(TreeHeaderCircleStyle(width: width, reach: reach, ground: ground, selected: false))
    .pointerTip(UICopy.shortcutPopupShell)
    .accessibilityLabel(UICopy.treePopupLabel(name))
    .accessibilityIdentifier("tree.terminal.\(name)")
  }
}
#endif
