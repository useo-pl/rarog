import Foundation
@testable import RarogUI
import Testing

// `session.update` of the voice conversation without captions: no transcription model, English tool names and
// argument fields, the prompt tool writes into the message field; the speaking rules once per host role, and the
// show result asks for one sentence about the prompt. Owner: voice agent.

@Suite("voice conversation: session.update and tools")
struct RealtimeInstructionsTests {
  @Test("session.update has no transcription: the app shows no captions and pays for no transcription model")
  func noTranscription() throws {
    let session = RealtimeInstructions.session(instructions: "x", tools: RealtimeInstructions.tools())
    let audio = try #require(session["audio"] as? [String: Any])
    let input = try #require(audio["input"] as? [String: Any])
    #expect(input["transcription"] == nil)
    #expect(input["turn_detection"] != nil)
    let encoded = RealtimeClientEvent.sessionUpdate(instructions: "x", tools: RealtimeInstructions.tools())
    #expect(!encoded.contains("transcription") && !encoded.contains("gpt-transcribe"))
  }

  @Test("Soniox speaks: text output only, no output audio and no OpenAI voice; microphone input, VAD and tools")
  func textSession() throws {
    let session = RealtimeInstructions.session(instructions: "x", tools: RealtimeInstructions.tools())
    #expect(session["output_modalities"] as? [String] == ["text"])
    let audio = try #require(session["audio"] as? [String: Any])
    #expect(audio["output"] == nil)
    #expect((audio["input"] as? [String: Any])?["turn_detection"] != nil)
    #expect((session["tools"] as? [[String: Any]])?.count == 3)
    #expect(!RealtimeClientEvent.sessionUpdate(instructions: "x", tools: RealtimeInstructions.tools()).contains(#""voice""#))
  }

  @Test("noise: OpenAI filters far-field noise before the VAD, and the VAD cancels no response (the app cuts)")
  func noiseAndCut() throws {
    let session = RealtimeInstructions.session(instructions: "x", tools: RealtimeInstructions.tools())
    let audio = try #require(session["audio"] as? [String: Any])
    let input = try #require(audio["input"] as? [String: Any])
    let noise = try #require(input["noise_reduction"] as? [String: Any])
    #expect(noise["type"] as? String == "far_field")
    let vad = try #require(input["turn_detection"] as? [String: Any])
    #expect(vad["interrupt_response"] as? Bool == false)
  }

  @Test("tool names and argument fields are English")
  func englishTools() throws {
    let tools = RealtimeInstructions.tools()
    #expect(tools.compactMap { $0["name"] as? String } == ["ask_session", "show_prompt", "send_prompt"])
    let fields = tools.map { tool -> [String] in
      let parameters = tool["parameters"] as? [String: Any]
      return ((parameters?["properties"] as? [String: Any])?.keys).map { Array($0) } ?? []
    }
    #expect(fields == [["question"], ["text"], []])
    let show = try #require(tools[1]["description"] as? String)
    #expect(show.contains("message field"))
    #expect(RealtimeInstructions.role().contains("ask_session") && RealtimeInstructions.role().contains("show_prompt"))
  }

  @Test("the role and the send tool say a send takes the whole message field, and the model says what else goes")
  func sendTakesTheField() throws {
    let role = RealtimeInstructions.role()
    #expect(role.contains("whole message field"))
    #expect(role.contains("with what else a send takes, then ask one clear question"))
    #expect(!role.contains("replaces the previous one"))
    let tools = RealtimeInstructions.tools()
    let send = try #require(tools[2]["description"] as? String)
    #expect(send.contains("whole message field") && send.contains("same as the send button"))
    let show = try #require(tools[1]["description"] as? String)
    #expect(show.contains("under the user's text"))
  }

  // Catches a host whose role keeps the old "1–3 short sentences" rule beside or instead of the shared speaking
  // rules.
  @Test("the speaking rules stand once in every host's role, and none has a 1–3 sentence rule")
  func speakingRulesOnce() {
    func count(_ role: String) -> Int { role.components(separatedBy: RealtimeInstructions.speakingRules).count - 1 }
    let roles = [
      RealtimeInstructions.role(), RealtimeInstructions.role(.inboxReply), RealtimeInstructions.sessionsRole(),
    ]
    for role in roles {
      #expect(count(role) == 1)
      #expect(!role.contains("1–3"))
    }
  }

  // Catches a role across sessions that keeps its own prompt text instead of the bar's prompt rules, or has both.
  @Test("the role across sessions carries the bar's prompt rules exactly once")
  func barPromptRulesOnce() {
    let role = RealtimeInstructions.sessionsRole()
    #expect(role.components(separatedBy: RealtimeInstructions.promptRules(.bar)).count - 1 == 1)
  }

  // Catches a show result that tells the model to read the prompt aloud, so the user hears the whole prompt again
  // instead of one sentence and the question.
  @Test("the show result asks for ONE sentence about the prompt and the question, the full text only on request")
  func shownTextOneSentence() {
    let placements: [RealtimePromptPlacement] = [
      .alone, .underUserText, .replacedAlone, .replacedUnderUserText, .underEditedPrompt,
    ]
    for placement in placements {
      for attachments in [false, true] {
        let text = VoiceAgentToolText.shownText(RealtimePromptShown(placement: placement, attachments: attachments))
        #expect(text.contains("In ONE sentence say what the prompt asks"), "\(text)")
        #expect(text.contains("then ask whether to send it"), "\(text)")
        #expect(!text.contains("Read the prompt aloud"), "\(text)")
        #expect(text.contains("read it only when the user asks to hear it"), "\(text)")
      }
    }
  }

  // Catches the word that makes the model put the conversation on standby on a question starting with "Poczekaj"
  // ("wait, what about …"): stand_by only ends an exchange.
  @Test("the stand_by description and the role lines about stand_by never say wait")
  func standByWithoutWait() {
    let lines = VoiceAgentLoopText.sessionUpdates.split(separator: "\n")
      .filter { $0.contains(VoiceAgentLoopText.standByName) }.map(String.init)
    #expect(lines.count == 2)
    for text in lines + [VoiceAgentLoopText.standByDescription] {
      #expect(text.range(of: "wait", options: .caseInsensitive) == nil, "\(text)")
    }
  }

  @Test("prompts and answers after English tool results stay in the language the user speaks")
  func languageHolds() throws {
    let role = RealtimeInstructions.role()
    #expect(role.contains("Write prompts for the agent in that language too"))
    #expect(role.contains("Tool results are in English"))
    let tools = RealtimeInstructions.tools()
    let show = try #require(tools[1]["parameters"] as? [String: Any])
    let text = try #require((show["properties"] as? [String: Any])?["text"] as? [String: Any])
    #expect((text["description"] as? String)?.contains("in the language the user speaks") == true)
  }
}
