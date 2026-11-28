import Foundation
import RarogContract
import RarogCore

// The ready card of a coordinator's thread: what it says, whether Merge reaches the coordinator now, and the line
// under it after a tap. The thread screen builds it from the state (`MergeCards.make`); the Inbox card builds it from
// the list alone under its head's `merge` field (`MergeCards.listed`) and keeps its own arming. Logic without UIKit,
// tested on macOS. Owner: coordination.

/// The ready card of a thread: `READY TO MERGE` with the branch numbers, Show Changes and Merge; while the coordinator
/// merges, the same card without Merge.
public struct MergeCardModel: Sendable, Equatable {
  public enum Phase: Sendable, Equatable {
    /// Checks passed on the branch head: Merge sends the owner's prompt to the coordinator.
    case ready
    /// The coordinator merges: no Merge, the message field hides.
    case merging
  }

  public let threadId: String
  public let phase: Phase
  /// "3 commits, 6 files. Checks passed."
  public let detail: String
  /// The owner's prompt Merge sends, to the coordinator that merges: `nil` while it merges.
  public let request: ThreadMergeRequest?
  /// The server shows the branch changes (the capability `coordination`).
  public let showsChanges: Bool
  /// The coordinator does not take a message now (a permission, a question, an interrupted turn…, or its state not
  /// fresh yet after a start from the cache): Merge looks muted but stays tappable, and the tap says where to act.
  public let mergeMuted: Bool
  /// The card's Merge prompt is being written, is on its way or the server took it (`AppState.mergeInFlight`): Merge
  /// is disabled until the card changes. A Not confirmed prompt is not in flight: Merge sends that same entry again.
  public let mergeBusy: Bool
  /// The server's line after a Merge the coordinator ended without merging; a tap's own line replaces it.
  public let outcome: String?
  /// The moment the thread entered its merge state: a new one is a new card, so an old tap's line does not carry over.
  let since: String

  public init(
    threadId: String, phase: Phase, detail: String, request: ThreadMergeRequest?, showsChanges: Bool,
    mergeMuted: Bool, outcome: String?, since: String, mergeBusy: Bool = false
  ) {
    self.threadId = threadId
    self.phase = phase
    self.detail = detail
    self.request = request
    self.showsChanges = showsChanges
    self.mergeMuted = mergeMuted
    self.mergeBusy = mergeBusy
    self.outcome = outcome
    self.since = since
  }

  /// The card a tap's line and its busy state belong to.
  public var key: String { "\(threadId)|\(phase)|\(since)" }
}

/// The line under the card after a Merge tap.
public struct MergeCardLine: Sendable, Equatable {
  public let text: String
  public let isError: Bool
}

public enum MergeCards {
  /// The ready card of thread `sessionId` on its thread screen, or `nil`: the card from the list
  /// (``listed(state:sessionId:)``) once the thread is fresh (`AppState.sessionStale`). The screen opens the thread's
  /// own stream, which brings its first transcript after a start from the cache in a moment; until then the screen
  /// offers nothing to act on.
  public static func make(state: AppState, sessionId: String) -> MergeCardModel? {
    guard !state.sessionStale(sessionId) else { return nil }
    return listed(state: state, sessionId: sessionId)
  }

  /// The ready card of thread `sessionId` from a fresh list alone, or `nil`: a thread `ready` or `merging` whose
  /// coordinator is on the list. Without the coordinator there is no one to merge, so the card goes and the field
  /// comes back; a list from the cache shows nothing to act on. The thread's own transcript is not needed: Merge talks
  /// to the coordinator, whose freshness mutes Merge and is read before the prompt goes (`RarogStore.merge`). The
  /// Inbox card stands it so, because the Inbox reads no transcript of a result card's session.
  static func listed(state: AppState, sessionId: String) -> MergeCardModel? {
    guard !state.listStale, let session = state.sessions[sessionId],
      let merge = session.coordinationThread?.merge, let coordinator = state.coordinator(ofThread: sessionId)
    else { return nil }
    let phase: MergeCardModel.Phase
    switch merge.state {
    case .ready: phase = .ready
    case .merging: phase = .merging
    case .merged: return nil
    }
    return MergeCardModel(
      threadId: sessionId, phase: phase,
      detail: UICopy.coordinationReadyCardDetail(commits: merge.commits, files: merge.files),
      request: phase == .ready ? state.mergeRequest(forThread: sessionId) : nil,
      showsChanges: state.branchDiffAvailable(sessionId),
      mergeMuted: state.sendBlock(for: coordinator.id) != nil || state.sessionStale(coordinator.id),
      outcome: phase == .ready && merge.outcome == .notMerged ? UICopy.coordinationOutcomeNotMerged : nil,
      since: merge.since, mergeBusy: phase == .ready && state.mergeInFlight(forThread: sessionId))
  }

  /// The line after a Merge tap, from the send of the prompt to `coordinator`; `nil` = nothing to say: the prompt went
  /// out (the merge state follows on the stream) or no Merge stands for the thread any more. `coordinatorStale`: the
  /// coordinator's state is still not fresh after a start from the cache (`AppState.sessionStale`), so a refusal is
  /// the message gate waiting for it, and the line says that, not the gate's "no connection".
  public static func line(
    _ outcome: SendOutcome?, coordinator: SessionSummary?, coordinatorStale: Bool = false
  ) -> MergeCardLine? {
    switch outcome {
    case nil, .accepted?, .empty?, .ignored?, .refused(_, OutboxEntry.RefusalCode.cancelled?, _)?:
      nil
    case .refused? where coordinatorStale:
      MergeCardLine(text: UICopy.staleAction, isError: false)
    case let .blocked(block)?:
      MergeCardLine(text: blockedLine(block, coordinator: coordinator), isError: false)
    case .unconfirmed?:
      // The prompt waits in the coordinator's send queue with Retry, and the next Merge sends that same entry again
      // (`RarogStore.merge`), never a new prompt.
      MergeCardLine(text: UICopy.unconfirmed, isError: false)
    case let .refused(_, code, message)?:
      MergeCardLine(text: UICopy.refusal(code: code, message: message) ?? UICopy.refusedFallback, isError: true)
    case .notPersisted?:
      MergeCardLine(text: UICopy.refusedFallback, isError: true)
    }
  }

  /// Where to act when the coordinator does not take the Merge prompt: its permission, its question or its
  /// interrupted turn; any other block says what the coordinator's own message field would say.
  static func blockedLine(_ block: SendBlock, coordinator: SessionSummary?) -> String {
    switch block {
    case .decisionPending:
      coordinator?.state == .waitingQuestion
        ? UICopy.coordinationMergeBlockedQuestion : UICopy.coordinationMergeBlockedPermission
    case .stateCard(.interrupted):
      UICopy.coordinationMergeBlockedInterrupted
    default:
      UICopy.sendBlock(block, session: coordinator)
    }
  }
}
