#if os(iOS)
import SwiftUI
import UIKit

// The surfaces of the session list's header block and footer bar, solid at rest and glass while rows pass beneath.
// Owner: list.

/// The list's edge flags (`ListEdgeState`) as two observed properties, one per edge. Only the edge surfaces read them,
/// so the list container's body does not run again when one flips, and an edge redraws only for its own flag.
@MainActor @Observable
final class ListEdgeFlags {
  var contentAbove = false
  var contentBelow = false

  /// Takes the state from the scroll geometry, writing only a flag that changed.
  func update(_ state: ListEdgeState) {
    if contentAbove != state.contentAbove { contentAbove = state.contentAbove }
    if contentBelow != state.contentBelow { contentBelow = state.contentBelow }
  }
}

/// One edge of the list: the header block's band (navigation bar and filter row) or the footer bar. The look per
/// state, theme and accessibility setting comes from `PaletteTokens.ListEdge.look`; this view only draws it: the fill
/// over the system blur (`ultraThinMaterial`, no Liquid Glass rim), the hairline on the side facing the rows and the
/// soft shadow cast onto them. Hairline and shadow stand outside the surface, so its size never changes with the state.
struct ListEdgeSurface: View {
  typealias Edge = PaletteTokens.FooterEdge
  let place: PaletteTokens.ListEdge.Place
  let edges: ListEdgeFlags
  /// The list stands in the stack (the phone's list ground), not in the box beside a session.
  let phone: Bool
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.displayScale) private var displayScale

  var body: some View {
    let content = place == .header ? edges.contentAbove : edges.contentBelow
    let look = PaletteTokens.ListEdge.look(
      place, phone: phone, content: content, dark: colorScheme == .dark, reduceTransparency: reduceTransparency,
      increaseContrast: contrast == .increased)
    let rows: Alignment = place == .header ? .bottom : .top
    // Toward the rows: down from the header, up from the footer.
    let toward: CGFloat = place == .header ? 1 : -1
    let ink = colorScheme == .dark ? PaletteTokens.controlInk.dark : PaletteTokens.controlInk.light
    ZStack {
      if look.material { Rectangle().fill(.ultraThinMaterial) }
      Color(uiColor: UIColor(hex: look.fill, alpha: CGFloat(look.alpha)))
    }
    .background { shadow(look.shadow, toward: toward) }
    .overlay(alignment: rows) {
      // At rest one pixel (the quiet `border`), over the rows one point (`0 ±1px 0`), right outside the surface.
      let height = content ? 1 : 1 / max(1, displayScale)
      Rectangle()
        .fill(Color(uiColor: UIColor(hex: ink, alpha: CGFloat(look.line))))
        .frame(height: height)
        .offset(y: toward * height)
    }
    .animation(Motion.animation(for: .contentFade, reduceMotion: reduceMotion), value: content)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  /// The CSS shadow `0 ±10px 20px -12px`: SwiftUI shadows have no spread, so the shadow is its own shape, drawn
  /// smaller than the surface, moved toward the rows and blurred. Under the glass it would darken what shows through,
  /// so only the part outside the surface is kept.
  private func shadow(_ opacity: Double, toward: CGFloat) -> some View {
    Rectangle()
      .fill(Color.black.opacity(opacity))
      .padding(Edge.shadowInset)
      .offset(y: toward * abs(Edge.shadowOffsetY))
      .blur(radius: Edge.shadowBlur / 2)
      .mask {
        // Everything around the surface, the surface itself cut out.
        ZStack {
          Rectangle().padding(-Edge.shadowBlur * 2)
          Rectangle().blendMode(.destinationOut)
        }
        .compositingGroup()
      }
  }
}
#endif
