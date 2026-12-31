import RarogContract
import RarogCore

// The button of the warning card over the message field of a Google Vertex conversation whose process is not on Vertex.
// The card is `Session/Cards/VertexWarningCard`. Owner: Google Vertex.

/// What the card shows under its sentence; `nil` from ``make(state:sessionId:sending:)`` = no card.
public struct VertexCardModel: Sendable, Equatable {
  /// The wait the card belongs to: the outcome of a tap does not outlive a change of the session's state.
  public let key: String
  /// A way back to Vertex is on its way: the tap's request, or a restart the list has not shown the end of.
  public let busy: Bool
  /// The server starts sessions through Vertex now.
  public let available: Bool
  /// Why the button is disabled: Vertex has to be checked on the server's machine.
  public let note: String?

  public var enabled: Bool { available && !busy }
  public var label: String { busy ? UICopy.resuming : UICopy.vertexCardResume }

  /// The same card is still there: a refusal that comes after its wait ended has nothing to say.
  public func stands(in state: AppState, sessionId: String) -> Bool {
    Self.make(state: state, sessionId: sessionId)?.key == key
  }

  /// Only on a fresh state: a list from the cache or a session out of contact closes the field for its own reason, and
  /// how the session runs is not known then. `sending`: the tap's request is out.
  public static func make(state: AppState, sessionId: String, sending: Bool = false) -> VertexCardModel? {
    guard let session = state.sessions[sessionId], session.vertexMark == .notRunning, !state.sessionStale(sessionId)
    else { return nil }
    let busy = sending || state.restartInProgress(sessionId)
    let available = state.vertexStartAvailable
    return VertexCardModel(
      key: "\(session.id)|\(session.state.rawValue)|\(session.stateSince)", busy: busy, available: available,
      note: available || busy ? nil : UICopy.vertexCardUnavailable(state.serverMachine))
  }
}
