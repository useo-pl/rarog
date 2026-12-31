import Foundation
import RarogContract
import RarogCore

// `send_prompt` of the voice conversation across sessions: the send of the prompt `show_prompt` bound
// (`VoiceAgentSessionsHost+Prompt.swift`) through `RarogStore.sendCompanionPrompt`. Owner: voice agent.
//
// - Checks in this order: a send in flight is joined and its result returned (one request); no prompt gives "not
//   confirmed" while a `show_prompt` of the same response still binds, otherwise the kept outcome of the last send
//   while it stands, or the measured sentence; then the consent (`RealtimePromptConsent`, the same rule as on the
//   session screen): a send in the response that showed the prompt, no kept utterance that began after the show's
//   mark (`RealtimeToolTurn.utteranceAfterMark`), a repeat after an attempt without a kept utterance since
//   (`RealtimeToolTurn.utterances`), and a sound over a playing answer after the user's last kept utterance each give
//   a refusal with nothing sent. Last, with the loop, the app's sentence that names the target and has not played out
//   whole at the call's moment (`RealtimeToolTurn.leadUnheard`) gives "not confirmed" with nothing sent: the yes
//   counts only after the whole sentence, and the sentence opens the next answer that speaks. A prompt with no
//   sentence armed (no loop, the port refused it) has no such condition.
// - Then the send is a task of the host's own, so a second call joins it: the catalog read and the end rules, then the
//   target as captured. A refused catalog read or end rule, a session that left the list, another `conversation`
//   token in the catalog, a dialog, or a session that did not work at the show and works now drops the prompt with a
//   refusal, and nothing is sent; the server's gates decide the rest. The send carries only the captured session id,
//   text, token and id.
// - The last moment before the host hands the prompt to the store's outbox asks again, with nothing awaited between
//   the checks and the hand-off: speech since the call (a cut) sends nothing; a `show_prompt` called since the send's
//   call moved the show's mark (``VoiceAgentSessionsHost/showCalls``), so the yes of the call no longer counts; and
//   the consent again, so a sound over a playing answer since the user's last kept utterance stops it too, whatever
//   the app makes of it (`RealtimeConversation+Noise.swift`): a short no counts as noise there and never reaches the
//   model. Each of these keeps the prompt waiting for a clear word, and a repeat needs a new kept utterance. A send
//   that passes counts as an attempt before the hand-off (`RealtimePromptConsent.attempted`).
// - Outcomes: `sent` and `queued` drop the prompt; `conversationChanged` drops it and ends the conversation by the
//   rule of a read session's new conversation; `refused` drops it and passes the server's or the app's sentence on;
//   `loggedOut` drops it and asks the core to check the end rules; `timedOut`, `failed` and `cancelled` keep the
//   prompt with the same `clientMessageId`, so a confirmed repeat is the same message for the store and the server.
//   Every outcome becomes the kept outcome (`VoiceAgentPromptLock.sent`). Once the outbox took the prompt, nothing in
//   the host cancels it: the store answers `cancelled` for a cancelled caller before it looks at the echo, so a cut
//   would turn an arrived prompt into "cancelled". A cut and the end leave a send in flight to the outbox.
// - `client.log`: `voice-agent: send refused (<code>)` (the sentence not heard whole: `target-unheard`), `send joined`,
//   `send reported (<code>)` and `send ended (<code>)`, never the text, a name or an id.

extension VoiceAgentSessionsHost {
  /// `send_prompt` at `turn`. `shows`: ``showCalls`` at the call's moment, taken in the tool's action like the turn,
  /// so a show called after the send in the same response counts even when the send's work starts first.
  func sendPrompt(at turn: RealtimeToolTurn, shows: Int) async -> String {
    if let run = sendRun {
      trace("voice-agent: send joined")
      // When the run sent, this call returns its outcome too: the kept outcome goes by the cuts since the last call
      // that returned it. A run refused before the outbox took it settles nothing and leaves an older outcome.
      let start = discussion.cuts
      let id = prompts.prompt?.clientMessageId
      let output = await run.value
      if let kept = prompts.sent, kept.clientMessageId == id, kept.output == output { prompts.reported(since: start) }
      return output
    }
    guard let prompt = prompts.prompt else {
      if let pending = prompts.pending {
        return pending.response == turn.response
          ? refusedSend(VoiceAgentPromptText.notConfirmed, "same-response")
          : refusedSend(VoiceAgentPromptText.noPrompt, "no-prompt")
      }
      if let sent = prompts.sent {
        prompts.reported(since: discussion.cuts)
        trace("voice-agent: send reported (\(sent.end.rawValue))")
        return sent.output
      }
      return refusedSend(VoiceAgentPromptText.noPrompt, "no-prompt")
    }
    if let refusal = consent.refusal(for: turn) { return refusedSend(refusal) }
    // The app's sentence that names the target has not played out whole at the call's moment: the user may not have
    // heard where the prompt goes, so the yes does not count yet. The turn of the call stays the same up to the
    // hand-off, so this needs no second look there.
    guard !turn.leadUnheard else { return refusedSend(VoiceAgentPromptText.notConfirmed, "target-unheard") }
    let start = discussion.cuts
    let run = Task { await self.deliverPrompt(prompt, at: turn, shows: shows, since: start) }
    sendRun = run
    return await run.value
  }

  /// The send's own task: the catalog and the end rules, the captured target, the last checks, the request, the
  /// outcome. `shows`: ``showCalls`` at the send's call.
  private func deliverPrompt(
    _ prompt: VoiceAgentPromptLock.Prompt, at turn: RealtimeToolTurn, shows: Int, since start: Int
  ) async -> String {
    defer { sendRun = nil }
    if case let .refused(output, code) = await refresh() { return droppedSend(output: output, code) }
    if let refusal = blocked() { return droppedSend(output: refusal.output, refusal.code) }
    guard prompts.prompt?.number == prompt.number else { return refusedSend(VoiceAgentPromptText.noPrompt, "dropped") }
    // Not known for a moment whether the session is from Google Vertex: the prompt keeps waiting.
    guard backend.voiceAgentAccess(prompt.sessionId) != .unknown else {
      return refusedSend(VoiceAgentPromptText.closedNow, "session-closed")
    }
    guard let row = rows.first(where: { $0.sessionId == prompt.sessionId }) else {
      return droppedSend(VoiceAgentPromptText.left, "left")
    }
    guard conversations[row.sessionId] == prompt.conversation else {
      return droppedSend(VoiceAgentPromptText.tokenChanged, "token-changed")
    }
    guard !onDialog(row) else { return droppedSend(VoiceAgentPromptText.dialogNow, "dialog") }
    guard prompt.working || row.state != .working else {
      // After an outcome that does not say whether the prompt arrived, the turn may be this prompt's own.
      let sentence = prompt.attempt == nil ? VoiceAgentPromptText.startedWorking : VoiceAgentPromptText.workingAgain
      return droppedSend(sentence, "working")
    }
    // The last moment a word of the user can stop it: speech since the call keeps the prompt and sends nothing, a
    // show called since moved the mark the yes began after, and the consent asks again (a sound over the answer since
    // the user's last kept utterance may be a no the app took for noise). Nothing is awaited from here to the request.
    guard !discussion.overtaken(since: start) else {
      return refusedSend(VoiceAgentPromptText.spokenOverSend, "cut")
    }
    guard showCalls == shows else { return refusedSend(VoiceAgentPromptText.notConfirmed, "not-confirmed") }
    if let refusal = consent.refusal(for: turn) { return refusedSend(refusal) }
    consent.attempted(utterances: turn.utterances)
    let outcome = await backend.sendCompanionPrompt(
      sessionId: prompt.sessionId, text: prompt.text, conversation: prompt.conversation,
      clientMessageId: prompt.clientMessageId)
    return settle(outcome, prompt, utterances: turn.utterances, since: start)
  }

  /// The outcome of the send of `prompt`, called at `utterances` kept utterances and cut count `since`.
  private func settle(
    _ outcome: CompanionSendOutcome, _ prompt: VoiceAgentPromptLock.Prompt, utterances: Int, since: Int
  ) -> String {
    let (end, sentence) = Self.sendEnd(outcome)
    let output =
      end == .sent || end == .queued
      ? RealtimeConversation.toolResult(sentence) : RealtimeConversation.toolError(sentence)
    prompts.keep(
      VoiceAgentPromptLock.Sent(
        sessionId: prompt.sessionId, conversation: prompt.conversation, text: prompt.text,
        clientMessageId: prompt.clientMessageId, end: end, sentence: sentence, output: output, since: since))
    if end.uncertain {
      prompts.attempted(prompt.number, utterances: utterances)
    } else if prompts.prompt?.number == prompt.number {
      prompts.drop()
    }
    trace("voice-agent: send ended (\(end.rawValue))")
    switch end {
    case .conversationChanged: endForNewConversation()
    case .loggedOut: requestEndCheck?()
    default: break
    }
    return output
  }

  /// How a send ended and the sentence for the model.
  private static func sendEnd(_ outcome: CompanionSendOutcome) -> (VoiceAgentPromptLock.SendEnd, String) {
    switch outcome {
    case .sent: (.sent, VoiceAgentPromptText.sent)
    case .queued: (.queued, VoiceAgentPromptText.queued)
    case .conversationChanged: (.conversationChanged, VoiceAgentPromptText.conversationChanged)
    case let .refused(.sendBlock(block)): (.refused, VoiceAgentPromptText.blocked(VoiceAgentToolText.blockName(block)))
    case let .refused(.refusal(code, message)):
      if let message = message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty {
        (.refused, VoiceAgentPromptText.refused(message: message))
      } else {
        (.refused, VoiceAgentPromptText.refused(code: VoiceAgentToolText.refusalName(code)))
      }
    case .loggedOut: (.loggedOut, VoiceAgentPromptText.loggedOut)
    case .timedOut: (.timedOut, VoiceAgentPromptText.uncertain(VoiceAgentPromptText.noAnswer))
    case .failed: (.failed, VoiceAgentPromptText.uncertain(VoiceAgentPromptText.failed))
    case .cancelled: (.cancelled, VoiceAgentPromptText.uncertain(VoiceAgentPromptText.stopped))
    }
  }

  func soundOverAnswer(utterances: Int) {
    consent.sound(atUtterances: utterances)
  }

  /// A refusal of the consent: nothing is sent, and the prompt keeps waiting.
  private func refusedSend(_ refusal: RealtimePromptConsent.Refusal) -> String {
    let sentence =
      switch refusal {
      case .noPrompt: VoiceAgentPromptText.noPrompt
      case .sameResponse, .notConfirmed, .noNewUtterance: VoiceAgentPromptText.notConfirmed
      case .sound: VoiceAgentPromptText.soundAfterWord
      }
    return refusedSend(sentence, refusal.rawValue)
  }

  private func refusedSend(_ sentence: String, _ code: String) -> String {
    trace("voice-agent: send refused (\(code))")
    return RealtimeConversation.toolError(sentence)
  }

  /// A refusal after the checks of the call: the prompt goes, and nothing is sent.
  private func droppedSend(_ sentence: String, _ code: String) -> String {
    droppedSend(output: RealtimeConversation.toolError(sentence), code)
  }

  private func droppedSend(output: String, _ code: String) -> String {
    prompts.drop()
    trace("voice-agent: send refused (\(code))")
    return output
  }
}
