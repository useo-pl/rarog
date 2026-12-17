import CoreGraphics

// Where the session search window stands when it opens from the siblings chip of the tab bar: under the anchor the bar
// reports (`SessionSearchMachine.anchor`, window coordinates), its leading edge on the anchor's, 340 pt wide, kept
// inside the app window by an 8 pt margin and as tall as the room under the anchor allows. The global window (Cmd+K,
// the magnifier, the current tab) has no anchor: centred on the iPad, on the phone over the message field the session
// screen reports (``overField(edge:in:least:)``, `SessionSearchPromptEdge`). Pure geometry, tested on macOS
// (`SessionSearchPlacementTests`). Owner: shortcuts.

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

  /// The phone's global window over the message field: its bottom edge ``fieldGap`` over the field's top, its height
  /// up to the margin under the container's top edge.
  public struct OverField: Equatable, Sendable {
    /// Room between the container's bottom edge and the window's bottom edge.
    public let bottomInset: CGFloat
    /// The tallest the window may grow; the list inside scrolls when its rows need more.
    public let maxHeight: CGFloat
  }

  /// Room between the window's bottom edge and the top of the message field.
  public static let fieldGap: CGFloat = 8

  /// The window over the field whose top edge stands at `edge` (window coordinates; the field with its floating row)
  /// inside `container` (the overlay's frame, window coordinates, its bottom at the keyboard's top). `least`: the
  /// window's height with the search field and one row. `nil` = no field reported, or the room over it is lower than
  /// `least` (a phone turned sideways): the window stands at the container's bottom over whatever is there.
  public static func overField(edge: CGFloat?, in container: CGRect, least: CGFloat) -> OverField? {
    guard let edge else { return nil }
    let bottomInset = max(margin, container.maxY - edge + fieldGap)
    let maxHeight = container.height - bottomInset - margin
    guard maxHeight >= least else { return nil }
    return OverField(bottomInset: bottomInset, maxHeight: maxHeight)
  }
}
