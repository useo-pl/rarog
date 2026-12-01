import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The switch of the conversation across sessions on the Voice Agent page and the loop across sessions: which text its
// consent page shows, which version the accept stores, and that turning the mode off removes both consents. Settings
// over preferences in memory, read again through a second `VoiceAgentSettings` to see what is stored.

extension VoiceAgentSettingsModelTests {
  /// The settings model over `preferences` with the voice agent's consent given.
  private func loopModel(_ preferences: VoiceAgentPreferences) -> VoiceAgentSettingsModel {
    let model = VoiceAgentSettingsModel(settings: VoiceAgentSettings(preferences: preferences))
    model.acceptConsent()
    return model
  }

  // Catches a server without the loop that gets the loop's text, or an accept there that grants the loop.
  @Test("a server without the loop: the mode's page keeps its text, and its accept runs the mode without the loop")
  func noLoopServerKeepsTheText() {
    let model = loopModel(.memory())
    model.toggleSessions(true, loopOffered: false)
    #expect(model.sessionsConsentShown)
    #expect(model.sessionsConsent().paragraphs == UICopy.voiceAgentSessionsConsentParagraphs())
    model.acceptSessionsConsent()
    #expect(model.sessionsIsOn && model.settings.sessionsAllowed && !model.settings.loopAllowed)
  }

  // Catches a page that asks for the loop without naming it, or an accept of the loop's text that stores the version
  // without the loop.
  @Test("a server with the loop: the mode's page names the loop, and its accept allows the loop on the device")
  func loopServerStoresTheLoopText() {
    let preferences = VoiceAgentPreferences.memory()
    let model = loopModel(preferences)
    model.toggleSessions(true, loopOffered: true)
    let paragraphs = model.sessionsConsent().paragraphs
    #expect(paragraphs == UICopy.voiceAgentSessionsConsentParagraphs(loop: true))
    #expect(
      paragraphs.count == UICopy.voiceAgentSessionsConsentParagraphs().count + 2, "reports and the open microphone")
    #expect(!model.settings.sessionsEnabled, "the page alone stores nothing")
    model.acceptSessionsConsent()
    #expect(!model.sessionsConsentShown && model.sessionsIsOn && model.settings.loopAllowed)
    let stored = VoiceAgentSettings(preferences: preferences)
    stored.acceptConsent()
    #expect(stored.loopAllowed, "the loop's consent is stored on the device")
  }

  // Catches a mode switched off that leaves the loop's consent behind, so turning the mode on again would skip the
  // question and run the loop.
  @Test("turning the mode off removes the mode's consent and the loop's; on again asks again")
  func modeOffRemovesBoth() {
    let preferences = VoiceAgentPreferences.memory()
    let model = loopModel(preferences)
    model.toggleSessions(true, loopOffered: true)
    model.acceptSessionsConsent()
    model.toggleSessions(false)
    #expect(!model.sessionsIsOn && !model.settings.sessionsEnabled && !model.settings.loopAllowed && model.isOn)
    let stored = VoiceAgentSettings(preferences: preferences)
    stored.acceptConsent()
    #expect(!stored.sessionsEnabled && !stored.loopAllowed, "both are gone from the device")
    model.toggleSessions(true, loopOffered: true)
    #expect(model.sessionsConsentShown)
  }
}
