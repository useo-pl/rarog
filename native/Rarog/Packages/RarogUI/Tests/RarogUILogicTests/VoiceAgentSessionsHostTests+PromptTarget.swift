import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The app names the target of a shown prompt (`VoiceAgentSessionsHost+Prompt.swift`, the port's `sayBeforeAnswer`):
// with the loop, the answer after a successful `show_prompt` starts with the app's sentence that names the session and
// its project as the card shows them, read by Soniox before the model's question; without the loop there is none.
// While the prompt waits, the sentence comes back in the next answer until it played out whole, and a yes counts only
// after it (`VoiceAgentSessionsHost+PromptSend.swift`). The route runs over the real core (`VoiceAgentSession`,
// `RealtimeConversation`) on `VoiceAgentFakeDevice`. Samples: `VoiceAgentSessionsHostTests`. All session data is
// synthetic. Owner: voice agent.

private let promptText = "Run the login tests."
private let question = "Shall I send it?"

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// Alpha and Birch in the project orbit, waiting for input, both in the catalog.
@MainActor
private func twoSessions(_ backend: FakeVoiceAgentBackend) {
  backend.state = appState([session("id-a", label: "Alpha"), session("id-b", label: "Birch")])
  backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-b")])
}

/// A conversation across sessions over the real core on the device fakes, with or without the loop.
@MainActor
private final class TargetRig {
  let backend = FakeVoiceAgentBackend()
  let device = VoiceAgentFakeDevice()
  private(set) var host: VoiceAgentSessionsHost!
  private(set) var conversation: VoiceAgentSession!

  init(loop: Bool) {
    twoSessions(backend)
    host = VoiceAgentSessionsHost(
      backend: backend, sonioxAllowed: true, loop: loop, now: { Sample.now }, scheduler: ManualScheduler())
    conversation = VoiceAgentSession(
      host: host, backend: backend, dependencies: { [unowned self] in self.device.dependencies($0) })
    host.requestEndCheck = { [unowned self] in self.conversation.observe() }
  }

  func ready() async {
    #expect(await host.prepare() == nil)
    conversation.start()
    await device.ready(conversation)
  }

  /// The user asks, `r1` shows the prompt for Alpha and is over, 1000 ms of microphone audio place the show's mark,
  /// and the answer after the result (`r1f`) speaks the model's question in its item `m-r1`.
  func shownAndAsked() async throws {
    let socket = device.socket
    device.utterance("in-r1")
    socket.reply(RealtimeSample.created("r1"))
    socket.reply(
      RealtimeSample.call(
        "r1", id: "c-r1", name: "show_prompt", arguments: #"{"handle":"s1","text":"\#(promptText)"}"#))
    socket.reply(RealtimeSample.done("r1"))
    #expect(await eventually { device.outputs.count == 1 })
    try device.input(milliseconds: 1000)
    socket.reply(RealtimeSample.created("r1f"))
    socket.reply(RealtimeSample.textDelta("r1f", item: "m-r1", question))
  }

  /// Stream ids Soniox was asked to start, in order.
  var streams: [String] { SpeechSample.streams(device.speechSocket) }

  /// The text sent to Soniox on `stream`, joined.
  func text(_ stream: String) -> String {
    device.speechSocket.texts.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
      .filter { $0["stream_id"] as? String == stream }.compactMap { $0["text"] as? String }.joined()
  }

  /// Every frame sent to OpenAI, as text, without microphone audio.
  var openAITexts: [String] { device.socket.texts.filter { !$0.contains("input_audio_buffer.append") } }

  /// The user speaks over what plays, past the noise window, in the utterance `in-<response>` that began at `startMs`
  /// on the input axis; the cut `answer` is over, and `response`, the utterance's answer, calls `name`. Returns the
  /// call's output.
  func spokenOver(startMs: Int, answer: String, then response: String, calls name: String, arguments: String = "{}")
    async -> String?
  {
    let socket = device.socket
    let item = "in-\(response)"
    socket.reply(
      SpeechSample.encoded(["type": "input_audio_buffer.speech_started", "item_id": item, "audio_start_ms": startMs]))
    device.scheduler.advance(RealtimeBargeIn.window)
    socket.reply(SpeechSample.encoded(["type": "input_audio_buffer.speech_stopped", "item_id": item]))
    socket.reply(RealtimeSample.committed(item))
    device.scheduler.advance(RealtimeTurnGrace.seconds)
    socket.reply(RealtimeSample.done(answer))
    let before = device.outputs.count
    socket.reply(RealtimeSample.created(response))
    socket.reply(RealtimeSample.call(response, id: "c-\(response)", name: name, arguments: arguments))
    socket.reply(RealtimeSample.done(response))
    guard await eventually({ device.outputs.count == before + 1 }) else { return nil }
    return device.outputs.last
  }

  /// The answer after the last tool result, `response`, speaks `text` in its item `m-<response>`.
  func answers(_ response: String, _ text: String) {
    device.socket.reply(RealtimeSample.created(response))
    device.socket.reply(RealtimeSample.textDelta(response, item: "m-\(response)", text))
  }

  /// Soniox speaks the app's sentence on `stream` (200 ms, synthesized), the model's question follows on the next
  /// stream, and the playback passes the sentence's end; the next microphone buffer is captured after it.
  func targetPlayedOut(_ stream: String) throws {
    let start = device.audio.playedSamples
    device.speechSocket.reply(SpeechSample.audio(stream, Data(count: 9600)))
    device.speechSocket.reply(SpeechSample.terminated(stream))
    let question = try #require(streams.last)
    #expect(question != stream)
    device.speechSocket.reply(SpeechSample.audio(question, Data(count: 96_000)))
    device.audio.playedSamples = start + 7200
    try device.input(milliseconds: 100)
  }
}

/// A port that takes every call and records the sentences armed before an answer.
@MainActor
private final class TargetPort: VoiceAgentConversationPort {
  private(set) var leads: [(text: String, response: String, holds: @MainActor () -> Bool)] = []

  var atThreadBoundary: Bool { false }
  func orderByApp(_ text: String, id: String?, reportOn name: String?) -> Bool { false }
  func noteByApp(_ text: String, id: String?) -> Bool { true }
  func sayByApp(_ text: String) -> Bool { false }
  func deleteItems(_ ids: [String]) -> Bool { true }
  func cue(_ cue: RealtimeCue) -> Bool { true }
  func setStandby(_ on: Bool) -> Bool { true }

  func sayBeforeAnswer(_ text: String, after response: String, while holds: @escaping @MainActor () -> Bool) -> Bool {
    leads.append((text, response, holds))
    return true
  }
}

/// `show_prompt` for `handle` in `response`, as the conversation calls it; returns its result.
@MainActor
@discardableResult
private func show(_ host: VoiceAgentSessionsHost, _ handle: String, _ text: String, response: String) async -> String {
  let arguments = #"{"handle":"\#(handle)","text":"\#(text)"}"#
  guard let spec = host.content().tools.first(where: { $0.name == VoiceAgentSessionsTool.showPrompt.rawValue }),
    case let .workAtTurn(_, work) = spec.action(arguments)
  else {
    Issue.record("show_prompt is no work at the call's moment")
    return ""
  }
  return await work(RealtimeToolTurn(response: response, utterances: 1))
}

extension VoiceAgentSessionsHostTests {
  // Catches a sentence armed for the wrong response, one that names another session, and one that still speaks after
  // its prompt was replaced or dropped.
  @Test("the loop arms the target after the show's response; it stops holding once the prompt is replaced or dropped")
  func promptTargetArmed() async {
    let backend = FakeVoiceAgentBackend()
    twoSessions(backend)
    let host = VoiceAgentSessionsHost(
      backend: backend, sonioxAllowed: true, loop: true, now: { Sample.now }, scheduler: ManualScheduler())
    #expect(await host.prepare() == nil)
    let port = TargetPort()
    host.attach(port: port)
    await show(host, "s1", promptText, response: "r1")
    #expect(port.leads.map(\.response) == ["r1"])
    #expect(port.leads.map(\.text) == [UICopy.voiceAgentSessionsPromptTarget(project: "orbit", name: "Alpha")])
    #expect(port.leads.first?.holds() == true)
    await show(host, "s2", promptText, response: "r2")
    #expect(port.leads.map(\.text).last == UICopy.voiceAgentSessionsPromptTarget(project: "orbit", name: "Birch"))
    #expect(port.leads.map { $0.holds() } == [false, true], "a new show replaces the prompt")
    await show(host, "s9", promptText, response: "r3")
    #expect(port.leads.count == 2, "a refused show arms nothing")
    #expect(port.leads.map { $0.holds() } == [false, false], "a refused show drops the waiting prompt")
  }

  // Catches a loop that never names the prompt's target aloud, a sentence after the model's question or with another
  // session than the card's, and a sentence without the loop.
  @Test("after a shown prompt the app names its session and project first, then the model asks; only with the loop",
    arguments: [true, false])
  func promptTargetSpokenFirst(loop: Bool) async throws {
    let rig = TargetRig(loop: loop)
    await rig.ready()
    try await rig.shownAndAsked()
    let shown = try #require(rig.host.prompts.shown)
    #expect(shown == VoiceAgentShownPrompt(project: "orbit", name: "Alpha", text: promptText))
    let result = RealtimeConversation.toolResult(
      loop
        ? VoiceAgentLoopText.shownResult(name: "Alpha", project: "orbit")
        : VoiceAgentPromptText.shown(project: "orbit", name: "Alpha"))
    #expect(rig.device.outputs.first == result, "with the sentence the result tells the model not to name the session")
    let target = UICopy.voiceAgentSessionsPromptTarget(project: shown.project, name: shown.name)
    let first = try #require(rig.streams.first)
    guard loop else {
      #expect(rig.text(first) == question && rig.streams.count == 1, "without the loop the model speaks alone")
      return
    }
    #expect(rig.text(first) == target)
    rig.device.speechSocket.reply(SpeechSample.audio(first, Data(count: 9600)))
    rig.device.speechSocket.reply(SpeechSample.terminated(first))
    let second = try #require(rig.streams.last)
    #expect(second != first && rig.text(second) == question)
    #expect(!rig.openAITexts.contains { $0.contains(target) }, "nothing of the sentence goes to OpenAI")
  }

  // Catches a yes spoken over the app's sentence that sends the prompt before the user heard its target, a sentence
  // that never comes back after that cut, and a refusal that stays once the sentence played out whole.
  @Test("a yes over the app's sentence sends nothing; the next answer opens with it, and a yes after it sends")
  func promptTargetSpokenOver() async throws {
    let rig = TargetRig(loop: true)
    await rig.ready()
    try await rig.shownAndAsked()
    let first = try #require(rig.streams.first)
    let target = UICopy.voiceAgentSessionsPromptTarget(project: "orbit", name: "Alpha")
    #expect(rig.text(first) == target)
    rig.device.speechSocket.reply(SpeechSample.audio(first, Data(count: 96_000)))
    rig.device.audio.playedSamples = 2400
    let cuts = rig.host.discussion.cuts
    let refused = await rig.spokenOver(startMs: 5000, answer: "r1f", then: "r2", calls: "send_prompt")
    #expect(rig.host.discussion.cuts == cuts + 1, "the answer is cut")
    #expect(rig.streams.count == 1, "the model's question never plays")
    #expect(refused == RealtimeConversation.toolError(VoiceAgentPromptText.notConfirmed))
    #expect(rig.backend.sends.isEmpty)
    #expect(rig.backend.traces.contains("voice-agent: send refused (target-unheard)"), "\(rig.backend.traces)")
    #expect(rig.host.prompts.shown != nil, "the prompt still waits")
    // The answer after the refusal opens with the sentence again; it plays out whole, and a yes after it sends.
    rig.device.speechSocket.reply(SpeechSample.terminated(first))
    rig.answers("r2f", question)
    let again = try #require(rig.streams.last)
    #expect(again != first && rig.text(again) == target)
    try rig.targetPlayedOut(again)
    let sent = await rig.spokenOver(startMs: 9000, answer: "r2f", then: "r3", calls: "send_prompt")
    #expect(sent == RealtimeConversation.toolResult(VoiceAgentPromptText.sent))
    #expect(rig.backend.sends.count == 1)
  }

  // Catches a send that waits for a sentence that played out whole or that was never armed.
  @Test(
    "after the whole sentence, or with no sentence without the loop, a yes over the question sends",
    arguments: [true, false])
  func promptTargetHeardThenYes(loop: Bool) async throws {
    let rig = TargetRig(loop: loop)
    await rig.ready()
    try await rig.shownAndAsked()
    let first = try #require(rig.streams.first)
    if loop {
      try rig.targetPlayedOut(first)
    } else {
      rig.device.speechSocket.reply(SpeechSample.audio(first, Data(count: 96_000)))
      rig.device.audio.playedSamples = 2400
    }
    let sent = await rig.spokenOver(startMs: 5000, answer: "r1f", then: "r2", calls: "send_prompt")
    #expect(sent == RealtimeConversation.toolResult(VoiceAgentPromptText.sent))
    #expect(rig.backend.sends.count == 1)
    #expect(!rig.backend.traces.contains("voice-agent: send refused (target-unheard)"))
  }

  // Catches the sentence of a replaced or sent prompt that comes back, and a second sentence armed next to the newer
  // one.
  @Test("a replaced prompt's sentence does not come back, the newer one's leads instead; a sent prompt's never")
  func promptTargetReplacedAndSent() async throws {
    let rig = TargetRig(loop: true)
    await rig.ready()
    try await rig.shownAndAsked()
    let first = try #require(rig.streams.first)
    rig.device.speechSocket.reply(SpeechSample.audio(first, Data(count: 96_000)))
    rig.device.audio.playedSamples = 2400
    let alpha = UICopy.voiceAgentSessionsPromptTarget(project: "orbit", name: "Alpha")
    let birch = UICopy.voiceAgentSessionsPromptTarget(project: "orbit", name: "Birch")
    let shown = await rig.spokenOver(
      startMs: 5000, answer: "r1f", then: "r2", calls: "show_prompt",
      arguments: #"{"handle":"s2","text":"\#(promptText)"}"#)
    #expect(shown == RealtimeConversation.toolResult(VoiceAgentLoopText.shownResult(name: "Birch", project: "orbit")))
    rig.device.speechSocket.reply(SpeechSample.terminated(first))
    rig.answers("r2f", question)
    let next = try #require(rig.streams.last)
    #expect(rig.text(next) == birch)
    #expect(rig.streams.dropFirst().allSatisfy { rig.text($0) != alpha }, "Alpha's sentence never comes back")
    try rig.targetPlayedOut(next)
    let asked = try #require(rig.streams.last)
    let sent = await rig.spokenOver(startMs: 9000, answer: "r2f", then: "r3", calls: "send_prompt")
    #expect(sent == RealtimeConversation.toolResult(VoiceAgentPromptText.sent))
    #expect(rig.backend.sends.map(\.sessionId) == ["id-b"])
    rig.device.speechSocket.reply(SpeechSample.terminated(asked))
    rig.answers("r3f", "Sent.")
    #expect(rig.text(try #require(rig.streams.last)) == "Sent.", "nothing leads the answer after the send")
    #expect(rig.streams.filter { rig.text($0) == birch }.count == 1)
  }
}
