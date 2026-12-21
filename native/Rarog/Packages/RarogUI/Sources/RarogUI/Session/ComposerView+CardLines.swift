#if os(iOS)
import UIKit

/// The card's first and last lines (the activity row with its rule in its band, the message line under the control
/// row) and the card's side from the column's edges. Owner: sending.
extension ComposerView {
  /// The card's last line (send errors, interrupt refusals); `nil` gasi linię and the card closes under the controls.
  func setHint(_ text: String?, isError: Bool = false) {
    hintLabel.text = text
    hintLabel.textColor = isError ? Palette.err : Palette.muted
    let shown = text != nil
    if hintLabel.isHidden == shown {
      hintLabel.isHidden = !shown
      hintHidden.isActive = !shown
      if shown { NSLayoutConstraint.activate(hintShown) } else { NSLayoutConstraint.deactivate(hintShown) }
    }
    if let text, isError { Announcer.shared.say(text, priority: .urgent) }
  }

  /// The activity row as the card's first line (`SessionViewController+FootActivity`), with the rule under it that
  /// parts it from the text. Both stand in the band, so a closed band clips the rule too. While the floating row shows
  /// the row stands in the status pill instead (``placeStatusLines(including:)``).
  func installActivity(_ row: FieldStatusLine) {
    statusPill.activityLine = row
    placeStatusLines(including: row)
  }

  /// A line that takes the activity row's place while it shows (the voice conversation's status row, the recording's
  /// row): in the band or in the status pill, wherever the activity row stands.
  func installTopLine(_ line: FieldStatusLine) {
    if !statusPill.topLines.contains(where: { $0 === line }) { statusPill.topLines.append(line) }
    placeStatusLines(including: line)
  }

  /// The activity row in the band.
  func bandActivity(_ row: FieldStatusLine) {
    row.removeFromSuperview()
    row.translatesAutoresizingMaskIntoConstraints = false
    activitySlot.insertSubview(row, belowSubview: activityRule)
    // The row's height opens the band, down to the rule (``buildActivityRule()``).
    NSLayoutConstraint.activate([
      row.topAnchor.constraint(equalTo: activitySlot.topAnchor),
      activityRule.topAnchor.constraint(equalTo: row.bottomAnchor, constant: Self.ruleGap),
      row.leadingAnchor.constraint(equalTo: activitySlot.leadingAnchor),
      row.trailingAnchor.constraint(equalTo: activitySlot.trailingAnchor),
    ])
    row.fit(.band)
  }

  /// A line that takes the activity row's place in the band while it shows (the voice conversation's status row): it
  /// stands over the activity row, from the band's top down to the rule, so the band keeps the activity row's height
  /// and the card does not move when one line gives way to the other. The caller hides the activity row meanwhile.
  func bandTopLine(_ line: FieldStatusLine) {
    line.removeFromSuperview()
    line.translatesAutoresizingMaskIntoConstraints = false
    activitySlot.insertSubview(line, belowSubview: activityRule)
    NSLayoutConstraint.activate([
      line.topAnchor.constraint(equalTo: activitySlot.topAnchor),
      line.bottomAnchor.constraint(equalTo: activityRule.topAnchor, constant: -Self.ruleGap),
      line.leadingAnchor.constraint(equalTo: activitySlot.leadingAnchor),
      line.trailingAnchor.constraint(equalTo: activitySlot.trailingAnchor),
    ])
    line.fit(.band)
  }

  /// The rule under the activity row: a `border` line 16 pt from the card's sides, `ruleGap` under the row.
  func buildActivityRule() {
    activityRule.translatesAutoresizingMaskIntoConstraints = false
    activityRule.backgroundColor = Palette.border
    activityRule.isUserInteractionEnabled = false
    activityRule.accessibilityIdentifier = "composer.activityRule"
    activitySlot.addSubview(activityRule)
    // A closed band (required zero height) wins over the row and the rule and clips them.
    let bottom = activityRule.bottomAnchor.constraint(equalTo: activitySlot.bottomAnchor)
    bottom.priority = .required - 1
    NSLayoutConstraint.activate([
      bottom,
      activityRule.leadingAnchor.constraint(equalTo: activitySlot.leadingAnchor, constant: Self.ruleInset),
      activityRule.trailingAnchor.constraint(equalTo: activitySlot.trailingAnchor, constant: -Self.ruleInset),
      activityRule.heightAnchor.constraint(equalToConstant: 1),
    ])
  }

  /// The card's side from the column's edges (its safe area): 8 pt on the phone, 16 pt on the iPad. The list footer
  /// card, the state card and the decision dock keep `ListFooterMetrics.cardSide`.
  static func cardSide(idiom: UIUserInterfaceIdiom) -> CGFloat {
    idiom == .phone ? 8 : 16
  }

  /// The card's side for the device (``cardSide(idiom:)``) unless the screen set one (``cardSideOverride``), as the
  /// view's margins: the card follows its margins guide.
  func applyCardSide() {
    let side = cardSideOverride ?? Self.cardSide(idiom: traitCollection.userInterfaceIdiom)
    directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: side, bottom: 0, trailing: side)
  }

  /// The activity band is open: the row's line stands at the top of the card. Closed, the card is only as tall as the
  /// field; it grows upwards when the band opens (the foot is anchored at the bottom). The caller animates.
  var activityBandOpen: Bool {
    get { !activityBandClosed.isActive }
    set { activityBandClosed.isActive = !newValue }
  }
}
#endif
