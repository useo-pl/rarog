#if os(iOS)
import RarogCore
import SwiftUI

/// The consent sheet of the voice conversation across sessions from the session list button. Owner: voice agent. One
/// form through `SheetHost`; the pages follow `VoiceAgentSessionsConsentFlow`: the voice agent's consent first when it
/// is off, then the mode's or the loop's, swapped in place. The last consent closes the sheet and starts the
/// conversation, and so does the loop page's second button, without the loop; Cancel, the close button, Esc and the
/// dismiss gesture close it with no start.
struct VoiceAgentSessionsConsentSheet: View {
  let request: VoiceAgentSessionsConsentRequest
  let close: () -> Void
  @State private var flow: VoiceAgentSessionsConsentFlow

  /// `loopOffered`: the server offers the loop across sessions (`AppState.companionLoopOffered`), read once for the
  /// flow.
  init(
    settings: VoiceAgentSettings, request: VoiceAgentSessionsConsentRequest, loopOffered: Bool = false,
    close: @escaping () -> Void, start: @escaping @MainActor () -> Void
  ) {
    self.request = request
    self.close = close
    _flow = State(
      initialValue: VoiceAgentSessionsConsentFlow(settings: settings, loopOffered: loopOffered, start: start))
  }

  var body: some View {
    let content = flow.content()
    FormSheet(
      title: content?.title ?? "",
      close: SheetClose(
        label: UICopy.voiceAgentSessionsConsentClose(), identifier: "voiceAgent.sessions.consent.close"
      ) {
        flow.cancel()
      }
    ) {
      if let content {
        switch flow.step {
        case .voiceAgent:
          VoiceAgentConsentPage(
            content: content, identifier: "voiceAgent.consent", accept: { flow.acceptVoiceAgent() },
            cancel: { flow.cancel() })
        case .loop:
          VoiceAgentConsentPage(
            content: content, identifier: "voiceAgent.sessions.consent", accept: { flow.acceptSessions() },
            cancel: { flow.declineLoop() })
        default:
          VoiceAgentConsentPage(
            content: content, identifier: "voiceAgent.sessions.consent", accept: { flow.acceptSessions() },
            cancel: { flow.cancel() })
        }
      }
    }
    .onChange(of: flow.step == nil, initial: true) { _, ended in
      if ended { close() }
    }
  }
}
#endif
