import Foundation
import RarogContract
import RarogCore

// The Merge of a ready thread on its Inbox card: the same ready card as on the thread screen (`MergeCards.listed`),
// standing only while the card's head carries `merge`, and Merge in two taps: the first arms it ("Sure?" for the
// arming window, as the close of a tab), a second tap within the window sends the Merge prompt, and after the window
// Merge is back at its start. Logic without UIKit, tested on macOS; `InboxDecisionHost` keeps the arming and draws it.
// Owner: coordination.

/// An armed Merge of one Inbox card: the next tap on the same card before `until` sends the prompt. The card is the
/// ready card's identity and the checked commit, so a new ready state or a newly checked commit starts unarmed.
public struct InboxMergeArm: Sendable, Equatable {
  public let sessionId: String
  let card: String
  public let until: Date
}

/// What a Merge tap on an Inbox card does.
public enum InboxMergeTap: Sendable, Equatable {
  /// The first tap: Merge asks "Sure?" until the arming ends.
  case armed(InboxMergeArm)
  /// The tap within the window: the prompt goes to the coordinator.
  case send(ThreadMergeRequest)
  /// The coordinator does not take the prompt now: nothing arms and nothing goes out, the line says where to act.
  case line(MergeCardLine)
  /// No Merge stands on the card any more.
  case nothing
}

@MainActor
public enum InboxMerge {
  /// How long the first tap keeps Merge armed: the window of the armed close of a tab.
  public static var window: TimeInterval { RarogNavigation.closeArmWindow }

  /// The ready card on Inbox card `sessionId`, or `nil`: the card's head carries `merge` (a result of a thread ready to
  /// merge) and the fresh list says the thread is `ready` with its coordinator on the list. The thread's own
  /// transcript is not needed: after a start from the cache a thread never opened waits for it, and the Inbox reads
  /// no transcript of a result card's session. The numbers come from the thread's merge state, because the head
  /// carries only what the prompt needs.
  public static func card(state: AppState, sessionId: String) -> MergeCardModel? {
    guard head(state: state, sessionId: sessionId) != nil,
      let card = MergeCards.listed(state: state, sessionId: sessionId), card.phase == .ready
    else { return nil }
    return card
  }

  /// The prompt of the card's Merge: the thread name and the coordinator the head carries.
  public static func request(state: AppState, sessionId: String) -> ThreadMergeRequest? {
    guard card(state: state, sessionId: sessionId) != nil, let merge = head(state: state, sessionId: sessionId)
    else { return nil }
    return ThreadMergeRequest(coordinatorId: merge.coordinatorId, name: merge.name)
  }

  /// A Merge tap at `now` with the current arming `arm`, decided from the state at the tap, not from the card's last
  /// render: a thread that left `ready` meanwhile sends nothing.
  public static func tap(state: AppState, sessionId: String, arm: InboxMergeArm?, now: Date) -> InboxMergeTap {
    guard let card = card(state: state, sessionId: sessionId), let request = request(state: state, sessionId: sessionId),
      let identity = identity(state: state, sessionId: sessionId, card: card)
    else { return .nothing }
    if let block = state.sendBlock(for: request.coordinatorId) {
      return .line(
        MergeCardLine(
          text: MergeCards.blockedLine(block, coordinator: state.sessions[request.coordinatorId]), isError: false))
    }
    if let arm, armed(arm, sessionId: sessionId, identity: identity, now: now) { return .send(request) }
    return .armed(InboxMergeArm(sessionId: sessionId, card: identity, until: now.addingTimeInterval(window)))
  }

  /// Merge on Inbox card `sessionId` asks "Sure?" at `now`.
  public static func isArmed(_ arm: InboxMergeArm?, state: AppState, sessionId: String, now: Date) -> Bool {
    guard let arm, let card = card(state: state, sessionId: sessionId),
      let identity = identity(state: state, sessionId: sessionId, card: card)
    else { return false }
    return armed(arm, sessionId: sessionId, identity: identity, now: now)
  }

  private static func armed(_ arm: InboxMergeArm, sessionId: String, identity: String, now: Date) -> Bool {
    arm.sessionId == sessionId && arm.card == identity && now < arm.until
  }

  private static func head(state: AppState, sessionId: String) -> InboxCardMerge? {
    state.inboxItems.first { $0.id == sessionId }?.head.merge
  }

  private static func identity(state: AppState, sessionId: String, card: MergeCardModel) -> String? {
    head(state: state, sessionId: sessionId).map { "\(card.key)|\($0.checked)" }
  }
}
