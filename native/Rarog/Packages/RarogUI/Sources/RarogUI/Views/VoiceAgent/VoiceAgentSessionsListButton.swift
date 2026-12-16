#if os(iOS)
import RarogCore
import SwiftUI

/// The waveform glyph in the session list bar, before New Session and Settings: the voice conversation across
/// sessions. Owner: voice agent. What it does follows `VoiceAgentSessionsListAction` over the root's owner: no button
/// where the mode is not offered, the consent sheet while a consent is missing or a start asks for the loop's consent
/// (`VoiceAgentSessionsConsentFlow.asksLoop` over the store), otherwise a start. While a
/// conversation runs the lit circle stands in the glyph's place (`VoiceAgentSessionsLitCircle`, from the root's
/// `voiceAgentSessionsFeed`; in the last minutes it counts the time left down) and a tap ends the conversation. The
/// look of the other list bar buttons: a circle of `ListBarCircleStyle`; the lit circle takes the same target width.
struct VoiceAgentSessionsListButton: View {
  let store: RarogStore
  let navigation: RarogNavigation
  let circle: ListBarCircle
  @Environment(VoiceAgentSessionsConversation.self) private var owner: VoiceAgentSessionsConversation?
  @Environment(\.voiceAgentSessionsFeed) private var feed
  /// The open list drawer's gate: the lift of a drag that took the drawer along neither starts, ends nor asks.
  @Environment(\.listDrawerTapGate) private var tapGate

  var body: some View {
    let header = VoiceAgentSessionsListHeader.make(
      content: feed?.content, action: owner.map(VoiceAgentSessionsListAction.of))
    switch header.trailing {
    case .none:
      EmptyView()
    case let .circle(indicator):
      VoiceAgentSessionsLitCircle(
        indicator: indicator, timeLeft: feed?.content?.timeLeft, owner: owner, diameter: circle.diameter
      ) { tap() }
        .frame(width: circle.targetWidth)
    case .glyph:
      Button { tap() } label: {
        Label(UICopy.voiceAgentSessionsTitle(), systemImage: "waveform")
      }
      .buttonStyle(ListBarCircleStyle(circle: circle))
      .pointerTip(UICopy.voiceAgentSessionsTitle())
      .accessibilityIdentifier("list.voiceAgentSessions")
      // The glyph that stands as a start fetches the keys ahead (`prefetchKeys` checks the entry), also when the
      // consent turns it from the sheet to a start.
      .onAppear { owner?.prefetchKeys() }
      .onChange(of: owner?.entry) { owner?.prefetchKeys() }
    }
  }

  private func tap() {
    guard let owner, tapGate?.passes() != false else { return }
    let asksLoop = VoiceAgentSessionsConsentFlow.asksLoop(
      store.voiceAgent, loopOffered: store.state.companionLoopOffered(sonioxAllowed: store.dictation.sonioxAllowed))
    VoiceAgentSessionsListAction.tap(owner, navigation: navigation, asksLoop: asksLoop)
  }
}
#endif
