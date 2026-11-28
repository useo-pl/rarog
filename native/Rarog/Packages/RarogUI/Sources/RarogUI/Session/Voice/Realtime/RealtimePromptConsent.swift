import Foundation

// The consent to a spoken send of a prompt the model showed (`show_prompt`, then `send_prompt`): one rule for every
// host of the voice conversation. Owner: voice agent. A pure value: its owner tells it what happened (a show, a sound
// over a playing answer, an attempt) and asks it at each send. The session screen's owner is the conversation
// (`RealtimeConversation+Tools.swift`).
//
// - The yes counts only in a kept utterance that began after the show. The show places a mark on the input audio axis
//   (`RealtimeConversation+InputMark.swift`), and the moment of the send call says whether a kept utterance since began
//   after it (`RealtimeToolTurn.utteranceAfterMark`). A count of utterances is not enough: an utterance the user began
//   before the show is counted when its `committed` comes, after the show.
// - Refusals in this order: no prompt shown (``Refusal/noPrompt``); a send in the response that showed it
//   (``Refusal/sameResponse``); no kept utterance that began after the mark (``Refusal/notConfirmed``); after an
//   attempt, no kept utterance since that attempt (``Refusal/noNewUtterance``); a sound over a playing answer at the
//   same count of kept utterances as the send (``Refusal/sound``): a short no can count as noise there
//   (`RealtimeConversation+Noise.swift`) and never reach the model.
// - Right before the owner hands the prompt over, it asks ``refusal(for:)`` again with the moment of the hand-off and
//   checks the sound since the call (``soundAfter(utterances:)``), so a show, a sound or another send between the
//   call and the hand-off stops it. Then it records the attempt (``attempted(utterances:)``) before the hand-off:
//   one kept utterance lets at most one send go, also while that send is in flight.

struct RealtimePromptConsent: Sendable, Equatable {
  /// Why a send waits; the raw value is the code of the `client.log` line.
  enum Refusal: String, Sendable, Equatable {
    case noPrompt = "no-prompt"
    case sameResponse = "same-response"
    case notConfirmed = "not-confirmed"
    case noNewUtterance = "no-new-utterance"
    case sound
  }

  /// The response whose `show_prompt` showed the last prompt; `nil`: none shown yet.
  private var shownIn: String?
  /// The count of kept utterances when the last sound over a playing answer came.
  private var soundAt: Int?
  /// The count of kept utterances at the last send the owner started.
  private var attemptAt: Int?

  /// A prompt was shown in `response`; an attempt for the earlier prompt does not count for it.
  mutating func shown(response: String) {
    shownIn = response
    attemptAt = nil
  }

  /// A sound over a playing answer at this count of kept utterances.
  mutating func sound(atUtterances utterances: Int) {
    soundAt = utterances
  }

  /// A send starts at this count of kept utterances: a repeat needs a kept utterance since. A send that takes the
  /// prompt out of the field needs no repeat; one that leaves it there (a refusal of the field) does.
  mutating func attempted(utterances: Int) {
    attemptAt = utterances
  }

  /// Why the send at `turn` waits; `nil`: it may go.
  func refusal(for turn: RealtimeToolTurn) -> Refusal? {
    guard let shownIn else { return .noPrompt }
    if turn.response == shownIn { return .sameResponse }
    if !turn.utteranceAfterMark { return .notConfirmed }
    if let attemptAt, turn.utterances <= attemptAt { return .noNewUtterance }
    if soundAfter(utterances: turn.utterances) { return .sound }
    return nil
  }

  /// A sound over a playing answer came after the last of `utterances` kept utterances.
  func soundAfter(utterances: Int) -> Bool {
    soundAt == utterances
  }
}
