#if os(iOS)
import UIKit

// Where the activity row stands: the first line of the field card while the field shows, a narrow
// card of its own at the top of the foot while the field hides (`FootActivityCard`). Called after every foot change
// (`renderStateCard`), every change of the voice conversation and every change of the field's recording. The row's
// band in the field card opens for a turn and closes after it (`placeActivityBand`); a running voice conversation or
// a recording of the field holds it with its own status row, and the activity row gives way meanwhile. Owner:
// transcript.
extension SessionViewController {
  /// What the field card's band shows: the voice conversation, then the field's recording, then the activity row
  /// (`ActivityBand.line`).
  var bandLine: ActivityBand.Line {
    ActivityBand.line(conversation: voiceAgentHoldsBand, dictating: dictation.isActive)
  }

  /// The row follows the field: in its card, or alone above the dock, the state card or the empty foot. In the card
  /// it hides while a voice conversation or the field's recording shows its status row there (`bandLine`); alone it
  /// always shows. The row's clock and sentences follow its actual visibility (`ActivityRowView.visibilityChanged`).
  func placeActivityRow() {
    let inField = !composer.isHidden
    let line = bandLine
    var moved = false
    if inField, activityRow.superview !== composer.activitySlot {
      composer.installActivity(activityRow)
      moved = true
    } else if !inField, !activityRow.isDescendant(of: activityCard) {
      activityCard.install(activityRow)
      moved = true
    }
    if activityCard.isHidden != inField {
      activityCard.isHidden = inField
      moved = true
    }
    let givesWay = inField && line != .activity
    if activityRow.isHidden != givesWay {
      activityRow.isHidden = givesWay
      moved = true
    }
    // The recording's row gives way to a running conversation; it hides by itself when the recording ends.
    if line == .voiceAgent, !dictation.band.isHidden { dictation.band.isHidden = true }
    let rests = decisionSlot.isHidden && stateCardSlot.isHidden
    if activityCard.restsOnFoot != rests { activityCard.restsOnFoot = rests }
    if moved { activityRow.visibilityChanged() }
    placeActivityBand()
  }

  /// The field card's activity band (`ActivityBand`): open from the start of a turn to its end, through a voice
  /// conversation and through a recording of the field, closed while idle. The card grows and shrinks upwards over
  /// 0.2 s (none with Reduce Motion or off screen); the transcript's bottom inset follows the foot in the same layout
  /// pass (`placeTranscriptInset`), and a pinned transcript stays at the bottom.
  func placeActivityBand() {
    let open = ActivityBand.isOpen(
      rowHasContent: activityRow.hasContent, session: store.state.sessions[sessionId]?.state,
      conversation: voiceAgentHoldsBand, dictating: dictation.isActive)
    guard composer.activityBandOpen != open else { return }
    let animated = view.window != nil && !composer.isHidden && !UIAccessibility.isReduceMotionEnabled
    if animated { view.layoutIfNeeded() }
    composer.activityBandOpen = open
    guard animated else { return }
    UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
      self.view.layoutIfNeeded()
    }
  }
}
#endif
