import Foundation

// The mark on the input audio axis of the voice conversation: the position of the microphone audio sent to OpenAI,
// the mark of a shown prompt on it, and each kept utterance compared with that mark. Owner: voice agent. The yes to a
// shown prompt: `RealtimePromptConsent.swift`.
//
// Rules:
// - The mark: the conversation counts the microphone samples it appends to OpenAI's input buffer since the Realtime
//   session started (the start buffer sent at readiness counts; muted input never goes, so it does not count): the
//   axis of `audio_start_ms`.
// - A shown prompt places the mark, at the moment of the show (``markShow()``): the session screen's `showPrompt`,
//   shown or refused, and the call of a tool with `RealtimeToolSpec.marksShow`. The yes to a shown prompt counts only
//   in an utterance that began after it (`RealtimePromptConsent`).
// - A sentence of the app that leads an answer and names the prompt's target moves the mark to the moment its audio
//   stopped, once it played out whole (`RealtimeConversation+AppSpeech.swift`), so the yes counts only after the
//   whole sentence. The conversation sees that end at the latest at the first buffer captured after it, so that
//   buffer, captured at or after the moment, places the moved mark the same way.
// - The mark lies by capture time. Microphone audio captured before the show can still be on its way from the engine
//   when the show happens, so the conversation notes the time on the engine's host clock (`Dependencies.hostClock`,
//   the clock of the capture times in `RealtimeAudioHandlers.input`) and the mark is pending. The first appended
//   buffer captured at or after that time places it: the input position after that buffer, in whole milliseconds
//   rounded up, so it lies after every sample captured before the show. A buffer without a capture time, and muted
//   input, never place it.
// - Each kept utterance while a mark stands, pending or placed, is compared with it: after it when the mark is placed
//   and the `audio_start_ms` of the utterance's counted `speech_started` is greater. A pending mark, no time, a start
//   that names another item, or a `committed` without its own start: not after. The moment of each tool call after
//   that says whether such an utterance came since the mark (`RealtimeToolTurn.utteranceAfterMark`). A new
//   conversation is a new Realtime session whose axis starts at zero: no mark.
// - The comparison is on the app's count, not a guarantee about OpenAI's clock. OpenAI's reference (not measured in
//   this repo) says `audio_start_ms` includes `prefix_padding_ms`, so speech that starts within the padding after the
//   show counts as not after.
// - `client.log`, never the text: per show, and per move after the app's sentence, `show mark pending` and
//   `show mark <ms> ms` when it is placed, and per kept utterance while a mark stands
//   `utterance start <ms|none> vs mark <ms ms|pending>: after|not-after`.

extension RealtimeConversation {
  /// The mark of the last shown prompt on the input audio axis.
  enum ShowMark: Equatable {
    /// The prompt was shown at this time on the host clock; no buffer captured at or after it came yet.
    case pending(shownAt: TimeInterval)
    /// The input position, in ms, after the first appended buffer captured at or after the show.
    case placed(ms: Int)

    var ms: Int? {
      if case let .placed(ms) = self { ms } else { nil }
    }
  }

  /// The position on the input audio axis of one conversation run, and the mark on it.
  struct InputMarkState {
    /// Microphone samples appended to OpenAI's input buffer in this run: the position on the axis of
    /// `audio_start_ms`.
    var inputSamples = 0
    /// The mark of the last shown prompt in this run; `nil`: no prompt shown yet.
    var mark: ShowMark?
    /// A kept utterance since the mark began after it.
    var afterMark = false
    /// The counted `speech_started` of the utterance in progress.
    var speechStart: SpeechStart?
    /// The item of the last kept utterance in this run (`RealtimeToolTurn.utteranceItem`).
    var lastUtterance: String?
  }

  /// A counted `speech_started`: the item it names and its `audio_start_ms` (`nil` when the event carries none).
  struct SpeechStart {
    let item: String?
    let ms: Int?
  }

  /// Microphone audio went to OpenAI's input buffer: the position moves by its samples. The first buffer captured at
  /// or after the show places its pending mark after itself. A sentence of the app that led an answer and played out
  /// whole by now moves the mark first (`RealtimeConversation+AppSpeech.swift`), so this buffer can place it.
  func inputAppended(_ pcm: Data, capturedAt: TimeInterval?) {
    inputMark.inputSamples += RealtimeAudioFormat.samples(in: pcm)
    leadMayHaveEnded()
    guard case let .pending(shownAt) = inputMark.mark, let capturedAt, capturedAt >= shownAt else { return }
    inputMark.mark = .placed(ms: inputMs)
    handlers.diagnostic(.showMark(ms: inputMs))
  }

  /// A prompt is shown now: the mark is pending at this moment on the host clock, and no utterance counts as after it
  /// yet.
  func markShow() {
    moveMark(to: dependencies.hostClock())
  }

  /// The mark is pending at `moment` on the host clock (now, or a moment that just passed), and no utterance counts as
  /// after it yet.
  func moveMark(to moment: TimeInterval) {
    inputMark.mark = .pending(shownAt: moment)
    inputMark.afterMark = false
    handlers.diagnostic(.showMark(ms: nil))
  }

  /// A counted `speech_started` opens the utterance in progress.
  func noteSpeechStart(item: String?, ms: Int?) {
    inputMark.speechStart = SpeechStart(item: item, ms: ms)
  }

  /// The `speech_started` of the committed utterance, used up whether the utterance is kept or dropped, so a
  /// `committed` without its own start finds none.
  func takeSpeechStart() -> SpeechStart? {
    defer { inputMark.speechStart = nil }
    return inputMark.speechStart
  }

  /// A kept utterance against the mark: after it when the mark is placed and its `audio_start_ms` is greater. A
  /// pending mark, no time, a start that names another item, or no mark: not after. Logged only while a mark stands.
  func compareUtterance(_ item: String?, start: SpeechStart?) {
    inputMark.lastUtterance = item
    guard let mark = inputMark.mark else { return }
    let startMs = start.flatMap { start in start.item == nil || item == nil || start.item == item ? start.ms : nil }
    let after = mark.ms.flatMap { mark in startMs.map { $0 > mark } } ?? false
    handlers.diagnostic(.utteranceCompared(startMs: startMs, markMs: mark.ms, after: after))
    if after { inputMark.afterMark = true }
  }

  /// The input position in whole milliseconds, rounded up, so the mark never lies before audio it counts.
  private var inputMs: Int {
    let rate = RealtimeAudioFormat.sampleRate
    return (inputMark.inputSamples * 1000 + rate - 1) / rate
  }
}
