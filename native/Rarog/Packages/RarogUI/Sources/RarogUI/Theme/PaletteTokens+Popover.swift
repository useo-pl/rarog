import Foundation

/// The glass of a popover bubble that floats for a moment over the content (the background-tasks bubble): a dark
/// tint over a system blur, a full color with Reduce Transparency. Pure numbers, tested on macOS
/// (`PopoverGlassTests`); the view is `PopoverGlassFill` in `Views/Presentation/PopoverSurface.swift`.
/// Owner: header.
extension PaletteTokens {
  /// The tint over the blur, and the whole fill with Reduce Transparency.
  public static let popoverGlass = Pair(dark: 0x141416, light: 0xFFFFFF)

  /// Opacity of the `popoverGlass` tint over the blur. Dark: 0.8, a little more show-through than the mockup's 0.88
  /// while every ink keeps 4.5:1 over the brightest backdrop. Light: 0.92, the lowest that keeps `muted2` at 4.5:1
  /// over the transcript's darkest ink.
  public static let popoverGlassAlpha: (dark: Double, light: Double) = (0.8, 0.92)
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
