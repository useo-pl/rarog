import Foundation

// The app's own sentence in the voice conversation: Soniox reads a fixed text of the app, with no response of the
// model. Owner: voice agent. The host's call: `sayByApp` (`RealtimeConversation+AppOrder.swift`); Soniox speech:
// `RealtimeConversation+Speech.swift`; the playback and the cut: `RealtimeConversation+Playback.swift`.
//
// Rules:
// - Only at the thread boundary (`atThreadBoundary`); off it nothing goes out and the call returns false. An empty
//   text, and a conversation with no Soniox client, are refused the same way.
// - The sentence goes to Soniox only: no `conversation.item.create`, no `response.create`, so neither the response
//   count nor the OpenAI usage of the conversation moves. Its Soniox characters and audio count in the speech total of
//   the end line, as any other Soniox speech; it has no response line of its own.
// - It plays as an answer item: the phase is "speaking" while it plays, the boundary closes until it is over, and
//   speech over it opens the same window and cuts it the same way (`RealtimeConversation+Noise.swift`). The cut stops
//   its stream and leaves nothing behind: no fix at OpenAI (OpenAI never had it), nothing that waits for a
//   `response.done`.
// - It is no answer for the host: it never gives `playedWhole`; a cut over it is a cut like any other.
// - No speech key: when its key renewal fails and only the app's sentences wait for that key, they are dropped and the
//   conversation goes on. The next text for Soniox, of the model or of the app, asks for a key again; a failure then
//   for the model's text ends the conversation as before.
//
// The sentence that leads an answer (`sayBeforeAnswer`, the host's call while a tool call works) is part of an answer,
// not a sentence at the thread boundary:
// - A tool call of response R arms it. It leads the next response created after R that speaks, of any kind: at that
//   response's first text it goes to Soniox first, as an item of that response, and the model's text plays after it.
//   A response that ends with no text keeps it for the next one. No Soniox client, an empty text, and R not created
//   or cut refuse it.
// - It stays armed until it played out whole: a cut before its end (speech over it, a lost playback) leaves it armed,
//   and the next response that speaks opens with it again. Played out whole means its synthesis ended and the
//   playback passed its last sample. The conversation looks at each microphone buffer it appends, so it sees the end
//   no later than the first buffer captured after it, and also when the queue drains and right before a cut. The
//   moment is where the engine's playback passed that sample; the output latency to the ear is not added.
// - Played out whole, it is over and the show's mark (`RealtimeConversation+InputMark.swift`) moves to the moment its
//   audio stopped, while a mark stands and the sentence still holds: a yes counts only in an utterance that began
//   after the whole sentence (`RealtimeToolTurn.utteranceAfterMark`). Until then each tool call's moment says that
//   it waits (`RealtimeToolTurn.leadUnheard`).
// - A stream-only error on it or a synthesis with no audio ends it the same way: it is over at the end of what played,
//   it does not come back, and the mark moves there. A send never waits for a sentence Soniox cannot say, and no
//   answer repeats a sentence that keeps failing.
// - `holds` false at a first text, a newer sentence and the end of the run drop it unspoken; one already speaking
//   plays on as an item of its answer and moves no mark.
// - It counts as the model's text of that answer: the noise window and the cut over it are the answer's, the answer
//   plays out whole only once it and the model's text played, its Soniox characters and audio count in that
//   response's speech line, and a key renewal that fails while it waits ends the conversation.
// - Nothing of it goes to OpenAI: it is never a written item of the response, and neither the cut nor a stream-only
//   error fixes it there.

extension RealtimeConversation {
  /// The item ids of the app's sentences on the speech side; no OpenAI item id starts with it.
  static let appSentencePrefix = "rarog-app-sentence-"

  /// The item is one of the app's sentences, not an answer item of the model.
  static func isAppSentence(_ item: String) -> Bool { item.hasPrefix(appSentencePrefix) }

  /// The sentence to Soniox at the thread boundary; false, with nothing sent, off it.
  func speakAppSentence(_ text: String) -> Bool {
    guard atThreadBoundary, let client = tts.client, !text.isEmpty else { return false }
    tts.appSentences += 1
    let item = Self.appSentencePrefix + String(tts.appSentences)
    var entry = SpokenItem(response: item)
    entry.textEnded = true
    tts.items[item] = entry
    handlers.diagnostic(.speechStart)
    askSpeechKeyAgain(forApp: true)
    client.append(text, to: item)
    client.end(item)
    updatePhase()
    return true
  }

  /// The item ids of the sentences that lead an answer, on the speech side; no OpenAI item id starts with it.
  static let answerLeadPrefix = "rarog-app-lead-"

  /// The item is a sentence of the app that leads an answer.
  static func isAnswerLead(_ item: String) -> Bool { item.hasPrefix(answerLeadPrefix) }

  /// A sentence armed to lead an answer after a tool call's result (the rules above).
  struct AnswerLead {
    let text: String
    /// The number of the response that made the call (`created`); the answer is created after it.
    let after: Int
    let holds: @MainActor () -> Bool
    /// The item of its last start; it speaks while that item is not over.
    var item: String?
  }

  /// Arms `text` to lead the next answer that speaks after the tool results of `response`; false, with nothing armed,
  /// with no Soniox client, an empty text, or a response not created or already cut. A newer one replaces it.
  func sayBeforeAnswer(_ text: String, after response: String, while holds: @escaping @MainActor () -> Bool) -> Bool {
    guard audioRunning, tts.client != nil, !text.isEmpty, let number = created[response]?.number,
      !interrupted.contains(response)
    else { return false }
    tts.lead = AnswerLead(text: text, after: number, holds: holds)
    return true
  }

  /// The armed sentence, when `response` is a response created after its call: `nil` otherwise.
  private func lead(for response: String) -> AnswerLead? {
    guard let lead = tts.lead, let number = created[response]?.number, number > lead.after else { return nil }
    return lead
  }

  /// An armed sentence still holds and has not played out whole: the user has not heard all of it.
  var leadWaits: Bool { tts.lead?.holds() ?? false }

  /// The first text of `response`, before its item goes to Soniox: when the armed sentence is not speaking already and
  /// still holds, it goes first, as an item of that response. A sentence that no longer holds is dropped.
  func speakLead(before response: String) {
    guard var lead = lead(for: response), lead.item.map({ tts.items[$0] == nil }) ?? true else { return }
    guard lead.holds(), let client = tts.client else {
      tts.lead = nil
      return
    }
    tts.answerLeads += 1
    let item = Self.answerLeadPrefix + String(tts.answerLeads)
    var entry = SpokenItem(response: response)
    entry.textEnded = true
    tts.items[item] = entry
    lead.item = item
    tts.lead = lead
    handlers.diagnostic(.speechStart)
    client.append(lead.text, to: item)
    client.end(item)
  }

  /// `response.done`: the armed sentence waits for the next response that speaks. What speech over the answer kept of
  /// a sentence goes: it has no item at OpenAI to fix.
  func leadResponseDone(_ response: String) {
    for item in tts.heardText.keys where Self.isAnswerLead(item) { tts.heardText[item] = nil }
  }

  /// A microphone buffer went out, the queue drains or a cut comes: when the speaking sentence's synthesis ended and
  /// the playback passed its last sample, it played out whole now.
  func leadMayHaveEnded() {
    guard let item = tts.lead?.item, tts.items[item]?.synthesized == true, let stopped = leadStopped(item) else {
      return
    }
    leadOver(stoppedAt: stopped)
  }

  /// The item of a sentence that leads an answer is over: played out whole, or what a stream-only error left of it, or
  /// a synthesis with no audio. Called before its span leaves the playback.
  func leadItemOver(_ item: String) {
    guard tts.lead?.item == item else { return }
    leadOver(stoppedAt: leadStopped(item) ?? dependencies.hostClock())
  }

  /// The moment on the host clock that the sentence's audio stopped playing, when the playback passed its last sample:
  /// as long ago as the samples played since. `nil` while it plays or with no audio.
  private func leadStopped(_ item: String) -> TimeInterval? {
    guard let span = items[item] else { return nil }
    let played = dependencies.audio.playedSamples
    let end = span.start + span.count
    guard played >= end else { return nil }
    return dependencies.hostClock() - Double(played - end) / Double(RealtimeAudioFormat.sampleRate)
  }

  /// The armed sentence is over for good. While it still holds and a show's mark stands, the mark moves to the moment
  /// its audio stopped, so a yes counts only in an utterance that began after it.
  private func leadOver(stoppedAt: TimeInterval) {
    guard let lead = tts.lead else { return }
    tts.lead = nil
    if lead.holds(), inputMark.mark != nil { moveMark(to: stoppedAt) }
  }

  /// Speech over the sentence or a lost playback: the app's sentences stop and leave the speech and playback state.
  /// Called before the cut of the answers, which would otherwise wait for a `response.done` that never comes.
  func cutAppSentences() {
    // A sentence that leads an answer and played out whole before the cut is over; one cut before its end stays
    // armed for the next answer, and the cut of the answers stops its item.
    leadMayHaveEnded()
    for (item, entry) in tts.items where Self.isAppSentence(item) {
      if !entry.synthesized {
        tts.client?.cancel(item)
        handlers.diagnostic(.speechCancel)
        tts.total.cut = true
      }
      tts.items[item] = nil
      tts.counts[item] = nil
    }
    for item in items.keys where Self.isAppSentence(item) { items[item] = nil }
    itemOrder.removeAll(where: Self.isAppSentence)
  }

  /// The sentence played out whole, or its synthesis ended with no audio: nothing of it stays.
  func appSentenceOver(_ item: String) {
    tts.counts[item] = nil
    guard !playbackPending, items[item] != nil else { return }
    items[item] = nil
    itemOrder.removeAll { $0 == item }
  }

  /// The key renewal failed. True when only the app's sentences waited for it: they are dropped, the conversation goes
  /// on, and the next text for Soniox asks for a key again.
  func dropAppSentencesWithoutKey() -> Bool {
    guard tts.keyForApp, tts.items.keys.allSatisfy(Self.isAppSentence) else { return false }
    for item in tts.items.keys {
      tts.client?.cancel(item)
      handlers.diagnostic(.speechCancel)
      tts.counts[item] = nil
    }
    tts.items = [:]
    tts.keyLost = true
    updatePhase()
    return true
  }

  /// After a renewal that only the app's sentences missed, the Soniox client still waits for a key: new text asks
  /// for one, or it would never start.
  func askSpeechKeyAgain(forApp: Bool) {
    guard tts.keyLost else { return }
    tts.keyLost = false
    tts.keyForApp = forApp
    renewSpeechKey(generation: generation)
  }
}
