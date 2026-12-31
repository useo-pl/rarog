import Foundation

/// The Google Vertex mark of the message field: the outline and the grounds of its label. The label's ink is `linkInk`,
/// the muted blue that is no session state; off Vertex the outline and the ink are `wait`. Opaque, because the label
/// stands on the outline. Contrast: `PaletteContrastTests`. Owner: Google Vertex.
extension PaletteTokens {
  /// `linkInk` toned down over the field card: a graphic, ≥ 3:1 on the card and on the column around it.
  public static let vertexEdge = tint(linkInk, dark: 0.7, light: 0.75)
  /// The ground of the label "Vertex".
  public static let vertexFill = tint(linkInk, dark: 0.16, light: 0.12)
  /// The ground of the label "not on Vertex".
  public static let vertexOffFill = tint(wait, dark: 0.16, light: 0.1)

  private static func tint(_ ink: Pair, dark: Double, light: Double) -> Pair {
    Pair(
      dark: over(ink.dark, alpha: dark, on: glassCard.dark), light: over(ink.light, alpha: light, on: glassCard.light))
  }
}
