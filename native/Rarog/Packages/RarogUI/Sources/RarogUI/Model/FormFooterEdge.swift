import CoreGraphics

// When the pinned footer of a form window shows its edge. Owner: shared look.

/// The footer of a form window is opaque on the window fill. At rest it is flush with the content; while content
/// scrolls under it, a top edge and a soft upward shadow separate the two, like the list footer. Pure numbers, tested
/// on macOS.
enum FormFooterEdge {
  /// Less than this under the footer is measurement noise, not a row.
  private static let tolerance: CGFloat = 0.5

  /// - Parameters:
  ///   - contentHeight: the height of the scrolled content.
  ///   - offsetY: the scroll offset (below zero at rest when the content has a top inset).
  ///   - containerHeight: the height of the scroll view.
  ///   - bottomInset: the room the footer takes at the bottom of the scroll view.
  static func shows(contentHeight: CGFloat, offsetY: CGFloat, containerHeight: CGFloat, bottomInset: CGFloat) -> Bool {
    let visibleBottom = offsetY + containerHeight - bottomInset
    return contentHeight - visibleBottom > tolerance
  }
}
