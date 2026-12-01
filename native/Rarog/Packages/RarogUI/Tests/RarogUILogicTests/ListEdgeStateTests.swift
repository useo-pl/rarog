import CoreGraphics
import Testing

@testable import RarogUI

// The list's edges: whether rows stand under the header block and under the footer, and what each edge draws in each
// state, theme and accessibility setting. Owner: list.

@Suite("list edges: rows under the header and the footer, and the look of each edge")
struct ListEdgeStateTests {
  private typealias Edge = PaletteTokens.ListEdge

  /// A list 700 pt tall with the header block's 120 pt on top and the footer's 90 pt at the bottom, as the collection
  /// reports them (`adjustedContentInset`).
  private func viewport(offset: CGFloat, content: CGFloat) -> ListJumpPill.Viewport {
    .init(offset: offset, boundsHeight: 700, contentHeight: content, insetTop: 120, insetBottom: 90)
  }

  @Test("a short list: nothing under either edge")
  func shortList() {
    #expect(ListEdgeState(viewport(offset: -120, content: 300)) == ListEdgeState(contentAbove: false, contentBelow: false))
  }

  @Test("a long list at the top: rows under the footer only")
  func longListAtTop() {
    #expect(ListEdgeState(viewport(offset: -120, content: 1500)) == ListEdgeState(contentAbove: false, contentBelow: true))
  }

  @Test("scrolled to the middle: rows under both edges")
  func middle() {
    #expect(ListEdgeState(viewport(offset: 300, content: 1500)) == ListEdgeState(contentAbove: true, contentBelow: true))
  }

  @Test("scrolled to the end: the last row stands above the footer, rows under the header only")
  func end() {
    // The visible bottom of the content is 890 + 700 - 90 = 1500, the content's height.
    #expect(ListEdgeState(viewport(offset: 890, content: 1500)) == ListEdgeState(contentAbove: true, contentBelow: false))
  }

  @Test("rubber-band overscroll at either end counts as nothing hidden there")
  func overscroll() {
    #expect(!ListEdgeState(viewport(offset: -180, content: 1500)).contentAbove)
    #expect(!ListEdgeState(viewport(offset: 950, content: 1500)).contentBelow)
  }

  @Test("less than the threshold under an edge is noise, not a row")
  func noise() {
    let threshold = ListEdgeState.threshold
    #expect(!ListEdgeState(viewport(offset: -120 + threshold, content: 1500)).contentAbove)
    #expect(ListEdgeState(viewport(offset: -120 + threshold + 1, content: 1500)).contentAbove)
    #expect(!ListEdgeState(viewport(offset: 890 - threshold, content: 1500)).contentBelow)
    #expect(ListEdgeState(viewport(offset: 890 - threshold - 1, content: 1500)).contentBelow)
  }

  // MARK: Look

  private static let places: [Edge.Place] = [.header, .footer]

  @Test("at rest each edge is its solid rest color: the header the list's own ground, the footer a step off it")
  func restIsSolid() {
    for place in Self.places {
      for phone in [false, true] {
        for dark in [true, false] {
          for reduceTransparency in [false, true] {
            let look = Edge.look(
              place, phone: phone, content: false, dark: dark, reduceTransparency: reduceTransparency,
              increaseContrast: false)
            let rest = Edge.rest(place, phone: phone)
            #expect(look.fill == (dark ? rest.dark : rest.light) && look.alpha == 1 && !look.material, "\(place)")
            #expect(look.shadow == 0, "\(place): no shadow at rest")
          }
        }
      }
    }
    // The header at rest is the list itself: the box beside a session, the phone's list ground in the stack.
    #expect(Edge.rest(.header, phone: false) == PaletteTokens.box)
    #expect(Edge.rest(.header, phone: true) == PaletteTokens.listPhone)
    #expect(Edge.rest(.footer, phone: false) == PaletteTokens.boxFooter)
    #expect(Edge.rest(.footer, phone: true) == PaletteTokens.boxFooterPhone)
  }

  @Test("rows beneath: glass over the blur, the list's own hairline and the soft shadow of the form footer's edge")
  func contentIsGlass() {
    // The list's hairline over the rows is quieter than the form footer's in the dark theme: a brighter line read as
    // a stripe cut across the list.
    #expect(Edge.lineAlpha.dark < PaletteTokens.FooterEdge.lineAlpha.dark)
    for place in Self.places {
      for phone in [false, true] {
        for dark in [true, false] {
          let look = Edge.look(
            place, phone: phone, content: true, dark: dark, reduceTransparency: false, increaseContrast: false)
          let edge = PaletteTokens.FooterEdge.look(edge: true, increaseContrast: false)
          #expect(look.material && look.alpha < 1, "\(place) dark \(dark): translucent")
          #expect(look.line == (dark ? Edge.lineAlpha.dark : Edge.lineAlpha.light), "\(place): the list's hairline")
          #expect(look.shadow == (dark ? edge.dark.shadow : edge.light.shadow), "\(place): the soft shadow")
        }
      }
    }
  }

  @Test("the footer's glass lets more of the rows show than the header's in the dark theme")
  func footerShowsMore() {
    #expect(Edge.footerGlassAlpha.dark < Edge.headerGlassAlpha.dark)
  }

  @Test("Reduce Transparency: rows beneath turn the edge to the glass color drawn solid, no blur, the edge stays")
  func reduceTransparency() {
    for place in Self.places {
      for phone in [false, true] {
        for dark in [true, false] {
          let look = Edge.look(
            place, phone: phone, content: true, dark: dark, reduceTransparency: true, increaseContrast: false)
          let glass = Edge.glass(place, phone: phone)
          #expect(look.fill == (dark ? glass.dark : glass.light) && look.alpha == 1 && !look.material, "\(place)")
          #expect(look.line > 0 && look.shadow > 0, "\(place): the edge still separates the two")
        }
      }
    }
  }

  @Test("the footer keeps a quiet hairline at rest; the header at rest is flush with the list")
  func restLines() {
    for dark in [true, false] {
      let footer = Edge.look(.footer, phone: false, content: false, dark: dark, reduceTransparency: false, increaseContrast: false)
      let header = Edge.look(.header, phone: false, content: false, dark: dark, reduceTransparency: false, increaseContrast: false)
      #expect(footer.line == (dark ? PaletteTokens.borderAlpha.dark : PaletteTokens.borderAlpha.light))
      #expect(header.line == 0)
    }
  }

  @Test("Increase Contrast: both edges draw the high hairline in every state, so none depends on the shadow alone")
  func increaseContrast() {
    for place in Self.places {
      for content in [false, true] {
        for dark in [true, false] {
          let look = Edge.look(
            place, phone: true, content: content, dark: dark, reduceTransparency: false, increaseContrast: true)
          #expect(look.line == (dark ? PaletteTokens.borderAlphaHigh.dark : PaletteTokens.borderAlphaHigh.light))
        }
      }
    }
  }
}
