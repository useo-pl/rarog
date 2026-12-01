import Foundation

// The response the app orders itself, at the thread boundary of the voice conversation. Owner: voice agent.
// Conversation rules: `RealtimeConversation.swift`; the kinds of the responses: `ResponseKind`.
//
// Rules:
// - The thread boundary (`atThreadBoundary`): the conversation is ready and listening, the microphone is not muted,
//   nobody speaks and nothing waits: no speech started without its `committed`, no turn grace, no order without its
//   `response.created`, no response open at OpenAI (a cancelled one too, until its `response.done`), no retry,
//   nothing to play or to synthesize, no fixes of a cut answer still to send, no window of speech over the answer, no
//   noise item still in the conversation (`noiseCommitAwaited`: its `committed` is awaited, also after a mute and
//   the unmute), no report held for its name check or between its two orders
//   (`RealtimeConversation+ReportCheck.swift`), and no tool call, work or result in flight. The utterance a mute cut
//   does not hold the boundary
//   after the unmute: its `committed` may never come (a mute in silence only clears the buffer), and a late one still
//   orders nothing (`commitCounts`).
// - Each arrival at the boundary calls `Handlers.atBoundary` once, so the host's queue drains without polling. The
//   check runs after every server event, every phase update and every mute or unmute; the host may order from inside
//   the call.
// - `orderByApp` goes only at the boundary: the host's new content first when `Content.updateBeforeEveryOrder` is on,
//   then the system item (with the client's id, which OpenAI keeps; its text through the secret mask, as a tool
//   result), then `response.create` with `tool_choice: none`.
//   Off the boundary it sends nothing and returns false. An order with a session name is a report, whose response is
//   held until its first words name that session (`RealtimeConversation+ReportCheck.swift`).
// - The response it orders has the kind `app`. A tool call in it does not run: the host's action is not asked,
//   nothing is registered, no result goes out and no response follows (`voice-agent: tool call refused in an app
//   response` in `client.log`). Its retry after `conversation_already_has_active_response` goes out with
//   `tool_choice: none` too.
// - `noteByApp` sends one system item (the client's id, the text through the secret mask) at once, also off the
//   boundary, and orders nothing: the model reads it with the next response. No content of the host goes before it.

extension RealtimeConversation {
  /// Nobody speaks and nothing waits (the rules above): the moment for an order of the app.
  var atThreadBoundary: Bool {
    guard audioRunning, phase == .listening, inputMark.speechStart == nil, !muted, turnGrace == nil,
      bargeInWindow == nil, !noiseCommitAwaited
    else { return false }
    guard orderedResponses.isEmpty, !awaitingResponse, !retryResponse, activeResponses.isEmpty,
      interrupted.isSubset(of: doneResponses)
    else { return false }
    guard !playbackPending, tts.items.isEmpty, !tts.orderHeld, tts.toFix.isEmpty, !reportPending else { return false }
    return unstartedWork.isEmpty && asking.isEmpty && sending.isEmpty && callsByResponse.isEmpty
  }

  /// The app's order: `text` as a system item with the client's `id` (`nil`: OpenAI picks one), then a response that
  /// calls no tool. Only at the thread boundary; otherwise nothing goes out and the result is false. With `reportOn`,
  /// a report about the session of that name: its response is held for the name check
  /// (`RealtimeConversation+ReportCheck.swift`).
  @discardableResult
  func orderByApp(_ text: String, id: String?, reportOn name: String? = nil) -> Bool {
    guard atThreadBoundary else { return false }
    if content.updateBeforeEveryOrder { syncContent() }
    send(RealtimeClientEvent.systemItem(RealtimeSecretMask.apply(text), id: id))
    order(.app)
    if let name { holdReport(on: name, itemId: id) }
    updatePhase()
    return true
  }

  /// The app's note: `text` as a system item with the client's `id` (`nil`: OpenAI picks one), its text through the
  /// secret mask, inserted now with no response ordered, at the thread boundary or off it.
  func noteByApp(_ text: String, id: String?) {
    send(RealtimeClientEvent.systemItem(RealtimeSecretMask.apply(text), id: id))
  }

  /// Removes these items from the conversation at OpenAI, one `conversation.item.delete` each.
  func deleteItems(_ ids: [String]) {
    for id in ids { send(RealtimeClientEvent.deleteItem(id)) }
  }

  /// A sentence of the app spoken by Soniox without a response of the model, only at the thread boundary; otherwise
  /// nothing plays and the result is false (`RealtimeConversation+AppSpeech.swift`).
  func sayByApp(_ text: String) -> Bool {
    speakAppSentence(text)
  }

  /// Calls `Handlers.atBoundary` when the conversation has just reached the thread boundary.
  func noteBoundary() {
    guard atThreadBoundary else {
      boundaryNoted = false
      return
    }
    guard !boundaryNoted else { return }
    boundaryNoted = true
    handlers.atBoundary()
  }
}

extension RealtimeClientEvent {
  /// A system item with the client's id (`nil`: none, OpenAI picks one).
  static func systemItem(_ text: String, id: String?) -> String {
    var item: [String: Any] = ["type": "message", "role": "system", "content": [["type": "input_text", "text": text]]]
    if let id { item["id"] = id }
    return encode(["type": "conversation.item.create", "item": item])
  }

  /// `response.create` for a response that calls no tool.
  static func responseCreateWithoutTools() -> String {
    encode(["type": "response.create", "response": ["tool_choice": "none"]])
  }
}
