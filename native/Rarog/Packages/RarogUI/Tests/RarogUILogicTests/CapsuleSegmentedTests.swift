import CoreGraphics
@testable import RarogUI
import Testing

// Columns of the capsule segmented control (`Views/Common/CapsuleSegmented.swift`): the drawing, the sliding plate
// and the accessibility check all take the segment frames from `CapsuleSegments.Geometry`. Owner: shared look.

@Suite("capsule segments: columns and plate")
struct CapsuleSegmentedTests {
  static let sizes: [ControlMetrics.Segment] = [.regular, .small]

  @Test("the plate stands under the chosen segment, inset from the track on every side, for each choice")
  func plateUnderChosen() {
    for size in Self.sizes {
      let geometry = CapsuleSegments.Geometry(size: size)
      let bounds = CGSize(width: 320, height: size.height)
      let slots = geometry.slots(count: 4, in: bounds)
      for index in slots.indices {
        let plate = geometry.plate(selected: index, count: 4, in: bounds)
        #expect(plate == slots[index], "plate \(index)")
        #expect(plate.minY == size.inset && bounds.height - plate.maxY == size.inset, "inset top and bottom")
        #expect(plate.height == size.plate, "plate height")
      }
      #expect(slots.first?.minX == size.inset && bounds.width - (slots.last?.maxX ?? 0) == size.inset, "inset sides")
    }
  }

  @Test("columns run left to right with the same width and the same gap, and fill the track")
  func equalColumns() {
    let geometry = CapsuleSegments.Geometry(size: .regular)
    let slots = geometry.slots(count: 4, in: CGSize(width: 320, height: 44))
    let widths = Set(slots.map { ($0.width * 1000).rounded() })
    #expect(widths.count == 1, "one column width: \(slots.map(\.width))")
    for (left, right) in zip(slots, slots.dropFirst()) {
      #expect(abs(right.minX - left.maxX - CapsuleSegments.Geometry.gap) < 0.001, "gap \(left) \(right)")
    }
  }

  @Test("the ideal width gives every column the widest title, so a short title sits in a column as wide as a long one")
  func idealWidthFromWidestTitle() {
    let geometry = CapsuleSegments.Geometry(size: .regular)
    let titles: [CGFloat] = [24, 30, 92, 28]
    let width = geometry.idealWidth(titles: titles)
    let slots = geometry.slots(count: titles.count, in: CGSize(width: width, height: 44))
    for (title, slot) in zip(titles, slots) {
      #expect(slot.width >= 92 + 2 * geometry.labelPadding, "column holds the widest title: \(title) in \(slot)")
    }
    // A wider frame than the ideal one spreads the same equal columns, it does not leave room at the end.
    let wide = geometry.slots(count: titles.count, in: CGSize(width: width + 80, height: 44))
    #expect(abs((wide.last?.maxX ?? 0) - (width + 80 - geometry.size.inset)) < 0.001)
  }

  @Test("a taller control (large text) keeps the inset, and the plate grows with it")
  func tallerControl() {
    let geometry = CapsuleSegments.Geometry(size: .regular)
    let plate = geometry.plate(selected: 1, count: 3, in: CGSize(width: 300, height: 60))
    #expect(plate.minY == geometry.size.inset)
    #expect(plate.height == 60 - 2 * geometry.size.inset)
  }

  @Test("a choice that is not among the options puts the plate under the first segment, never outside the track")
  func unknownChoice() {
    #expect(CapsuleSegments.index(of: "x", in: ["a", "b"]) == 0)
    #expect(CapsuleSegments.index(of: "b", in: ["a", "b"]) == 1)
    let geometry = CapsuleSegments.Geometry(size: .small)
    let bounds = CGSize(width: 200, height: 32)
    #expect(geometry.plate(selected: 7, count: 3, in: bounds) == geometry.slots(count: 3, in: bounds)[2])
    #expect(geometry.plate(selected: 0, count: 0, in: bounds) == .zero, "no options, no plate")
  }

  @Test("a tap band reaches the 44 pt touch target at every size; the regular track is the target itself")
  func tapBandReachesTarget() {
    for size in Self.sizes {
      let geometry = CapsuleSegments.Geometry(size: size)
      #expect(size.height + 2 * geometry.tapOutset >= ControlMetrics.target, "\(size.height) pt control")
    }
    #expect(CapsuleSegments.Geometry(size: .regular).tapOutset == 0)
  }
}
