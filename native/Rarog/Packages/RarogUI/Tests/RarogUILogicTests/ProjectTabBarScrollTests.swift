import CoreGraphics
@testable import RarogUI
import Testing

// The compact tab bar's scrolling row: the label limit, the faded edges and the scroll that brings the current tab
// into view. Owner: projects and tabs.

@Suite("compact tab bar: one scrolling row")
struct ProjectTabBarScrollTests {
  @Test("a label up to the limit stands whole; a longer one keeps the limit's width and ends with an ellipsis")
  func labelLimit() {
    let limit = TabBarTerminals.scrollingLabelLimit
    let whole = String(repeating: "a", count: limit)
    #expect(TabBarTerminals.scrollingLabel(whole) == whole, "exactly the limit: whole")
    #expect(TabBarTerminals.scrollingLabel("zsh") == "zsh", "a short label: whole")
    let longer = "Architecture review of the session search window"
    let cut = TabBarTerminals.scrollingLabel(longer)
    #expect(cut.count == limit, "a longer label takes as many characters as the limit: \(cut)")
    #expect(cut.hasSuffix("…") && longer.hasPrefix(String(cut.dropLast())), "its head, then the ellipsis: \(cut)")
    #expect(TabBarTerminals.scrollingLabel(whole + "b").count == limit, "one character past the limit truncates")
    #expect(TabBarTerminals.scrollingLabel("") == "", "an empty label stays empty, never a bare ellipsis")
  }

  @Test("an edge fades only where the row goes on past it")
  func fadedEdges() {
    let start = TabBarScroll(offset: 0, contentWidth: 600, viewport: 400)
    #expect(!start.fadesLeading && start.fadesTrailing, "at the start: the trailing edge only")
    let middle = TabBarScroll(offset: 100, contentWidth: 600, viewport: 400)
    #expect(middle.fadesLeading && middle.fadesTrailing, "in the middle: both")
    let end = TabBarScroll(offset: 200, contentWidth: 600, viewport: 400)
    #expect(end.fadesLeading && !end.fadesTrailing, "at the end: the leading edge only")
    let fits = TabBarScroll(offset: 0, contentWidth: 380, viewport: 400)
    #expect(!fits.fadesLeading && !fits.fadesTrailing, "a row that fits: no fade")
    let bounce = TabBarScroll(offset: -12, contentWidth: 600, viewport: 400)
    #expect(!bounce.fadesLeading, "a bounce past the start does not fade the leading edge")
  }

  /// The row 600 pt wide in a 400 pt bar with a 24 pt fade: a tab in view stays put, a tab past an edge comes in by the
  /// least scroll that puts it clear of the fade, and the scroll never passes the row's ends.
  @Test("the current tab comes into view by the least scroll, clear of the faded edge; a tab in view does not scroll")
  func revealCurrentTab() {
    let fade: CGFloat = 24
    let start = TabBarScroll(offset: 0, contentWidth: 600, viewport: 400)
    #expect(start.reveal(minX: 20, maxX: 120, fade: fade) == nil, "the first tab at the start: no scroll")
    #expect(start.reveal(minX: 200, maxX: 370, fade: fade) == nil, "a tab clear of the trailing fade: no scroll")
    #expect(start.reveal(minX: 300, maxX: 390, fade: fade) == 14, "a tab under the trailing fade: just clear of it")
    #expect(start.reveal(minX: 450, maxX: 540, fade: fade) == 164, "a tab past the edge: its end clear of the fade")
    #expect(start.reveal(minX: 500, maxX: 580, fade: fade) == 200, "the last item: the row's end, no fade there")

    let end = TabBarScroll(offset: 200, contentWidth: 600, viewport: 400)
    #expect(end.reveal(minX: 100, maxX: 180, fade: fade) == 76, "a tab before the view: its start clear of the fade")
    #expect(end.reveal(minX: 20, maxX: 120, fade: fade) == 0, "the first tab: back to the start, no fade there")
    #expect(end.reveal(minX: 230, maxX: 300, fade: fade) == nil, "a tab clear of the leading fade: no scroll")

    let middle = TabBarScroll(offset: 100, contentWidth: 600, viewport: 400)
    #expect(middle.reveal(minX: 80, maxX: 560, fade: fade) == 56, "a tab wider than the view: its start in view")
    let fits = TabBarScroll(offset: 0, contentWidth: 380, viewport: 400)
    #expect(fits.reveal(minX: 300, maxX: 370, fade: fade) == nil, "a row that fits never scrolls")
  }

  /// The scroll goes through the tab's identifier with a unit anchor: the anchor lands the tab at the picked offset.
  @Test("the unit anchor of a scroll to the tab lands the row at the picked offset")
  func anchorLandsOnTheOffset() {
    let start = TabBarScroll(offset: 0, contentWidth: 600, viewport: 400)
    for (minX, maxX) in [(CGFloat(450), CGFloat(540)), (300, 390), (100, 180)] {
      let target = start.reveal(minX: minX, maxX: maxX, fade: 24) ?? 0
      let anchor = start.anchor(minX: minX, maxX: maxX, offset: target)
      #expect((0...1).contains(anchor), "\(minX)…\(maxX): a unit anchor, \(anchor)")
      let landed = minX + anchor * ((maxX - minX) - start.viewport)
      #expect(abs(landed - target) < 0.01, "\(minX)…\(maxX): lands at \(landed), picked \(target)")
    }
    #expect(start.anchor(minX: 50, maxX: 500, offset: 26) == 0, "a tab wider than the bar: its leading edge")
  }
}
