import Foundation
import RarogCore

// The Inbox route: the Inbox button opens it in the right column, and "Open session" from a card replaces it with the
// session while the Inbox stands behind it (also once the session's screen takes the route of the Rarog terminal it
// stands in), so the held cards stay until another screen opens; the list's drawer opening or closing over that
// session changes no route and keeps them, and the list's Inbox entry brings the Inbox back. The core mirrors one value
// of this file (`inboxStands`): texts load and held cards stay only while it is true. Owner: Inbox.

/// The screen opened from an Inbox card: its session and the route that screen stands on. A Claude session in a Rarog
/// terminal takes its terminal's route right after it opens (``RarogNavigation/settleHostedRoute(_:)``), the same
/// screen: the route follows and the session stays, so the Inbox's holds stay too.
public struct InboxOrigin: Hashable, Sendable {
  public let sessionId: String
  public let route: RarogNavigation.Detail

  /// The origin after the right column changed from `old` to `new`: it follows a change of route of the same screen
  /// (`adopting`), and the session's own route picked again while the screen stands on its terminal's route, which
  /// the terminal's route takes back at once; any other change ends it.
  func following(
    from old: RarogNavigation.Detail?, to new: RarogNavigation.Detail?, adopting: Bool
  ) -> InboxOrigin? {
    if new == route { return self }
    if new == .session(sessionId), old == route { return InboxOrigin(sessionId: sessionId, route: .session(sessionId)) }
    guard adopting, old == route, let new else { return nil }
    return InboxOrigin(sessionId: sessionId, route: new)
  }
}

public extension RarogNavigation {
  /// The Inbox stands: on screen, or behind the session opened from one of its cards. Leaving it (another screen)
  /// ends every hold in the core (`RarogStore.inboxClosed()`).
  var inboxStands: Bool {
    detail == .inbox || inboxBehindSession
  }

  /// The session on screen (or the terminal it stands in) was opened from an Inbox card, and the Inbox's holds stay.
  var inboxBehindSession: Bool {
    guard let origin = inboxOrigin else { return false }
    return detail == origin.route
  }

  /// The Inbox button on the list.
  func openInbox() {
    detail = .inbox
  }

  /// "Open session" on an Inbox card: the session's screen with the Inbox behind it.
  func openSessionFromInbox(_ sessionId: String) {
    detail = .session(sessionId)
    inboxOrigin = InboxOrigin(sessionId: sessionId, route: .session(sessionId))
  }

  /// The session whose transcript stream stands (the one writer is `RarogRootView`, through `RarogStore.openSession`):
  /// the session on screen, or on the Inbox the session of the card whose voice conversation runs or connects, which
  /// reads that transcript and takes the echo of its prompt. Off the Inbox a target left behind opens nothing.
  var transcriptSessionId: String? {
    selectedSessionId ?? (detail == .inbox ? inboxVoiceTarget : nil)
  }

  /// The voice conversation of an Inbox card started (`sessionId`) or ended (`nil`).
  func setInboxVoiceTarget(_ sessionId: String?) {
    guard inboxVoiceTarget != sessionId else { return }
    inboxVoiceTarget = sessionId
  }
}
