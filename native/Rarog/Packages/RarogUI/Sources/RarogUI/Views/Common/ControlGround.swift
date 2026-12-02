#if os(iOS)
import UIKit

// The ground a shared control stands on, and its two control fills. Owner: shared look.

/// The ground a control stands on. The control fills are stored opaque over their ground (`Palette.ctlBox` and the
/// rest), because their thresholds are measured there.
enum ControlGround: Sendable {
  /// The box the list and the panel stand in.
  case box
  /// The message field card.
  case field
  /// The content of a window (sheet).
  case window
  /// The session column `background`: the session header's circles and the status line's pills.
  case column
  /// The phone's list (`listPhone`): its filter segments and Inbox circle.
  case phoneList
  /// A popover and the phone sheet it turns into (`popoverSurface()`): the fills are measured over `surface` and
  /// stand opaque on the popover's glass.
  case surface

  /// A control at rest.
  var rest: UIColor {
    switch self {
    case .box: Palette.ctlBox
    case .field: Palette.ctlField
    case .window: Palette.ctlWindow
    case .column: Palette.ctlColumn
    case .phoneList: Palette.ctlPhoneList
    case .surface: Palette.ctlSurface
    }
  }

  /// A selected (open) control; only `text` and `text2` stand on it.
  var selected: UIColor {
    switch self {
    case .box: Palette.ctlOnBox
    case .field: Palette.ctlOnField
    case .window: Palette.ctlOnWindow
    case .column: Palette.ctlOnColumn
    case .phoneList: Palette.ctlOnPhoneList
    case .surface: Palette.ctlOnSurface
    }
  }

  /// The chosen segment's plate on a segmented track drawn in `rest` (`PaletteTokens.segmentPlate`).
  var segmentPlate: UIColor {
    switch self {
    case .box: Palette.segmentPlateBox
    case .field: Palette.segmentPlateField
    case .window: Palette.segmentPlateWindow
    case .column: Palette.segmentPlateColumn
    case .phoneList: Palette.segmentPlatePhoneList
    case .surface: Palette.segmentPlateSurface
    }
  }

  /// The chosen choice chip's plate over `rest` (`PaletteTokens.chipPlate`); only `text` stands on it.
  var chipPlate: UIColor { Palette.dynamic(PaletteTokens.chipPlate(rest: restTokens)) }

  /// The token pair behind `rest`.
  private var restTokens: PaletteTokens.Pair {
    switch self {
    case .box: PaletteTokens.ctl(on: PaletteTokens.box)
    case .field: PaletteTokens.ctlField
    case .window: PaletteTokens.ctl(on: PaletteTokens.windowFill)
    case .column: PaletteTokens.ctlColumn
    case .phoneList: PaletteTokens.ctlPhoneList
    case .surface: PaletteTokens.ctl(on: PaletteTokens.surface)
    }
  }
}

extension Palette {
  /// The chosen segment's plate over each ground's track.
  static let segmentPlateBox = dynamic(
    PaletteTokens.segmentPlate(rest: PaletteTokens.ctl(on: PaletteTokens.box), ground: PaletteTokens.box))
  static let segmentPlateField = dynamic(
    PaletteTokens.segmentPlate(rest: PaletteTokens.ctlField, ground: PaletteTokens.glassCard))
  static let segmentPlateWindow = dynamic(
    PaletteTokens.segmentPlate(rest: PaletteTokens.ctl(on: PaletteTokens.windowFill), ground: PaletteTokens.windowFill))
  static let segmentPlateColumn = dynamic(
    PaletteTokens.segmentPlate(rest: PaletteTokens.ctlColumn, ground: PaletteTokens.background))
  static let segmentPlatePhoneList = dynamic(
    PaletteTokens.segmentPlate(rest: PaletteTokens.ctlPhoneList, ground: PaletteTokens.listPhone))
  static let segmentPlateSurface = dynamic(
    PaletteTokens.segmentPlate(rest: PaletteTokens.ctl(on: PaletteTokens.surface), ground: PaletteTokens.surface))
  /// A control at rest and a selected control over the popover `surface`.
  static let ctlSurface = dynamic(PaletteTokens.ctl(on: PaletteTokens.surface))
  static let ctlOnSurface = dynamic(PaletteTokens.ctlOn(on: PaletteTokens.surface))
  /// The rim of the chosen choice chip: the selection rim at its Increase Contrast step in every mode, so the lone
  /// chosen chip keeps a clear edge without a track around it.
  static let chipRim = selectionRim(PaletteTokens.selectedRimAlphaHigh)
  /// The chosen Auto segment of New Session on the window's track, and its label.
  static let autoSegmentPlateWindow = dynamic(PaletteTokens.autoSegmentPlateWindow)
  static let autoSegmentInk = dynamic(PaletteTokens.autoSegmentInk)
}
#endif
