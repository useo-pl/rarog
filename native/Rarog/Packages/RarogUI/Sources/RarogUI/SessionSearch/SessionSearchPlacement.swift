import CoreGraphics

// Where the session search window stands when it opens from the siblings chip of the tab bar: under the anchor the bar
// reports (`SessionSearchMachine.anchor`, window coordinates), its leading edge on the anchor's, 340 pt wide, kept
// inside the app window by an 8 pt margin and as tall as the room under the anchor allows. The global window (Cmd+K,
// the magnifier, the current tab) has no anchor and stays centred (`SessionSearchOverlay`). Pure geometry, tested on
// macOS (`SessionSearchPlacementTests`). Owner: shortcuts.

public struct SessionSearchPlacement: Equatable, Sendable {
  /// The window's width under the bar.
  public static let anchoredWidth: CGFloat = 340
  /// Room between the anchor's bottom edge and the window's top edge.
  public static let anchorGap: CGFloat = 4
  /// The least room between the window and the edges of the app window.
  public static let margin: CGFloat = 8

  /// The window's top-leading corner in the coordinates of the container.
  public let origin: CGPoint
  public let width: CGFloat
  /// The tallest the window may grow: down to the margin over the container's bottom edge.
  public let maxHeight: CGFloat

  /// The window under `anchor` (window coordinates) inside `container` (the overlay's frame, window coordinates).
  public static func anchored(under anchor: CGRect, in container: CGRect) -> SessionSearchPlacement {
    let width = max(0, min(anchoredWidth, container.width - 2 * margin))
    let leading = anchor.minX - container.minX
    let x = max(margin, min(leading, container.width - margin - width))
    let y = max(margin, anchor.maxY - container.minY + anchorGap)
    return SessionSearchPlacement(
      origin: CGPoint(x: x, y: y), width: width, maxHeight: max(0, container.height - y - margin))
  }
}
