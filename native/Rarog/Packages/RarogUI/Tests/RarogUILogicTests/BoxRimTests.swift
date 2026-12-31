import Foundation
@testable import RarogUI
import Testing

// The ring of the list and panel boxes (`PaletteTokens.BoxRim.ringStops`). Owner: shared look.

@Suite("box rim: the ring's gradient")
struct BoxRimTests {
  private typealias Rim = PaletteTokens.BoxRim

  /// A short window on the Mac leaves the box under 150 pt; a stop placed out of order there would draw the ring's
  /// light band in the wrong place.
  @Test("the stops run from the top edge to the bottom edge in order, for any box height", arguments: [
    0.0, 40, 120, 142, 143, 400, 1016, 2000,
  ])
  func stopsInOrder(height: Double) {
    for dark in [true, false] {
      let locations = Rim.list.ringStops(height: height, dark: dark).map(\.location)
      #expect(locations.first == 0 && locations.last == 1, "\(height): \(locations)")
      #expect(locations == locations.sorted(), "\(height): \(locations)")
    }
  }

  @Test("the upper stop stays the same number of points below the top edge in boxes of different heights")
  func upperStopInPoints() {
    for height in [400.0, 1016] {
      let upper = Rim.list.ringStops(height: height, dark: true)[1].location * height
      #expect(abs(upper - Rim.ringUpperDepth) < 0.001, "\(height): \(upper)")
    }
  }
}
