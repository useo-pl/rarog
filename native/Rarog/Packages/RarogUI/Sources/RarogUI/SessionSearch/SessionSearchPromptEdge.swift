import CoreGraphics

// The top edge of the message field that the phone's global search window stands over
// (`SessionSearchPlacement.overField`). The session screen on display reports it (`SessionViewController+SessionSearch`):
// the field with its floating row, in window coordinates, `nil` while the field hides, the screen is out of the window
// or a drawer covers it. Screens come and go in either order, so every report carries the screen it came from, and a
// screen's withdrawal clears only its own report: the screen leaving never clears the edge of the screen coming in.
// Owner: shortcuts.

/// The message field's top edge and the screen that reported it.
struct SessionSearchPromptEdge: Equatable {
  /// The top of the field with its floating row, window coordinates.
  let y: CGFloat
  /// The reporting screen.
  let screen: ObjectIdentifier
}

extension SessionSearch {
  /// A screen reports its field's top edge (`y`) or withdraws its report (`nil`). The value is written only when it
  /// changed: the screen reports on every layout pass, and every write wakes the window that reads it.
  func reportPromptEdge(_ y: CGFloat?, from screen: AnyObject) {
    let id = ObjectIdentifier(screen)
    guard let y else {
      if promptEdge?.screen == id { promptEdge = nil }
      return
    }
    let edge = SessionSearchPromptEdge(y: y, screen: id)
    if promptEdge != edge { promptEdge = edge }
  }
}
