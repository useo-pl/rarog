import Foundation
import RarogContract
@testable import RarogCore
import Testing

// The consent of the loop across sessions in the voice agent settings: which stored text of the mode's consent lets the
// mode run and which lets the loop run, and `AppState.loopOn` reading that consent. Scratch `UserDefaults` per test.

extension VoiceAgentSettingsTests {
  private func loopSettings(_ scratch: ScratchDefaults) -> VoiceAgentSettings {
    VoiceAgentSettings(preferences: VoiceAgentPreferences(defaults: scratch.defaults))
  }

  // Catches a stored text that grants the loop although it never named it (the version without the loop, an unknown
  // number), or a consent to the loop's text that no longer lets the mode run.
  @Test(
    "the stored text of the mode's consent at launch: without the loop runs the mode alone, with it both, others none",
    arguments: [(1, true, false), (2, true, true), (0, false, false), (3, false, false)])
  func storedTextAtLaunch(version: Int, mode: Bool, loop: Bool) {
    let scratch = ScratchDefaults()
    scratch.defaults.set(version, forKey: VoiceAgentPreferences.sessionsConsentKey)
    let settings = loopSettings(scratch)
    settings.acceptConsent()
    #expect(settings.sessionsAllowed == mode)
    #expect(settings.loopAllowed == loop)
  }

  // Catches the loop running while the voice agent is off, or a voice agent turned off that takes the loop's consent
  // with it.
  @Test("the loop needs the voice agent on; turning the voice agent off keeps the loop's consent stored")
  func loopNeedsTheVoiceAgent() {
    let scratch = ScratchDefaults()
    let settings = loopSettings(scratch)
    settings.acceptLoopConsent()
    #expect(!settings.loopAllowed && settings.sessionsEnabled, "the voice agent's consent is missing")
    settings.acceptConsent()
    #expect(settings.loopAllowed)
    settings.disable()
    #expect(!settings.loopAllowed && settings.sessionsEnabled)
    settings.acceptConsent()
    #expect(loopSettings(scratch).loopAllowed, "the loop's consent is stored on the device")
  }

  // Catches a withdrawal that leaves the loop's consent behind.
  @Test("withdrawing the mode's consent removes the loop's too, also on the device")
  func withdrawRemovesBoth() {
    let scratch = ScratchDefaults()
    let settings = loopSettings(scratch)
    settings.acceptConsent()
    settings.acceptLoopConsent()
    settings.withdrawSessionsConsent()
    #expect(!settings.sessionsEnabled && !settings.loopAllowed)
    #expect(scratch.defaults.object(forKey: VoiceAgentPreferences.sessionsConsentKey) == nil)
    #expect(!loopSettings(scratch).sessionsEnabled)
  }

  // Catches a reader of the loop that follows the server's switch alone.
  @Test("`loopOn`: the server offers the loop and the loop's consent is given; either missing reads as off")
  func loopOnReadsTheConsent() throws {
    var offered = AppState(clientBuild: 7)
    offered.capabilities = Capabilities(
      try JSONDecoder().decode(
        VersionInfo.self,
        from: Data(
          #"{"version":"1","protocolVersion":3,"serverStartId":"s","companionEnabled":true,"companionSpeech":true,"companionSessions":true,"companionLoop":true,"capabilities":["companion-sessions","companion-loop"]}"#
            .utf8)))
    let scratch = ScratchDefaults()
    let settings = loopSettings(scratch)
    settings.acceptConsent()
    settings.acceptSessionsConsent()
    #expect(!offered.loopOn(sonioxAllowed: true, loopAllowed: settings.loopAllowed), "the text without the loop")
    settings.acceptLoopConsent()
    #expect(offered.loopOn(sonioxAllowed: true, loopAllowed: settings.loopAllowed))
    #expect(!AppState(clientBuild: 7).loopOn(sonioxAllowed: true, loopAllowed: true), "no answer from the server")
  }
}
