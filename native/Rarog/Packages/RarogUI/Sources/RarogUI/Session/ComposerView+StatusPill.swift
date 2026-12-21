#if os(iOS)
import UIKit

// The message field's status lines between the card's band and the status pill (`ComposerStatusPill`): while the
// floating row shows they stand in the pill beside its buttons and the card has no band; otherwise in the band, as
// the card's first line. Owner: message field.
extension ComposerView {
  /// The status pill in the floating row.
  var statusPill: ComposerStatusPill { floatingRow.pill }

  /// `installFloatingRow`: the pill's leading edge stands as far from the card's leading edge as the last button's
  /// circle from its trailing edge; narrow, it hugs its line up to ``ComposerStatusPill/buttonGap`` before the first
  /// visible button's circle (the buttons' stack takes no room for a hidden button); wide, it reaches the mirror of
  /// its leading edge, over the buttons.
  func installStatusPill() {
    let pill = statusPill
    let inset = ComposerFloatingRow.inset
    // Under the line's truncation (the detail 748, the label 749, the workflow bar 750) and over the activity row's
    // free space (250): the pill is as wide as its line, and the line gives way when the room ends.
    let hug = pill.widthAnchor.constraint(equalToConstant: 0)
    hug.priority = UILayoutPriority(600)
    pill.narrow = [
      pill.trailingAnchor.constraint(
        lessThanOrEqualTo: floatingRow.leadingAnchor, constant: inset - ComposerStatusPill.buttonGap)
    ]
    pill.wide = [pill.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -inset)]
    NSLayoutConstraint.activate(
      pill.narrow + [pill.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: inset), hug])
  }

  /// `layoutSubviews`: the most the narrow pill may take, between the edges ``installStatusPill()`` gives it (the
  /// card's and the first visible button's), which do not move with its line. The pill hands it to its lines, so the
  /// workflow bar fits the room instead of squeezing the buttons.
  func measureStatusPillRoom() {
    guard !floatingRow.isHidden else { return }
    let inset = ComposerFloatingRow.inset
    let leading = card.frame.minX + inset
    let trailing = floatingRow.frame.minX + inset - ComposerStatusPill.buttonGap
    statusPill.narrowRoom = max(0, trailing - leading)
  }

  /// Puts the registered lines (``installActivity(_:)``, ``installTopLine(_:)``) where the floating row says: in the
  /// pill while it shows, in the band otherwise. A line the field does not hold now (the activity row in the foot's
  /// own card while the field hides) stays where it is, unless it is `newcomer`, the line being installed. The
  /// activity row goes first: in the band the other lines stand over it, down to its rule.
  func placeStatusLines(including newcomer: FieldStatusLine? = nil) {
    let pill = statusPill
    let inPill = floatingRowShown
    let lines = [pill.activityLine].compactMap(\.self) + pill.topLines
    for line in lines where line === newcomer || line.isDescendant(of: self) {
      if inPill {
        if line.superview !== pill { pill.host(line) }
      } else if line.superview !== activitySlot {
        if line === pill.activityLine { bandActivity(line) } else { bandTopLine(line) }
      }
    }
  }
}
#endif
