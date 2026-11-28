import Foundation
import RarogContract

// Reducer branches of the live dialog card. Called from the main `switch` in `Reducer.swift`, and after every frame
// (`settleDialogLive`). Owner: dialog cards.
extension AppState {
  mutating func applyDialogLive(_ event: DialogLiveEvent) {
    switch event {
    case let .keyStarted(sessionId, wait):
      dialogLive.waits[sessionId] = wait
      dialogLive.uncertain[sessionId] = nil
    case let .keyAnswered(sessionId, attempt, live):
      guard let wait = endWait(sessionId, attempt: attempt) else { return }
      adoptAnswer(live, sessionId: sessionId, aimedAt: wait.view)
    case let .keySettled(sessionId, attempt, uncertain):
      guard let wait = endWait(sessionId, attempt: attempt) else { return }
      // Only while the card still shows the view the key was aimed at: another view already shows the result.
      if uncertain, sessions[sessionId]?.herdrDialogLive.map(DialogLiveView.init) == wait.view {
        dialogLive.uncertain[sessionId] = wait.view
      }
    }
  }

  /// After a frame: first a frame older than the last 200 gets that answer's card back (``holdAnswers()``); then a key
  /// stops waiting when its card is withdrawn or replaced by another occurrence (a channel card, a resync, a full state
  /// without the field), and the uncertain mark goes when the card shows another view. A new revision of the same
  /// occurrence keeps the wait: the route's answer ends it.
  mutating func settleDialogLive() {
    holdAnswers()
    for (sessionId, wait) in dialogLive.waits where sessions[sessionId]?.herdrDialogLive?.id != wait.view.id {
      dialogLive.waits[sessionId] = nil
    }
    for (sessionId, view) in dialogLive.uncertain
    where sessions[sessionId]?.herdrDialogLive.map(DialogLiveView.init) != view {
      dialogLive.uncertain[sessionId] = nil
    }
  }

  /// The wait this answer belongs to, removed; `nil` when the wait already ended (the card went) or belongs to a later
  /// key. The answer of an ended wait changes nothing: the stream already showed a newer state.
  private mutating func endWait(_ sessionId: String, attempt: UUID) -> DialogLiveWait? {
    guard let wait = dialogLive.waits[sessionId], wait.attempt == attempt else { return nil }
    dialogLive.waits[sessionId] = nil
    return wait
  }

  /// The card read after the key replaces the card the key was aimed at, unless the stream already brought a newer
  /// view of the same occurrence: a lower `rev` would put the card back on a view the server no longer takes. The
  /// answer is remembered against frames sent before it and delivered after it.
  private mutating func adoptAnswer(_ live: HerdrDialogLive?, sessionId: String, aimedAt view: DialogLiveView) {
    guard let current = sessions[sessionId]?.herdrDialogLive, current.id == view.id else { return }
    if let live, live.id == current.id, live.rev < current.rev { return }
    sessions[sessionId]?.herdrDialogLive = live
    dialogLive.answered[sessionId] = DialogLiveAnswer(closed: live?.id == view.id ? nil : view.id, card: live)
  }

  /// A frame showing the occurrence a 200 ended, or the answer's occurrence at a lower `rev`, is older than the answer:
  /// the answer's card stands again (none when the dialog closed). Any other frame (no card, the answer's `rev` or
  /// higher, another occurrence) is newer than the answer and is taken as is; the memory goes.
  private mutating func holdAnswers() {
    for (sessionId, answer) in dialogLive.answered {
      guard let shown = sessions[sessionId]?.herdrDialogLive else {
        dialogLive.answered[sessionId] = nil
        continue
      }
      if shown.id == answer.closed {
        sessions[sessionId]?.herdrDialogLive = answer.card
      } else if let card = answer.card, shown.id == card.id, shown.rev < card.rev {
        sessions[sessionId]?.herdrDialogLive = card
      } else {
        dialogLive.answered[sessionId] = nil
      }
    }
  }
}
