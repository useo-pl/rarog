import Foundation

// The turn grace: after `input_audio_buffer.committed` the app waits a moment before it orders the answer, so a short
// pause inside a sentence does not get an answer in the middle of the utterance. Owner: voice agent. The utterance
// itself stands in `RealtimeConversation.swift` (`committed`), the hold for the fixes of an interrupted answer in
// `RealtimeConversation+SpeechBargeIn.swift`.
//
// Rules:
// - A kept `committed` counts at once, as without the grace (the kept utterances and
//   the comparison with the mark). The order waits for ``RealtimeTurnGrace/seconds``: then the host's new
//   content, then `response.create`, or the hold for the fixes when they may still come. The hold is checked when
//   the grace ends, so fixes that went out within it hold nothing.
// - A counted `speech_started` within the grace stops its clock: the answer is still owed, and the closed utterance
//   and the speech that follows it get one answer (`voice-agent: turn joined after <ms> ms`, the time from the
//   `committed` to that speech).
// - Every `committed` while the answer is owed and the clock stands starts the clock again, kept or dropped (noise,
//   the mute), so the answer comes ``RealtimeTurnGrace/seconds`` after the last one.
// - The mute keeps the owed answer, and with the clock stopped it starts the clock again: the mute clears the input
//   buffer, so the `committed` of the speech it cut may never come. A late one finds the clock running (or the
//   answer already ordered) and adds nothing. The end of the conversation drops the owed answer.
// - A retry after `conversation_already_has_active_response` that comes due within the grace folds into the owed
//   answer: one `response.create` at the grace's end. Tool results and their order (`flush`) do not wait for the
//   grace.
// - The host's new content goes at the grace's end in any case, also when the order is then held for fixes. Every
//   other order gets it only with `Content.updateBeforeEveryOrder` (`noteBeforeOrder`): after tool results, also
//   those released behind noise, the order held for fixes, and the retry.
// - Within the grace the phase follows the usual rules: with nothing else in flight it is `listening`.

enum RealtimeTurnGrace {
  /// 0.5 s after the VAD's 0.8 s of silence (`RealtimeInstructions.silenceMs`): speech that resumes within it joins
  /// the closed utterance, at the cost of every answer starting this much later.
  static let seconds: TimeInterval = 0.5
}

extension RealtimeConversation {
  /// An answer owed to a closed utterance, until the grace ends.
  struct TurnGrace {
    /// The grace's clock; `nil` while speech within the grace stopped it.
    var timer: VoiceTimer?
    /// When the clock last started, on the conversation's clock.
    var since: TimeInterval
  }

  /// A `committed`: a kept one owes the answer and (re)starts the clock; a dropped one restarts it only while the
  /// answer is owed and the clock stands.
  func startTurnGrace(kept: Bool) {
    if !kept {
      guard let grace = turnGrace, grace.timer == nil else { return }
    }
    turnGrace?.timer?.cancel()
    let generation = generation
    let timer = dependencies.scheduler.schedule(after: RealtimeTurnGrace.seconds) { [weak self] in
      guard let self, self.current(generation) else { return }
      self.endTurnGrace()
    }
    turnGrace = TurnGrace(timer: timer, since: dependencies.scheduler.now)
  }

  /// A counted `speech_started`: within the grace the clock stops and the speech joins the owed turn.
  func turnGraceSpeechStarted() {
    guard var grace = turnGrace, let timer = grace.timer else { return }
    timer.cancel()
    grace.timer = nil
    turnGrace = grace
    let milliseconds = Int(((dependencies.scheduler.now - grace.since) * 1000).rounded())
    handlers.diagnostic(.turnJoined(milliseconds: milliseconds))
  }

  /// The mute: with the clock stopped by speech it may have cut, the clock starts again, so the owed answer does not
  /// wait for a `committed` that may never come.
  func turnGraceMuted() {
    startTurnGrace(kept: false)
  }

  /// The end of the conversation drops the owed answer.
  func dropTurnGrace() {
    turnGrace?.timer?.cancel()
    turnGrace = nil
  }

  /// The grace is over: the host's new content, then the answer, unless the fixes of an interrupted answer go first.
  private func endTurnGrace() {
    turnGrace = nil
    syncContent()
    if !holdOrderForFixes() { orderResponse() }
    updatePhase()
  }
}
