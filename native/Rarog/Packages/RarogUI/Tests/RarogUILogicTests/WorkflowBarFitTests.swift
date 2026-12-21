import Foundation
@testable import RarogUI
import Testing

// The workflow bar of the activity line: its width and its fit in the status pill (`WorkflowBarFit`). Owner: transcript.

@Suite("workflow bar: width and fit in the status pill")
struct WorkflowBarFitTests {
  @Test("twelve phases: 177 pt at the full 12 pt segments, 81 pt at the least 4 pt, with 3 pt gaps")
  func barWidth() {
    #expect(WorkflowBarFit.width(count: 12) == 177)
    #expect(WorkflowBarFit.width(count: 12, segment: 4) == 81)
    #expect(WorkflowBarFit.width(count: 1) == 12)
    #expect(WorkflowBarFit.width(count: 0) == 0)
  }

  @Test("a bar laid out at its full width or wider keeps 12 pt segments; a narrowed one shares what the gaps leave")
  func segmentWidth() {
    #expect(WorkflowBarFit.segment(count: 12, in: 177) == 12)
    #expect(WorkflowBarFit.segment(count: 12, in: 300) == 12)
    #expect(WorkflowBarFit.segment(count: 12, in: 81) == 4)
    #expect(WorkflowBarFit.segment(count: 8, in: 77) == 7)
    #expect(WorkflowBarFit.segment(count: 0, in: 50) == 0)
  }

  @Test("the label comes first: the bar shows only beside the whole label, at least 4 pt per segment")
  func barBesideTheWholeLabel() {
    let bar = { (count: Int, label: CGFloat, room: CGFloat) in
      WorkflowBarFit.narrowLine(count: count, label: label, detail: nil, room: room, gap: 6).bar
    }
    // Six phases: 39 pt at 4 pt segments; a 50 pt label and a 6 pt gap leave the bar exactly that much in 95 pt.
    #expect(bar(6, 50, 95))
    #expect(!bar(6, 50, 94.5))
    #expect(!bar(6, 100, 90), "a cut label")
    #expect(!bar(0, 10, 200), "no segments")
  }

  @Test("the widened pill keeps the bar also beside a cut label")
  func widenedPillKeepsTheBar() {
    #expect(WorkflowBarFit.narrowLine(count: 6, label: 100, detail: nil, room: 120, gap: 6, keepsBar: true).bar)
    #expect(!WorkflowBarFit.narrowLine(count: 0, label: 100, detail: nil, room: 120, gap: 6, keepsBar: true).bar)
  }

  @Test("the detail shows whole or at least 48 pt wide after the label and the bar; otherwise it leaves with its gap")
  func detailWholeOrWideEnough() {
    let line = { (count: Int, label: CGFloat, detail: CGFloat, room: CGFloat) in
      WorkflowBarFit.narrowLine(count: count, label: label, detail: detail, room: room, gap: 6)
    }
    // A 50 pt label and the detail's 6 pt gap: 104 pt leaves a long detail exactly 48 pt.
    #expect(line(0, 50, 200, 104).detail, "48 pt of a longer detail")
    #expect(!line(0, 50, 200, 103.5).detail, "47.5 pt of it: two letters")
    #expect(line(0, 50, 30, 86).detail, "a 30 pt detail whole")
    #expect(!line(0, 50, 30, 85.5).detail, "the same detail cut")
    #expect(!line(0, 100, 200, 90).detail, "a cut label")
    // The bar at its full 87 pt comes before the detail: 50 + 6 + 87 + 6 + 48 = 197.
    #expect(line(6, 50, 200, 197) == .init(bar: true, detail: true))
    #expect(line(6, 50, 200, 196.5) == .init(bar: true, detail: false))
    // 94 pt holds no bar beside the label (95 pt needed); a 30 pt detail gets 94 - 50 - 6 = 38 pt and shows whole.
    #expect(line(6, 50, 30, 94) == .init(bar: false, detail: true), "without the bar the detail gets the room")
    #expect(!WorkflowBarFit.narrowLine(count: 0, label: 10, detail: nil, room: 200, gap: 6).detail, "none")
  }
}
