import Foundation
@testable import RarogUI
import Testing

// A conversation standing by as the app's microphone reports it to the voice Live Activity. Owner: dictation.

extension DictationCenterTests {
  // Catches a tile that says it listens, or asks for a spoken yes or no, while the conversation only stands by, and a
  // muted microphone shown as standing by although speech cannot wake the conversation.
  @Test("a conversation standing by is standing by, with or without a waiting prompt; muted it is muted")
  func standbyConversationPhase() {
    for promptWaits in [false, true] {
      #expect(MicrophonePhase.conversation(.standby, promptWaits: promptWaits) == .standby, "\(promptWaits)")
      #expect(MicrophonePhase.conversation(.standby, promptWaits: promptWaits, muted: true) == .muted, "\(promptWaits)")
    }
  }
}
