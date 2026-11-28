import Foundation
import RarogContract

// The live dialog card: state, events and the typed result of a key (`RarogStore+DialogLive`). The card itself is
// the session summary's `herdrDialogLive`; this area holds only what this device did with it. Owner: dialog cards.

/// Keys of the live dialog card sent from this device. Changed only by `Reducer+DialogLive`; logout and a server
/// switch reset it with the rest of the view.
public struct DialogLiveState: Sendable, Equatable {
  /// The key in flight per session: the card waits for the route's answer, and no second key goes out meanwhile.
  public internal(set) var waits: [String: DialogLiveWait] = [:]
  /// The card view (`id`, `rev`) after whose key the result is uncertain, per session: the key may have reached the
  /// pane and nothing is resent. It goes when the session shows another view of the card or the card goes.
  public internal(set) var uncertain: [String: DialogLiveView] = [:]
  /// What the last 200 of each session showed, against frames older than it: the stream and the route travel
  /// different paths, so a frame sent before the key can arrive after its answer.
  var answered: [String: DialogLiveAnswer] = [:]

  public init() {}
}

/// The card a 200 left standing, kept until a frame shows something the answer does not explain as older.
struct DialogLiveAnswer: Sendable, Equatable {
  /// The occurrence the answer ended: the key's own when the dialog closed or the answer named another occurrence.
  var closed: String?
  /// The card read after the key; `nil` = the dialog closed.
  var card: HerdrDialogLive?
}

/// One view of the live dialog card: the occurrence and its revision.
public struct DialogLiveView: Sendable, Equatable, Hashable {
  public let id: String
  public let rev: Int

  public init(id: String, rev: Int) {
    self.id = id
    self.rev = rev
  }

  public init(_ live: HerdrDialogLive) {
    self.init(id: live.id, rev: live.rev)
  }
}

/// A key on its way: the view it was aimed at and the key. `attempt` tells this request from a later one.
public struct DialogLiveWait: Sendable, Equatable {
  public let attempt: UUID
  public let view: DialogLiveView
  public let key: DialogLiveKey

  public init(attempt: UUID = UUID(), view: DialogLiveView, key: DialogLiveKey) {
    self.attempt = attempt
    self.view = view
    self.key = key
  }
}

public enum DialogLiveEvent: Sendable, Equatable {
  /// A key goes out to the view in `wait`.
  case keyStarted(sessionId: String, wait: DialogLiveWait)
  /// 200: the key went out; `live` is the card read after it (`nil` = the dialog closed).
  case keyAnswered(sessionId: String, attempt: UUID, live: HerdrDialogLive?)
  /// The request ended without a 200; `uncertain`: the key may have reached the pane.
  case keySettled(sessionId: String, attempt: UUID, uncertain: Bool)
}

/// Result of one key on the live dialog card; RarogUI builds the sentence.
public enum DialogKeyOutcome: Sendable, Equatable {
  /// 200: the key went out and the card shows the view read after it.
  case sent
  /// No live card in this session now: nothing was sent.
  case notShown
  /// The card shows another view than the one the gesture saw, or the server found the screen changed (422
  /// `screen-changed`): nothing was sent, the user chooses again on the current card.
  case screenChanged
  /// The key is not among the keys the card takes now (or the channel to the pane is dead): nothing was sent.
  case notAllowed
  /// A key of this session is already on its way: nothing was sent.
  case inFlight
  /// No connection: keys are not queued.
  case offline
  /// 409 or 410 `stale-card`: the card the key named is gone; the stream brings what stands now.
  case expired
  /// A refusal before any key (another 422 reason, 400, 403, 429, 503, the app's own gate), with the server's reason
  /// and sentence when it gave them.
  case refused(reason: RefuseReason?, message: String?)
  /// The key may have reached the pane (422 `send-failed`, a lost network, a timeout, a 5xx, an answer outside the
  /// contract): nothing is resent, the stream shows the state.
  case uncertain
  case loggedOut
}
