import CoreGraphics
import RarogCore

/// The tab bar in the session header: the current tab's plate, the state square and the chips, every number of
/// the look in one place, so tuning is a change of one constant (radii stand in the `Radius` scale; the plate, "+"
/// and the terminals chip are capsules). No urgency ladder: the state mark has the color of the session list's dot.
/// Pure values, tested on macOS (`TabTokensTests`, contrast: `PaletteContrastTests`); the view is
/// `Views/Projects/ProjectTabBar`. Owner: projects and tabs.
public enum TabTokens {
  /// Krycie w obu motywach.
  public struct Alpha: Sendable, Equatable {
    public let dark: Double
    public let light: Double

    public init(dark: Double, light: Double) {
      self.dark = dark
      self.light = light
    }

    public static let opaque = Alpha(dark: 1, light: 1)
  }

  /// Atrament neutralnych wypełnień: biel w ciemnym motywie, czerń w jasnym (jak tło kodu w linii).
  public static let neutralInk = PaletteTokens.Pair(dark: 0xFFFFFF, light: 0x000000)

  // MARK: The current tab's plate

  /// The plate of where you are, a capsule with the flat `selectedRowRim` like the selected row of the list, stored
  /// opaque because the bar always stands on `background`. Dark: `PaletteTokens.rowSelected` (white at 6 %) over
  /// it. Light: `surface2`, a step lighter than the column, because black at 6 % over the light column sinks the
  /// smoked green state mark under 3:1 and the quiet digit tile into the plate (`PaletteContrastTests`); there the
  /// rim draws the plate's edge.
  public static let plate = PaletteTokens.Pair(
    dark: PaletteTokens.rowSelected(on: PaletteTokens.background).dark, light: PaletteTokens.surface2.light)
  /// The plate leaves 4 pt over the bottom of the touch target…
  public static let plateBottomInset: CGFloat = 4
  /// …and starts 8 pt under its top: 32 pt high in the 44 pt target, its middle on the label's axis, which stands
  /// `tabLabelDrop` below the middle of the target.
  public static let plateTopInset: CGFloat = plateBottomInset + 2 * HeaderMetrics.tabLabelDrop

  // MARK: "×" of the current session tab

  /// The "×" target: 36 pt wide and the tab's full height (at least 44 pt), right after the label, which gives it its
  /// trailing inset. A 44 pt width would push the glyph far from the label it closes; the exception stands in
  /// `docs/design.md`, "Shape, surfaces and density".
  public static let closeTarget: CGFloat = 36
  /// The circle the "×" glyph stands in, centred in its target: no fill at rest, the `err` wash while armed.
  public static let closeCircle: CGFloat = 18
  /// What the current tab adds to the same tab without its "×": the "×" less the label's trailing inset it takes.
  public static let closeSpace: CGFloat = closeTarget - HeaderMetrics.tabLabelInset
  /// How long the room for the "×" takes to open on the new current tab and close on the old one (ease-out), in
  /// seconds (`TabCloseRoomMotion`).
  public static let closeRoomSlide: Double = 0.18
  /// The `err` wash in the armed "×"'s circle, laid over the plate (`PaletteContrastTests`).
  public static let closeArmedWashAlpha = Alpha(dark: 0.14, light: 0.14)

  // MARK: Separator, "+" and the phone's terminals chip

  /// The line between the project's sessions and its terminals: `controlInk` at this opacity, 1 pt wide and
  /// `separatorHeight` high on the label's axis. A line, no threshold.
  public static let separatorAlpha: PaletteTokens.Alpha = (0.10, 0.12)
  public static let separatorHeight: CGFloat = 18
  /// "+" at the end of the row: a circle of the control color in its 44 pt target.
  public static let addDiameter: CGFloat = 22
  /// The chips of the bar, the project's other sessions after the current tab and the folded terminals
  /// (`TabBarTerminals`): a capsule of the control color in its 44 pt target.
  public static let chipHeight: CGFloat = 28
  public static let chipPadding: CGFloat = 10
  /// The siblings chip's dots: their side and the gap between them; the dots stand 6 pt before the count.
  public static let chipDot: CGFloat = 6
  public static let chipDotSpacing: CGFloat = 3
  /// The popover of the folded terminals (`TerminalsChip`): its inset around the rows, a row's side inset, the gap
  /// between a row's glyph and label, and its smallest width, like the terminals menu of a project card.
  public static let menuPadding: CGFloat = 8
  public static let menuRowPadding: CGFloat = 12
  public static let menuRowSpacing: CGFloat = 10
  public static let menuMinWidth: CGFloat = 264
  /// The compact bar's scrolling row: an edge past which the row goes on fades over this width, and the current tab
  /// comes into view clear of it (`TabBarScroll`).
  public static let edgeFade: CGFloat = 24

  /// A chip's fill, label ink and rim, on the session column.
  public struct ChipLook: Sendable, Equatable {
    public let fill: PaletteTokens.Pair
    public let ink: PaletteTokens.Pair
    /// The lit rim of a control in its open state (`selectedRim`).
    public let rim: Bool
  }

  /// At rest the control fill with a `text2` label; open (the window of the project's tabs stands) the selected fill
  /// with `text` and the lit rim, like a header button whose panel is open.
  public static func chip(open: Bool) -> ChipLook {
    open
      ? ChipLook(fill: PaletteTokens.ctlOnColumn, ink: PaletteTokens.text, rim: true)
      : ChipLook(fill: PaletteTokens.ctlColumn, ink: PaletteTokens.text2, rim: false)
  }

  // MARK: Neutral fill

  /// The quiet state square's neutral fill, like a key cap (white 13 %, black 8 %). The Cmd digits stand as plain
  /// text in the rows of the project's window, not on a tile on the bar.
  public static let keyNeutralAlpha = Alpha(dark: 0.13, light: 0.08)

  // MARK: Kwadracik stanu

  /// Bok kwadracika przed etykietą każdej zakładki sesji
  /// — także w ciszy, żeby szerokość zakładki nie skakała przy zmianie stanu.
  public static let squareSide: CGFloat = 10
  /// Róg kwadracika (`Radius.tabSquare`, 2,5 pt).
  public static let squareRadius = Radius.tabSquare

  /// Wygląd kwadracika: kolor i krycie nad tym, co pod nim (tło paska albo płytka). Bez tekstu, więc bez progu
  /// kontrastu tekstu — a na płytce cichy kwadracik zostaje widoczny (kryjący miałby jej kolor i zostawiał dziurę).
  public struct SquareLook: Sendable, Equatable {
    public let color: PaletteTokens.Pair
    public let alpha: Alpha
  }

  /// Quiet in the neutral fill (``keyNeutralAlpha``), every other state in the full color of the session list's dot.
  public static func square(_ tone: StatusTone) -> SquareLook {
    tone == .quiet
      ? SquareLook(color: neutralInk, alpha: keyNeutralAlpha)
      : SquareLook(color: PaletteTokens.tone(tone), alpha: .opaque)
  }

  // MARK: Znak stanu przed etykietą („Rozróżniaj bez koloru”)

  /// Krycie znaku stanu siostry: bieżąca zakładka ma znak w pełnym kryciu.
  public static let siblingMarkAlpha = Alpha(dark: 0.7, light: 0.7)

  /// Krycie znaku stanu (`StateGlyph.mark`) nad tłem paska albo płytką. Przydymiona zieleń jest już
  /// przygaszona w samym kolorze: w 70 % dawałaby w jasnym ~2,15:1, poniżej 3:1 dla elementu stanu, więc jej znak
  /// stoi kryjąco także u siostry (`PaletteContrastTests`).
  public static func markAlpha(_ tone: StatusTone, current: Bool) -> Alpha {
    current || tone == .backgroundWait ? .opaque : siblingMarkAlpha
  }

  /// Kolor `top` w kryciu `alpha` na `bottom`, w obu motywach.
  public static func composite(_ top: PaletteTokens.Pair, _ alpha: Alpha, on bottom: PaletteTokens.Pair)
    -> PaletteTokens.Pair
  {
    PaletteTokens.Pair(
      dark: PaletteTokens.over(top.dark, alpha: alpha.dark, on: bottom.dark),
      light: PaletteTokens.over(top.light, alpha: alpha.light, on: bottom.light))
  }
}

/// Co stoi przed etykietą zakładki.
public enum TabMark: Sendable, Equatable {
  /// Nothing: the terminal invitation (no tab yet) and a terminal, which carries its glyph.
  case none
  /// The state square, on a session tab.
  case square
}

extension ProjectTabModel {
  /// A session has the state square, a terminal its glyph only, the terminal invitation nothing. The shortcut digits
  /// stand in the rows of the project's window, not on the tabs.
  public var mark: TabMark {
    kind == .session ? .square : .none
  }
}
