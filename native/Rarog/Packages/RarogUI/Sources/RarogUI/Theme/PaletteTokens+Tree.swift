import Foundation

/// The project tree on the list: the project cards, the plates in them and the header's inks. Every project is a card
/// on the list's column (`box` beside the detail, `background` alone); its header and its rows stand on the
/// card, the selected row on a plate inside it. Contrast in both themes: `ProjectTreeTokensTests`.
/// Owner: list.
extension PaletteTokens {
  /// Nazwa projektu (pismo mono, półgrube).
  public static let treeHeaderName = text
  /// Branch and path, like card metadata: ≥ 4.5:1 on the project card.
  public static let treeHeaderMeta = muted2
  /// The agent count after the name, dimmed relative to the project name: text, so ≥ 4.5:1 on the card and on the
  /// header's plates; quiet like the branch below. The light value is a step darker than `muted2`: the first header's
  /// count stands in the fringe of the floating filter glass's shadow, where `muted2` fell to 4.49:1.
  public static let treeHeaderCount = Pair(dark: muted2.dark, light: 0x66666E)
  /// The count (and the pin) on the selection's plate, which a collapsed card's header takes while one of its
  /// terminals is on screen: `treeHeaderCount` falls under 4.5:1 on the dark plate, so the count takes the ink of a
  /// row's secondary line there.
  public static let treeHeaderCountOnPlate = muted
  /// Strzałka zwijania: grafika (≥ 3:1), cicha jak metadane.
  public static let treeChevron = muted2
  /// The ink of a coordinator's dotted thread connectors: decoration like `border` (the threads' indent carries the
  /// group too), so the "graphic ≥ 3:1" rule does not apply. The band 1.15–1.40:1 on the column keeps it from being
  /// raised into a rule that cuts the list, or put out.
  public static let treeGuide = Pair(dark: 0x252528, light: 0xDBDBE0)
  /// The active project's connectors, brighter than the others. Still decoration: below 3:1, above `treeGuide`.
  public static let treeGuideActive = Pair(dark: 0x55555C, light: 0xA5A5AD)

  // MARK: Project cards

  /// A project's card: `controlInk` at this opacity over the column, stored opaque so slices that touch or overlap by
  /// a pixel show no seam. The light card on the white box takes black at a lower step: the card, the pointer's plate
  /// and the selection's plate together darken white, and the background-wait dot (`runSmoked`) keeps 3:1 only down
  /// to about #EDEDED.
  public static let treeCardAlpha: Alpha = (0.035, 0.025)
  /// The active project's card (the project on screen), a step brighter; it carries `activeCardRimAlpha` too.
  public static let treeCardActiveAlpha: Alpha = (0.05, 0.035)
  /// The light card on a grey column (the stacked list): white at this opacity, a step toward white like a grouped
  /// cell. Black there would take `muted2` under 4.5:1. Rest and active card.
  public static let treeCardLightLift = (rest: 0.6, active: 0.8)
  /// A row under the pointer, over the card, with no rim. Dark: white 4 % as the mockup. Light: black at a lower step,
  /// so the pointer's plate stays weaker than the selection and every ink keeps its threshold on it.
  public static let treeCardHoverAlpha: Alpha = (hoverFillAlpha.dark, 0.025)
  /// A header under the pointer: quieter than a row's plate, so its branch line in `muted2` keeps 4.5:1 also on the
  /// active card.
  public static let treeCardHeaderHoverAlpha: Alpha = (0.025, 0.02)

  /// The card over the list's column `ground`, opaque.
  public static func treeCard(active: Bool, on ground: Pair) -> Pair {
    let alpha = active ? treeCardActiveAlpha : treeCardAlpha
    let light = ground.light == 0xFFFFFF
      ? over(controlInk.light, alpha: alpha.light, on: ground.light)
      : over(0xFFFFFF, alpha: active ? treeCardLightLift.active : treeCardLightLift.rest, on: ground.light)
    return Pair(dark: over(controlInk.dark, alpha: alpha.dark, on: ground.dark), light: light)
  }

  /// A header's plate under the pointer inside its card, opaque.
  public static func treeCardHeaderHover(active: Bool, on ground: Pair) -> Pair {
    neutral(treeCardHeaderHoverAlpha, on: treeCard(active: active, on: ground))
  }

  /// The selected row's plate inside a card: dark `rowSelectedAlpha`; light a lower step, so every status dot keeps 3:1
  /// on it (the plate on the active card over the white box is #EDEDED, `runSmoked` 3.02:1). Still above the
  /// pointer's plate.
  public static let treeCardPlateAlpha: Alpha = (rowSelectedAlpha.dark, 0.035)

  /// The selected row's plate inside a card, opaque.
  public static func treeCardPlate(active: Bool, on ground: Pair) -> Pair {
    neutral(treeCardPlateAlpha, on: treeCard(active: active, on: ground))
  }

  /// The pointer's plate inside a card, opaque.
  public static func treeCardHover(active: Bool, on ground: Pair) -> Pair {
    neutral(treeCardHoverAlpha, on: treeCard(active: active, on: ground))
  }

  /// A coordinator's fold circle, darker than `ctl`: white 4 % folded and 8 % unfolded over the
  /// card; unfolded it carries the flat `selectedRowRimAlpha` rim.
  public static let coordinatorCircleAlpha: Alpha = (0.04, 0.05)
  public static let coordinatorCircleOpenAlpha: Alpha = (0.08, 0.09)
}
