import Foundation

/// The controls (round button, segment, pill), the box the list stands in and the box rims, the window content and the
/// marks of selection and hover. Pure numbers, tested on macOS (`ControlsContrastTests`); the UIKit colors are in
/// `Palette`. Neutral fills and rims are the `controlInk` (white in the dark theme, black in the light one) at an
/// opacity; a fill that text stands on is stored opaque over the ground of its place, because the contrast
/// thresholds are measured there. Owner: shared look.
extension PaletteTokens {
  /// Opacity per theme, the shape of `borderAlpha`.
  public typealias Alpha = (dark: Double, light: Double)

  /// Ink of the neutral fills and rims: white in the dark theme, black in the light one.
  public static let controlInk = Pair(dark: 0xFFFFFF, light: 0x000000)

  /// `controlInk` at `alpha` over `ground`, stored opaque.
  public static func neutral(_ alpha: Alpha, on ground: Pair) -> Pair {
    Pair(
      dark: over(controlInk.dark, alpha: alpha.dark, on: ground.dark),
      light: over(controlInk.light, alpha: alpha.light, on: ground.light))
  }

  // MARK: Grounds

  /// The box the list stands in (iPad, Mac), a step over the column `background`. Light: white, like a
  /// grouped card on the system ground. `muted2` ≥ 4.5:1 on it.
  public static let box = Pair(dark: 0x151515, light: 0xFFFFFF)
  /// The list footer at rest inside the box, a step off the box. `muted2` ≥ 4.5:1 on it.
  public static let boxFooter = Pair(dark: 0x1A1A1A, light: 0xF7F7FA)
  /// The list footer at rest on the phone, the same step off `listPhone`. `muted2` ≥ 4.5:1 on it.
  public static let boxFooterPhone = Pair(dark: 0x121212, light: 0xF7F7FA)
  /// The ground of the list on the phone (the whole screen). Light: the column `background`, so the phone list keeps
  /// its light ground. `muted2` ≥ 4.5:1 on it.
  public static let listPhone = Pair(dark: 0x0D0D0D, light: 0xF2F2F7)
  /// The content of a window (sheet), the system grouped ground. `muted2` ≥ 4.5:1 on it.
  public static let windowFill = Pair(dark: 0x1C1C1E, light: 0xF2F2F7)
  /// A group of rows in a window: white at 4.5 % over `windowFill` in the dark theme, the system grouped cell (white)
  /// in the light one. `muted2` ≥ 4.5:1 on it.
  public static let groupFill = Pair(
    dark: over(controlInk.dark, alpha: 0.045, on: windowFill.dark), light: 0xFFFFFF)
  /// The line between the rows of a group: `controlInk` at this opacity. A line, no threshold.
  public static let rowSeparatorAlpha: Alpha = (0.07, 0.08)

  // MARK: Box rim

  /// The rim of a box beside or over the session, three layers: a 1 pt ring of white just inside the box's edge, lit
  /// from above; a 1 pt black line right outside the edge; a black shadow cast down. The ring's opacity runs down the
  /// box: `ringTop` at the top edge, `ringUpper` `ringUpperDepth` pt below it, `ringMiddle` across `ringMiddleSpan` of
  /// the height, `ringBottom` at the bottom edge. The light theme draws no ring, since white on a light box shows
  /// nothing: its rim is the black hairline and, where the box floats, a soft shadow. Graphics, no threshold.
  public struct BoxRim: Sendable {
    public let ringTop: Alpha
    public let ringUpper: Alpha
    public let ringMiddle: Alpha
    public let ringBottom: Alpha
    /// The line outside the edge: black at this opacity.
    public let lineAlpha: Alpha
    /// The shadow: black at this opacity.
    public let shadowAlpha: Alpha

    /// The list's box.
    public static let list = BoxRim(
      ringTop: (0.17, 0), ringUpper: (0.07, 0), ringMiddle: (0.035, 0), ringBottom: (0.07, 0),
      lineAlpha: (0.6, 0.08), shadowAlpha: (0.5, 0.1))
    /// The right panel as a column beside the session: the faintest rim that still closes the box.
    public static let panelColumn = BoxRim(
      ringTop: (0.07, 0), ringUpper: (0.035, 0), ringMiddle: (0.035, 0), ringBottom: (0.035, 0),
      lineAlpha: (0.5, 0.05), shadowAlpha: (0.25, 0))
    /// The right panel as a phone's drawer: it lies over the session's text, so its edge has to show.
    public static let panelDrawer = BoxRim(
      ringTop: (0.12, 0), ringUpper: (0.06, 0), ringMiddle: (0.06, 0), ringBottom: (0.06, 0),
      lineAlpha: (0.6, 0.08), shadowAlpha: (0.5, 0.1))

    public static let ringUpperDepth = 64.0
    public static let ringMiddleSpan = (start: 0.45, end: 0.80)
    /// The shadow's CSS blur (twice the SwiftUI blur radius) and its downward offset, the same for every box.
    public static let shadowBlur = 36.0
    public static let shadowOffsetY = 14.0

    /// One stop of the ring's vertical gradient: a fraction of the box's height and the white's opacity there.
    public struct Stop: Equatable, Sendable {
      public let location: Double
      public let alpha: Double
    }

    /// The ring's gradient for a box `height` pt tall. The `ringUpperDepth` stop is in points, so its fraction
    /// depends on the height; in a box too short to fit it above the middle span it meets the span's start, so the
    /// stops stay in order.
    public func ringStops(height: Double, dark: Bool) -> [Stop] {
      func pick(_ alpha: Alpha) -> Double { dark ? alpha.dark : alpha.light }
      let span = Self.ringMiddleSpan
      let upper = min(Self.ringUpperDepth / max(height, 1), span.start)
      return [
        Stop(location: 0, alpha: pick(ringTop)),
        Stop(location: upper, alpha: pick(ringUpper)),
        Stop(location: span.start, alpha: pick(ringMiddle)),
        Stop(location: span.end, alpha: pick(ringMiddle)),
        Stop(location: 1, alpha: pick(ringBottom)),
      ]
    }
  }

  // MARK: Controls

  /// A control at rest (round button, segment track, pill): `controlInk` at this opacity over the ground. It stands
  /// off the box, the field card, the window and the popover `surface` by ≥ 1.2:1. The light theme needs more ink:
  /// black at 8 % gives about 1.19:1 on white.
  public static let ctlAlpha: Alpha = (0.08, 0.10)
  /// A selected control (round button, segment, plate). Only `text` and `text2` stand on it (≥ 7:1); `muted2` does not
  /// reach 4.5:1 there, so a selected control has `text` ink.
  public static let ctlOnAlpha: Alpha = (0.12, 0.15)

  /// A control at rest over `ground`, opaque.
  public static func ctl(on ground: Pair) -> Pair { neutral(ctlAlpha, on: ground) }
  /// A selected control over `ground`, opaque.
  public static func ctlOn(on ground: Pair) -> Pair { neutral(ctlOnAlpha, on: ground) }

  /// The chosen segment's plate on a segmented track (the list filter, `CapsuleSegmented`): in the dark theme `ctlOn`
  /// laid over the track's own fill `rest`, since the plate is drawn on the track, so it stands a clear step off it.
  /// The light theme keeps `ctlOn` over the `ground`: black over the track's black takes the Unread count on the
  /// plate under 4.5:1.
  public static func segmentPlate(rest: Pair, ground: Pair) -> Pair {
    Pair(dark: neutral(ctlOnAlpha, on: rest).dark, light: ctlOn(on: ground).light)
  }

  /// The chosen choice chip (`RecentChip`): `controlInk` at `chipPlateAlpha` laid over the chip's own rest fill, the
  /// segment plate's relation in both themes but a stronger step. A chip stands alone on its ground, with no track
  /// around it, so a segment plate's step would leave it barely apart from the resting chips beside it. Dark: the
  /// strongest step that keeps `text` at 7:1 on the window; light: the opacity that gives the same step off the rest
  /// fill (about 1.7:1). Only `text` stands on it.
  public static let chipPlateAlpha: Alpha = (0.17, 0.22)
  /// The chosen chip's plate over the chip's rest fill `rest`, opaque.
  public static func chipPlate(rest: Pair) -> Pair { neutral(chipPlateAlpha, on: rest) }

  /// The chosen Auto segment of New Session: `wait` at 22 % over the window's track instead of the neutral plate, so
  /// the mode without permission prompts reads as a warning before Launch. Stored opaque, like the other plates.
  public static let autoSegmentPlateAlpha = 0.22
  public static let autoSegmentPlateWindow = Pair(
    dark: over(wait.dark, alpha: autoSegmentPlateAlpha, on: ctl(on: windowFill).dark),
    light: over(wait.light, alpha: autoSegmentPlateAlpha, on: ctl(on: windowFill).light))
  /// The Auto label on that plate: `wait` in the dark theme; the light `wait` reaches only about 3:1 on the light
  /// amber plate, so the light theme takes the deeper amber of the project's window.
  public static let autoSegmentInk = projectWindowWait

  /// A control at rest and a selected control on the message field card and the decision cards, over the color those
  /// cards draw (`glassCard`).
  public static let ctlField = ctl(on: glassCard)
  public static let ctlOnField = ctlOn(on: glassCard)

  /// A control at rest over the column `background` (the session header's circles, the status line's pills). The dark
  /// column is darker than the box, so white at 8 % stands off it by only ~1.19:1; 9 % is the smallest step that
  /// keeps 1.2:1.
  public static let ctlColumnAlpha: Alpha = (0.09, ctlAlpha.light)
  public static let ctlColumn = neutral(ctlColumnAlpha, on: background)
  /// A selected control over the column `background`.
  public static let ctlOnColumn = ctlOn(on: background)

  /// A control at rest and a selected control over the phone's list ground (`listPhone`): its filter segments and
  /// Inbox circle. The column's opaque fill would stand off this lighter ground by under 1.2:1, so the same 9 % is
  /// stored over `listPhone`.
  public static let ctlPhoneList = neutral(ctlColumnAlpha, on: listPhone)
  public static let ctlOnPhoneList = ctlOn(on: listPhone)

  /// The outline of a control without a fill (a menu pill, the "More…" chip): `controlInk` at this opacity, drawn
  /// over the ground. Like a control at rest it stands off the window by >= 1.2:1, and it is stronger than the
  /// `border` hairline in both themes; the light theme takes the selected control's step, as the dark one does.
  /// Under Increase Contrast the outline is the hairline's high step (`borderAlphaHigh`).
  public static let ctlLineAlpha: Alpha = (0.12, 0.15)

  // MARK: Footer edge

  /// The edge of an opaque footer while content scrolls under it (the New Session footer): a 1 pt hairline of `controlInk` right above the footer and a soft shadow cast upward. The shadow is
  /// the CSS `0 -10px 20px -12px`: offset up, a 20 pt blur, the shape drawn 12 pt smaller on every side, so only its
  /// soft tail shows above the footer. At rest the footer is flush with the content: no hairline, no shadow. Under
  /// Increase Contrast a solid hairline (`borderAlphaHigh`) stays at rest too, so the footer never depends on the
  /// shadow alone.
  public enum FooterEdge {
    /// The hairline at the edge, stronger than the plain `border` in both themes.
    public static let lineAlpha: Alpha = (0.16, 0.14)
    /// The black of the upward shadow. The light ground shows a shadow at a much lower opacity.
    public static let shadowAlpha: Alpha = (0.7, 0.2)
    /// The CSS blur (twice the SwiftUI blur radius), the upward offset and the inset of the shadow's shape.
    public static let shadowBlur = 20.0
    public static let shadowOffsetY = -10.0
    public static let shadowInset = 12.0

    /// What the edge draws: the hairline's and the shadow's opacity per theme.
    public struct Look: Equatable, Sendable {
      public let line: Double
      public let shadow: Double
    }

    /// The edge per theme for `edge` (content under the footer) and Increase Contrast.
    public static func look(edge: Bool, increaseContrast: Bool) -> (dark: Look, light: Look) {
      let line: Alpha = increaseContrast ? borderAlphaHigh : edge ? lineAlpha : (0, 0)
      let shadow: Alpha = edge ? shadowAlpha : (0, 0)
      return (Look(line: line.dark, shadow: shadow.dark), Look(line: line.light, shadow: shadow.light))
    }
  }

  // MARK: Selection and hover

  /// The plate of where you are (the selected row, the current tab, the current row of the "+2" window):
  /// `controlInk` at this opacity over the ground. On the box `muted2` keeps 4.5:1 on it; on the column
  /// `background` only `muted` does (light theme), so secondary text on the plate outside the box is `muted`.
  public static let rowSelectedAlpha: Alpha = (0.06, 0.06)
  /// The selected row plate over `ground`, opaque.
  public static func rowSelected(on ground: Pair) -> Pair { neutral(rowSelectedAlpha, on: ground) }

  /// The rim of a selected switch (segment thumb, selected pill, a button in its "open" state): `controlInk` at
  /// `selectedRimAlpha`, its top edge at `selectedRimTopAlpha`, a lighter top in both themes. A graphic, no threshold.
  public static let selectedRimAlpha: Alpha = (0.11, 0.10)
  public static let selectedRimTopAlpha: Alpha = (0.16, 0.06)
  /// The flat rim of where you are, on the `rowSelected` plate, with no light from above. A graphic, no threshold.
  public static let selectedRowRimAlpha: Alpha = (0.10, 0.08)
  /// The rim of the active project's card, stronger than the selected row's. A graphic, no threshold.
  public static let activeCardRimAlpha: Alpha = (0.12, 0.10)
  /// Every selection rim under Increase Contrast.
  public static let selectedRimAlphaHigh: Alpha = (0.20, 0.22)
  /// A row or tab under the pointer (iPad, Mac): `controlInk` at this opacity, with no rim, so hover never reads as
  /// a selection.
  public static let hoverFillAlpha: Alpha = (0.04, 0.04)
}
