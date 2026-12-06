#if os(iOS)
import SwiftUI

// Owner: the aggregate Live Activity's compact and minimal Dynamic Island. Both show only the Rarog mark, so the
// activity keeps the island small while the phone is in use (the measured widths: `RarogLiveActivity`); the counts,
// runs and limits stay on the Lock Screen tile and in the expanded island.

/// The Rarog mark in one colour: the outer pair of flame wings and the head of the app icon
/// (`Rarog/Assets.xcassets/RarogLogo.imageset/RarogLogo.svg`, the same paths in the icon's 1024 grid), without the
/// icon's background, inner flames and eye. Scaled to fit the frame, centred, aspect ratio kept.
struct RarogMarkShape: Shape {
  private typealias Curve = (c1: CGPoint, c2: CGPoint, to: CGPoint)

  /// The icon group is shifted 10 units right (`translate(10 0)` in the SVG).
  private static let shift: CGFloat = 10
  /// Bounds of the drawn paths in the icon grid, shift included: wings from x 186 and y 118 to y 906, head to x 796.
  private static let bounds = CGRect(x: 186, y: 118, width: 610, height: 788)

  private static let upperWing: (CGPoint, [Curve]) = (
    CGPoint(x: 695.1, y: 397.3),
    [
      (CGPoint(x: 562.9, y: 231.7), CGPoint(x: 274.2, y: 231.2), CGPoint(x: 176.0, y: 118.0)),
      (CGPoint(x: 278.5, y: 274.9), CGPoint(x: 449.4, y: 437.0), CGPoint(x: 600.9, y: 526.7)),
    ])
  private static let lowerWing: (CGPoint, [Curve]) = (
    CGPoint(x: 695.1, y: 626.7),
    [
      (CGPoint(x: 562.9, y: 792.3), CGPoint(x: 274.2, y: 792.8), CGPoint(x: 176.0, y: 906.0)),
      (CGPoint(x: 278.5, y: 749.1), CGPoint(x: 449.4, y: 587.0), CGPoint(x: 600.9, y: 497.3)),
    ])
  private static let head: (CGPoint, [Curve]) = (
    CGPoint(x: 404, y: 404),
    [
      (CGPoint(x: 440, y: 380), CGPoint(x: 520, y: 430), CGPoint(x: 600, y: 452)),
      (CGPoint(x: 640, y: 436), CGPoint(x: 690, y: 428), CGPoint(x: 726, y: 444)),
      (CGPoint(x: 768, y: 460), CGPoint(x: 792, y: 500), CGPoint(x: 786, y: 540)),
      (CGPoint(x: 784, y: 558), CGPoint(x: 772, y: 572), CGPoint(x: 758, y: 578)),
      (CGPoint(x: 762, y: 562), CGPoint(x: 756, y: 550), CGPoint(x: 744, y: 548)),
      (CGPoint(x: 712, y: 552), CGPoint(x: 670, y: 566), CGPoint(x: 600, y: 572)),
      (CGPoint(x: 520, y: 594), CGPoint(x: 440, y: 644), CGPoint(x: 404, y: 620)),
      (CGPoint(x: 446, y: 584), CGPoint(x: 474, y: 552), CGPoint(x: 488, y: 512)),
      (CGPoint(x: 474, y: 472), CGPoint(x: 446, y: 440), CGPoint(x: 404, y: 404)),
    ])

  func path(in rect: CGRect) -> Path {
    let scale = min(rect.width / Self.bounds.width, rect.height / Self.bounds.height)
    let origin = CGPoint(
      x: rect.midX - Self.bounds.width * scale / 2, y: rect.midY - Self.bounds.height * scale / 2)
    func point(_ p: CGPoint) -> CGPoint {
      CGPoint(
        x: origin.x + (p.x + Self.shift - Self.bounds.minX) * scale, y: origin.y + (p.y - Self.bounds.minY) * scale)
    }
    func outline(_ part: (CGPoint, [Curve])) -> Path {
      var path = Path()
      path.move(to: point(part.0))
      for curve in part.1 {
        path.addCurve(to: point(curve.to), control1: point(curve.c1), control2: point(curve.c2))
      }
      path.closeSubpath()
      return path
    }
    // The head overlaps both wing tips, and the two wings wind in opposite directions: a plain fill of one path
    // would cut the overlaps out, the union keeps one solid silhouette.
    return outline(Self.upperWing).union(outline(Self.lowerWing)).union(outline(Self.head))
  }
}

/// The compact island's leading side and the minimal island: the Rarog mark in the tone of the most urgent state
/// (amber when a session waits, green while work runs, grey in silence). The trailing side stays empty. VoiceOver
/// reads the tile's whole sentence, as on the Lock Screen.
public struct LiveActivityIslandMark: View {
  let presentation: LiveActivityPresentation

  public init(presentation: LiveActivityPresentation) {
    self.presentation = presentation
  }

  public var body: some View {
    RarogMarkShape()
      .fill(LiveActivityPalette.islandTone(presentation.tone))
      .frame(width: 18, height: 18)
      .accessibilityElement()
      .accessibilityLabel(presentation.spoken)
  }
}
#endif
