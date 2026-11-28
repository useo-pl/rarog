#if os(iOS)
import RarogContract
import RarogCore
import UIKit

// The live dialog card on the session screen (`Session/Cards/LiveDialogCard.swift`): one key through the store, the
// sentence after a key that did not go through, and the window with the full operation. Esc from the keyboard and
// Deny of the card it replaces come here too (`+Decisions`). Owner: cards.
extension SessionViewController {
  /// One key on the card the gesture saw. The store refuses a key while another waits or when the card shows another
  /// view, and never resends; the card's keys are off until the answer. The answer belongs to the card's occurrence:
  /// once the session shows another one, its sentence is neither kept nor said.
  func pressLiveKey(_ card: LiveDialogCardModel, _ key: DialogLiveKey) {
    guard card.enabled(key) else { return }
    ui.liveDialogNote = nil
    scheduleRender()
    let scope = announcementScope
    Task { [weak self] in
      guard let self else { return }
      let outcome = await self.store.pressDialogKey(key, sessionId: card.sessionId, card: card.live)
      guard !LiveDialogCards.isLate(card.live.id, state: self.store.state, sessionId: card.sessionId) else { return }
      let note = LiveDialogCards.note(outcome)
      self.ui.liveDialogNote = note.map { LiveDialogNote(id: card.live.id, text: $0) }
      if self.canAnnounce(in: scope) {
        if let note {
          self.announcer.say(note, priority: .urgent)
        } else if outcome == .uncertain {
          self.announcer.say(UICopy.liveDialogUncertain, priority: .urgent)
        }
      }
      self.scheduleRender()
    }
  }

  /// The full operation from the session transcript, in the read-only window of a long request.
  func openLiveOperation(_ card: LiveDialogCardModel) {
    guard let navigation, let operation = card.operation else { return }
    navigation.openSheet(.consentInput(ConsentInputRequest(
      toolName: card.title, text: operation,
      kind: UICopy.liveDialogOperationTitle, note: UICopy.liveDialogOperationNote)))
  }
}
#endif
