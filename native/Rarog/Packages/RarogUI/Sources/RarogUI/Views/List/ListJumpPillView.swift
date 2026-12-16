#if os(iOS)
import RarogCore
import SwiftUI

// The jump pill over the session list: "3 below ↓ · 1 failed". The count comes from
// `ListJumpPillTracker`, the texts from `Copy/UICopy+ListJump.swift`; the container (`SessionListView`) puts one pill
// at each edge of the list. Owner: list.

/// One side's pill, or nothing when no counted agent (all but the idle ones) stands off screen on that side. The
/// container overlays it
/// on the list: "below" its touch frame on the footer card, "above" at the top edge of the list (under the banners
/// and the filter segments). The pill changes neither the list's insets nor its
/// margins. The height the tracker counts with comes from `ListJumpPillTallest`, never from the pill itself: the
/// pill's height follows its text, and its text follows the count.
/// When the pills would cover more than half of the visible list (`ListJumpPill.fits`), the counted pill stays in the
/// layout, but it is not drawn, takes no touch and is not in the accessibility tree: a drag there scrolls the list.
struct ListJumpPillView: View {
  let tracker: ListJumpPillTracker
  let direction: ListJumpPill.Direction
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The open list drawer's gate: the pill does not jump on the lift of a drag that took the drawer along.
  @Environment(\.listDrawerTapGate) private var tapGate
  /// The touch frame's distance from the edge (`ListJumpPill.frameOffset`), from the measured one-line capsule.
  @State private var offset = ListJumpPill.frameOffset(capsule: 36, minFrame: ListJumpPillButton.minHeight)

  var body: some View {
    let side = direction == .below ? tracker.result.below : tracker.result.above
    let shown = side != nil && tracker.fits
    ZStack {
      ListJumpPillTallest(tracker: tracker, direction: direction, offset: $offset)
      if let side {
        let button = ListJumpPillButton(side: side, direction: direction) {
          guard tapGate?.passes() != false else { return }
          tracker.jump(direction, reduceMotion: reduceMotion)
        }
        .onGeometryChange(for: CGRect.self) { proxy in proxy.frame(in: .global) } action: { frame in
          tracker.measured(direction, frame: frame)
        }
        // `hidden()` keeps the layout, and so the frame the tests read, but takes the pill out of drawing, touches
        // and the accessibility tree: VoiceOver and UI automation do not find a pill that gave way.
        if shown {
          button.transition(.opacity)
        } else {
          button.hidden()
        }
      }
    }
    .padding(.horizontal, SessionListMetrics.plateEdge * 2)
    // The capsule stands `ListJumpPill.edgeGap` from its edge; the 44 pt touch frame's own air counts toward it.
    .padding(direction == .below ? .bottom : .top, offset)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: shown)
  }
}

/// The height the count works with: the band from the edge to the far side of the pill's touch frame
/// (`ListJumpPill.band`) around as many lines as its text may take at the current text size, measured on a hidden
/// empty text in the capsule's style, also while no pill shows. The pill's own frame
/// cannot stand in for it: at accessibility sizes a pill with a session's name takes two lines and a pill with only
/// counts one, so a row at the edge would count under the taller pill and not under the shorter one, the count and
/// the pill would swap on every layout, and the main thread would never leave the layout pass. A one-line pill at
/// those sizes therefore counts a row one line above it as covered.
struct ListJumpPillTallest: View {
  let tracker: ListJumpPillTracker
  let direction: ListJumpPill.Direction
  /// The pill's touch frame offset from its edge, set from the same measurement.
  @Binding var offset: CGFloat
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    Text(verbatim: " ")
      .appFont(.footnote.weight(.semibold))
      .lineLimit(ListJumpPillButton.lineLimit(typeSize), reservesSpace: true)
      .padding(.vertical, ListJumpPillButton.verticalPadding)
      .fixedSize()
      .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.height } action: { capsule in
        let minFrame = ListJumpPillButton.minHeight
        offset = ListJumpPill.frameOffset(capsule: capsule, minFrame: minFrame)
        tracker.tallest(direction, height: ListJumpPill.band(capsule: capsule, minFrame: minFrame))
      }
      // No room in the overlay: the pill alone sizes it.
      .frame(width: 0, height: 0)
      .hidden()
  }
}

/// The capsule: the jump pill's glass (`PaletteTokens.jumpPillGlass`: a dark tint over a blur, a faint sheen, a light
/// rim with a brighter top line, a soft shadow under it; the tint alone, opaque, with Reduce Transparency; under the
/// pointer the hover fill over the tint), its touch target
/// 44 pt high. The text is the segments of `UICopy.listJumpSegments`: the count, the direction and the dot in text
/// ink, each state phrase in its state's color, the agent's name last in ink, so a long name is cut at its end. At
/// accessibility text sizes the text may take two lines. VoiceOver hears one button with the whole sentence and what
/// a tap does.
struct ListJumpPillButton: View {
  let side: ListJumpPill.Side
  let direction: ListJumpPill.Direction
  let action: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var body: some View {
    RarogHoverReader { hovered in
      Button(action: action) {
        label
          .appFont(.footnote.weight(.semibold))
          .lineLimit(Self.lineLimit(typeSize))
          .truncationMode(.tail)
          .padding(.horizontal, Self.sidePadding)
          .padding(.vertical, Self.verticalPadding)
          .background {
            // Translucent: the rows under the pill stay readable as shapes, so it reads as floating over the list.
            if !reduceTransparency { Capsule().fill(.ultraThinMaterial) }
            Capsule().fill(Color(uiColor: Self.fill(reduced: reduceTransparency)))
            // Under the pointer the fill lifts a step, as a list filter segment does.
            if hovered { Capsule().fill(Color(uiColor: Self.hoverFill)) }
            Capsule().fill(Self.sheen)
          }
          .overlay { Capsule().strokeBorder(Self.rim, lineWidth: 1) }
          .shadow(
            color: .black.opacity(shadowOpacity), radius: PaletteTokens.jumpPillShadowRadius,
            y: PaletteTokens.jumpPillShadowY)
          // The capsule hugs its text; the touch target around it stays 44 pt high.
          .frame(minHeight: Self.minHeight)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(UICopy.listJumpSpoken(side, direction))
      .accessibilityHint(UICopy.listJumpHint())
      .accessibilityIdentifier(direction == .below ? "list.jump.below" : "list.jump.above")
    }
  }

  /// The segments as one text, each in its role's ink.
  private var label: Text {
    UICopy.listJumpSegments(side, direction).reduce(Text(verbatim: "")) { text, segment in
      Text("\(text)\(Text(segment.text).foregroundStyle(Color(uiColor: Self.ink(segment.role))))")
    }
  }

  private var shadowOpacity: Double {
    colorScheme == .light ? PaletteTokens.jumpPillShadow.light : PaletteTokens.jumpPillShadow.dark
  }

  /// The capsule's fill: `jumpPillGlass` over the blur, the same color opaque with Reduce Transparency.
  static func fill(reduced: Bool) -> UIColor {
    let glass = PaletteTokens.jumpPillGlass
    if reduced { return Palette.dynamic(glass) }
    let alpha = PaletteTokens.jumpPillGlassAlpha
    return Palette.dynamic(
      dark: glass.dark, light: glass.light, darkAlpha: CGFloat(alpha.dark), lightAlpha: CGFloat(alpha.light))
  }

  /// The layer over the fill under the pointer: the app's hover fill.
  static let hoverFill = Palette.hoverFill

  /// White from the top down to 60 % of the height, fading.
  private static let sheen = LinearGradient(
    stops: [
      .init(color: .white.opacity(PaletteTokens.jumpPillSheen.top), location: 0),
      .init(color: .white.opacity(PaletteTokens.jumpPillSheen.bottom), location: 0.6),
    ],
    startPoint: .top, endPoint: .bottom)

  /// The rim, with the top line laid over its upper edge.
  private static let rim = LinearGradient(
    colors: [
      .white.opacity(PaletteTokens.jumpPillRim + PaletteTokens.jumpPillTopLine),
      .white.opacity(PaletteTokens.jumpPillRim),
    ],
    startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.08))

  static func ink(_ role: ListJumpPill.Segment.Role) -> UIColor {
    switch role {
    case .plain, .name: Palette.text
    case .state(.waiting): Palette.tone(.waiting)
    case .state(.failed): Palette.tone(.failed)
    case .state(.unread): Palette.tone(.unread)
    }
  }

  /// At accessibility text sizes the text may take two lines.
  static func lineLimit(_ typeSize: DynamicTypeSize) -> Int { typeSize.isAccessibilitySize ? 2 : 1 }

  /// The pill's touch target; the capsule inside is lower.
  static let minHeight: CGFloat = 44
  /// Air over and under the text.
  static let verticalPadding: CGFloat = 10
  /// Air at the capsule's ends: its radius, half of a one-line capsule (a footnote line of about 16 pt plus the air
  /// over and under it). With it the text's corners stand as far from the round end as the text stands from the top
  /// and bottom, so the air looks the same on every side.
  static let sidePadding: CGFloat = verticalPadding + 8
}
#endif
