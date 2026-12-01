import CoreGraphics
@testable import RarogUI
import Testing

// Control sizes (`Model/ControlMetrics.swift`) as relations only: every control keeps a 44 pt touch target, and
// the inner pieces fit the control around them.

@Suite("control metrics: touch targets and inner pieces")
struct ControlMetricsTests {
  @Test("the large icon circle holds the whole 44 pt target")
  func largeCircleHoldsTarget() {
    #expect(ControlMetrics.Icon.large >= ControlMetrics.target)
  }

  @Test("every visible control smaller than the target sits inside a 44 pt target")
  func smallControlsFitTarget() {
    let visible = [
      ControlMetrics.Icon.small, ControlMetrics.Icon.projectHeader, ControlMetrics.Icon.field,
      ControlMetrics.TextButton.height, ControlMetrics.TextButton.smallHeight, ControlMetrics.Pill.height,
    ]
    for size in visible {
      #expect(size < ControlMetrics.target, "\(size)")
      #expect(ControlMetrics.slack(for: size) * 2 + size == ControlMetrics.target, "\(size)")
    }
  }

  @Test("the segment plate is smaller than the segment by twice the inset, in both sizes")
  func segmentPlate() {
    let regular = ControlMetrics.Segment.regular
    let small = ControlMetrics.Segment.small
    #expect(regular.plate == regular.height - 2 * regular.inset)
    #expect(small.plate == small.height - 2 * small.inset)
    #expect(regular.height >= ControlMetrics.target)
    #expect(small.height < regular.height)
  }

  @Test("window rows: plain under one line with a subtitle under two lines, all at least the target")
  func windowRows() {
    #expect(ControlMetrics.WindowRow.plain >= ControlMetrics.target)
    #expect(ControlMetrics.WindowRow.plain < ControlMetrics.WindowRow.subtitled)
    #expect(ControlMetrics.WindowRow.subtitled < ControlMetrics.WindowRow.twoLine)
  }
}
