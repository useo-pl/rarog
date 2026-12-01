import Foundation
import Observation

// The time left of a running voice conversation in the app, without a view. Owner: voice agent. The lit circle of the
// conversation across sessions in the headers, the conversation's status row on the session screen and an Inbox
// card's voice strip read ``VoiceAgentTimeLeft/endsAt`` and draw the digits with the system timer
// (`VoiceAgentTimeLeftText`); this model only decides whether the time shows.
//
// - The time shows in the last ``VoiceAgentSession/endWarning`` seconds of a conversation that has an end
//   (`MicrophoneUse.endsAt`), never for a dictation; before that nothing differs from a conversation without it.
// - It follows the app's microphone (`DictationCenter`): every report re-reads what records. At the threshold the
//   conversation reports once with its phase unchanged, so the time appears also when nothing else happens; the
//   conversation's end (no use any more, or another use) removes it.
// - The conversation's threshold runs on its monotonic clock and the end is a wall date fixed at the start, so the
//   report can reach the model a fraction of a second before the date says 300 s. The window opens
//   ``VoiceAgentTimeLeft/margin`` early, so that report still shows the time.

/// Whether the time left of the running conversation shows, and until when it counts.
@MainActor
@Observable
final class VoiceAgentTimeLeft {
  /// How early the window opens on the wall clock, against the conversation's own threshold report.
  static let margin: TimeInterval = 1

  /// The end of the running conversation while its time shows; `nil` = no time to show.
  private(set) var endsAt: Date?

  @ObservationIgnored private let center: DictationCenter
  @ObservationIgnored private let now: () -> Date

  /// Follows `center` for its life; `now` is the wall clock (tests: a manual one).
  init(center: DictationCenter, now: @escaping () -> Date = Date.init) {
    self.center = center
    self.now = now
    center.observe { [weak self] in self?.evaluate() }
    evaluate()
  }

  /// Whether a conversation that ends at `endsAt` shows its time at `now`: from ``VoiceAgentSession/endWarning``
  /// seconds before the end (``margin`` early) until the end.
  static func shows(endsAt: Date?, now: Date) -> Bool {
    guard let endsAt else { return false }
    let left = endsAt.timeIntervalSince(now)
    return left > 0 && left < VoiceAgentSession.endWarning + margin
  }

  private func evaluate() {
    let use = center.use
    let end = use?.kind == .conversation ? use?.endsAt : nil
    let shown = Self.shows(endsAt: end, now: now()) ? end : nil
    if shown != endsAt { endsAt = shown }
  }
}
