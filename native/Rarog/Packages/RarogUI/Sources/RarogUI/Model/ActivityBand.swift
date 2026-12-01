import Foundation
import RarogContract
import RarogCore

// The activity band of the message field card: the card's first line, where the
// activity row stands while the field shows, and the voice conversation's or the field recording's status row in its
// place while one runs. Owner: transcript.

/// Whether the field card holds the activity row's band. The band opens at the start of a turn and closes at its end:
/// it stands while the session is in a turn (starting, working, or waiting on a decision inside it) or while the row has
/// something to say (interrupting, the agent starting, "connecting…"). The row's text goes out and comes back many
/// times in a turn (a streaming answer has its own cursor); the band does not follow it, so the card does not
/// pulse. An idle session (waiting for input, done, interrupted) with an empty row has no band: the card is only as
/// tall as the field. A running voice conversation or a recording of the field holds the band too, also in an idle
/// session: its status row stands there in place of the activity row (``line(conversation:dictating:)``).
public enum ActivityBand {
  /// Session states inside a turn (the core's `turnStates`).
  static let turnStates: Set<SessionState> = [.starting, .running, .waitingPermission, .waitingQuestion]

  /// What stands in the band.
  public enum Line: Equatable, Sendable {
    /// The voice conversation's status row.
    case voiceAgent
    /// The status row of the field's recording.
    case dictation
    /// The activity row.
    case activity
  }

  /// The voice conversation first, then the field's recording, then the activity row. The two share one microphone
  /// and do not run together; the order only settles a moment of overlap.
  public static func line(conversation: Bool, dictating: Bool) -> Line {
    if conversation { return .voiceAgent }
    return dictating ? .dictation : .activity
  }

  /// - Parameters:
  ///   - rowHasContent: the activity row shows a line now (the held ``ActivityRowLine`` is not `nil`).
  ///   - session: the session's state; `nil` = not known yet.
  ///   - conversation: a voice conversation runs, so its status row takes the band.
  ///   - dictating: the field records (or finishes a recording), so its status row takes the band.
  public static func isOpen(
    rowHasContent: Bool, session: SessionState?, conversation: Bool = false, dictating: Bool = false
  ) -> Bool {
    if rowHasContent || conversation || dictating { return true }
    guard let session else { return false }
    return turnStates.contains(session)
  }
}
