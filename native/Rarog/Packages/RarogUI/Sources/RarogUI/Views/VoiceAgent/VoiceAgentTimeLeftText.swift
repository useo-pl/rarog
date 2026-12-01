#if os(iOS)
import SwiftUI
import UIKit

// The time left of a voice conversation in its last minutes, as the app draws it inside the lit circle of the
// conversation across sessions (`VoiceAgentSessionsCircleCountdown`), in the conversation's status row on the session
// screen and on an Inbox card's voice strip. Whether it stands is decided by `VoiceAgentTimeLeft`; this view only
// draws it. Owner: voice agent.

/// "4:59" counting down to the conversation's end with the system timer, which stops at zero, in monospaced digits so
/// the width does not jump every second. One VoiceOver element: "Time left" with the figure as its value; the ticking
/// figure is not part of any sentence VoiceOver announces.
struct VoiceAgentTimeLeftText: View {
  let endsAt: Date
  var font: AppFont = .footnote.weight(.semibold)

  var body: some View {
    Self.timer(endsAt)
      .appFont(font)
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.6)
      .accessibilityLabel(UICopy.voiceAgentTimeLeft)
      .accessibilityValue(Self.timer(endsAt))
      .accessibilityAddTraits(.updatesFrequently)
      .accessibilityIdentifier("voiceAgent.timeLeft")
  }

  /// "Time left" and the figure, for an element whose label is something else (an Inbox card's voice strip, the lit
  /// circle).
  static func spoken(_ endsAt: Date) -> Text {
    Text(UICopy.voiceAgentTimeLeft) + Text(verbatim: ", ") + timer(endsAt)
  }

  /// The system timer down to `endsAt`, over the conversation's whole hour so the figure is never clamped.
  static func timer(_ endsAt: Date) -> Text {
    Text(timerInterval: endsAt.addingTimeInterval(-VoiceAgentSession.sessionLimit)...endsAt, countsDown: true)
  }
}
#endif
