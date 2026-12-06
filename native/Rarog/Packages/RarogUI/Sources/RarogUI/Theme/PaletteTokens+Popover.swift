import Foundation

/// The glass every popover stands on: a tint over a system blur, a full color with Reduce Transparency. Pure numbers,
/// tested on macOS (`PopoverGlassTests`); the view is `PopoverGlassFill` in `Views/Presentation/PopoverSurface.swift`.
/// Owner: header.
extension PaletteTokens {
  /// The tint over the blur, and the whole fill with Reduce Transparency.
  public static let popoverGlass = Pair(dark: 0x141416, light: 0xFFFFFF)

  /// Opacity of the `popoverGlass` tint over the blur. Chosen by eye with the blur (`popoverGlassBlur`): the text
  /// behind a popover reads as soft blurred bands, not as lines one could follow. In the light theme the same share of
  /// the way from a clear glass to a solid one as in the dark theme. Every ink of a popover keeps 4.5:1 over the worst
  /// blurred backdrop (`popoverGlassBackdrop`) at it (`PopoverGlassTests`).
  public static let popoverGlassAlpha: (dark: Double, light: Double) = (0.72, 0.82)

  /// The share of the system's ultra-thin material the blur under the tint keeps (`PopoverBlurView`): the letters
  /// behind melt into soft bands, the bands and the colours still show.
  public static let popoverGlassBlur: Double = 0.35

  /// The worst a blurred backdrop gives under a popover, the brightest (dark theme) and the darkest (light theme)
  /// measured on the 13-inch iPad simulator over the list and the transcript's prose, headings and code with a weaker
  /// blur than `popoverGlassBlur`; a stronger blur spreads the same ink wider, so the extremes only come closer to the
  /// middle grey. The blur spreads every glyph over its line, so the letters behind never come out as the sharp ink
  /// of the text.
  public static let popoverGlassBackdrop = Pair(dark: 0x505050, light: 0xB4B4B4)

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
