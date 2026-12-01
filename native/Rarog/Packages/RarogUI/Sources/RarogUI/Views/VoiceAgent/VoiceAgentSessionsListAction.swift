import Foundation
import RarogCore

// What the session list button of the voice conversation across sessions does. Owner: voice agent. Without UIKit, so
// `swift test` checks it on macOS (`VoiceAgentSessionsConversationTests`); the button: `NewSessionListButton.swift`.
// The owner's entry rule (`VoiceAgentSessionsEntry`) decides between no button, the consent and a start; while a
// conversation runs (or its opening list is read) the button is the lit circle that ends it, also where the mode
// stopped being offered and the conversation has not ended yet (`VoiceAgentSessionsListHeader`). A start that the
// consent flow would first ask about the loop across sessions opens the consent sheet instead
// (`VoiceAgentSessionsConsentFlow.asksLoop`); the button looks the same.

/// The list button now.
enum VoiceAgentSessionsListAction: Sendable, Equatable {
  /// No button: the mode is not offered.
  case hidden
  /// A tap opens the consent sheet (`AppSheet.voiceAgentSessionsConsent`).
  case consent
  /// A tap starts the conversation.
  case start
  /// A conversation runs: the button is the lit circle, and a tap ends the conversation, or on the loop's standby
  /// the standby (`VoiceAgentSessionsConversation.circleTapped()`).
  case running

  static func make(entry: VoiceAgentSessionsEntry, isActive: Bool) -> VoiceAgentSessionsListAction {
    if isActive { return .running }
    return switch entry {
    case .hidden: .hidden
    case .consent: .consent
    case .start: .start
    }
  }

  /// The button of `owner` now.
  @MainActor
  static func of(_ owner: VoiceAgentSessionsConversation) -> VoiceAgentSessionsListAction {
    make(entry: owner.entry, isActive: owner.isActive)
  }

  /// A tap on the button: the consent sheet, a start, or the end of the running conversation. `asksLoop`: a start
  /// asks for the loop's consent first (`VoiceAgentSessionsConsentFlow.asksLoop`), so it opens the consent sheet.
  @MainActor
  static func tap(_ owner: VoiceAgentSessionsConversation, navigation: RarogNavigation, asksLoop: Bool = false) {
    switch of(owner) {
    case .hidden:
      return
    case .consent:
      navigation.openVoiceAgentSessionsConsent()
    case .start:
      if asksLoop {
        navigation.openVoiceAgentSessionsConsent()
      } else {
        Task { await owner.start() }
      }
    case .running:
      owner.circleTapped()
    }
  }
}
