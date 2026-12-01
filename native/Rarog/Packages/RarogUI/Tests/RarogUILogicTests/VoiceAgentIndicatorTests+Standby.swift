import Foundation
import RarogContract
@testable import RarogUI
import Testing

// Standing by: the conversation stays open and waits for a session event or the user's word. On screen it is a tone
// of its own and a still wheel, with no word and nothing that moves the layout; the word stands in VoiceOver and on
// the voice Live Activity. Owner: voice agent.

extension VoiceAgentIndicatorTests {
  /// Every other state of the table, for the rule that no other state shares the standby tone.
  static let otherStates: [Indicator] = [
    .connecting, .listening, .hearing, .thinking, .checkingSession(seconds: 1), .answering, .promptInField, .sent,
    .muted, .ended(.dropped), .closed(.background),
  ]

  // Catches a standby shown in the tone of another state (it would read as listening, waiting or an error), a wheel
  // that moves with the microphone while nothing is said, and a standby that reads as an ended conversation.
  @Test("standby: a tone no other state has, a still wheel, a running conversation")
  func standbyToneAndMotion() {
    let standby = Indicator.standby
    #expect(!Self.otherStates.map(\.tone).contains(standby.tone), "\(standby.tone)")
    #expect(standby.motion == .none)
    #expect(standby.isActive)
    for reduceMotion in [false, true] {
      #expect(VoiceAgentBars.heights(level: 1, motion: standby.motion, reduceMotion: reduceMotion) == VoiceAgentBars.rest)
    }
  }

  // Catches a standby that hides what the conversation does: the agent's answer, a session check or the end stay as
  // they are, and only where the conversation listens does standby take the place of listening, hearing and the
  // short states over it. A muted microphone cannot wake the conversation by voice, so it stays muted.
  @Test(
    "standby replaces listening only; every other phase and a muted microphone show as without it",
    arguments: [
      (RealtimeConversation.Phase.listening, false, false, Indicator.Transient?.none, Indicator?.some(.standby)),
      (.listening, true, false, nil, .standby),
      (.listening, false, false, .promptInField, .standby),
      (.listening, true, false, .sent, .standby),
      (.listening, false, true, nil, .muted),
      (.listening, true, true, nil, .muted),
      (.speaking, false, false, nil, .answering),
      (.thinking, false, false, nil, .thinking),
      (.checkingSession, false, false, nil, .checkingSession(seconds: 4)),
      (.connecting, false, false, nil, .connecting),
      (.ended(.dropped), false, false, nil, .ended(.dropped)),
      (.ended(.closed), false, false, nil, nil),
      (.idle, false, false, nil, nil),
    ])
  func makeStandby(
    phase: RealtimeConversation.Phase, hearing: Bool, muted: Bool, transient: Indicator.Transient?,
    expected: Indicator?
  ) {
    #expect(
      Indicator.make(
        phase: phase, hearing: hearing, muted: muted, transient: transient, closedBy: nil, checkingSeconds: 4,
        standby: true) == expected)
  }

  @Test("standby: “Czuwanie” in Polish, “Standing by” in English, a sentence no other running state has")
  func standbySentence() {
    #expect(UICopy.voiceAgentStatus(.standby) == "Czuwanie")
    #expect(L("voiceAgent.call.status.standby", language: .en) == "Standing by")
    let running = Self.otherStates.filter(\.isActive).map(UICopy.voiceAgentStatus)
    #expect(!running.contains(UICopy.voiceAgentStatus(.standby)))
  }

  // Catches a standby that puts anything above the screen or in the strip under the list header (the screen would
  // move while the conversation only waits) or loses the lit circle that ends the conversation.
  @Test("standby places like listening: the lit circle in the header, no strip, no notice")
  func standbyPlacement() throws {
    let content = try #require(VoiceAgentSessionsBarContent.make(isActive: true, indicator: .standby))
    #expect(content.running)
    #expect(
      VoiceAgentSessionsListHeader.make(content: content, action: .running)
        == VoiceAgentSessionsListHeader(trailing: .circle(.standby), strip: .none))
    #expect(VoiceAgentSessionsPlacement.sessionHeader.sessionHeaderCircle(content) == .standby)
    #expect(VoiceAgentSessionsPlacement.inboxHeader.inboxHeaderCircle(content) == .standby)
  }

  // Catches a standby circle whose still bars vanish on its fill or whose fill vanishes on the header, and a strip
  // sentence lost on its tint: the tone is `Palette.muted2` (`VoiceStatusView.color`), the bars `Palette.background`.
  @Test("standby tone: the bars ≥ 3:1 on the circle, the circle ≥ 3:1 on the header, the strip sentence ≥ 3:1")
  func standbyCircleContrast() {
    typealias RGB = TranscriptDim.RGB
    func ratio(_ ink: PaletteTokens.Pair, on ground: PaletteTokens.Pair) -> (dark: Double, light: Double) {
      (
        TranscriptDim.contrast(RGB(hex: ink.dark), RGB(hex: ground.dark)),
        TranscriptDim.contrast(RGB(hex: ink.light), RGB(hex: ground.light))
      )
    }
    let fill = PaletteTokens.muted2
    let bars = ratio(PaletteTokens.background, on: fill)
    #expect(bars.dark >= 3 && bars.light >= 3, "bars: \(bars)")
    for ground in [PaletteTokens.background, PaletteTokens.sidebar] {
      let circle = ratio(fill, on: ground)
      #expect(circle.dark >= 3 && circle.light >= 3, "circle on \(ground): \(circle)")
    }
    // The Inbox card's voice strip prints the state's sentence in its tone on the tone's own tint over `surface`
    // (15 pt semibold, large text: 3:1).
    let alpha = InboxVoiceStripState.tintAlpha
    let tint = PaletteTokens.Pair(
      dark: PaletteTokens.over(fill.dark, alpha: alpha, on: PaletteTokens.surface.dark),
      light: PaletteTokens.over(fill.light, alpha: alpha, on: PaletteTokens.surface.light))
    let strip = ratio(fill, on: tint)
    #expect(strip.dark >= 3 && strip.light >= 3, "strip sentence: \(strip)")
  }
}
