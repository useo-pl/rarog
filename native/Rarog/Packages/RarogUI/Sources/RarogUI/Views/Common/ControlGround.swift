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
}
#endif
