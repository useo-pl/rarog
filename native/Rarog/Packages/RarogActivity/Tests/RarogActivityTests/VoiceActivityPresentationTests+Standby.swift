import Foundation
@testable import RarogActivity
import Testing

// A voice conversation standing by on the voice Live Activity: the tile is the one place outside VoiceOver where the
// state has a word, so it names it, in a tone and with a glyph of its own, and keeps the End button.

extension VoiceActivityPresentationTests {
  // Catches a standby tile that reads as listening (the user would think the agent hears every word), as a waiting
  // or failed state, or that loses End while the conversation stays open.
  @Test("standby: its own word, tone and glyph, End, and the subject of the conversation")
  func standby() {
    let standby = VoiceActivityPresentation(Self.state(.conversation, .standby, .allSessions))
    #expect(standby.phaseWord == "Czuwanie")
    #expect(L("voiceActivity.phase.standby", language: .en) == "Standing by")
    #expect(standby.tint == LiveActivityPalette.quietPair.dark)
    for phase in State.Phase.allCases where phase != .standby {
      let other = VoiceActivityPresentation(Self.state(Self.kind(of: phase), phase))
      // The asleep tile shares the quiet tone (nothing records); its word, glyph and Resume tell it apart.
      if phase != .asleep { #expect(other.tint != standby.tint, "\(phase)") }
      #expect(other.symbol != standby.symbol, "\(phase)")
    }
    #expect(standby.controls == .end)
    #expect(standby.subjectLine == L("voiceActivity.subject.allSessions"))
    #expect(
      standby.spoken
        == LiveActivityPresentation.list(
          [standby.kindWord, standby.phaseWord, L("voiceActivity.subject.allSessions")], .comma))
  }
}
