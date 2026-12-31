import Foundation

/// The right panel's own colours. The panel may stand open all the time beside the session, so it stays quiet: its box
/// is barely a step off the session column and its rows are grey. Colour stays strong only on what runs now or
/// failed (`run`, `err`). Pure numbers, tested on macOS (`PaletteContrastTests`). Owner: panel.
public enum InspectorTokens {
  /// The panel's box: between the session column `background` and the list's `box` in both themes.
  public static let fill = PaletteTokens.Pair(dark: 0x0E0E0E, light: 0xF7F7FA)
  /// The line under a row's name (state, time, source), the marks and the balances. ≥ 4.5:1 on `fill`.
  public static let meta = PaletteTokens.Pair(dark: 0x7E7E84, light: 0x686870)
  /// The glyph of an artifact or a pull request that opens an address: the only blue of the row. ≥ 3:1 on `fill`.
  public static let linkGlyph = PaletteTokens.Pair(dark: 0x7189A6, light: 0x4C6A8E)
  /// The kind letter of an added, a modified and a deleted file, and the line through a deleted name: the git colours
  /// muted. ≥ 4.5:1 on `fill`.
  public static let added = PaletteTokens.Pair(dark: 0x5F9E77, light: 0x3F7A56)
  public static let modified = PaletteTokens.Pair(dark: 0xB38C58, light: 0x8A5F24)
  public static let deleted = PaletteTokens.Pair(dark: 0xC4625F, light: 0xB0454C)
  /// The search capsule on `fill`. The dark ground is close to the column's, so it takes the column's step.
  public static let control = PaletteTokens.neutral(PaletteTokens.ctlColumnAlpha, on: fill)
}
