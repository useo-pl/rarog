import Foundation
import RarogContract

// Whether the app offers the voice agent, its mode across sessions and its loop: one definition for RarogCore and RarogUI
// (`VoiceAgentAvailability` there calls ``AppState/voiceAgentOffered(sonioxAllowed:)``). Owner: voice agent.
extension AppState {
  /// The voice agent is offered: the server announces it (`companionEnabled` in `/api/version`) with Soniox speech
  /// (`companionSpeech`), and the build has Soniox (`sonioxAllowed`, `RAROG_VOICE_SONIOX`). Soniox speaks every answer
  /// and there is no OpenAI voice, so without Soniox there is no voice agent. A missing field, or no answer from the
  /// server yet, reads as false.
  public func voiceAgentOffered(sonioxAllowed: Bool) -> Bool {
    guard let capabilities else { return false }
    return sonioxAllowed && capabilities.companion && capabilities.companionSpeech
  }

  /// The mode across sessions is offered: the voice agent itself is offered (``voiceAgentOffered(sonioxAllowed:)``)
  /// and the server's version answer has `companionSessions` and the capability `companion-sessions`
  /// (``Capabilities/companionSessions``). Any part missing, or no answer from the server yet, reads as false.
  public func companionSessionsOffered(sonioxAllowed: Bool) -> Bool {
    voiceAgentOffered(sonioxAllowed: sonioxAllowed) && capabilities?.companionSessions == true
  }

  /// The loop across sessions is offered: the mode across sessions is offered
  /// (``companionSessionsOffered(sonioxAllowed:)``) and the server's build-time switch is on (`companionLoop` and the
  /// capability `companion-loop`, ``Capabilities/companionLoop``). Any part missing reads as false.
  public func companionLoopOffered(sonioxAllowed: Bool) -> Bool {
    companionSessionsOffered(sonioxAllowed: sonioxAllowed) && capabilities?.companionLoop == true
  }

  /// The loop across sessions runs in this conversation: the server offers it
  /// (``companionLoopOffered(sonioxAllowed:)``) and this device gave the consent to the mode's text that names it
  /// (`loopAllowed`, ``VoiceAgentSettings/loopAllowed``). No default: every reader passes the consent.
  public func loopOn(sonioxAllowed: Bool, loopAllowed: Bool) -> Bool {
    loopAllowed && companionLoopOffered(sonioxAllowed: sonioxAllowed)
  }
}

/// What the voice agent may get of a session. The voice conversation runs at OpenAI, so the content of a Google Vertex
/// conversation stays away from it.
public enum VoiceAgentAccess: Sendable, Equatable {
  /// The session's content may go to the voice agent.
  case open
  /// Not known now whether the conversation is from Vertex: nothing new of the session goes, no conversation starts at
  /// it, and one that runs goes on. The fact can be missing for a moment while Claude Code writes a line.
  case unknown
  /// The conversation is from Vertex: nothing of the session goes, and a conversation at it ends.
  case closed
}

extension AppState {
  /// The one rule of the voice agent and Google Vertex; every entry to the voice agent and everything that hands it a
  /// session asks here. A server without the capability `vertex-sessions` has no Vertex protection, so every session is
  /// open. With it only ``SessionSummary/vertex`` `false` opens a session. A list from the cache counts as not known:
  /// its facts are from the last visit. So do the capabilities of a server process that is gone
  /// (``capabilitiesOutdated``), and a server that has not said its capabilities yet; the voice agent is not offered
  /// then anyway.
  public func voiceAgentAccess(_ session: SessionSummary) -> VoiceAgentAccess {
    guard let capabilities else { return .unknown }
    if capabilitiesOutdated { return session.vertex == true ? .closed : .unknown }
    guard capabilities.vertexSessions else { return .open }
    if session.vertex == true { return .closed }
    return session.vertex == false && !listStale ? .open : .unknown
  }

  /// ``voiceAgentAccess(_:)`` of the session with this id; one the app does not have is not known.
  public func voiceAgentAccess(of sessionId: String) -> VoiceAgentAccess {
    if let session = sessions[sessionId] { return voiceAgentAccess(session) }
    return capabilities?.vertexSessions == false && !capabilitiesOutdated ? .open : .unknown
  }

  /// Another server process runs than the one that said ``capabilities``: the protection may be on since its start.
  /// Lasts until the version read after its `hello`.
  var capabilitiesOutdated: Bool {
    guard capabilities != nil, let capabilitiesServer, let serverStartId else { return false }
    return capabilitiesServer != serverStartId
  }

  /// The messages of the session on the phone for a voice conversation at it; `nil` = they may still be a Google
  /// Vertex conversation that the session has left (``TranscriptState/vertexContent``), until the server's next full
  /// state or conversation boundary. With the protection only the current conversation goes: one before a `/clear` or
  /// `/resume` may have been from Vertex. Whether the session itself is open says ``voiceAgentAccess(of:)``.
  public func voiceAgentTranscript(of sessionId: String) -> [TranscriptMessage]? {
    guard let transcript = transcripts[sessionId] else { return [] }
    if transcript.vertexContent { return nil }
    guard capabilities?.vertexSessions != false || capabilitiesOutdated,
      let boundary = transcript.messages.lastIndex(where: \.isConversationBoundary)
    else { return transcript.messages }
    return Array(transcript.messages[boundary...])
  }

  /// ``voiceAgentAccess(of:)`` for a conversation built on the phone's transcript of the session: also not known while
  /// that transcript is not (``voiceAgentTranscript(of:)``).
  public func voiceAgentTranscriptAccess(of sessionId: String) -> VoiceAgentAccess {
    let access = voiceAgentAccess(of: sessionId)
    return access == .open && voiceAgentTranscript(of: sessionId) == nil ? .unknown : access
  }
}

extension TranscriptMessage {
  /// The server's sentences that mean a new engine conversation in the same pane (`server/src/herdr/jsonl-follow.ts`).
  private static let boundaryCodes: Set<String> = ["transcript.repoint-clear", "transcript.repoint-resume"]

  /// The line where another engine conversation begins in the transcript (`/clear`, `/resume`).
  public var isConversationBoundary: Bool {
    role == .system && blocks.contains { block in
      if case let .text(_, ref) = block, let code = ref?.code { return Self.boundaryCodes.contains(code) }
      return false
    }
  }
}
