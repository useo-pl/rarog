import CoreGraphics
@testable import RarogUI
import Testing

// The session search window opened from the tab bar stands under the bar: its leading edge on the anchor's, inside
// the app window, as tall as the room below. The phone's global window stands over the message field and falls back
// to its old place when the field leaves too little room. Owner: shortcuts.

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

@Suite("session search: the phone's window over the message field")
struct SessionSearchOverFieldTests {
  private typealias Place = SessionSearchPlacement

  @Test("the keyboard down: the window ends 8 pt over the field's top, up to the margin under the container's top")
  func keyboardDown() throws {
    let container = CGRect(x: 0, y: 62, width: 402, height: 778)
    let place = try #require(Place.overField(edge: 700, in: container, least: 117))
    #expect(place.bottomInset == 148, "840 - 700 + 8")
    #expect(place.maxHeight == 622, "from 692 up to 70")
  }

  @Test("the keyboard up: the container ends at the keyboard and the field stands over it")
  func keyboardUp() throws {
    let container = CGRect(x: 0, y: 62, width: 402, height: 436)
    let place = try #require(Place.overField(edge: 380, in: container, least: 117))
    #expect(place.bottomInset == 126, "498 - 380 + 8")
    #expect(place.maxHeight == 302, "from 372 up to 70")
  }

  @Test("room for the field with exactly one row: over the field; one point less: no place over it")
  func leastRoom() {
    let container = CGRect(x: 0, y: 0, width: 874, height: 300)
    // 300 - (300 - 133 + 8) - 8 = 117
    #expect(Place.overField(edge: 133, in: container, least: 117)?.maxHeight == 117)
    #expect(Place.overField(edge: 132, in: container, least: 117) == nil, "a phone turned sideways")
  }

  @Test("no edge reported: no place over the field")
  func noEdge() {
    #expect(Place.overField(edge: nil, in: CGRect(x: 0, y: 0, width: 402, height: 800), least: 117) == nil)
  }

  @Test("an edge at or under the container's bottom: the window keeps the margin over the bottom")
  func edgeUnderTheBottom() throws {
    let container = CGRect(x: 0, y: 62, width: 402, height: 436)
    let place = try #require(Place.overField(edge: 520, in: container, least: 117))
    #expect(place.bottomInset == 8)
    #expect(place.maxHeight == 420, "436 - 2 * 8")
  }
}
