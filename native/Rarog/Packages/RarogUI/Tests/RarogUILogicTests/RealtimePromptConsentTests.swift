import Foundation
@testable import RarogUI
import Testing

// The consent of a spoken send of a shown prompt on the session screen: only a clear word in an utterance that began
// after the prompt was shown sends it, never one begun before the show, a noise, a word that a sound over the answer
// followed, or the same word again after an attempt that sent nothing. The rule alone (`RealtimePromptConsent`) first:
// the order of its refusals. Fakes: `RealtimeHarness` and the input helpers of
// `RealtimeConversationTests+InputMark.swift`. Owner: voice agent.

private typealias Harness = RealtimeHarness

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

@MainActor
extension RealtimeHarness {
  /// The user's request, then `show_prompt` in `r1` with its result delivered; nothing captured after the show yet.
  fileprivate func promptShown() async {
    await ready()
    utterance()
    try? input(milliseconds: 1000)
    socket.reply(RealtimeSample.created("r1"))
    socket.reply(RealtimeSample.call("r1", id: "c1", name: "show_prompt", arguments: #"{"text":"Run the tests"}"#))
    socket.reply(RealtimeSample.done("r1"))
    #expect(await eventually { !outputs("c1").isEmpty })
  }

  /// 200 ms of microphone audio captured 0.2 s after the show: the show's mark lies after it, at 1200 ms.
  fileprivate func audioAfterShow() throws {
    scheduler.advance(0.2)
    try input(milliseconds: 200)
  }

  /// Response `response` calls `send_prompt` as `call` and is over; the result the model hears.
  fileprivate func sendCall(_ response: String, call: String) async -> String {
    socket.reply(RealtimeSample.created(response))
    socket.reply(RealtimeSample.call(response, id: call, name: "send_prompt"))
    socket.reply(RealtimeSample.done(response))
    _ = await eventually { !outputs(call).isEmpty }
    return outputs(call).first ?? ""
  }

  /// Over the answer `response`, which plays: a short sound the app takes for noise, and its dropped `committed`.
  fileprivate func noiseOver(_ response: String, startMs: Int) {
    say(response, item: "m-\(response)", pcm: Data(count: 96_000))
    socket.reply(
      SpeechSample.encoded([
        "type": "input_audio_buffer.speech_started", "item_id": "in-noise", "audio_start_ms": startMs,
      ]))
    scheduler.advance(0.2)
    socket.reply(SpeechSample.encoded(["type": "input_audio_buffer.speech_stopped", "item_id": "in-noise"]))
    socket.reply(RealtimeSample.committed("in-noise"))
  }

  /// The answer `response` that ``noiseOver(_:startMs:)`` played is over: its synthesis ended and the queue drained.
  fileprivate func answerOver(_ response: String) throws {
    let stream = try #require(streamOf["m-\(response)"])
    speechSocket.reply(SpeechSample.terminated(stream))
    audio.playedSamples = audio.queuedSamples
    try #require(audio.handlers).drained()
  }
}

@MainActor
@Suite("voice conversation: consent of a spoken send of a shown prompt")
struct RealtimePromptConsentTests {
  // MARK: The rule alone

  @Test("the rule: no prompt, then the same response before any other doubt, then no utterance after the mark")
  func ruleFirstRefusals() {
    var consent = RealtimePromptConsent()
    let yes = RealtimeToolTurn(response: "r2", utterances: 2, utteranceAfterMark: true)
    #expect(consent.refusal(for: yes) == .noPrompt)
    consent.shown(response: "r1")
    consent.sound(atUtterances: 2)
    // The show's own response is refused even with an utterance after the mark and a sound at its count.
    let inShow = RealtimeToolTurn(response: "r1", utterances: 2, utteranceAfterMark: true)
    #expect(consent.refusal(for: inShow) == .sameResponse)
    #expect(consent.refusal(for: RealtimeToolTurn(response: "r2", utterances: 2)) == .notConfirmed)
  }

  @Test("the rule: an attempt needs a new utterance before the sound is asked, and a sound counts at its own count")
  func ruleAttemptAndSound() {
    var consent = RealtimePromptConsent()
    consent.shown(response: "r1")
    let yes = RealtimeToolTurn(response: "r2", utterances: 2, utteranceAfterMark: true)
    #expect(consent.refusal(for: yes) == nil)
    consent.attempted(utterances: 2)
    consent.sound(atUtterances: 2)
    #expect(consent.refusal(for: yes) == .noNewUtterance)
    let next = RealtimeToolTurn(response: "r3", utterances: 3, utteranceAfterMark: true)
    #expect(consent.refusal(for: next) == nil)
    consent.sound(atUtterances: 3)
    #expect(consent.refusal(for: next) == .sound)
    #expect(consent.soundAfter(utterances: 3) && !consent.soundAfter(utterances: 4))
    #expect(consent.refusal(for: RealtimeToolTurn(response: "r4", utterances: 4, utteranceAfterMark: true)) == nil)
  }

  @Test("the rule: a new show clears the attempt made for the earlier prompt")
  func ruleShowClearsAttempt() {
    var consent = RealtimePromptConsent()
    consent.shown(response: "r1")
    consent.attempted(utterances: 2)
    let yes = RealtimeToolTurn(response: "r3", utterances: 2, utteranceAfterMark: true)
    #expect(consent.refusal(for: yes) == .noNewUtterance)
    consent.shown(response: "r2")
    #expect(consent.refusal(for: yes) == nil)
  }

  // MARK: In the conversation

  @Test("send_prompt in the show's own response: same-response in client.log, nothing sent")
  func sameResponseLogged() async throws {
    let h = Harness()
    await h.ready()
    h.utterance()
    h.socket.reply(RealtimeSample.created("r1"))
    h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "show_prompt", arguments: #"{"text":"Run the tests"}"#))
    h.socket.reply(RealtimeSample.call("r1", id: "c2", name: "send_prompt"))
    h.socket.reply(RealtimeSample.done("r1"))
    #expect(await eventually { !h.outputs("c2").isEmpty })
    #expect(h.diagnostics.contains(.sendRefused(.sameResponse)))
    let line = RealtimeConversation.Diagnostic.sendRefused(.sameResponse).traceLine
    #expect(line == "voice-agent: send refused (same-response)")
    #expect(h.sentVersions.isEmpty)
  }

  @Test("a yes begun after the show sends the prompt once")
  func yesAfterShowSends() async throws {
    let h = Harness()
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    #expect(await h.sendCall("r2", call: "c2") == "sent")
    #expect(h.sentVersions == [1])
  }

  @Test("an utterance begun before the show and closed after it is no yes: nothing sent")
  func utteranceBegunBeforeShow() async throws {
    // Bug caught: speech that started before the prompt existed, whose events reach the app only after the show,
    // opens the send.
    let h = Harness()
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 900)
    let output = await h.sendCall("r2", call: "c2")
    #expect(output.contains("not confirmed yet"), "\(output)")
    #expect(h.sentVersions.isEmpty)
  }

  @Test("noise after the show, then send_prompt from a later answer: not confirmed, nothing sent")
  func noiseAfterShow() async throws {
    let h = Harness()
    await h.promptShown()
    try h.audioAfterShow()
    h.socket.reply(RealtimeSample.created("r1f"))
    h.noiseOver("r1f", startMs: 1300)
    #expect(h.diagnostics.contains(.noiseIgnored))
    h.socket.reply(RealtimeSample.call("r1f", id: "c2", name: "send_prompt"))
    h.socket.reply(RealtimeSample.done("r1f"))
    #expect(await eventually { !h.outputs("c2").isEmpty })
    #expect(h.outputs("c2").first?.contains("not confirmed yet") == true)
    #expect(h.sentVersions.isEmpty)
  }

  @Test("a sound over the answer after the user's last word: nothing sent until a new utterance")
  func soundAfterLastWord() async throws {
    // Bug caught: a short "no" the app took for noise over "sending it" lets the send go on the earlier yes.
    let h = Harness()
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    h.socket.reply(RealtimeSample.created("r2"))
    h.noiseOver("r2", startMs: 1500)
    h.socket.reply(RealtimeSample.call("r2", id: "c2", name: "send_prompt"))
    h.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { !h.outputs("c2").isEmpty })
    #expect(h.outputs("c2").first?.contains("sound") == true, "\(h.outputs("c2"))")
    #expect(h.sentVersions.isEmpty)
    try h.answerOver("r2")
    h.answered("r2f")
    h.utterance("in3", startMs: 2000)
    #expect(await h.sendCall("r3", call: "c3") == "sent")
    #expect(h.sentVersions == [1])
  }

  @Test("a send that left the prompt in the field: a repeat needs a new utterance")
  func attemptNeedsNewUtterance() async throws {
    // Bug caught: the model repeats send_prompt on the same yes after a send that did not go through ("confirm
    // again"), with no new word of the user.
    let h = Harness()
    h.sendReply = { #"{"error":"Attachments are still loading."}"# }
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    _ = await h.sendCall("r2", call: "c2")
    #expect(h.sentVersions == [1])
    h.sendReply = { "sent" }
    let repeated = await h.sendCall("r2f", call: "c3")
    #expect(repeated.contains("not confirmed yet"), "\(repeated)")
    #expect(h.sentVersions == [1])
    h.answered("r2ff")
    h.utterance("in3", startMs: 2000)
    #expect(await h.sendCall("r3", call: "c4") == "sent")
    #expect(h.sentVersions == [1, 1])
  }

  @Test("a refused new show moves the mark: the yes to the earlier prompt no longer sends it")
  func refusedShowMovesMark() async throws {
    // Bug caught: after a show the user never saw, the model sends the earlier prompt on the earlier yes.
    let h = Harness()
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    h.placement = .refused(reason: "Answer the permission card first.")
    h.socket.reply(RealtimeSample.created("r2"))
    h.socket.reply(RealtimeSample.call("r2", id: "c2", name: "show_prompt", arguments: #"{"text":"Run it twice"}"#))
    h.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { !h.outputs("c2").isEmpty })
    try h.audioAfterShow()
    let output = await h.sendCall("r2f", call: "c3")
    #expect(output.contains("not confirmed yet"), "\(output)")
    #expect(h.sentVersions.isEmpty)
  }

  @Test("an empty show_prompt moves the mark too: the yes to the earlier prompt no longer sends it")
  func emptyShowMovesMark() async throws {
    // Bug caught: an empty prompt answered before the show leaves the mark in place, so the earlier yes sends the
    // earlier prompt after a show the user never saw.
    let h = Harness()
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    h.socket.reply(RealtimeSample.created("r2"))
    h.socket.reply(RealtimeSample.call("r2", id: "c2", name: "show_prompt", arguments: #"{"text":"  "}"#))
    h.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { !h.outputs("c2").isEmpty })
    #expect(h.outputs("c2").first?.contains("The prompt is empty") == true, "\(h.outputs("c2"))")
    #expect(h.conversation.promptVersion == 1)
    try h.audioAfterShow()
    let output = await h.sendCall("r2f", call: "c3")
    #expect(output.contains("not confirmed yet"), "\(output)")
    #expect(h.sentVersions.isEmpty)
  }

  // MARK: The send task asks the consent again

  @Test("two send_prompt calls in one response on one yes: one send, the other hears not confirmed")
  func twoSendsInOneResponse() async throws {
    // Bug caught: both calls pass the consent before either task runs, and one yes hands the prompt over twice.
    let h = Harness()
    h.sendReply = { #"{"error":"Attachments are still loading."}"# }
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    h.socket.reply(RealtimeSample.created("r2"))
    h.socket.reply(RealtimeSample.call("r2", id: "c2", name: "send_prompt"))
    h.socket.reply(RealtimeSample.call("r2", id: "c3", name: "send_prompt"))
    h.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { !h.outputs("c2").isEmpty && !h.outputs("c3").isEmpty })
    #expect(h.sentVersions == [1])
    let outputs = h.outputs("c2") + h.outputs("c3")
    #expect(outputs.filter { $0.contains("not confirmed yet") }.count == 1, "\(outputs)")
    #expect(h.diagnostics.contains(.sendRefused(.noNewUtterance)))
  }

  @Test("send_prompt while the send on the same yes waits for the field: nothing more sent")
  func secondSendWhileFirstWaits() async throws {
    // Bug caught: the attempt counts only once the send returns, so a second call on the same yes goes out while the
    // first still waits.
    let h = Harness()
    var waiting: [CheckedContinuation<String, Never>] = []
    h.sendReply = { await withCheckedContinuation { waiting.append($0) } }
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    h.socket.reply(RealtimeSample.created("r2"))
    h.socket.reply(RealtimeSample.call("r2", id: "c2", name: "send_prompt"))
    h.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { waiting.count == 1 })
    h.socket.reply(RealtimeSample.created("r3"))
    h.socket.reply(RealtimeSample.call("r3", id: "c3", name: "send_prompt"))
    h.socket.reply(RealtimeSample.done("r3"))
    try? await Task.sleep(for: .milliseconds(30))
    #expect(h.sentVersions == [1])
    #expect(h.diagnostics.contains(.sendRefused(.noNewUtterance)))
    for continuation in waiting { continuation.resume(returning: #"{"error":"Attachments are still loading."}"#) }
    #expect(await eventually { !h.outputs("c3").isEmpty })
    #expect(h.outputs("c3").first?.contains("not confirmed yet") == true, "\(h.outputs("c3"))")
  }

  @Test("send_prompt, then a refused show_prompt in the same response before the send starts: nothing sent")
  func refusedShowBeforeSendStarts() async throws {
    // Bug caught: the send task trusts the check made at the call, so a show the user never saw, placed between the
    // call and the start of the task, does not stop the earlier yes.
    let h = Harness()
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    h.placement = .refused(reason: "Answer the permission card first.")
    h.socket.reply(RealtimeSample.created("r2"))
    h.socket.reply(RealtimeSample.call("r2", id: "c2", name: "send_prompt"))
    h.socket.reply(RealtimeSample.call("r2", id: "c3", name: "show_prompt", arguments: #"{"text":"Run it twice"}"#))
    h.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { !h.outputs("c2").isEmpty })
    #expect(h.outputs("c2").first?.contains("not confirmed yet") == true, "\(h.outputs("c2"))")
    #expect(h.sentVersions.isEmpty)
  }

  @Test("the send of an ended conversation returns after a new start: the new prompt goes on its own yes")
  func staleSendLeavesNewConsent() async throws {
    // Bug caught: the old send's return records an attempt in the new conversation, whose prompt versions and
    // utterance count start over, so the new yes hears no-new-utterance.
    let h = Harness()
    var release: CheckedContinuation<String, Never>?
    h.sendReply = { await withCheckedContinuation { release = $0 } }
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    h.socket.reply(RealtimeSample.created("r2"))
    h.socket.reply(RealtimeSample.call("r2", id: "c2", name: "send_prompt"))
    h.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { release != nil })
    h.conversation.end(.closed)
    h.sendReply = { "sent" }
    await h.promptShown()
    try h.audioAfterShow()
    h.answered("r1f")
    h.utterance("in2", startMs: 1300)
    #expect(h.conversation.utterances == 2)
    release?.resume(returning: #"{"error":"Attachments are still loading."}"#)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(await h.sendCall("r2", call: "c2") == "sent")
    #expect(h.sentVersions == [1, 1])
  }
}
