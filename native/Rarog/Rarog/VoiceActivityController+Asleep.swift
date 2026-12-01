import Foundation
import RarogActivity
import RarogUI

// The asleep conversation's tile in the voice Live Activity's controller (`VoiceActivityController`). Owner: voice
// agent. The rules run with the ActivityKit fake in `VoiceActivityControllerTests+Asleep.swift`.
//
// - The end of a conversation whose report finds the microphone's sleep set (`AppMicrophone.asleep`, which the
//   conversation's owner sets before that report) ends the conversation's tile with the asleep state: "Conversation
//   asleep", Resume with the sleep's value, no countdown, no stale date, and a dismissal at the sleep's `until`, which
//   the system carries out with no process running. Every other end takes the tile off at once.
// - The tile stands only while the microphone carries the same sleep: its end or another value (a manual start,
//   dictation, a logout, a resume used or refused, the hour) takes it off at once. The controller keeps its id apart
//   from the running recording's tile, so the background rule never counts it.
// - A new recording's request waits until the asleep tile's end went through, since on the Lock Screen an ended tile
//   lies over a new one.
// - The value goes only into the tile's state, never into a line; after the process ends nothing restores it, and the
//   launch takes the leftover tile off (`start()`).

extension VoiceActivityController {
  /// The microphone no longer carries the asleep tile's sleep: the tile goes at once.
  func followAsleep() {
    guard let tile = asleepTile, microphone.asleep?.value != tile.value else { return }
    endAsleepTile()
  }

  /// The recording ended while the microphone carries a sleep: the shown conversation's tile ends as asleep, left on
  /// the screen until the sleep's end. `false` = no such end (no tile, not a conversation, no sleep); the caller ends
  /// the tile at once.
  func endShownAsleep() -> Bool {
    guard let shown, shown.state.kind == .conversation, let asleep = microphone.asleep,
      let state = Self.asleepState(shown.state, value: asleep.value)
    else { return false }
    // A tile of an earlier sleep, should one still stand, leaves for this one.
    endAsleepTile()
    self.shown = nil
    asleepTile = (shown.id, asleep.value)
    enqueue { system in await system.end(shown.id, final: state, dismissal: .after(asleep.until)) }
    return true
  }

  /// Takes the asleep tile off at once; `true` = there was one.
  @discardableResult
  func endAsleepTile() -> Bool {
    guard let tile = asleepTile else { return false }
    asleepTile = nil
    asleepLeaving += 1
    enqueue { [weak self] system in
      await system.end(tile.id, final: nil, dismissal: .immediate)
      self?.asleepLeaving -= 1
    }
    return true
  }

  /// The asleep tile's state: the conversation's subject and start, the asleep phase with the resume value, no end.
  static func asleepState(_ shown: State, value: MicrophoneResumeValue) -> State? {
    guard let resume = VoiceActivityResumeKey(text: value.text) else { return nil }
    return State(
      kind: .conversation, phase: .asleep, scope: shown.scope, project: shown.project, name: shown.name,
      startedAt: shown.startedAt, resume: resume)
  }
}
