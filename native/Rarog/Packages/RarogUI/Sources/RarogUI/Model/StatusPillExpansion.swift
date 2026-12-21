import Foundation

// The status pill beside the message field's floating row (`ActivityBand.Place.pill`): whether it stands narrow,
// beside the round buttons, or widened over the whole row. The view keeps one value and asks it on every change of
// the line and at the moment it names. Owner: message field.

/// A tap widens the pill over the whole row, so the line shows as much as the card's band would; a second tap, the
/// end of ``hold``, a line of another kind (``ActivityBand/Line``) and a line that goes away narrow it again. The kind
/// is the row that speaks (the activity row, the recording's, the conversation's), not the activity row's own line:
/// that one changes with every tool in a turn and would narrow the pill before the text could be read.
struct StatusPillExpansion: Equatable, Sendable {
  /// How long a widened pill stays wide.
  static let hold: TimeInterval = 4

  /// When the widened pill narrows by itself; `nil` = narrow.
  private(set) var collapseAt: Date?
  /// The line in the pill now; `nil` = no pill.
  private(set) var line: ActivityBand.Line?

  var isExpanded: Bool { collapseAt != nil }

  /// The pill shows `line` now (`nil` = it does not show). Another line than before narrows it.
  mutating func show(_ line: ActivityBand.Line?) {
    if line != self.line { collapseAt = nil }
    self.line = line
  }

  /// A tap on the pill: a narrow pill widens for ``hold``, a wide one narrows. Without a line nothing happens.
  mutating func tap(now: Date) {
    guard line != nil else { return }
    collapseAt = isExpanded ? nil : now.addingTimeInterval(Self.hold)
  }

  /// The moment ``collapseAt`` named (or later): the pill narrows.
  mutating func tick(now: Date) {
    guard let collapseAt, now >= collapseAt else { return }
    self.collapseAt = nil
  }
}
