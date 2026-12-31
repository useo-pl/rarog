import RarogContract

// Which sessions are marked as Google Vertex, and what the mark closes. One rule for the session list, the message
// field and the send. Owner: Google Vertex.

/// The Google Vertex mark of a session. Only what the server said counts: a missing ``SessionSummary/vertexProcess`` is
/// "not known yet", so it never warns.
public enum VertexMark: Sendable, Equatable {
  /// The conversation is from Vertex.
  case vertex
  /// The conversation is from Vertex, and the process that runs it now would send it to the subscription.
  case notRunning
}

extension SessionSummary {
  /// `nil` = no mark: the conversation is not from Vertex, or the server did not say.
  public var vertexMark: VertexMark? {
    guard vertex == true else { return nil }
    return vertexProcess == false ? .notRunning : .vertex
  }

  /// The model of a Vertex conversation does not change (the server refuses with `session.vertex-model`): Claude Code
  /// would save it in the settings of the whole account. Effort and ultracode change as in any session.
  public var vertexKeepsModel: Bool { vertex == true }
}
