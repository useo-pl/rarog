#if DEBUG
import Foundation
import RarogActivity
import RarogCore
import RarogUI

// Debug builds only: the asleep conversation's tile posted through ActivityKit without a conversation, for a
// screenshot of the real tile on a simulator, which has no voice conversation to put to sleep. Owner: voice agent.

extension VoiceActivityController {
  /// The launch environment key that asks for the asleep tile once the scene is first active.
  static let debugAsleepKey = "RAROG_UI_TEST_VOICE_ASLEEP"

  /// In a process launched with ``debugAsleepKey``, the first active scene requests a conversation's tile and ends
  /// it as asleep, left for an hour. Its Resume carries a value no memory holds, so a press opens the app and resumes
  /// nothing.
  func postAsleepIfAsked(_ phase: ScenePhase) {
    guard phase == .active, ProcessInfo.processInfo.environment[Self.debugAsleepKey] == "1",
      system.shownIds().isEmpty, let value = MicrophoneResumeValue(text: UUID().uuidString.lowercased())
    else { return }
    let at = now()
    let running = State(kind: .conversation, phase: .standby, scope: .allSessions, startedAt: at, endsAt: at + 3570)
    guard let id = try? system.request(running, staleDate: running.endsAt, gone: { _ in }),
      let asleep = Self.asleepState(running, value: value)
    else { return }
    enqueue { system in await system.end(id, final: asleep, dismissal: .after(at + 3600)) }
  }
}
#endif
