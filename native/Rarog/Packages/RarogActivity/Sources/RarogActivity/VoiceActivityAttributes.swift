import Foundation

#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

// The voice Live Activity: the app's own second Live Activity, beside the sessions board, shown while a voice
// conversation or a message-field dictation records, while a dictation sent from
// the tile goes to its session (with its outcome when it failed), and, ended, up to an hour after the conversation
// across sessions fell asleep, with its Resume button. The app starts, updates and ends
// it itself (no push type), so its state never comes from the server. Owner: voice agent.

/// Attributes of the voice Live Activity. Nothing fixed: everything it shows stands in ``ContentState``.
public struct VoiceActivityAttributes: Codable, Sendable, Hashable {
  public init() {}

  /// What records, what it does now, what it is about, since when, until when a conversation lasts and, once a send
  /// from the tile ended the recording, until when its timer runs, and the asleep conversation's resume value;
  /// nothing else: no prompt, dictated text, question or end sentence. The Lock Screen shows the activity
  /// to anyone who holds the phone, so the only text the state carries is the session's project and name as the app
  /// shows them, each cut to ``nameCeiling``.
  public struct ContentState: Codable, Sendable, Hashable {
    /// What records on the app's one microphone.
    public enum Kind: String, Codable, Sendable, CaseIterable {
      case conversation
      case dictation
    }

    /// The word the activity shows for what the recording does.
    public enum Phase: String, Codable, Sendable, CaseIterable {
      case listening
      case answering
      case working
      /// The voice agent reads a session to answer.
      case reading
      /// A prompt the voice agent showed waits for the user's spoken yes or no.
      case prompt
      case muted
      /// The voice conversation stays open and waits for a session event or the user's word.
      case standby
      case dictating
      /// The user pressed Send on a dictation: the recording ends and the message field goes to the session.
      case sending
      /// The message sent from the dictation's Send did not reach the session; its text stays in the app.
      case notSent
      /// The app does not know whether the message sent from the dictation's Send reached the session.
      case unconfirmed
      /// The voice conversation across sessions ended without the user's order and the app remembers it: the ended
      /// tile offers Resume (``ContentState/resume``) until the system takes it off.
      case asleep
    }

    /// What the recording is about: all sessions, or one session (named by ``project`` and ``name`` when the app
    /// can name it).
    public enum Scope: String, Codable, Sendable, CaseIterable {
      case allSessions
      case session
    }

    /// Characters kept of a project or a session name: the tile shows one truncated line, and a longer value would
    /// only make the state bigger.
    public static let nameCeiling = 80

    public var kind: Kind
    public var phase: Phase
    public var scope: Scope
    /// The session's project; `nil` for all sessions or a session the app cannot name.
    public var project: String?
    /// The session's name; `nil` for all sessions or a session without a name.
    public var name: String?
    /// Start of the system timer on the activity (it counts up from here).
    public var startedAt: Date
    /// Where the timer stops and stays; `nil` = it runs. A send's state carries the moment the tile turns stale and
    /// reads as not confirmed, a failed or unconfirmed send the moment of its outcome, so no failure tile shows a
    /// running timer, also when the app's process no longer runs.
    public var stoppedAt: Date?
    /// When a voice conversation ends by itself: its tile counts down to it and stops at zero, and from then on the
    /// system shows the tile as stale. `nil` for a dictation, and in a state stored without it (the key is optional).
    public var endsAt: Date?
    /// The one-time value of the asleep conversation's Resume button; only an asleep state carries it, and a state
    /// stored without the key decodes without it.
    public var resume: VoiceActivityResumeKey?

    /// All sessions carry no names; an empty name counts as none.
    public init(
      kind: Kind, phase: Phase, scope: Scope, project: String? = nil, name: String? = nil, startedAt: Date,
      stoppedAt: Date? = nil, endsAt: Date? = nil, resume: VoiceActivityResumeKey? = nil
    ) {
      self.kind = kind
      self.phase = phase
      self.scope = scope
      self.project = scope == .session ? Self.cut(project) : nil
      self.name = scope == .session ? Self.cut(name) : nil
      self.startedAt = startedAt
      self.stoppedAt = stoppedAt
      self.endsAt = endsAt
      self.resume = resume
    }

    private static func cut(_ value: String?) -> String? {
      guard let value, !value.isEmpty else { return nil }
      return String(value.prefix(nameCeiling))
    }
  }
}

#if canImport(ActivityKit) && os(iOS)
extension VoiceActivityAttributes: ActivityAttributes {}
#endif
