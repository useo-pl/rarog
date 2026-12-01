import Foundation

/// The row over the session list: the filter segments and the Inbox circle beside them. Both are flat controls on the
/// list's ground, no glass: the track and the circle in the control fill at rest (`ctl`), the chosen segment and the
/// open Inbox in the selected fill (`ctlOn`). Contrast on every ground: `PaletteContrastTests`. Owner: list.
extension PaletteTokens {
  /// The control fills the row stands in, per list ground: the box beside a session (iPad, Mac) and the column
  /// `background` while the list stands alone (iPhone). The views pick them through `ControlGround.box` and
  /// `ControlGround.phoneList`. The chosen segment's plate is drawn on the track (`segmentPlate`).
  public static let filterControls: [(rest: Pair, selected: Pair)] = [
    (ctl(on: box), segmentPlate(rest: ctl(on: box), ground: box)),
    (ctlPhoneList, segmentPlate(rest: ctlPhoneList, ground: listPhone)),
  ]
  /// The Needs You count: `wait` in the dark theme, a deeper amber in the light one. The count is a small digit, often
  /// at the app's smallest text size, and the audit judges it by the pixels it renders: an anti-aliased shade of a "7"
  /// in `wait` measured 4.28:1, while the token itself had 4.87:1. The light value keeps 4.5:1 at 85 % ink coverage
  /// on the selected fill over the light column, the darkest light ground of the row.
  public static let filterCountWait = Pair(dark: wait.dark, light: 0x683A00)
  /// The Unread count: the unread blue, deeper in the light theme, where `new` falls under 4.5:1 on the selected fill
  /// over the light column.
  public static let filterCountUnread = Pair(dark: new.dark, light: 0x094EBB)
  /// The Inbox badge: amber like Needs You, because the Inbox counts the cards that wait for the human or carry
  /// an unread result.
  public static let inboxBadge = wait
  /// The digit on the badge: ≥ 4.5:1 on `inboxBadge` in both themes.
  public static let inboxBadgeInk = Pair(dark: 0x0A0A0A, light: 0xFFFFFF)
}
