import CoreGraphics
@testable import RarogUI
import Testing

// The session search window opened from the tab bar stands under the bar: its leading edge on the anchor's, inside
// the app window, as tall as the room below. Owner: shortcuts.

@Suite("session search: the window under the tab bar")
struct SessionSearchPlacementTests {
  private typealias Place = SessionSearchPlacement

  @Test("an iPad: under the bar's leading edge, the full width, down to the margin over the bottom")
  func underTheBar() {
    let container = CGRect(x: 0, y: 24, width: 1366, height: 1000)
    let bar = CGRect(x: 324, y: 80, width: 1000, height: 44)
    let place = Place.anchored(under: bar, in: container)
    #expect(place.origin.x == bar.minX - container.minX, "the leading edges line up")
    #expect(place.origin.y == bar.maxY - container.minY + Place.anchorGap, "right under the bar")
    #expect(place.width == Place.anchoredWidth)
    #expect(place.origin.y + place.maxHeight == container.height - Place.margin, "the room below the bar")
  }

  @Test("an anchor near the trailing edge or a narrow window: the window stays inside the app window")
  func staysInside() {
    let container = CGRect(x: 0, y: 0, width: 402, height: 874)
    let near = Place.anchored(under: CGRect(x: 300, y: 60, width: 80, height: 44), in: container)
    #expect(near.origin.x + near.width <= container.width - Place.margin, "the trailing margin")
    #expect(near.width == Place.anchoredWidth, "the width holds while it fits")
    let narrow = Place.anchored(
      under: CGRect(x: 4, y: 60, width: 300, height: 44), in: CGRect(x: 0, y: 0, width: 320, height: 600))
    #expect(narrow.width == 320 - 2 * Place.margin, "narrower than the window by both margins")
    #expect(narrow.origin.x == Place.margin, "never past the leading margin")
  }
}
