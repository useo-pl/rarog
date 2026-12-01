import Foundation

// The seam between the voice conversation core (`VoiceAgentSession` with its `RealtimeConversation`) and what the
// conversation is about. Owner: voice agent. A host gives the content, the tools and the end rules, and may follow
// the answers (a spoken answer heard to its end, a cut); the core keeps
// the keys, the audio, the socket, the prompt confirmation lock, the login check, the indicator and the `client.log`
// lines. The session screen's host is `VoiceAgentSessionHost`. A host that orders responses itself gets the port to
// its running conversation (`VoiceAgentConversationPort`) when the core is built and keeps it weak.

@MainActor
protocol VoiceAgentHost: AnyObject {
  /// The instructions, the later content and the tools of the conversation; read once, when the core is built.
  func content() -> RealtimeConversation.Content
  /// Why the conversation must not start now (`nil`: it starts). The end rules count from this moment.
  func startRefusal() -> VoiceAgentWatch.Reason?
  /// Why a running conversation ends now (`nil`: it goes on). The core asks only while the conversation runs.
  func endReason() -> VoiceAgentWatch.Reason?
  /// A spoken answer without a tool call played out whole, or speech cut what was in flight
  /// (`RealtimeConversation+Answer.swift`). A host that does not need it keeps the default, which does nothing.
  func answer(_ event: RealtimeConversation.AnswerEvent)
  /// A sound over an answer that plays opened the noise window at `utterances` kept utterances of the user
  /// (`RealtimeConversation+Noise.swift`). The default does nothing.
  func soundOverAnswer(utterances: Int)
  /// What the conversation is about, for the app's microphone (`MicrophoneUse.subject`): all sessions, or one session
  /// by its project and name as the app shows them. The default names no session. An owner whose host changes it
  /// tells the core (`VoiceAgentSession.reportUse()`).
  var microphoneSubject: MicrophoneSubject { get }
  /// A prompt the host showed waits for the user's spoken word (`MicrophonePhase.prompt`); the default: none. The
  /// core's own prompt in the message field counts without it.
  var promptWaits: Bool { get }
  /// The port to the conversation this host serves, given once, when the core is built. A host that uses it keeps it
  /// weak (the core owns the host); the default ignores it.
  func attach(port: any VoiceAgentConversationPort)
  /// The conversation reached the thread boundary, once per arrival (`Handlers.atBoundary`): an order through the
  /// port goes now, also from inside this call. The default does nothing.
  func atBoundary()
  /// The answer events of ``answer(_:)`` with the response each is about and its kind (`Handlers.answerDetail`). The
  /// default does nothing.
  func answerDetail(_ detail: RealtimeConversation.AnswerDetail)
  /// OpenAI added an item the host may delete through the port: its id, its kind and the call id of a tool call or
  /// result (`Handlers.itemAdded`). The default does nothing.
  func itemAdded(id: String, kind: RealtimeConversation.ItemKind, callId: String?)
}

extension VoiceAgentHost {
  func answer(_ event: RealtimeConversation.AnswerEvent) {}
  func attach(port: any VoiceAgentConversationPort) {}
  func atBoundary() {}
  func answerDetail(_ detail: RealtimeConversation.AnswerDetail) {}
  func itemAdded(id: String, kind: RealtimeConversation.ItemKind, callId: String?) {}
  func soundOverAnswer(utterances: Int) {}
  var microphoneSubject: MicrophoneSubject { .session(project: nil, name: nil) }
  var promptWaits: Bool { false }
}

/// What a host may do with its running conversation (`RealtimeConversation+AppOrder.swift`). The port works only while
/// the conversation is ready (the audio runs and OpenAI took the session) and has not ended; otherwise every call
/// refuses and nothing reaches the conversation. `VoiceAgentSession` is the port.
@MainActor
protocol VoiceAgentConversationPort: AnyObject {
  /// Nobody speaks and nothing waits: an order of the app goes now. `false` while the conversation is not ready.
  var atThreadBoundary: Bool { get }
  /// The app's order: `text` as a system item with the client's `id` (`nil`: OpenAI picks one), then a response that
  /// calls no tool. Only at the thread boundary of a ready conversation; otherwise nothing goes out and the result is
  /// false.
  @discardableResult
  func orderByApp(_ text: String, id: String?) -> Bool
  /// A sentence of the app spoken without a response of the model; `false`: refused, nothing plays.
  @discardableResult
  func sayByApp(_ text: String) -> Bool
  /// Removes these items from the conversation at OpenAI; `false`: the conversation is not ready, nothing goes out.
  @discardableResult
  func deleteItems(_ ids: [String]) -> Bool
  /// Plays a short cue on the conversation's audio engine, next to speech; `false`: the conversation is not ready,
  /// nothing plays.
  @discardableResult
  func cue(_ cue: RealtimeCue) -> Bool
  /// Puts the conversation on standby (`true`) or takes it off (`false`): the indicator shows standby, the length
  /// limit stands still, and the standby limit counts from the user's last utterance. `false`: the conversation is
  /// not ready, nothing changes.
  @discardableResult
  func setStandby(_ on: Bool) -> Bool
}
