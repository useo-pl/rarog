import Foundation
import RarogContract
import RarogTransport

// The live dialog card: one key to the dialog the card shows, aimed at the card's occurrence and view. One request per
// gesture through `tracked` (logout cancels it, a result from an older login goes to the bin) and never a retry: a key
// may reach the pane although its answer is lost, and a second Enter could answer the next dialog. Keys are not
// queued: without a connection the refusal is immediate. Owner: dialog cards.
extension RarogStore {
  /// One key on the live dialog card of `sessionId`. `card` is the card the gesture saw: when the card shows another
  /// view now, nothing goes out (`.screenChanged`). While the key waits for its answer the card takes no other key
  /// (``AppState/liveDialogKeys(for:)`` is empty); the 200 ends the wait and its card replaces the one the key was aimed
  /// at. A key whose result is unknown marks the view uncertain (``AppState/liveDialogUncertain(for:)``) and is never
  /// sent again by the store.
  public func pressDialogKey(_ key: DialogKeyName, sessionId: String, card: HerdrDialogLive) async -> DialogKeyOutcome {
    guard state.auth == .loggedIn else { return .loggedOut }
    guard state.liveDialogWait(for: sessionId) == nil else { return .inFlight }
    guard let current = state.liveDialog(for: sessionId) else { return .notShown }
    let view = DialogLiveView(card)
    guard DialogLiveView(current) == view else { return .screenChanged }
    let allowed = state.liveDialogKeys(for: sessionId).map(DialogKeyName.init)
      + state.liveDialogSideKeys(for: sessionId).map(DialogKeyName.init)
    guard allowed.contains(key) else { return .notAllowed }
    guard state.global == .online else { return .offline }

    let wait = DialogLiveWait(attempt: UUID(), view: view, key: key)
    dispatch(.dialogLive(.keyStarted(sessionId: sessionId, wait: wait)))
    let login = currentLogin
    let body = DialogKeyBody(id: view.id, rev: view.rev, key: key)
    // A logout resets the wait with the rest of the view; its result changes nothing.
    guard let result = await tracked({ try await $0.pressDialogKey(sessionId: sessionId, body) }) else {
      return .loggedOut
    }
    switch result {
    case let .success(reply):
      dispatch(.dialogLive(.keyAnswered(sessionId: sessionId, attempt: wait.attempt, live: reply.live)))
      return .sent
    case let .failure(error):
      let outcome = keyVerdict(error, login: login)
      dispatch(.dialogLive(.keySettled(sessionId: sessionId, attempt: wait.attempt, uncertain: outcome == .uncertain)))
      return outcome
    }
  }

  /// Error → outcome. Only the route's refusals prove that no key went out: 409, 410, a 422 with any reason but
  /// `send-failed`, and 400 and 503 before any key; the app's gate, 403 and 429 stop the request before the route. A
  /// `send-failed`, a lost network, a timeout, another 5xx and an answer outside the contract do not: the key may
  /// have reached the pane.
  private func keyVerdict(_ error: TransportError, login: Int) -> DialogKeyOutcome {
    switch error {
    case let .http(failure) where failure.status == 409 || failure.status == 410:
      return .expired
    case let .http(failure) where failure.status == 422:
      let reason = failure.reason.flatMap(RefuseReason.init(rawValue:))
      switch reason {
      case .sendFailed?: return .uncertain
      case .screenChanged?: return .screenChanged
      default: return .refused(reason: reason, message: failure.message)
      }
    case let .http(failure) where failure.status < 500 || failure.status == 503:
      return .refused(reason: nil, message: failure.message)
    case let .forbidden(failure), let .rateLimited(failure):
      return .refused(reason: nil, message: failure.message)
    case let .refused(refusal):
      return .refused(reason: nil, message: refusal.message)
    case .unauthorized:
      handleUnauthorized(since: login)
      return .loggedOut
    case .http, .offline, .timedOut, .cancelled, .invalidResponse:
      return .uncertain
    }
  }
}
