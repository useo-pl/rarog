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

  /// Speech over the sentence or a lost playback: the app's sentences stop and leave the speech and playback state.
  /// Called before the cut of the answers, which would otherwise wait for a `response.done` that never comes.
  func cutAppSentences() {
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
