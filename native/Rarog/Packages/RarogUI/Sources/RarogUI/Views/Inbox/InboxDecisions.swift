#if os(iOS)
import Observation
import RarogContract
import RarogCore
import SwiftUI

// Decisions taken on Inbox cards without opening the session: the permission card and the pane dialog card of the
// transcript, built by the same model functions (`TranscriptRows.permissionCard`, `HerdrDialogCards.make`) and sent
// by the same store actions. The rules of a decision live on the card models (`permits`, `primaryDecision`, `canDeny`,
// the full-input window, the two taps of a recognized dialog); this host keeps what the session screen keeps for its
// cards (the sentence under a card, the full-input marks, the dialog card's arming, the live dialog card's sentence)
// and holds the card in place before the request leaves. It also keeps the armed Merge of a ready thread's card
// (`Model/InboxMerge`): the first tap arms it, a second within the window sends the Merge prompt. Only the cards'
// buttons call the decisions and keys here, so each drops a tap during or right after a fold (`FoldTapGuard`).
// Owner: Inbox.

@MainActor
@Observable
final class InboxDecisionHost {
  /// The sentence under a permission card after a failed decision, by `permId`.
  private(set) var errors: [String: String] = [:]
  /// The informational sentence under a permission card, by `permId`.
  private(set) var notes: [String: String] = [:]
  /// Cards whose full-input window appeared from the Inbox.
  private var fullInputRead = FullInputMarks()
  /// The pane dialog cards' local state, by session.
  private var dialogs: [String: DialogCardUI] = [:]
  /// The armed Merge of a ready thread's card, one at a time like the armed close of a tab.
  private var mergeArm: InboxMergeArm?
  /// The sentence under a live dialog card after a key that did not go through, by session, bound to the occurrence
  /// the key was aimed at: another occurrence of the same session starts without it.
  private var liveNotes: [String: LiveDialogNote] = [:]
  @ObservationIgnored private let announcer: Announcer

  init(announcer: Announcer = .shared) {
    self.announcer = announcer
  }

  // MARK: - Permission card

  func permissionCard(_ request: PermissionRequest, state: AppState) -> PermissionCardModel? {
    guard let view = state.transcripts[request.sessionId] else { return nil }
    let session = state.sessions[request.sessionId]
    var ui = TranscriptUIState()
    ui.errors = errors
    ui.notes = notes
    ui.fullInputRead = fullInputRead
    ui.liveDialogNote = liveNote(request.sessionId, state: state)
    return TranscriptRows.permissionCard(
      request, view: view, session: session, ui: ui,
      locked: TranscriptRows.lockedReason(state: state, session: session), state: state)
  }

  func decide(_ card: PermissionCardModel, _ decision: PermissionDecision, store: RarogStore) {
    guard FoldTapGuard.shared.allowsTap() else { return }
    // A card showing the live dialog card denies with Esc to the dialog, never through the permission route.
    if let live = card.live {
      if decision == .deny { pressLiveKey(live, .escape, store: store) }
      return
    }
    guard card.phase == .idle, card.lockedReason == nil else { return }
    // As on the session screen: the app never releases a card to the terminal, and Deny only where the card shows it.
    if decision == .release || (decision == .deny && !card.canDeny) { return }
    var current = card
    current.fullInputRead = fullInputRead.contains(card.permId)
    guard current.permits(decision) else { return }
    let choice: PermissionDecision
    if decision == .allow {
      guard let primary = card.primaryDecision else {
        errors[card.permId] = card.approvalUnavailable
        if let message = card.approvalUnavailable { announcer.say(message, priority: .urgent) }
        return
      }
      choice = primary
    } else {
      choice = decision
    }
    errors[card.permId] = nil
    notes[card.permId] = nil
    store.holdInboxCard(card.sessionId)
    Task {
      let outcome = await store.decidePermission(sessionId: card.sessionId, permId: card.permId, decision: choice)
      switch outcome {
      case .accepted:
        announcer.say(card.acceptedSpoken(choice))
      default:
        if let note = card.decisionNote(outcome) {
          notes[card.permId] = note
          announcer.say(note)
        } else if let message = UICopy.decisionResult(outcome) {
          errors[card.permId] = message
          announcer.say(message, priority: .urgent)
        }
      }
    }
  }

  /// The window with the whole input of a long request; its consent unlocks once that window's content appeared.
  func openFullInput(_ card: PermissionCardModel, navigation: RarogNavigation) {
    guard let full = card.fullInput else { return }
    let request = ConsentInputRequest(
      toolName: card.toolName, text: full.text, appeared: { [weak self] presentation in
        _ = self?.fullInputRead.appeared(presentation)
      })
    fullInputRead.open(request.id, permId: card.permId)
    navigation.openSheet(.consentInput(request))
  }

  // MARK: - Pane dialog card

  /// The pane dialog card of a `decision` card whose dialog has no card, by the session screen's rule: it stands once
  /// the Inbox's transcript read gave the transcript (`AppState.herdrDialogShown`), the same snapshot whose
  /// signature the dismiss request needs. Until then the card offers "Open session" only.
  func dialogCard(_ sessionId: String, state: AppState, now: Date = Date()) -> HerdrDialogCardModel? {
    let session = state.sessions[sessionId]
    let settled = HerdrDialogCards.settle(dialogs[sessionId], state: state, sessionId: sessionId)
    return HerdrDialogCards.make(
      state: state, sessionId: sessionId, ui: settled,
      locked: TranscriptRows.lockedReason(state: state, session: session), liveNote: liveNote(sessionId, state: state),
      now: now)
  }

  /// Approving a recognized dialog takes two taps within the arming window, as on the session screen.
  func decideDialog(_ card: HerdrDialogCardModel, _ decision: PermissionDecision, store: RarogStore) {
    guard FoldTapGuard.shared.allowsTap() else { return }
    // The live dialog card in place of this card: Deny is Esc to the dialog, and nothing else leaves from here.
    if let live = card.live {
      if decision == .deny { pressLiveKey(live, .escape, store: store) }
      return
    }
    guard card.phase == .idle, card.lockedReason == nil else { return }
    var local = dialogs[card.sessionId].flatMap { $0.identity == card.identity ? $0 : nil }
      ?? DialogCardUI(identity: card.identity)
    if decision == .allow {
      guard card.allowLabel != nil else { return }
      if !card.allowArmed {
        local.arm(card.signature, until: Date().addingTimeInterval(RarogNavigation.closeArmWindow))
        dialogs[card.sessionId] = local
        announcer.say(UICopy.dialogConfirmSpoken)
        Task {
          try? await Task.sleep(for: .seconds(RarogNavigation.closeArmWindow))
          // Redraw when the arming ends: the button stops asking "Sure?".
          if let current = dialogs[card.sessionId] { dialogs[card.sessionId] = current }
        }
        return
      }
    } else if card.channelDead {
      return
    }
    local.disarm()
    local.phase = .sending(decision)
    local.status = nil
    dialogs[card.sessionId] = local
    store.holdInboxCard(card.sessionId)
    let allowSpoken = UICopy.herdrDialog(card.signature.dialog, reason: nil).allowSpoken
    Task {
      let outcome = await store.decideDialog(sessionId: card.sessionId, decision: decision, seen: card.signature)
      guard dialogs[card.sessionId]?.identity == card.identity else { return }
      dialogs[card.sessionId]?.phase = .idle
      if let result = UICopy.dialogResult(outcome, decision: decision, allowSpoken: allowSpoken) {
        dialogs[card.sessionId]?.status = result.text
        dialogs[card.sessionId]?.statusIsError = result.isError
        announcer.say(result.text, priority: result.isError ? .urgent : .normal)
      }
    }
  }

  // MARK: - Merge of a ready thread

  /// The label of the card's Merge: "Sure?" while its first tap keeps it armed.
  func mergeLabel(_ sessionId: String, state: AppState) -> String {
    InboxMerge.isArmed(mergeArm, state: state, sessionId: sessionId, now: Date())
      ? UICopy.confirmQuestion : UICopy.coordinationMerge
  }

  /// A Merge tap on the card of thread `sessionId`: the first arms it for the window and sends nothing, a second
  /// within the window holds the card in place and sends the Merge prompt to the coordinator the card names.
  func merge(_ sessionId: String, store: RarogStore) async -> MergeTapResult {
    switch InboxMerge.tap(state: store.state, sessionId: sessionId, arm: mergeArm, now: Date()) {
    case let .armed(arm):
      mergeArm = arm
      announcer.say(UICopy.dialogConfirmSpoken)
      Task {
        try? await Task.sleep(for: .seconds(InboxMerge.window))
        // The arming ends: the button stops asking "Sure?".
        if mergeArm == arm { mergeArm = nil }
      }
      return .nothing
    case let .send(request):
      mergeArm = nil
      store.holdInboxCard(sessionId)
      let outcome = await store.merge(request)
      if let line = MergeCards.line(
        outcome, coordinator: store.state.sessions[request.coordinatorId],
        coordinatorStale: store.state.sessionStale(request.coordinatorId))
      {
        return .line(line)
      }
      if case .accepted = outcome { return .sent }
      return .nothing
    case let .line(line):
      mergeArm = nil
      return .line(line)
    case .nothing:
      mergeArm = nil
      return .nothing
    }
  }

  // MARK: - Live dialog card

  /// The sentence under the session's live card; none once the card is gone or shows another occurrence.
  private func liveNote(_ sessionId: String, state: AppState) -> LiveDialogNote? {
    LiveDialogCards.kept(liveNotes[sessionId], state: state, sessionId: sessionId)
  }

  /// One key on the live card, as on the session screen; Enter and Esc hold the card in place before the request. The
  /// answer of a key whose occurrence the session no longer shows is dropped, sentence and speech alike.
  func pressLiveKey(_ card: LiveDialogCardModel, _ key: DialogLiveKey, store: RarogStore) {
    guard card.enabled(key), FoldTapGuard.shared.allowsTap() else { return }
    liveNotes[card.sessionId] = nil
    if key == .enter || key == .escape { store.holdInboxCard(card.sessionId) }
    Task {
      let outcome = await store.pressDialogKey(key, sessionId: card.sessionId, card: card.live)
      guard !LiveDialogCards.isLate(card.live.id, state: store.state, sessionId: card.sessionId) else { return }
      let note = LiveDialogCards.note(outcome)
      liveNotes[card.sessionId] = note.map { LiveDialogNote(id: card.live.id, text: $0) }
      if let note {
        announcer.say(note, priority: .urgent)
      } else if outcome == .uncertain {
        announcer.say(UICopy.liveDialogUncertain, priority: .urgent)
      }
    }
  }

  /// The full operation from the session transcript, in the read-only window of a long request.
  func openLiveOperation(_ card: LiveDialogCardModel, navigation: RarogNavigation) {
    guard let operation = card.operation else { return }
    navigation.openSheet(.consentInput(ConsentInputRequest(
      toolName: card.title, text: operation,
      kind: UICopy.liveDialogOperationTitle, note: UICopy.liveDialogOperationNote)))
  }
}
#endif
