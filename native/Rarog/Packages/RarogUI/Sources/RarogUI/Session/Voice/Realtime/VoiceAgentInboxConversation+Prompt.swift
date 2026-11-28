import Foundation
import RarogContract
import RarogCore

// The prompt block of a card's voice conversation in its owner (`VoiceAgentInboxConversation`): the card's prompt
// pair, the block's actions for the view, the send with its recovery, and the hand-back of the text. Owner: voice
// agent. The block's states and its voice lock are the pure type `InboxPromptBlock`, the person's spoken yes is the
// shared consent (`RealtimePromptConsent`, the same rule as on the session screen and across sessions); every sentence
// for the model stands in `RealtimeInstructions+InboxHost.swift`.
//
// - `show_prompt(text)`: an empty text, a card that takes no reply (a decision card says so) and the block's own
//   refusals (too long, editing, sending) show nothing. Otherwise the block takes the next version with the card's
//   turn of this moment (`AppState.inboxReplyTarget`, the selector `replyFromInbox` checks), ready at once, the
//   consent counts the show in its response, and the result goes to the model at once: nothing is read aloud. The
//   call placed the show's mark and counted in `VoiceAgentInboxHost.showCalls` at its moment, accepted or refused.
// - `send_prompt` refuses, with nothing sent, in this order: no block (`no-prompt`); a `show_prompt` called after the
//   send's call (the count the host took at the call differs, `not-confirmed`); then the block (`sendByVoice`): the
//   login of the conversation's start no longer holds (`VoiceAgentSession.loginUnchanged`), the block sends or is
//   edited, a later show was refused (`withdrawn`), a send of this version reached sending before (`attempted`);
//   then the consent at the call's moment (`RealtimeToolTurn`): `same-response`, `not-confirmed`,
//   `no-new-utterance`, `sound`. A send that passes counts as the consent's attempt and starts at once: nothing is
//   awaited between the checks, the attempt and the hand-off to the send's task, so a sound over the answer that
//   held the call counts.
// - The Send button sends from every phase but sending, and a blank edited text sends nothing. Either send is one
//   task that awaits `replyFromInbox` with the turn of the show; `send_prompt` returns its outcome.
// - The outcome counts for the block only while that send is in flight (its ticket). `SendRecovery.plan` decides,
//   with the block in sight as the field in sight: accepted or queued drops the block and shows "Sent to the session"
//   for an accepted send; a text back stands again in the block with the reason and the refused outbox entry is
//   deleted; an entry kept in the transcript drops the block; a draft drops the block and hands its text back. A card
//   that changed before the send drops the block and hands its text back with the reason: the card's field answers
//   the card's turn of now, while the block would meet the same change at each Send. An outcome whose block is gone
//   (the conversation ended, the screen left) goes to the reply field's rule, as after ↑, so nothing lands twice.
// - The hand-back is one operation: on top of the card's reply field while the Inbox stands in sight and the card's
//   field is on screen, otherwise into the session's draft (`ComposerDrafts.save`).
// - `client.log`: `voice-agent: prompt shown`, `prompt refused (<code>)`, `send refused (<code>)` and
//   `send ended (<code>)`, never the text.

extension VoiceAgentInboxConversation {
  // MARK: - Actions of the view

  /// The block's Send button may send now: a block that is not sending, with a text that is not blank.
  var blockSendable: Bool {
    guard let block, block.phase != .sending else { return false }
    return !(block.edited ?? block.text).allSatisfy(\.isWhitespace)
  }

  /// Edit: the block becomes its own text field with the agent's text.
  func edit() {
    block?.edit()
  }

  /// The person's text in the block's field.
  func editText(_ text: String) {
    block?.editText(text)
  }

  /// Cancel: back to the agent's text.
  func cancelEdit() {
    block?.cancelEdit()
  }

  /// The block's Send button: the agent's text, or the person's while editing; a blank text sends nothing.
  func sendBlock() {
    guard let sessionId = target, blockSendable, let send = block?.send(id: UUID()) else { return }
    _ = deliver(send, sessionId: sessionId)
  }

  // MARK: - The prompt pair

  /// `show_prompt` of `text` (`nil`: empty) on `sessionId`'s card at `turn` → the result for the model.
  func showPrompt(_ text: String?, at turn: RealtimeToolTurn, sessionId: String) -> String {
    guard sessionId == target else {
      return refusedShow(RealtimeInstructions.inboxPromptRefused("the card's conversation ended"), "ended")
    }
    guard let text else { return refusedShow(RealtimeInstructions.inboxPromptEmpty, "empty") }
    guard let head = backend.state.inboxReplyTarget(sessionId) else {
      let decision = backend.state.inboxVoiceTarget(sessionId)?.kind == .decision
      let reason = decision ? "the card waits for a decision and takes no reply" : "the card takes no reply now"
      return refusedShow(RealtimeInstructions.inboxPromptRefused(reason), decision ? "decision" : "no-reply")
    }
    if let refusal = InboxPromptBlock.show(text, turnId: head.turnId, on: &block) {
      return refusedShow(RealtimeInstructions.inboxShowRefused(refusal), refusal.rawValue)
    }
    consent.shown(response: turn.response)
    trace("voice-agent: prompt shown")
    return RealtimeConversation.toolResult(RealtimeInstructions.inboxPromptShown)
  }

  /// `send_prompt` on `sessionId`'s card at `turn` → the result for the model. `shows`:
  /// `VoiceAgentInboxHost.showCalls` at the call's moment.
  func sendPrompt(at turn: RealtimeToolTurn, shows: Int, sessionId: String) async -> String {
    guard sessionId == target, block != nil else {
      return refusedSend(RealtimeInstructions.inboxNoPrompt, "no-prompt")
    }
    // A show called after this send moved the mark the yes began after: the yes was to the earlier prompt.
    guard host?.showCalls == shows else {
      return refusedSend(RealtimeInstructions.inboxSendRefused(.notConfirmed), "not-confirmed")
    }
    let loggedIn = session?.loginUnchanged == true
    // From the checks to the hand-off nothing is awaited, so the attempt counts before any other call can ask.
    let asked = block?.sendByVoice(id: UUID(), consent: consent.refusal(for: turn), loggedIn: loggedIn)
    switch asked {
    case let .success(send)?:
      consent.attempted(utterances: turn.utterances)
      return await deliver(send, sessionId: sessionId).value
    case let .failure(refusal)?:
      return refusedSend(RealtimeInstructions.inboxSendRefused(refusal), refusal.rawValue)
    case nil:
      return refusedSend(RealtimeInstructions.inboxNoPrompt, "no-prompt")
    }
  }

  // MARK: - The send

  /// One send of the block: the request, then its outcome. The task holds the field strongly, so an outcome that
  /// comes after this owner went still finds the field's way back. → the result for the model.
  private func deliver(_ send: InboxPromptBlock.Send, sessionId: String) -> Task<String, Never> {
    let backend = self.backend
    let field = self.field
    // The conversation that sent, with its mark: a late outcome shows "sent" only while it is still the current one.
    weak let sending = session
    let mark = session?.sendMark
    return Task { [weak self] in
      let outcome = await backend.replyFromInbox(send.text, to: sessionId, turnId: send.turnId)
      guard let self else {
        field?.voiceReplyFinished(outcome, text: send.text, sessionId: sessionId)
        return RealtimeConversation.toolError(RealtimeInstructions.inboxPromptGone)
      }
      let output = self.settle(send, outcome, sessionId: sessionId, field: field)
      if case .sent(.accepted) = outcome, self.block == nil, let sending, sending === self.session {
        sending.fieldSent(mark)
      }
      return output
    }
  }

  /// The outcome of `send` → what the block makes of it, and the result for the model.
  private func settle(
    _ send: InboxPromptBlock.Send, _ outcome: InboxReplyOutcome, sessionId: String,
    field: (any VoiceAgentInboxField)?
  ) -> String {
    guard let current = block, current.phase == .sending, current.inFlight == send else {
      // The block is gone or another send is its own: the text goes the field's way.
      (field ?? self.field)?.voiceReplyFinished(outcome, text: send.text, sessionId: sessionId)
      trace("voice-agent: send ended (not-mine)")
      return RealtimeInstructions.inboxSendResult(outcome, settlement: .notMine, queued: false)
    }
    let inSight = fieldInSight
    let recovery: SendRecovery
    let reason: (text: String, isError: Bool)?
    var queued = false
    switch outcome {
    case .cardChanged:
      // The block would meet the same changed card at each Send; the card's field answers its turn of now.
      recovery = .saveDraft
      reason = (UICopy.inboxReplyCardChanged, false)
    case let .sent(sent):
      if case let .notPersisted(detail) = sent {
        backend.reportUnhandled("send queue: the disk write failed (\(detail.prefix(80)))")
      }
      if case let .accepted(id) = sent { queued = backend.state.outbox.first { $0.id == id }?.isQueued == true }
      recovery = SendRecovery.plan(sent, screenAttached: inSight)
      let result = UICopy.sendResult(sent, session: backend.state.sessions[sessionId])
      reason = result.text.map { ($0, result.isError) }
    }
    let settlement = InboxPromptBlock.settle(&block, send: send, recovery, reason: reason?.text)
    switch settlement {
    case .restored:
      if case let .restoreToField(discard?) = recovery { backend.discard(discard) }
    case let .handOver(text):
      handBack(text, note: reason, sessionId: sessionId)
    case .sent, .keptInTranscript, .notMine:
      break
    }
    trace("voice-agent: send ended (\(Self.code(settlement)))")
    return RealtimeInstructions.inboxSendResult(outcome, settlement: settlement, queued: queued)
  }

  private static func code(_ settlement: InboxPromptBlock.Settlement) -> String {
    switch settlement {
    case .notMine: "not-mine"
    case .sent: "sent"
    case .restored: "restored"
    case .keptInTranscript: "kept"
    case .handOver: "handed-over"
    }
  }

  // MARK: - The hand-back

  /// The end of the conversation: the block goes, and the person's text, or else the agent's, is handed back; a send
  /// in flight keeps its text to its own recovery.
  func releaseBlock() {
    let sessionId = target
    guard let text = InboxPromptBlock.end(&block), let sessionId else { return }
    handBack(text, note: nil, sessionId: sessionId)
  }

  /// The block's text goes on top of the card's reply field while the Inbox stands in sight and that field is on
  /// screen, otherwise into the session's draft; never both.
  private func handBack(_ text: String, note: (text: String, isError: Bool)?, sessionId: String) {
    if fieldInSight,
      field?.handBack(text, note: note?.text, noteIsError: note?.isError ?? false, into: sessionId) == true
    {
      return
    }
    drafts.save(text, note: note?.text, for: sessionId)
  }

  // MARK: - Refusals

  private func refusedShow(_ sentence: String, _ code: String) -> String {
    trace("voice-agent: prompt refused (\(code))")
    return RealtimeConversation.toolError(sentence)
  }

  private func refusedSend(_ sentence: String, _ code: String) -> String {
    trace("voice-agent: send refused (\(code))")
    return RealtimeConversation.toolError(sentence)
  }
}
