#if os(iOS)
import RarogCore
import SwiftUI

// The root's reception of what resumes the asleep conversation across sessions: the Resume address of the voice Live
// Activity and the taps on notifications, handed to `VoiceAgentResumeTrigger`, which holds them until the scene is
// active. The root feeds the trigger the scene phase itself, right after the conversation's owner. Owner: voice agent.

/// Hands the tile's Resume address and each notification tap to the trigger. The address goes nowhere else: the app's
/// own URL handler finds no navigation link in it (`PushRouting.link(url:)` gives `nil`).
struct VoiceAgentResumeHost: ViewModifier {
  let trigger: VoiceAgentResumeTrigger
  let store: RarogStore

  func body(content: Content) -> some View {
    content
      .onOpenURL { url in
        guard let text = PushRouting.resumeValue(url: url), let value = MicrophoneResumeValue(text: text) else { return }
        trigger.pressed(value)
      }
      // A tap that launched the app is already in the state when the root first draws: `initial` reads it.
      .onChange(of: store.state.push.lastTap, initial: true) { _, tap in
        trigger.tapped(tap)
      }
  }
}
#endif
