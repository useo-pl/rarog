import CoreGraphics
import Testing

@testable import RarogUI

@Suite("Form footer edge: the edge and the upward shadow only while content scrolls under the footer, and their look")
struct FormFooterEdgeTests {
  @Test("content that ends above the footer: no edge")
  func shortContent() {
    #expect(!FormFooterEdge.shows(contentHeight: 300, offsetY: 0, containerHeight: 700, bottomInset: 80))
  }

  @Test("content running under the footer: the edge shows")
  func contentUnderFooter() {
    #expect(FormFooterEdge.shows(contentHeight: 900, offsetY: 0, containerHeight: 700, bottomInset: 80))
  }

  @Test("scrolled to the end: the last row stands above the footer, the edge goes")
  func scrolledToEnd() {
    // The visible bottom of the content is 300 + 700 - 80 = 920, the content's height.
    #expect(!FormFooterEdge.shows(contentHeight: 920, offsetY: 300, containerHeight: 700, bottomInset: 80))
    #expect(FormFooterEdge.shows(contentHeight: 920, offsetY: 290, containerHeight: 700, bottomInset: 80))
  }

  @Test("a top inset puts the resting offset below zero; the rule counts it")
  func topInset() {
    #expect(!FormFooterEdge.shows(contentHeight: 600, offsetY: -60, containerHeight: 760, bottomInset: 80))
    #expect(FormFooterEdge.shows(contentHeight: 600, offsetY: -60, containerHeight: 700, bottomInset: 80))
  }

  @Test("a fraction of a point (measurement noise) does not light the edge")
  func noise() {
    #expect(!FormFooterEdge.shows(contentHeight: 620.4, offsetY: 0, containerHeight: 700, bottomInset: 80))
  }

  // MARK: The look: the hairline and the upward shadow per theme, at rest, over content, Increase Contrast

  private typealias Edge = PaletteTokens.FooterEdge

  /// The hairline over the window content, against the window content, per theme.
  private func step(_ look: (dark: Edge.Look, light: Edge.Look)) -> (dark: Double, light: Double) {
    let ground = PaletteTokens.windowFill
    let line = PaletteTokens.neutral((look.dark.line, look.light.line), on: ground)
    return (
      TranscriptDim.contrast(TranscriptDim.RGB(hex: line.dark), TranscriptDim.RGB(hex: ground.dark)),
      TranscriptDim.contrast(TranscriptDim.RGB(hex: line.light), TranscriptDim.RGB(hex: ground.light))
    )
  }

  @Test("at rest the footer is flush with the content: no hairline, no shadow, both themes")
  func atRest() {
    let look = Edge.look(edge: false, increaseContrast: false)
    #expect(look.dark == Edge.Look(line: 0, shadow: 0) && look.light == Edge.Look(line: 0, shadow: 0))
  }

  @Test("over content the hairline is stronger than the plain `border` and stands off the window by >= 1.2:1")
  func overContent() {
    let look = Edge.look(edge: true, increaseContrast: false)
    #expect(look.dark.line > PaletteTokens.borderAlpha.dark && look.light.line > PaletteTokens.borderAlpha.light)
    let ratio = step(look)
    #expect(ratio.dark >= 1.2 && ratio.light >= 1.2, "\(ratio)")
    #expect(look.dark.shadow > 0 && look.light.shadow > 0)
    // The light ground shows a shadow at a lower opacity than the dark one.
    #expect(look.light.shadow < look.dark.shadow)
  }

  @Test("Increase Contrast keeps a solid hairline at rest and over content; the shadow still follows the content")
  func increaseContrast() {
    let rest = Edge.look(edge: false, increaseContrast: true)
    let over = Edge.look(edge: true, increaseContrast: true)
    let regular = Edge.look(edge: true, increaseContrast: false)
    for look in [rest, over] {
      #expect(look.dark.line >= PaletteTokens.borderAlphaHigh.dark)
      #expect(look.light.line >= PaletteTokens.borderAlphaHigh.light)
      #expect(look.dark.line >= regular.dark.line && look.light.line >= regular.light.line)
    }
    #expect(rest.dark.shadow == 0 && rest.light.shadow == 0)
    #expect(over.dark.shadow == regular.dark.shadow && over.light.shadow == regular.light.shadow)
  }
}
