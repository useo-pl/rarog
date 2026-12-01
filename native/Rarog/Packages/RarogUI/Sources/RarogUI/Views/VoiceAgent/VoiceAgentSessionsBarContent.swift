import Foundation

// The state of the voice conversation across sessions as its views show it, without a view. Owner: voice agent. The
// list header, the session screen's header, the Inbox's header and what stands above the screen
// (`VoiceAgentSessionsPlacement`) read it; this rule decides whether there is anything to show, whether it is a
// running state or an end sentence, and what the card of the waiting prompt says, so `swift test` checks it on macOS
// (`VoiceAgentSessionsBarContentTests`).

/// The conversation's content: the state of the running conversation, or its end sentence that a tap removes.
struct VoiceAgentSessionsBarContent: Sendable, Equatable {
  /// The state; its sentence comes from the same source as the status row of the conversation at a session
  /// (`UICopy.voiceAgentStatus`).
  let indicator: VoiceAgentIndicator
  /// A conversation runs or its opening list is read: the lit circle stands and ends it.
  let running: Bool
  /// The prompt `show_prompt` bound that waits for the user's spoken word: its card shows where it goes and its
  /// exact text.
  var prompt: VoiceAgentShownPrompt? = nil
  /// The running conversation's end while its time left shows (`VoiceAgentTimeLeft`): the lit circle counts it down
  /// (`VoiceAgentSessionsCircleFace`). `nil` before the last minutes and after the end.
  var timeLeft: Date? = nil

  /// The VoiceOver label of the prompt card; the whole text is its value.
  var promptSpokenLabel: String? {
    prompt.map { UICopy.voiceAgentSessionsBarPromptSpoken(project: $0.project, name: $0.name) }
  }

  /// `nil` = nothing to show: no conversation and no end sentence. A running conversation without a state yet shows
  /// connecting; only a running conversation shows a waiting prompt and its time left.
  static func make(
    isActive: Bool, indicator: VoiceAgentIndicator?, prompt: VoiceAgentShownPrompt? = nil, timeLeft: Date? = nil
  ) -> VoiceAgentSessionsBarContent? {
    if isActive {
      return VoiceAgentSessionsBarContent(
        indicator: indicator ?? .connecting, running: true, prompt: prompt, timeLeft: timeLeft)
    }
    guard let indicator else { return nil }
    return VoiceAgentSessionsBarContent(indicator: indicator, running: false)
  }

  /// The content of `owner` now.
  @MainActor
  static func of(_ owner: VoiceAgentSessionsConversation) -> VoiceAgentSessionsBarContent? {
    make(isActive: owner.isActive, indicator: owner.indicator, prompt: owner.prompt, timeLeft: owner.timeLeft)
  }
}

/// What the lit circle of the conversation draws in the list header, the session header and the Inbox's header: the
/// state's bars on the state's tone, or in the conversation's last minutes its time left counting down on the error
/// tone, so the coming end shows in the one control every header already has.
enum VoiceAgentSessionsCircleFace: Sendable, Equatable {
  /// Bars that follow the levels, on the state's tone.
  case bars(VoiceAgentIndicator)
  /// The system's countdown to `endsAt`, on the error tone; no bars and no motion under the digits.
  case countdown(endsAt: Date)

  /// The face for the circle's state and the content's time left (`nil` = not in the last minutes).
  static func make(indicator: VoiceAgentIndicator, timeLeft: Date?) -> VoiceAgentSessionsCircleFace {
    timeLeft.map { .countdown(endsAt: $0) } ?? .bars(indicator)
  }

  /// The circle's fill.
  var tone: VoiceAgentIndicator.Tone {
    switch self {
    case let .bars(indicator): indicator.tone
    case .countdown: .err
    }
  }

  /// Which level moves the bars; the countdown draws none.
  var motion: VoiceAgentIndicator.Motion {
    switch self {
    case let .bars(indicator): indicator.motion
    case .countdown: .none
    }
  }
}
