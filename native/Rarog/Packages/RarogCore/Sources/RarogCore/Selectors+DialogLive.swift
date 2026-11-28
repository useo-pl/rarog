import Foundation
import RarogContract

// Selectors of the live dialog card: facts for the view, RarogUI builds the sentences. Owner: dialog cards.
extension AppState {
  /// The live dialog card of the session: the dialog region as text and the keys the server takes now. `nil` = no
  /// live card (the server did not send one, or the session is stale); the card without buttons then stands as before.
  public func liveDialog(for sessionId: String) -> HerdrDialogLive? {
    guard !sessionStale(sessionId) else { return nil }
    return sessions[sessionId]?.herdrDialogLive
  }

  /// The key of this session on its way to the pane; while it waits, no key of the card goes out.
  public func liveDialogWait(for sessionId: String) -> DialogLiveWait? {
    dialogLive.waits[sessionId]
  }

  /// The last key on the card's current view ended without a definitive answer: it may have reached the pane, and the
  /// card says so until the stream shows another view.
  public func liveDialogUncertain(for sessionId: String) -> Bool {
    guard let view = dialogLive.uncertain[sessionId], let live = liveDialog(for: sessionId) else { return false }
    return DialogLiveView(live) == view
  }

  /// The keys the card may send now: the server's keys, none while a key waits for its answer or when the channel to
  /// the pane is dead (a key would not arrive).
  public func liveDialogKeys(for sessionId: String) -> [DialogLiveKey] {
    guard let live = liveDialog(for: sessionId), dialogLive.waits[sessionId] == nil,
      !herdrChannelDead(for: sessionId)
    else { return [] }
    return live.keys
  }
}
