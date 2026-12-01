import CoreGraphics

/// Sizes of the shared controls: icon circles, text buttons, segments, pills, window rows and the list box.
/// A control drawn smaller than the touch target keeps a 44 pt target around it. Plain numbers, tested as relations
/// on macOS (`ControlMetricsTests`). Corner radii live in `Radius` (the box takes `Radius.box`).
enum ControlMetrics {
  /// The touch target of every control.
  static let target: CGFloat = 44

  /// The transparent band on each side of a control `visible` high that makes up its target.
  static func slack(for visible: CGFloat) -> CGFloat { max(0, (target - visible) / 2) }

  enum Icon {
    /// Large icon circle: the circle is the whole target.
    static let large: CGFloat = 44
    /// Small icon circle, inside a 44 pt target.
    static let small: CGFloat = 32
    /// The circle in the project header, inside a 44 pt target.
    static let projectHeader: CGFloat = 30
    /// Buttons in the message field, inside a 44 pt target; the field's buttons keep their own tuned size.
    static let field: CGFloat = 40
    /// Gap between the field's buttons, as between its leading controls.
    static let fieldSpacing: CGFloat = 6
  }

  enum TextButton {
    static let height: CGFloat = 36
    static let smallHeight: CGFloat = 32
    static let horizontalPadding: CGFloat = 16
  }

  /// A segmented control: its height, the inset of the plate from its edge, and the plate's height.
  struct Segment: Sendable {
    let height: CGFloat
    let inset: CGFloat
    let plate: CGFloat

    static let regular = Segment(height: 44, inset: 4, plate: 36)
    static let small = Segment(height: 32, inset: 3, plate: 26)
  }

  enum Pill {
    static let height: CGFloat = 32
  }

  /// Rows of a window (settings, new session).
  enum WindowRow {
    /// A row with a single line.
    static let plain: CGFloat = 46
    /// One line with a subtitle.
    static let subtitled: CGFloat = 56
    /// Two lines.
    static let twoLine: CGFloat = 68
  }

  enum Box {
    /// The list box and the panel from the screen's edge.
    static let screenInset: CGFloat = 8
  }
}
