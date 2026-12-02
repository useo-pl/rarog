import Foundation

/// The glass every popover stands on: a tint over a system blur, a full color with Reduce Transparency. Pure numbers,
/// tested on macOS (`PopoverGlassTests`); the view is `PopoverGlassFill` in `Views/Presentation/PopoverSurface.swift`.
/// Owner: header.
extension PaletteTokens {
  /// The tint over the blur, and the whole fill with Reduce Transparency.
  public static let popoverGlass = Pair(dark: 0x141416, light: 0xFFFFFF)

  /// Opacity of the `popoverGlass` tint over the blur: in each theme the lowest that keeps every ink of a popover at
  /// 4.5:1 over the worst blurred backdrop (`popoverGlassBackdrop`), so as much of the content shows through as the
  /// contrast allows.
  public static let popoverGlassAlpha: (dark: Double, light: Double) = (0.65, 0.6)

  /// The worst the system blur (`ultraThinMaterial`) gives under a popover. Dark: the brightest measured on the 13-inch
  /// iPad simulator, over the empty column, the list and the transcript's prose and code. Light: the measured blur
  /// stays at `#EBEBEB` or lighter; this value stands in for darker content (code blocks, plates). The blur spreads
  /// every glyph over its line, so the letters behind come out as soft bands, never as the sharp ink of the text.
  public static let popoverGlassBackdrop = Pair(dark: 0x464646, light: 0xD2D2D2)

  /// The glass over its worst backdrop: the ground every ink in a popover is measured on.
  public static let popoverGlassWorst = Pair(
    dark: over(popoverGlass.dark, alpha: popoverGlassAlpha.dark, on: popoverGlassBackdrop.dark),
    light: over(popoverGlass.light, alpha: popoverGlassAlpha.light, on: popoverGlassBackdrop.light))
}

/// What the bubble's fill is made of: the tint color, its opacity per theme and whether a blur sits under it.
/// Reduce Transparency gives the same color, opaque, without the blur.
struct PopoverGlassMaterial: Equatable {
  struct Alpha: Equatable {
    let dark: Double
    let light: Double
  }

  let color: PaletteTokens.Pair
  let alpha: Alpha
  let blur: Bool

  init(reduceTransparency: Bool) {
    color = PaletteTokens.popoverGlass
    if reduceTransparency {
      alpha = Alpha(dark: 1, light: 1)
      blur = false
    } else {
      alpha = Alpha(dark: PaletteTokens.popoverGlassAlpha.dark, light: PaletteTokens.popoverGlassAlpha.light)
      blur = true
    }
  }
}
