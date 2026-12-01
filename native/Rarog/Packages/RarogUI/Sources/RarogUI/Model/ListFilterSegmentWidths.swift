import CoreGraphics

// Widths of the list filter segments in their track. Owner: list.

/// How wide each filter segment stands (`ListFilterBar`). The segments stand in one track, `inset` from its edge and
/// `gap` apart, like every segmented control, so the plate under the chosen segment is one segment of the track. When
/// the segments fit, they share the track's room equally, and a segment whose content is wider than an equal share
/// keeps its own width while the others split the rest; when they do not fit, each keeps its own width and the row
/// scrolls sideways. Pure numbers, tested on macOS.
enum ListFilterSegmentWidths {
  /// The plate's distance from the track's edge.
  static let inset = ControlMetrics.Segment.regular.inset
  /// The gap between two segments.
  static let gap = CapsuleSegments.Geometry.gap

  /// - Parameters:
  ///   - ideal: each segment's own width (glyph, count and padding).
  ///   - available: the track's width; 0 or less before it is measured.
  static func widths(ideal: [CGFloat], available: CGFloat) -> [CGFloat] {
    let room = available - 2 * inset - CGFloat(max(0, ideal.count - 1)) * gap
    guard ideal.reduce(0, +) < room else { return ideal }
    var widths = ideal
    var open = Set(ideal.indices)
    var left = room
    // Water-filling: a segment wider than the equal share of the room left keeps its width and leaves the share to
    // the others; the rest get that share.
    while !open.isEmpty {
      let share = left / CGFloat(open.count)
      let wide = open.filter { ideal[$0] > share }
      if wide.isEmpty {
        for index in open { widths[index] = share }
        break
      }
      for index in wide {
        open.remove(index)
        left -= ideal[index]
      }
    }
    return widths
  }

  /// Where each segment of `widths` starts in the track: after the inset and the segments and gaps before it.
  static func origins(_ widths: [CGFloat]) -> [CGFloat] {
    var x = inset
    return widths.map { width in
      defer { x += width + gap }
      return x
    }
  }

  /// The track's width around segments of `widths`.
  static func trackWidth(_ widths: [CGFloat]) -> CGFloat {
    widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * gap + 2 * inset
  }
}
