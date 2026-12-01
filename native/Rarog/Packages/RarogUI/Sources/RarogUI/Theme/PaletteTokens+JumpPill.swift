import Foundation

/// The glass of the session list's jump pill ("3 below ↓ · 1 failed"): a dark tint over the blur with a faint sheen,
/// a light top line and a light rim, and a shadow under it. Reduce Transparency gives the tint's color, opaque, without
/// the blur. Under the pointer the app's hover fill (`Palette.hoverFill`) lies over the tint. The view is
/// `ListJumpPillButton` in `Views/List/ListJumpPillView.swift`; the fill and the inks on it, hovered too, are tested
/// in `RarogUIKitTests/ListJumpPillViewTests`. Owner: list.
extension PaletteTokens {
  /// The tint over the blur, and the whole fill with Reduce Transparency. The light theme keeps `surface2`.
  public static let jumpPillGlass = Pair(dark: 0x1E1E22, light: surface2.light)

  /// Opacity of `jumpPillGlass` over the blur: the rows beneath show through as shapes, so the pill reads as light
  /// glass floating over the list. The tightest pair is the waiting ink on the light theme's hovered pill.
  public static let jumpPillGlassAlpha: Alpha = (0.55, 0.48)

  /// The sheen over the tint: white from this opacity at the top to the second one at 60 % of the height.
  public static let jumpPillSheen: (top: Double, bottom: Double) = (0.03, 0.01)

  /// The rim along the capsule and the brighter line along its top edge: white at these opacities.
  public static let jumpPillRim: Double = 0.07
  public static let jumpPillTopLine: Double = 0.08

  /// The shadow under the pill: black at these opacities, offset down and blurred; soft, so it lifts the pill without
  /// a dark halo.
  public static let jumpPillShadow: Alpha = (0.3, 0.08)
  public static let jumpPillShadowRadius: Double = 4
  public static let jumpPillShadowY: Double = 2
}
