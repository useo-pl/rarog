import Foundation
@testable import RarogUI
import Testing

// The glass of the background-tasks bubble: its inks keep 4.5:1 on the solid fill (Reduce Transparency) and on the
// tinted glass over the brightest backdrop it can float over; the fill turns solid with Reduce Transparency; the
// bubble is wider than the other popovers but keeps the accessibility width. Owner: header.

@Suite("popover glass: fill, contrast and width")
struct PopoverGlassTests {
  private typealias RGB = TranscriptDim.RGB

  /// Every ink the bubble draws text in: titles, finished titles, state lines, meta and the exit-code note.
  private let inks: [(String, PaletteTokens.Pair)] = [
    ("text", PaletteTokens.text), ("text2", PaletteTokens.text2), ("muted", PaletteTokens.muted),
    ("muted2", PaletteTokens.muted2), ("err", PaletteTokens.err),
  ]

  /// Dark theme: the brightest blurred backdrop measured under a dark floating card over prose and code (the same
  /// transcript the bubble floats over; `GlassCardContrastTests`).
  private let brightestDarkBackdrop: UInt32 = 0x3D3D3D
  /// Light theme: no measurement, so the darkest ink of the transcript unblurred (`text` light) stands for the worst.
  private let darkestLightBackdrop: UInt32 = PaletteTokens.text.light

  private func ratio(_ ink: UInt32, on background: UInt32) -> Double {
    TranscriptDim.contrast(RGB(hex: ink), RGB(hex: background))
  }

  @Test("Reduce Transparency: every ink ≥ 4.5:1 on the solid fill in both themes")
  func solidFill() {
    for (name, ink) in inks {
      #expect(ratio(ink.dark, on: PaletteTokens.popoverGlass.dark) >= 4.5, "\(name) dark")
      #expect(ratio(ink.light, on: PaletteTokens.popoverGlass.light) >= 4.5, "\(name) light")
    }
  }

  @Test("tinted glass over the worst backdrop: every ink ≥ 4.5:1 in both themes")
  func tintOverBackdrop() {
    let dark = PaletteTokens.over(
      PaletteTokens.popoverGlass.dark, alpha: PaletteTokens.popoverGlassAlpha.dark, on: brightestDarkBackdrop)
    let light = PaletteTokens.over(
      PaletteTokens.popoverGlass.light, alpha: PaletteTokens.popoverGlassAlpha.light, on: darkestLightBackdrop)
    for (name, ink) in inks {
      #expect(ratio(ink.dark, on: dark) >= 4.5, "\(name) dark on #\(String(dark, radix: 16))")
      #expect(ratio(ink.light, on: light) >= 4.5, "\(name) light on #\(String(light, radix: 16))")
    }
  }

  @Test("the fill: glass with a blur, solid without one under Reduce Transparency, in both themes")
  func fillFollowsReduceTransparency() {
    let glass = PopoverGlassMaterial(reduceTransparency: false)
    #expect(glass.blur)
    #expect(glass.alpha.dark < 1 && glass.alpha.light < 1, "the content shows through the glass")
    let solid = PopoverGlassMaterial(reduceTransparency: true)
    #expect(!solid.blur)
    #expect(solid.alpha.dark == 1 && solid.alpha.light == 1, "Reduce Transparency: a full color without alpha")
    #expect(solid.color == glass.color, "the same color, only opaque")
  }

  @Test("width: the background bubble asks for its own width, the accessibility size keeps the widest")
  func backgroundWidth() {
    let width = PopoverLayout.idealWidth(preferred: PopoverLayout.backgroundWidth, accessibility: false)
    #expect(width > PopoverLayout.idealWidth(accessibility: false), "wider than the other bubbles")
    #expect(width >= PopoverLayout.minWidth && width <= PopoverLayout.maxWidth)
    #expect(PopoverLayout.idealWidth(preferred: PopoverLayout.backgroundWidth, accessibility: true) == PopoverLayout.maxWidth)
    #expect(PopoverLayout.idealWidth(accessibility: true) == PopoverLayout.maxWidth)
  }
}
