import RarogContract
import RarogTransport

// Bringing a Google Vertex conversation back to Vertex. The start of a new session there is `launchVertexSession` in
// `RarogStore+NewSession`. Owner: Google Vertex.

/// How a conversation whose process is not on Vertex gets back there.
public enum VertexReturn: Sendable, Equatable {
  /// The session is live: its process restarts with the same conversation.
  case restart
  /// The session has no process: a new one takes the conversation up.
  case resume
}

extension AppState {
  /// The server starts sessions through Google Vertex now (``Capabilities/vertex``). A server that has not said its
  /// capabilities yet does not.
  public var vertexStartAvailable: Bool { capabilities?.vertex == true }

  /// The way back to Vertex for this session, or `nil`: it is on Vertex, not from there, closed for good, or its state
  /// is not fresh.
  public func vertexReturn(for sessionId: String) -> VertexReturn? {
    guard let session = sessions[sessionId], session.vertexMark == .notRunning, !sessionStale(sessionId) else {
      return nil
    }
    if canResume(sessionId) { return .resume }
    return session.isUnsupported || session.state == .done ? nil : .restart
  }
}

extension RarogStore {
  /// "Resume Through Vertex" on the warning card: a restart of a live session, a resume of one without a process. Both
  /// are the ordinary routes, where the server keeps a Vertex conversation on Vertex or refuses. Without the capability
  /// `vertex` nothing is sent. The other obstacles (a turn, background work, a draft in the terminal) are the server's.
  public func resumeThroughVertex(_ sessionId: String) async -> SessionControlOutcome {
    guard state.vertexStartAvailable, let way = state.vertexReturn(for: sessionId) else { return .notAllowed }
    switch way {
    case .restart: return await sendRestart(sessionId, resend: nil)
    case .resume: return SessionControlOutcome(await resumeSession(sessionId))
    }
  }
}

extension SessionControlOutcome {
  fileprivate init(_ outcome: CardActionOutcome) {
    switch outcome {
    case .accepted: self = .accepted
    case .notAllowed: self = .notAllowed
    case .inFlight: self = .inFlight
    case let .refused(message): self = .refused(message)
    case .offline: self = .offline
    case .timedOut: self = .timedOut
    case .failed: self = .failed
    case .loggedOut: self = .loggedOut
    }
  }
}
