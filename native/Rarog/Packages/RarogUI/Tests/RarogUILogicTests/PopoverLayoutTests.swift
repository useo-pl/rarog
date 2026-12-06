import CoreGraphics
@testable import RarogUI
import Testing

// The content padding of an iPad popover on one edge: the popover's own safe-area inset on the edge toward its
// source comes off the padding, a larger inset (the keyboard, a sheet's title bar) leaves it whole. The measured
// insets on the simulator: `PopoverInsetUITests`, `HeaderUITests.testModelWindowInsetIsEven`. Owner: presentation.

@Suite("popover content padding against the popover's safe area")
struct PopoverLayoutTests {
  @Test("the arrow edge's inset comes off the padding, so the content stands at the same distance from the edge")
  func arrowInsetComesOff() {
    #expect(PopoverLayout.contentPadding(20, safeArea: 13) + 13 == 20)
    #expect(PopoverLayout.contentPadding(16, safeArea: 13) + 13 == 16)
    #expect(PopoverLayout.contentPadding(20, safeArea: PopoverLayout.contentInset) == 0)
  }

  @Test("an edge without an inset keeps the padding")
  func noInset() {
    #expect(PopoverLayout.contentPadding(20, safeArea: 0) == 20)
  }

  @Test("an inset larger than the content inset is not the arrow edge and leaves the padding whole")
  func largerInsetKeepsPadding() {
    #expect(PopoverLayout.contentPadding(20, safeArea: PopoverLayout.contentInset + 1) == 20)
    #expect(PopoverLayout.contentPadding(20, safeArea: 300) == 20)
  }

  @Test("an inset larger than a smaller base leaves no negative padding")
  func neverNegative() {
    #expect(PopoverLayout.contentPadding(8, safeArea: 13) == 0)
  }

  @Test("the height ceiling fits the room under the source, and never goes above the iPad's ceiling")
  func ceilingFitsRoom() {
    #expect(PopoverLayout.ceiling(room: 2000) == PopoverLayout.ceiling)
    #expect(PopoverLayout.ceiling(room: 370) < 370, "a window about 440 pt high keeps the popover inside")
    #expect(PopoverLayout.ceiling(room: 370) >= 300)
    #expect(PopoverLayout.ceiling(room: 0) == PopoverLayout.minHeight)
  }
}
