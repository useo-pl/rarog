import CoreGraphics
@testable import RarogUI
import Testing

// Widths of the list filter segments. Owner: list.

@Suite("list filter segments: widths")
struct ListFilterSegmentWidthsTests {
  /// The segments stand in one track: 4 pt from its edge and 2 pt apart, like every segmented control
  /// (`ControlMetrics.Segment.regular`, `CapsuleSegments.Geometry.gap`), so the plate under the chosen segment is one
  /// segment of the track. 294 pt leave 294 − 2 · 4 − 3 · 2 = 280 pt for the four columns.
  @Test("segments that fit share the track equally inside its inset and gaps")
  func equalShares() {
    #expect(ListFilterSegmentWidths.widths(ideal: [50, 60, 55, 52], available: 294) == [70, 70, 70, 70])
  }

  @Test("a segment wider than an equal share keeps its width, the others split the rest")
  func wideSegmentKeepsItsWidth() {
    #expect(ListFilterSegmentWidths.widths(ideal: [40, 130, 40, 40], available: 294) == [50, 130, 50, 50])
  }

  @Test("segments that do not fit keep their own widths, so the row scrolls instead of truncating")
  func overflowKeepsIdeal() {
    let ideal: [CGFloat] = [70, 72, 70, 70]
    // 282 pt of content need 296 pt of track with the inset and the gaps.
    #expect(ListFilterSegmentWidths.widths(ideal: ideal, available: 295) == ideal)
    #expect(ListFilterSegmentWidths.widths(ideal: ideal, available: 0) == ideal, "column not measured yet")
  }

  @Test("each segment starts after the track's inset and the gaps before it; the track ends one inset after the last")
  func origins() {
    let widths: [CGFloat] = [50, 130, 50, 50]
    #expect(ListFilterSegmentWidths.origins(widths) == [4, 56, 188, 240])
    #expect(ListFilterSegmentWidths.trackWidth(widths) == 294)
  }
}
