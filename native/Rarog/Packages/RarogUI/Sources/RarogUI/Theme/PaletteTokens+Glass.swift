import Foundation

/// The material of the glass surfaces: the floating field card (whose color the decision cards and their command
/// block take) and the list's header and footer edges. Pure numbers, tested on
/// macOS (`GlassCardContrastTests`); the colors are in `Views/Common/GlassCard.swift`.
/// Owner: list.
extension PaletteTokens {
  /// The card's color: the message field card and the decision cards. The layer over the glass, the full background
  /// with Reduce Transparency, and the ground the field's controls and the card's command block are measured on.
  public static let glassCard = Pair(dark: 0x141414, light: 0xFFFFFF)

  /// Opacity of the `glassCard` layer over the untinted glass in the dark theme. A Liquid Glass tint darkens the
  /// glass in the dark theme instead of lightening it, so the card gets its tone from a layer of color
  /// over untinted glass. Over prose and code under the field `muted2` keeps 4.5:1 (`GlassCardContrastTests`).
  public static let glassCardLayerDark: Double = 0.92

  /// Opacity of the `glassCard` tint of the glass in the light theme (no layer).
  public static let glassCardTintLight: Double = 0.4

  /// The command and screen block on a decision card: `controlInk` at this opacity over the card, so the block lifts
  /// a step lighter than the card in the dark theme and a step darker on the white card in the light one. Syntax
  /// colors keep 4.5:1 on it (`PaletteContrastTests`).
  public static let commandBlockAlpha: Alpha = (0.04, 0.04)
  public static let commandBlockFill = neutral(commandBlockAlpha, on: glassCard)
  /// The block's inner line: `controlInk` at this opacity; Increase Contrast draws the `border` line. A line, no
  /// threshold.
  public static let commandBlockLineAlpha: Alpha = (0.07, 0.08)

  /// The list's header block (navigation bar band and filter row) and its footer bar: each is a solid color while no
  /// rows stand under it and glass with a firm hairline and a soft shadow while rows pass beneath (`ListEdgeState`).
  /// The edge (hairline and shadow) is the form footer's (`FooterEdge`), cast down from the header and up from the
  /// footer. Inks on every state: `GlassCardContrastTests`; the look per state: `ListEdgeStateTests`.
  public enum ListEdge {
    public enum Place: Sendable { case header, footer }

    /// The header's glass layer: near black in the dark theme, a step under the box; the list's own ground in the
    /// light one.
    public static let headerGlassDark: UInt32 = 0x101010
    /// The opacity of the glass layer over the blur (`ultraThinMaterial`): in the dark theme the lowest that keeps the
    /// edges' inks ≥ 4.5:1 over the brightest glass measured under the field card (`brightestUnder`), so the rows
    /// show through the blur. The footer lets more of the rows show than the header. Light theme: lower takes
    /// `muted2` under 4.5:1 over the list.
    public static let headerGlassAlpha: Alpha = (0.64, 0.84)
    public static let footerGlassAlpha: Alpha = (0.6, 0.6)
    /// The hairline at an edge's inner side while rows pass beneath: `controlInk` at this opacity, a quieter line in
    /// the dark theme than the form footer's (`FooterEdge.lineAlpha`), so the edge reads as a shade, not a stripe.
    public static let lineAlpha: Alpha = (0.08, FooterEdge.lineAlpha.light)
    /// The brightest untinted glass measured under the dark field card with prose and a code block beneath; the
    /// rows under the list's edges are no brighter.
    public static let brightestUnder: UInt32 = 0x3D3D3D
    /// The worst ground measured under the light footer glass, list text beneath.
    public static let footerWorstLight: UInt32 = 0xEFEFF1

    /// The edge at rest: the header is the list itself (the box beside a session, the phone's list ground while the
    /// list stands alone), the footer a step off it.
    public static func rest(_ place: Place, phone: Bool) -> Pair {
      switch place {
      case .header: phone ? listPhone : box
      case .footer: phone ? boxFooterPhone : boxFooter
      }
    }

    /// The color of the glass layer, and the whole edge with Reduce Transparency while rows pass beneath.
    public static func glass(_ place: Place, phone: Bool) -> Pair {
      switch place {
      case .header: Pair(dark: headerGlassDark, light: rest(.header, phone: phone).light)
      case .footer: rest(.footer, phone: phone)
      }
    }

    /// The footer's glass over the brightest rows beneath (dark) and the measured worst ground (light).
    public static func footerGlassWorst(phone: Bool) -> Pair {
      Pair(
        dark: over(glass(.footer, phone: phone).dark, alpha: footerGlassAlpha.dark, on: brightestUnder),
        light: footerWorstLight)
    }

    /// The header's dark glass over the brightest rows beneath.
    public static let headerGlassWorst = over(headerGlassDark, alpha: headerGlassAlpha.dark, on: brightestUnder)

    /// What an edge draws in one theme: its fill (`alpha` 1 = solid) over the blur or not, the hairline at its inner
    /// side (`controlInk` at `line`, `lineAlpha` over the rows) and the shadow cast onto the rows (black at `shadow`).
    public struct Look: Equatable, Sendable {
      public let fill: UInt32
      public let alpha: Double
      public let material: Bool
      public let line: Double
      public let shadow: Double
    }

    /// The edge `place` with rows under it (`content`) or not. Reduce Transparency draws the glass color solid and
    /// keeps the hairline and the shadow. At rest the footer keeps a quiet `border` hairline and the header is flush
    /// with the list; Increase Contrast draws the high hairline in every state.
    public static func look(
      _ place: Place, phone: Bool, content: Bool, dark: Bool, reduceTransparency: Bool, increaseContrast: Bool
    ) -> Look {
      func pick(_ pair: Pair) -> UInt32 { dark ? pair.dark : pair.light }
      func pick(_ alpha: Alpha) -> Double { dark ? alpha.dark : alpha.light }
      let edge = FooterEdge.look(edge: content, increaseContrast: increaseContrast)
      var line = dark ? edge.dark.line : edge.light.line
      if content && !increaseContrast { line = pick(lineAlpha) }
      if !content && !increaseContrast && place == .footer { line = pick(borderAlpha) }
      let shadow = dark ? edge.dark.shadow : edge.light.shadow
      guard content else {
        return Look(fill: pick(rest(place, phone: phone)), alpha: 1, material: false, line: line, shadow: shadow)
      }
      let alpha = reduceTransparency ? 1 : pick(place == .header ? headerGlassAlpha : footerGlassAlpha)
      return Look(
        fill: pick(glass(place, phone: phone)), alpha: alpha, material: !reduceTransparency, line: line, shadow: shadow)
    }
  }

  /// The floating cards' shadow, the message field card's: delicate, black,
  /// drawn only outside the card so it never darkens what shows through the card. The dark theme needs a stronger
  /// opacity: the column is near black, so the shadow can only take it from `#0A0A0A` towards `#000000`.
  public static let cardShadowRadius: Double = 16
  public static let cardShadowY: Double = 4
  public static let cardShadowDark: Double = 0.9
  public static let cardShadowLight: Double = 0.16
}
