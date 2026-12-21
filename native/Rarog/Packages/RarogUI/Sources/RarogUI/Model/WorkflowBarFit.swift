import Foundation

// The workflow bar of a delegation on the activity line (`ActivitySegmentsView`): its width and its fit in the status
// pill. Owner: transcript.

/// One segment per plan phase, ``gap`` apart, ``segment`` wide where the line has room: the field card's band, the
/// foot's own card and the widened status pill. In the narrow status pill the label comes first: the bar shows only
/// beside the whole label, narrowed down to ``leastSegment`` per segment if needed, and hides there otherwise, so the
/// pill never pushes the floating row's buttons and never cuts the label for the bar
/// (``narrowLine(count:label:hasDetail:room:gap:)``).
enum WorkflowBarFit {
  /// The segment's full width.
  static let segment: CGFloat = 12
  /// The narrowest segment the narrow pill draws.
  static let leastSegment: CGFloat = 4
  static let gap: CGFloat = 3

  /// The width of `count` segments, each `segment` wide.
  static func width(count: Int, segment: CGFloat = segment) -> CGFloat {
    guard count > 0 else { return 0 }
    return CGFloat(count) * segment + CGFloat(count - 1) * gap
  }

  /// The segment width in a bar laid out `width` wide: the full width while the bar has it, less when it narrowed.
  static func segment(count: Int, in width: CGFloat) -> CGFloat {
    guard count > 0 else { return 0 }
    return min(segment, max(0, (width - CGFloat(count - 1) * gap) / CGFloat(count)))
  }

  /// The least width of a detail cut in the status pill: narrower it would show a letter or two, so it hides.
  static let leastDetail: CGFloat = 48

  /// What shows beside the label in the status pill.
  struct NarrowLine: Equatable {
    var bar: Bool
    var detail: Bool
  }

  /// The status pill's line: `room` is the width the label, the detail and the bar share, with the `gap` in front of
  /// the detail and of the bar; `label` and `detail` are their whole widths (`nil`: no detail). The bar shows while the
  /// whole label and the bar at its least width fit, or always with `keepsBar` (the widened pill). The detail gives way
  /// to both: it shows while what is left after the label, the bar at its full width and its own gap holds it whole or
  /// at least ``leastDetail``; otherwise it leaves with its gap, so a cut label runs up to the clock.
  static func narrowLine(
    count: Int, label: CGFloat, detail: CGFloat?, room: CGFloat, gap: CGFloat, keepsBar: Bool = false
  ) -> NarrowLine {
    let bar = count > 0 && (keepsBar || label + gap + width(count: count, segment: leastSegment) <= room)
    let left = room - label - (bar ? gap + width(count: count) : 0) - gap
    let shows = detail.map { left > 0 && left >= min($0, leastDetail) } ?? false
    return NarrowLine(bar: bar, detail: shows)
  }
}
