import Foundation
import RarogCore

// What resumes the asleep conversation across sessions from outside the app's screens, for its owner's entries
// (`VoiceAgentSessionsConversation+Asleep.swift`). Owner: voice agent. The root of the app feeds it: the Resume
// address of the voice Live Activity (`PushRouting.resumeValue(url:)`), every tap on a notification
// (`PushState.lastTap`, also the value the root reads at launch) and every scene phase right after the conversation's
// owner learned it, so an entry never sees a scene phase older than this type's.
//
// - One pending trigger: a press or a tap that may resume waits for the active scene, and a later one replaces it. A
//   scene that goes to the background drops it, so a cancelled unlock or a return to the background opens nothing,
//   and so does a wait longer than ``VoiceAgentResumeTrigger/patience`` (what came in the background and never
//   brought the app forward has no scene change to drop it).
//   An entry runs only in the active scene: an entry called outside it uses the asleep conversation up and refuses.
// - A tap is handled once by its serial, at first sight, whether it resumes or not; a tap refused while a
//   conversation ran therefore never wakes a later sleep. Only a question, a permission or an error of a session
//   waits; any other tap only navigates, as the root's push routing does anyway.
// - When it fires, a tap resumes only when the system delivered it after the sleep the owner remembers then and not
//   after now (`PushTap.resumes(asleepSince:now:)`), through the entry from its session; otherwise nothing changes.
// - A press gives its value to the tile's entry, which resumes only on the remembered value. A press and a tap of one
//   preparation give one conversation: the first entry uses the asleep conversation up, the second finds none.
// - Nothing here stores or logs the value; it lives in memory only until the entry gets it.

/// The presses and taps that resume the asleep conversation across sessions, held until the scene is active.
@MainActor
final class VoiceAgentResumeTrigger {
  /// The owner's side: when the remembered conversation fell asleep, and its two resume entries.
  struct Entries {
    /// The moment of the sleep the owner remembers now; `nil` = nothing asleep.
    var asleepSince: @MainActor () -> Date?
    /// The tile's Resume (`VoiceAgentSessionsConversation.resume(value:)`).
    var press: @MainActor (MicrophoneResumeValue) async -> Void
    /// A session's notification (`VoiceAgentSessionsConversation.resume(fromSession:)`).
    var session: @MainActor (String) async -> Void
  }

  private enum Pending {
    case press(MicrophoneResumeValue)
    case tap(PushTap)
  }

  /// How long a press or a tap waits for the active scene.
  static let patience: TimeInterval = 60

  private let entries: Entries
  private let now: @MainActor () -> Date
  private var pending: (what: Pending, since: Date)?
  /// The serial of the last tap seen; `nil` = none yet.
  private var handledTap: Int?
  /// The last scene phase the root reported; the app starts in front, as the owner assumes.
  private var scenePhase: ScenePhase = .active

  init(entries: Entries, now: @escaping @MainActor () -> Date) {
    self.entries = entries
    self.now = now
  }

  /// The trigger of the app's owner: its remembered sleep and its entries, on the owner's clock.
  static func live(owner: VoiceAgentSessionsConversation) -> VoiceAgentResumeTrigger {
    VoiceAgentResumeTrigger(
      entries: Entries(
        asleepSince: { [weak owner] in owner?.asleepConversation?.since },
        press: { [weak owner] value in await owner?.resume(value: value) },
        session: { [weak owner] id in await owner?.resume(fromSession: id) }),
      now: { [weak owner] in owner?.now() ?? Date() })
  }

  /// The tile's Resume opened the app with `value`.
  func pressed(_ value: MicrophoneResumeValue) {
    pending = (.press(value), now())
    fire()
  }

  /// The last tap on a notification (`PushState.lastTap`); a serial seen before changes nothing.
  func tapped(_ tap: PushTap?) {
    guard let tap, tap.serial != handledTap else { return }
    handledTap = tap.serial
    guard let kind = tap.kind, PushTap.resumingKinds.contains(kind), tap.target != nil else { return }
    pending = (.tap(tap), now())
    fire()
  }

  /// The scene phase, reported after the conversation's owner learned it.
  func scene(_ phase: ScenePhase) {
    scenePhase = phase
    switch phase {
    case .background: pending = nil
    case .active: fire()
    case .inactive: break
    }
  }

  private func fire() {
    guard scenePhase == .active, let pending else { return }
    self.pending = nil
    // A press or a tap that came in the background and never brought the app forward waits with no scene change to
    // drop it; past the patience it must not open the microphone at an activation that has another reason.
    guard (0...Self.patience).contains(now().timeIntervalSince(pending.since)) else { return }
    let entries = entries
    switch pending.what {
    case let .press(value):
      // Immediate: the entry's checks run now, in the scene this type just saw active.
      Task.immediate { await entries.press(value) }
    case let .tap(tap):
      guard let since = entries.asleepSince(), tap.resumes(asleepSince: since, now: now()),
        let session = tap.target?.sessionId
      else { return }
      Task.immediate { await entries.session(session) }
    }
  }
}
