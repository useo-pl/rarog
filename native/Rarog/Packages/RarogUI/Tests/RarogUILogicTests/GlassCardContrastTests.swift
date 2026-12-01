import Foundation
@testable import RarogUI
import Testing

// Contrast of the glass surfaces: every ink on the message field card and on the list footer keeps 4.5:1 on the
// solid surface (Reduce Transparency, the footer at rest) and on the dark surface over the brightest glass measured
// under it; the list header's title and filter labels too. Owner: list.

@Suite("glass card: contrast of its inks")
struct GlassCardContrastTests {
  private typealias RGB = TranscriptDim.RGB

  /// Every ink the footer card uses (`FooterInk`): values, labels, quiet lines and the two threshold colors.
  private let inks: [(String, PaletteTokens.Pair)] = [
    ("text2", PaletteTokens.text2), ("muted", PaletteTokens.muted), ("muted2", PaletteTokens.muted2),
    ("muted2High", PaletteTokens.muted2High), ("wait", PaletteTokens.wait), ("err", PaletteTokens.err),
  ]

  /// The brightest untinted glass measured under the dark message field card, prose and a code block passing beneath
  /// (iPhone screenshots): card interior `#222222` at the layer's 0.9, worked back to the glass.
  private let brightestGlassUnderField: UInt32 = 0x3D3D3D
  /// The inks on the message field card (`ComposerView`): text, placeholder and labels, the error line, and the
  /// voice conversation's status sentence in its state's tone (`VoiceAgentStatusRow`).
  private let fieldInks: [(String, PaletteTokens.Pair)] = [
    ("text", PaletteTokens.text), ("muted", PaletteTokens.muted), ("muted2", PaletteTokens.muted2),
    ("err", PaletteTokens.err), ("run", PaletteTokens.run), ("wait", PaletteTokens.wait), ("new", PaletteTokens.new),
  ]

  private func ratio(_ ink: UInt32, on background: UInt32) -> Double {
    TranscriptDim.contrast(RGB(hex: ink), RGB(hex: background))
  }

  @Test("Reduce Transparency: every ink ≥ 4.5:1 on the solid card in both themes")
  func solidCard() {
    for (name, ink) in inks {
      #expect(ratio(ink.dark, on: PaletteTokens.glassCard.dark) >= 4.5, "\(name) dark")
      #expect(ratio(ink.light, on: PaletteTokens.glassCard.light) >= 4.5, "\(name) light")
    }
  }

  @Test("Reduce Transparency: every field ink ≥ 4.5:1 on the solid field card in both themes")
  func solidFieldCard() {
    for (name, ink) in fieldInks {
      #expect(ratio(ink.dark, on: PaletteTokens.glassCard.dark) >= 4.5, "\(name) dark")
      #expect(ratio(ink.light, on: PaletteTokens.glassCard.light) >= 4.5, "\(name) light")
    }
  }

  @Test("dark theme: the layer over the brightest glass measured under the field keeps every field ink ≥ 4.5:1")
  func darkLayerOverBrightGlass() {
    let card = PaletteTokens.over(
      PaletteTokens.glassCard.dark, alpha: PaletteTokens.glassCardLayerDark, on: brightestGlassUnderField)
    for (name, ink) in fieldInks {
      #expect(ratio(ink.dark, on: card) >= 4.5, "\(name) on #\(String(card, radix: 16))")
    }
  }

  @Test("list footer: every ink ≥ 4.5:1 at rest, on its solid glass and on its glass over the rows, both themes")
  func listFooterSurfaces() throws {
    typealias Edge = PaletteTokens.ListEdge
    for phone in [false, true] {
      let grounds = [
        ("rest", Edge.rest(.footer, phone: phone)), ("solid glass", Edge.glass(.footer, phone: phone)),
        ("glass over the rows", Edge.footerGlassWorst(phone: phone)),
      ]
      for (ground, color) in grounds {
        for (name, ink) in inks {
          #expect(ratio(ink.dark, on: color.dark) >= 4.5, "\(name) dark, \(ground), phone \(phone)")
          #expect(ratio(ink.light, on: color.light) >= 4.5, "\(name) light, \(ground), phone \(phone)")
        }
      }
    }
    // No Liquid Glass: its rim read as a frame; a system blur instead.
    let surface = try SessionListSourceTests.code("Views/List/ListEdgeSurface.swift")
    #expect(surface.contains(".ultraThinMaterial") && !surface.contains("glassEffect"))
  }

  @Test("list header: its title in `muted` and the filter labels in `muted2` ≥ 4.5:1 on its glass over the rows")
  func listHeaderGlass() {
    let worst = PaletteTokens.ListEdge.headerGlassWorst
    for ink in [PaletteTokens.muted, PaletteTokens.muted2] {
      #expect(ratio(ink.dark, on: worst) >= 4.5, "#\(String(ink.dark, radix: 16)) on #\(String(worst, radix: 16))")
    }
  }

  @Test("the field card casts a delicate shadow, only outside the card")
  func cardShadow() throws {
    #expect(PaletteTokens.cardShadowLight <= 0.2, "delicate in the light theme")
    #expect(PaletteTokens.cardShadowDark > PaletteTokens.cardShadowLight, "the near-black column needs more")
    // Outside only: under a translucent card a shadow would darken what shows through.
    let surface = try SessionListSourceTests.code("Views/Common/GlassSurfaceView.swift")
    #expect(surface.contains("fillRule = .evenOdd") && surface.contains("shadow.mask = shadowMask"))
    for file in ["Session/ComposerView.swift", "Session/FootActivityCard.swift"] {
      #expect(try SessionListSourceTests.code(file).contains("castsShadow: true"), "\(file)")
    }
  }

  @Test("the footer card is not a control: no button, popover or pointer effect on it; the update row keeps its sheet")
  func footerIsNotAControl() throws {
    let footer = try SessionListSourceTests.code("Views/List/Footer/ListFooter.swift")
    #expect(!footer.contains("RarogHoverReader") && !footer.contains("hovered"), "no pointer effect on the card")
    #expect(!footer.contains(".rarogHover("), "no wash plate on the card's rows")
    // A docked bar: edge to edge, no corners; its edge is the list's footer edge surface.
    #expect(footer.contains("ListEdgeSurface(place: .footer") && !footer.contains("RoundedRectangle"))
    #expect(!footer.contains("accessibilityHint"), "no hint: nothing to activate")
    #expect(footer.contains(".accessibilityElement(children: .ignore)") && footer.contains(".isStaticText"))
    // The one button left is the server update row: the only place that shows the update command.
    #expect(footer.components(separatedBy: "Button {").count == 2, "one button: the update row")
    #expect(footer.contains("\"list.serverUpdate\""))
    #expect(footer.contains(".popover(isPresented: $sheetOpen"))
    let card = try SessionListSourceTests.code("Views/Common/GlassCard.swift")
    #expect(!card.contains("hover"), "the glass card has no pointer state")
  }

  @Test("the card stands out from the column background: lighter in the dark theme, white on the light one")
  func cardIsNotTheBackground() {
    #expect(PaletteTokens.glassCard.dark > PaletteTokens.background.dark)
    #expect(PaletteTokens.glassCard.light == 0xFFFFFF && PaletteTokens.background.light != 0xFFFFFF)
  }
}
