#if os(iOS)
import SwiftUI

// Tło przyklejonej stopki. Właściciel: dostępność; używają stopka listy (limity planu)
// i stopka arkusza „Nowa sesja".

/// Stopka KRYJĄCA, nie szkło: treść przewijana pod materiałem `.bar` prześwitywała przez niego
/// i zbijała kontrast drobnego tekstu stopki poniżej AA — kolor
/// tekstu stopki zależał od tego, co akurat przejeżdżało pod spodem. Kreska u góry oddziela stopkę
/// od treści; przy zmniejszonej przezroczystości nie ma już czego zamieniać.
struct OpaqueBar: ViewModifier {
  /// Tło stopki: `surface` na ekranach apki; w formularzu systemowym — tło tego formularza (własny element
  /// bierze tło swojej prezentacji).
  var fill = Color(uiColor: Palette.surface)

  func body(content: Content) -> some View {
    content
      .background(fill)
      .overlay(alignment: .top) {
        Rectangle().fill(Color(uiColor: Palette.border)).frame(height: 1).accessibilityHidden(true)
      }
  }
}

extension View {
  func opaqueBar() -> some View { modifier(OpaqueBar()) }

  /// The footer of a form window: opaque on the window fill. The top edge and a soft upward shadow show only while
  /// content scrolls under it (`FormFooterEdge`); at rest the footer is flush with the content. The look is
  /// `PaletteTokens.FooterEdge`.
  func formFooterBar(edge: Bool) -> some View { modifier(FormFooterBar(edge: edge)) }
}

private struct FormFooterBar: ViewModifier {
  typealias Edge = PaletteTokens.FooterEdge
  let edge: Bool

  func body(content: Content) -> some View {
    content
      .background {
        ZStack {
          // SwiftUI shadows have no spread: the shadow is its own shape, drawn smaller than the footer, moved up
          // and blurred, so only its soft tail shows above the opaque fill.
          Rectangle()
            .fill(Color(uiColor: color(PaletteTokens.Pair(dark: 0x000000, light: 0x000000)) { $0.shadow }))
            .padding(Edge.shadowInset)
            .offset(y: Edge.shadowOffsetY)
            .blur(radius: Edge.shadowBlur / 2)
          // A footer pinned in the bottom safe-area inset ends above the home indicator: the fill goes on under
          // it, or the scrolling content shows through the strip below the footer's button.
          Rectangle().fill(Color(uiColor: Palette.windowFill)).ignoresSafeArea(.container, edges: .bottom)
        }
        .accessibilityHidden(true)
      }
      .overlay(alignment: .top) {
        // The hairline stands right above the footer (`0 -1px 0`), over the content beneath it.
        Rectangle()
          .fill(Color(uiColor: color(PaletteTokens.controlInk) { $0.line }))
          .frame(height: 1)
          .offset(y: -1)
          .accessibilityHidden(true)
      }
  }

  /// `ink` at the opacity `part` takes from the edge's look, per theme and Increase Contrast.
  private func color(_ ink: PaletteTokens.Pair, _ part: @escaping (Edge.Look) -> Double) -> UIColor {
    let edge = edge
    return UIColor { traits in
      let look = Edge.look(edge: edge, increaseContrast: traits.accessibilityContrast == .high)
      let light = traits.userInterfaceStyle == .light
      return UIColor(hex: light ? ink.light : ink.dark, alpha: CGFloat(part(light ? look.light : look.dark)))
    }
  }
}
#endif
