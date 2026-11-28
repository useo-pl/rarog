import Foundation

// What the voice strip and the prompt block of an Inbox card show, without a view (`Views/Inbox/InboxVoice.swift`
// draws them): the strip's state with its tone and the moving side of its bars, and the block's text. Owner: Inbox.
// Tests: `InboxVoiceStripTests`.
//
// - The strip says the conversation's state (`UICopy.voiceAgentStatus`) in that state's tone.
// - The block shows its text plain: the person's edit while it is edited and while it goes, else the agent's text.

/// The state the voice strip of a card shows.
enum InboxVoiceStripState: Sendable, Equatable {
  case indicator(VoiceAgentIndicator)

  /// Opacity of the state's color under the strip's sentence, on the card's `surface`.
  static let tintAlpha = 0.14

  /// The strip's state for the conversation's `indicator`; `nil` = no strip sentence.
  static func make(indicator: VoiceAgentIndicator?) -> InboxVoiceStripState? {
    indicator.map { .indicator($0) }
  }

  var tone: VoiceAgentIndicator.Tone {
    switch self {
    case let .indicator(indicator): indicator.tone
    }
  }

  var motion: VoiceAgentIndicator.Motion {
    switch self {
    case let .indicator(indicator): indicator.motion
    }
  }
}

extension InboxPromptBlock {
  /// The text the block shows: the person's edit while it is edited and while it goes, else the agent's text.
  var shownText: String { edited ?? text }
  /// The block shows the person's edit (its label says so).
  var showsEdit: Bool { phase == .editing || edited != nil }
}

extension VoiceAgentInboxConversation {
  /// The conversation of `cardId` runs or connects: the card's bottom row is the voice strip.
  func talks(_ cardId: String) -> Bool { isActive && target == cardId }
}
