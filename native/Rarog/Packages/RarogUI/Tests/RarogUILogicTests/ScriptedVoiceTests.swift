import Foundation
@testable import RarogUI
import Testing

// The scripts of the UI tests (Debug build): the dictation script and its English variant
// (`RAROG_UI_TEST_VOICE_SCRIPT=en`, for screenshots), and the voice agent hold in "Hearing you"
// (`RAROG_UI_TEST_VOICE_AGENT=hearing`). The environment comes in as a parameter, so the tests need no process
// variables. Owner: dictation and voice agent.

#if DEBUG
@Suite struct ScriptedVoiceTests {
  /// The text after the Soniox frames of a script: what the field shows mid-recording and after the end.
  private func field(_ frames: String...) -> String {
    frames.reduce(VoiceBuffers.empty) { buffers, frame in
      SonioxText.apply(buffers, SonioxReply.parse(frame)?.tokens ?? [])
    }.text
  }

  @Test func withoutTheVariableTheScriptStaysPolish() {
    let script = ScriptedVoice.script(environment: [:])
    #expect(script.systemPartial == "Dyktuję z")
    #expect(script.systemFinal == "Dyktuję z iPada.")
    #expect(field(script.partial) == "Dyktuję z")
    #expect(field(script.partial, script.tail) == "Dyktuję z iPada.")
  }

  @Test func englishScriptGivesAnEnglishSentenceOnBothRoutes() {
    let script = ScriptedVoice.script(environment: [ScriptedVoice.scriptKey: "en"])
    #expect(script.systemPartial == "Then do the same for the September export")
    #expect(script.systemFinal == "Then do the same for the September export.")
    #expect(field(script.partial) == script.systemPartial)
    #expect(field(script.partial, script.tail) == script.systemFinal)
  }

  @Test func otherValueOfTheVariableKeepsTheDefaultScript() {
    #expect(ScriptedVoice.script(environment: [ScriptedVoice.scriptKey: "de"]).systemFinal == "Dyktuję z iPada.")
  }

  /// `RAROG_UI_TEST_VOICE_TEXT`: the field grows pair by pair on both routes and ends with the sentence word for word,
  /// no full stop added; it wins over the script variable.
  @Test func textScriptDictatesTheSentenceWordForWord() throws {
    let sentence = "Also handle the broken rows from this screenshot"
    let script = ScriptedVoice.script(
      environment: [ScriptedVoice.textKey: sentence, ScriptedVoice.scriptKey: "en"])
    #expect(script.steps.count == 2)
    #expect((0...2).map(script.systemPartial(after:)) == [
      "Also handle the", "Also handle the broken rows", "Also handle the broken rows from this",
    ])
    #expect(script.systemFinal == sentence)
    #expect(field(script.partial) == "Also handle the")
    #expect(field(script.partial, script.steps[0], script.steps[1], script.tail) == sentence)
  }

  @Test func textScriptOfOneOrThreeWords() throws {
    let one = try #require(ScriptedVoice.script(text: "Hello"))
    #expect(one.systemPartial == "Hello")
    #expect(one.systemFinal == "Hello")
    let three = try #require(ScriptedVoice.script(text: "Say \"yes\" now"))
    #expect(three.steps.isEmpty)
    #expect(three.systemPartial == "Say \"yes\" now")
    #expect(three.systemFinal == "Say \"yes\" now")
    #expect(ScriptedVoice.script(text: "  ") == nil)
  }

  @Test func hypothesesComeAfterThreeFramesThenEveryStep() {
    let due = (1...20).compactMap { frames in
      ScriptedVoice.hypothesisIndex(afterFrames: frames, steps: 2).map { "\(frames):\($0)" }
    }
    let step = ScriptedVoice.stepFrames
    #expect(due == ["3:0", "\(3 + step):1", "\(3 + 2 * step):2"])
  }

  @Test func microphoneLevelsRiseAndFallOnlyWithATextScript() {
    #expect(ScriptedVoice.levels(environment: [:]) == [0.3])
    let speech = ScriptedVoice.levels(environment: [ScriptedVoice.textKey: "Two words"])
    #expect(Set(speech).count > 3)
    // Every frame stays speech for the recorder, never silence.
    #expect(speech.allSatisfy { $0 >= 0.05 && $0 <= 0.34 })
  }

  @Test func voiceAgentSpeechEndsUnlessHeldInHearing() {
    let key = ScriptedVoiceAgent.environmentKey
    #expect(ScriptedVoiceAgent.speechEnd(environment: [key: "1"]).isFinite)
    #expect(ScriptedVoiceAgent.speechEnd(environment: [key: "hearing"]) == .infinity)
  }
}
#endif
