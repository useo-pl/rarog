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

  /// A control at rest.
  var rest: UIColor {
    switch self {
    case .box: Palette.ctlBox
    case .field: Palette.ctlField
    case .window: Palette.ctlWindow
    case .column: Palette.ctlColumn
    case .phoneList: Palette.ctlPhoneList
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
  /// The chosen Auto segment of New Session on the window's track, and its label.
  static let autoSegmentPlateWindow = dynamic(PaletteTokens.autoSegmentPlateWindow)
  static let autoSegmentInk = dynamic(PaletteTokens.autoSegmentInk)
}
#endif
