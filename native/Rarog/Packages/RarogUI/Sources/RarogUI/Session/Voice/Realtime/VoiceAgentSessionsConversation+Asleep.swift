import Foundation
import RarogContract
import RarogCore

// The asleep conversation across sessions and its resume, in its owner (`VoiceAgentSessionsConversation`). Owner:
// voice agent. Only a conversation with the loop falls asleep.
//
// - Memory: an end with an asleep reason (`VoiceAgentSession.asleepReason`: the hour, an audio interruption, a dropped
//   OpenAI or Soniox socket, a missing speech key, the lost server) leaves ``VoiceAgentAsleepMemory`` in the process's
//   memory: the moment of the sleep on the wall clock and on the owner's monotonic clock, the login, the sessions of
//   the conversation with their `conversation` token and list state (taken before the host's end clears its board),
//   whether the app's list then came from the live stream, and a random one-time resume value. Nothing of it is
//   stored or logged; after the process ends there is nothing to resume.
// - The app's microphone carries the sleep (`DictationCenter.asleep`: until when, with which value), set before the
//   end's report reaches its observers, so the voice Live Activity can keep the tile. The memory holds only while the
//   microphone carries its value: any claim of the microphone (a manual start, dictation, another conversation, also
//   one that still prepares) clears it there.
// - The memory goes, and the microphone's observers learn it, at: a manual start, any claim of the microphone, a
//   logout, another login or server, the loop's consent withdrawn (the mode's or the voice agent's too), the owner's
//   end, the hour (``VoiceAgentSessionsConversation/asleepHour``) on either clock, since the monotonic clock stops
//   while the device sleeps and the wall clock can be set back, so exactly an hour is already gone; a timer reports it
//   and every read checks it, also back from a suspended process. A resume entry uses it up, started or refused.
// - Entries, which `VoiceAgentResumeTrigger` calls in the active scene only:
//   ``VoiceAgentSessionsConversation/resume(value:)`` for the tile's button, with the value it carries, and
//   ``VoiceAgentSessionsConversation/resume(fromSession:)`` for a session's notification.
//   A value or session that does not match the memory changes nothing and leaves a newer memory. A match uses the
//   memory up before anything awaits, then the conversation starts as a manual start does (the opening list with its
//   refusals), with the new host given the remembered sessions and what changed while it slept
//   (`VoiceAgentSessionsHost+Resume.swift`).
// - A resume never takes the microphone from anything: a microphone claimed since the sleep has no memory. It needs
//   the scene active, the loop on the server and its consent; they are checked again after the opening list together
//   with the hour, and until the conversation is ready a change of them ends it with the microphone closed.

/// What the owner remembers of a conversation across sessions that fell asleep.
struct VoiceAgentAsleepMemory: Sendable, Equatable {
  /// The moment of the sleep on the wall clock and on the owner's monotonic clock (`VoiceScheduler.now`).
  let since: Date
  let sinceUptime: TimeInterval
  /// The app's login at the sleep (`VoiceAgentBackend.loginEpoch`).
  let login: Int
  /// The sessions of the conversation at the sleep, by session id.
  let members: [VoiceAgentAsleepMember]
  /// The app's session list at the sleep came from the live stream (online, not stale).
  let fresh: Bool
  let value: MicrophoneResumeValue

  /// When the memory goes by itself, on the wall clock.
  var until: Date { since.addingTimeInterval(VoiceAgentSessionsConversation.asleepHour) }

  /// Less than an hour passed since the sleep on both clocks.
  func alive(now: Date, uptime: TimeInterval) -> Bool {
    let hour = VoiceAgentSessionsConversation.asleepHour
    return now.timeIntervalSince(since) < hour && uptime - sinceUptime < hour
  }
}

/// A resume that runs: the memory it used up and the session a notification asked about.
struct VoiceAgentResumeRun: Sendable, Equatable {
  let memory: VoiceAgentAsleepMemory
  let lead: String?

  /// What the new host gets.
  var forHost: VoiceAgentResume {
    VoiceAgentResume(members: memory.members, freshAtSleep: memory.fresh, lead: lead)
  }
}

extension VoiceAgentSessionsConversation {
  /// What a resume entry did.
  enum ResumeOutcome: Sendable, Equatable {
    case started
    /// No asleep conversation with this value or this session: nothing changed and the asleep conversation stays.
    case unknown
    /// The asleep conversation is used up and nothing started: the scene is not active, or the loop is off on the
    /// server or without its consent.
    case refused
    /// The start went as a manual start that did not start (refused with its sentence, cancelled).
    case start(StartOutcome)
  }

  /// How long the owner remembers an asleep conversation.
  nonisolated static let asleepHour: TimeInterval = 3600

  /// The app's session list comes from the live stream.
  static func fresh(_ state: AppState) -> Bool { state.global == .online && !state.listStale }

  /// The asleep conversation this owner remembers now; `nil` = none (also one whose rules just took it).
  var asleepConversation: VoiceAgentAsleepMemory? {
    checkAsleep()
    return asleep
  }

  /// The tile's button: the conversation resumes when `value` is the asleep conversation's.
  @discardableResult
  func resume(value: MicrophoneResumeValue) async -> ResumeOutcome {
    guard let memory = asleepConversation, memory.value == value else { return .unknown }
    return await resume(memory, lead: nil)
  }

  /// A session's notification: the conversation resumes from that session's report when it belonged to the asleep
  /// conversation and is open to the voice agent (Google Vertex).
  @discardableResult
  func resume(fromSession sessionId: String) async -> ResumeOutcome {
    guard let memory = asleepConversation, memory.members.contains(where: { $0.sessionId == sessionId }),
      backend.voiceAgentAccess(sessionId) == .open
    else { return .unknown }
    return await resume(memory, lead: sessionId)
  }

  private func resume(_ memory: VoiceAgentAsleepMemory, lead: String?) async -> ResumeOutcome {
    // Used up before anything awaits: a second press, a stale tile or a replayed value finds nothing.
    forgetAsleep()
    guard !isActive, entry == .start, scenePhase == .active, loopOn else {
      backend.trace("voice-agent: resume refused", budget: .voiceAgent)
      return .refused
    }
    let outcome = await begin(resume: VoiceAgentResumeRun(memory: memory, lead: lead))
    return outcome == .started ? .started : .start(outcome)
  }

  /// The loop is on for a start now: the server offers it and the user consented to its text.
  var loopOn: Bool { backend.state.loopOn(sonioxAllowed: sonioxAllowed, loopAllowed: settings.loopAllowed) }

  /// Until the resumed conversation is ready, the scene must stay active and the loop on; `nil` = they hold, or no
  /// resume runs.
  func resumeReason() -> VoiceAgentWatch.Reason? {
    guard resuming != nil, session?.isReady != true else { return nil }
    if scenePhase != .active { return .background }
    if !loopOn { return .disabled }
    return nil
  }

  /// After the opening list: the resume's rules still hold and its hour has not passed.
  func resumeHolds() -> Bool {
    guard let run = resuming else { return true }
    return resumeReason() == nil && run.memory.alive(now: now(), uptime: scheduler.now)
  }

  /// The ended conversation fell asleep: the memory, the microphone's sleep, the timer of the hour. A conversation
  /// without the loop, or one ended on the user's order, leaves nothing.
  func fallAsleep(after session: VoiceAgentSession) {
    guard let host, host.loop, session.asleepReason != nil else { return }
    let state = backend.state
    let members = host.members().map { member in
      VoiceAgentAsleepMember(
        sessionId: member.sessionId, conversation: member.conversation,
        state: state.sessions[member.sessionId].map { VoiceAgentListState.of($0, in: state) } ?? .other)
    }
    forgetAsleep()
    let memory = VoiceAgentAsleepMemory(
      since: now(), sinceUptime: scheduler.now, login: backend.loginEpoch, members: members,
      fresh: Self.fresh(state), value: .random())
    asleep = memory
    microphone.fallAsleep(MicrophoneAsleep(until: memory.until, value: memory.value))
    asleepTimer = scheduler.schedule(after: Self.asleepHour) { [weak self] in self?.checkAsleep() }
    backend.trace("voice-agent: asleep with \(host.count(members.count, "session"))", budget: .voiceAgent)
    watch()
  }

  /// The memory goes when one of its rules says so (the list above).
  func checkAsleep() {
    guard let asleep else { return }
    let state = backend.state
    let holds =
      asleep.alive(now: now(), uptime: scheduler.now) && microphone.asleep?.value == asleep.value
      && state.auth == .loggedIn && backend.loginEpoch == asleep.login && settings.loopAllowed
    if !holds { forgetAsleep() }
  }

  /// No asleep conversation any more; the microphone's observers learn it.
  func forgetAsleep() {
    guard let asleep else { return }
    self.asleep = nil
    asleepTimer?.cancel()
    asleepTimer = nil
    microphone.wake(asleep.value)
  }
}
