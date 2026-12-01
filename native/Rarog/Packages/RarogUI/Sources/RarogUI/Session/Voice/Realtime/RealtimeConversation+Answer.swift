import Foundation

// What the voice conversation tells its host about the answers it speaks (`Handlers.answer`). Owner: voice agent. The
// host of the conversation across sessions picks up a session's result only after the answer about it was heard to its
// end (`VoiceAgentSessionsHost`); the session screen's host ignores these events.
//
// Rules:
// - `playedWhole` once per response that spoke, called no tool, was not cut, and whose every item played out: its
//   synthesis ended and the playback queue drained after it, and its `response.done` came. A response that calls a tool
//   is a preamble ("I am checking"), not the answer that follows the tool's result. An item whose synthesis the stream
//   limit cut, and an item that gave no audio, keep the response from counting.
// - `cut` at every barge-in (speech over the answer after the noise window, or speech while nothing plays: tool results
//   in flight are dropped then too) and at a lost playback (the engine restarted). Noise over the answer is not a cut:
//   the answer goes on and can still play out whole.
// - The end of the conversation gives no event; the host learns the end from its owner.
// - `Handlers.answerDetail` gets the same events with the response each is about (`AnswerDetail`): the kind of the
//   response that played out whole; for a cut, the kind of the last response in flight that it dropped (an order not
//   created yet, or a retry that waited, comes after every created response) and whether any of its audio went to
//   the playback. A cut that
//   drops nothing in flight (speech while nothing was ordered or playing) names no kind. A response counts for one cut
//   only: an order a cut made stale and the server creates later is not dropped again.

extension RealtimeConversation {
  /// What the host learns about the answers (`Handlers.answer`).
  enum AnswerEvent: Sendable, Equatable {
    /// A spoken answer without a tool call played out whole.
    case playedWhole
    /// Speech over the answer or a lost playback cut what was in flight.
    case cut
  }

  /// An answer event with the response it is about (`Handlers.answerDetail`).
  struct AnswerDetail: Sendable, Equatable {
    let event: AnswerEvent
    /// The response that played out whole, or the last one in flight that the cut dropped; `nil`: the cut dropped
    /// nothing in flight.
    let kind: ResponseKind?
    /// Audio of that response went to the playback; `false` for a cut before its first audio.
    let audible: Bool
  }

  /// Per run: which responses called a tool, played audio, lost an item to an error that ends one stream (the stream
  /// limit, a request timeout) or had an item that ended without audio, and which were reported.
  struct AnswerLog {
    var calledTool: Set<String> = []
    var audible: Set<String> = []
    var limited: Set<String> = []
    var silent: Set<String> = []
    var reported: Set<String> = []
  }

  /// A response may be over: `playedWhole` when it qualifies (the rules above), once.
  func answerMayBeOver(_ response: String) {
    guard doneResponses.contains(response), !tts.items.values.contains(where: { $0.response == response }),
      answers.audible.contains(response), !answers.calledTool.contains(response),
      !answers.limited.contains(response), !answers.silent.contains(response), !interrupted.contains(response),
      answers.reported.insert(response).inserted
    else { return }
    handlers.answer(.playedWhole)
    handlers.answerDetail(AnswerDetail(event: .playedWhole, kind: created[response]?.kind ?? .utterance, audible: true))
  }

  /// Speech or a lost playback cut what was in flight. The cut has already marked what it dropped: the created
  /// responses in `interrupted`, the orders sent before it with an older `turnToken`.
  func answerCut() {
    handlers.answer(.cut)
    var dropped: (kind: ResponseKind, audible: Bool)?
    let fresh = interrupted.subtracting(cutReported)
    cutReported.formUnion(fresh)
    let newest = fresh.compactMap { id in created[id].map { (id: id, kind: $0.kind, number: $0.number) } }
      .max { $0.number < $1.number }
    if let newest { dropped = (newest.kind, answers.audible.contains(newest.id)) }
    for index in orderedResponses.indices
    where orderedResponses[index].token != turnToken && !orderedResponses[index].cutReported {
      orderedResponses[index].cutReported = true
      dropped = (orderedResponses[index].kind, false)
    }
    // A retry the barge-in dropped (it clears `retryResponse`): the refused order was the last one sent.
    if let kind = retryKind, !retryResponse {
      retryKind = nil
      dropped = (kind, false)
    }
    handlers.answerDetail(AnswerDetail(event: .cut, kind: dropped?.kind, audible: dropped?.audible ?? false))
  }
}
