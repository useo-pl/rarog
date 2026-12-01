import Foundation
import Observation
import RarogContract
import RarogCore

// The owner of the voice conversation across sessions. Owner: voice agent. It belongs to the root of the app, above
// navigation, so going from the list to a session and back does not end the conversation. It has no view of its own:
// a view reads `entry`, `isActive`, `indicator`, `prompt` and `levels` and calls `start()`, `end()`, `circleTapped()`
// (on the loop's standby it ends the standby, otherwise the conversation) and `dismissNotice()`;
// the rules stand here, so the tests run on macOS.
//
// - Entry rule (`VoiceAgentSessionsEntry`): no button where the mode is not offered
//   (`AppState.companionSessionsOffered`), consent first where the voice agent's or the mode's own is missing
//   (`VoiceAgentSettings.sessionsAllowed`), otherwise a start. The conversation at a session does not depend on
//   the mode's consent.
// - Keys ahead: the list button standing as a start fetches both keys ahead (`prefetchKeys`), and a start fetches
//   them right away (`forStart`), before the opening list it awaits.
// - One host per conversation: a start builds a new `VoiceAgentSessionsHost`, awaits its opening list (`prepare()`;
//   a refusal is the start's outcome with an existing end sentence), then builds the `VoiceAgentSession`. The host's
//   end check holds the session weakly; the session holds the host.
// - One microphone: right before the start the conversation takes the app's microphone (`DictationCenter`), as the
//   session screen's conversation does: a running conversation at a session ends, and so does dictation; a
//   conversation at a session or dictation that starts later ends this one (`VoiceAgentSession.handOff`).
// - Ends: the end action, the app in the background (`scene(_:)`; not a conversation past its readiness gate that
//   the background rule keeps, `BackgroundRecording`), a logout, another login, the mode not offered, the mode's
//   consent withdrawn, the lost server connection (`AppState.global` offline; in the background only when the stream
//   has not come back online within ``VoiceAgentSessionsConversation/backgroundOutageGrace`` of the first offline),
//   an audio interruption, a Soniox failure, a read session's new conversation. The owner's own reasons reach the
//   host as `ownerReason`, so they end through the core's end check with their reason and sentence. Every end reaches
//   the host as `conversationEnded()`, from the session's indicator, whatever ended it.
// - While a conversation runs or its opening list is read, each change of the store's state, of the consent or of the
//   background rule's inputs (the tile, the lock) checks the end rules (`observe()`), so a withdrawn consent, the
//   tile removed or the lock ends the conversation without any call from a view.
// - The loop: a start reads `AppState.loopOn` once and builds its host with it (`VoiceAgentSessionsHost.loop`). Each
//   observation of a running conversation past its opening list passes the store's state to the host
//   (`VoiceAgentSessionsHost.sessionsChanged`), in front and in the background, so its notes see every session change,
//   also the session list the stream brings back after an outage. The owner passes the state always and keeps no
//   copy of it: without the loop the host ignores it, and the host's board compares each picture with its own lines,
//   so a picture seen twice gives nothing new.
// - The global stream in the background: while the conversation is ready and the loop is on
//   (`AppState.loopOn`), the owner asks the store to keep the global stream open in the background (`holdStream`,
//   `RarogStore.keepGlobalStreamInBackground`), and clears it at every other value, the end included. Only this owner
//   feeds it: dictation and the conversation at a session never hold the stream. Each session state change it sees
//   in the background while it holds the stream writes one `client.log` line with the state and its delay against
//   the session's `stateSince` in milliseconds, never the session's name.
// - Asleep: a conversation with the loop that ends without the user's order falls asleep; the owner remembers it for
//   an hour and resumes it from the conversation's tile or a session's notification
//   (`VoiceAgentSessionsConversation+Asleep.swift`). A manual start forgets it and works as without it.

/// What the list button does now (``VoiceAgentSessionsConversation/entry``).
enum VoiceAgentSessionsEntry: Sendable, Equatable {
  /// No button: the mode across sessions is not offered.
  case hidden
  /// The button leads to consent first: the voice agent's, the mode's own, or both.
  case consent
  /// The button starts the conversation.
  case start

  static func make(state: AppState, consented: Bool, sonioxAllowed: Bool) -> VoiceAgentSessionsEntry {
    guard state.companionSessionsOffered(sonioxAllowed: sonioxAllowed) else { return .hidden }
    return consented ? .start : .consent
  }
}

/// The voice conversation across sessions of the app: one at a time, above navigation.
@MainActor
@Observable
final class VoiceAgentSessionsConversation {
  /// What ``start()`` did.
  enum StartOutcome: Sendable, Equatable {
    case started
    /// The mode is not offered (``VoiceAgentSessionsEntry/hidden``).
    case notOffered
    /// The mode's consent is missing or for an older text (``VoiceAgentSessionsEntry/consent``).
    case consentNeeded
    /// A conversation runs or its opening list is read; nothing new starts.
    case running
    /// The start was refused; the indicator carries its sentence (`UICopy.voiceAgentStatus`) and stands in
    /// ``indicator`` too.
    case refused(VoiceAgentIndicator)
    /// The end action came while the opening list was read.
    case cancelled
  }

  /// A conversation runs or its opening list is read: the lit circle stands and ``end()`` ends it.
  private(set) var isActive = false
  /// State of the conversation as the conversation at a session shows it in its status row: connecting while the
  /// opening list is read, then the conversation's indicator, and after the end its end sentence until
  /// ``dismissNotice()``. `nil` = nothing to show.
  private(set) var indicator: VoiceAgentIndicator?
  /// The session the running conversation discusses (`VoiceAgentSessionsHost+Discussion.swift`), as the host
  /// reports it; no view shows it. `nil` when none is pointed at, the pointing was cleared or the conversation ended.
  private(set) var discussed: VoiceAgentDiscussed?
  /// The prompt of `show_prompt` that waits for the user's word (`VoiceAgentSessionsHost+Prompt.swift`), for its
  /// card; `nil` when none waits, it was sent or dropped, or the conversation ended.
  private(set) var prompt: VoiceAgentShownPrompt?
  /// Input and output levels of the running conversation for the bars of the lit circle in the list header; zero
  /// without one. Only the bars' view reads them, so their 50 ms updates redraw the bars alone. The running session
  /// writes them; the UIKit tests set them to draw the bars without a conversation.
  var levels = RealtimeLevels.zero

  /// The running conversation's end while its time left shows (the microphone's `VoiceAgentTimeLeft`), only for this
  /// owner's own conversation; `nil` otherwise. A view that reads it redraws when the time appears or goes.
  var timeLeft: Date? {
    guard isActive, let shown = microphone.timeLeft.endsAt, shown == session?.endsAt else { return nil }
    return shown
  }

  /// The host and the core of the running or the last conversation.
  @ObservationIgnored private(set) var host: VoiceAgentSessionsHost?
  @ObservationIgnored private(set) var session: VoiceAgentSession?

  @ObservationIgnored let backend: any VoiceAgentSessionsBackend
  @ObservationIgnored let settings: VoiceAgentSettings
  @ObservationIgnored let sonioxAllowed: Bool
  @ObservationIgnored let microphone: DictationCenter
  @ObservationIgnored let now: @MainActor () -> Date
  @ObservationIgnored private let dependencies: @MainActor (VoiceAgentKeys) -> RealtimeConversation.Dependencies
  @ObservationIgnored private var background = false
  /// The opening list of the start number ``run`` is being read.
  @ObservationIgnored private var preparing = false
  /// Number of the last start: a start that the end action and a newer start overtook builds nothing.
  @ObservationIgnored private var run = 0
  @ObservationIgnored private var watching = false
  @ObservationIgnored let scheduler: any VoiceScheduler
  @ObservationIgnored private let holdStream: @MainActor (Bool) -> Void
  /// The last value given to ``holdStream``.
  @ObservationIgnored private var streamHeld = false
  /// The stream outage seen in the background: its start on ``scheduler``'s clock and the check at the end of
  /// ``backgroundOutageGrace``. Online, a stream stopped on purpose, the foreground and the end clear it.
  @ObservationIgnored private var outage: (since: TimeInterval, check: VoiceTimer)?
  /// Each session's state at the last observation: the background state lines compare against it.
  @ObservationIgnored private var seenStates: [String: SessionState] = [:]
  /// The asleep conversation this owner remembers, its timer and the resume that runs now; only
  /// `VoiceAgentSessionsConversation+Asleep.swift` writes them.
  @ObservationIgnored var asleep: VoiceAgentAsleepMemory?
  @ObservationIgnored var asleepTimer: VoiceTimer?
  @ObservationIgnored var resuming: VoiceAgentResumeRun?
  /// The last scene phase the root reported; the root reports changes only, and the app starts in front.
  @ObservationIgnored var scenePhase: ScenePhase = .active

  /// How long the stream may stay down in the background before the conversation ends with the lost connection: a
  /// change of network on a locked phone drops the stream for a few seconds, and its own retries bring it back.
  static let backgroundOutageGrace: TimeInterval = 30

  /// `backend`: the route to Rarog and the app state (the store); `settings`: the device's voice agent settings with
  /// the mode's consent and the reading speed; `sonioxAllowed`: the build's Soniox flag; `microphone`: the app's one
  /// microphone; `dependencies`: socket, audio and clock around the key provider (app: production, tests: fakes);
  /// `scheduler`: the clock of the background outage's grace; `holdStream`: keep the global stream open in the
  /// background (app: the store's input).
  init(
    backend: any VoiceAgentSessionsBackend, settings: VoiceAgentSettings, sonioxAllowed: Bool,
    microphone: DictationCenter = .shared, now: @escaping @MainActor () -> Date = Date.init,
    scheduler: any VoiceScheduler = TaskVoiceScheduler(),
    holdStream: @escaping @MainActor (Bool) -> Void = { _ in },
    dependencies: @escaping @MainActor (VoiceAgentKeys) -> RealtimeConversation.Dependencies
  ) {
    self.backend = backend
    self.settings = settings
    self.sonioxAllowed = sonioxAllowed
    self.microphone = microphone
    self.now = now
    self.scheduler = scheduler
    self.holdStream = holdStream
    self.dependencies = dependencies
  }

  isolated deinit {
    // A new root (another server) drops the owner: the microphone, the host's data and the held stream must not
    // outlive it.
    host?.conversationEnded()
    session?.end()
    outage?.check.cancel()
    if streamHeld { holdStream(false) }
    asleepTimer?.cancel()
    if let asleep { microphone.wake(asleep.value) }
  }

  /// What the list button does now.
  var entry: VoiceAgentSessionsEntry {
    VoiceAgentSessionsEntry.make(
      state: backend.state, consented: settings.sessionsAllowed, sonioxAllowed: sonioxAllowed)
  }

  /// The list button turned to a start (it appeared, or the consent came): the store fetches both keys ahead, so a tap
  /// soon after starts without waiting for them. Nothing behind the consent, while a conversation runs or its
  /// opening list is read, or where the mode is not offered.
  func prefetchKeys() {
    guard entry == .start, !isActive else { return }
    backend.prefetchCompanionKeys(forStart: false)
  }

  /// The list button: a new host reads the opening list, then the conversation takes the microphone and starts. An
  /// asleep conversation is forgotten: the start is a new conversation, as without it.
  @discardableResult
  func start() async -> StartOutcome {
    switch entry {
    case .hidden: return .notOffered
    case .consent: return .consentNeeded
    case .start: break
    }
    guard !isActive else { return .running }
    forgetAsleep()
    resuming = nil
    if let reason = ownReason() {
      indicator = .closed(reason)
      return .refused(.closed(reason))
    }
    return await begin(resume: nil)
  }

  /// A start past the entry rule: the host, the opening list, then the conversation. `resume`: what the new host gets
  /// of the asleep conversation it resumes, after its opening list, while the resume's rules still hold
  /// (`VoiceAgentSessionsConversation+Asleep.swift`).
  func begin(resume: VoiceAgentResumeRun?) async -> StartOutcome {
    resuming = resume
    // The keys come while the opening list is read, not after it.
    backend.prefetchCompanionKeys(forStart: true)
    run += 1
    let number = run
    // The loop is read once, at the start: the host serves one conversation with or without it.
    let loop = backend.state.loopOn(sonioxAllowed: sonioxAllowed, loopAllowed: settings.loopAllowed)
    let host = VoiceAgentSessionsHost(backend: backend, sonioxAllowed: sonioxAllowed, loop: loop, now: now)
    host.ownerReason = { [weak self] in self?.ownReason() }
    // The host's discussed session and waiting prompt are also what the app's microphone reports the conversation
    // is about (`VoiceAgentHost.microphoneSubject`), so each change reaches it too.
    host.onDiscussed = { [weak self, weak host] value in
      guard let self, let host, host === self.host else { return }
      self.discussed = value
      self.session?.reportUse()
    }
    host.onPrompt = { [weak self, weak host] value in
      guard let self, let host, host === self.host else { return }
      self.prompt = value
      self.session?.reportUse()
    }
    self.host = host
    discussed = nil
    prompt = nil
    session = nil
    preparing = true
    isActive = true
    indicator = .connecting
    // The microphone goes to this start at once, so a recording that begins while the opening list is read is the
    // newer one and keeps it (`handOff()`).
    microphone.claim(self)
    watch()
    let refusal = await host.prepare()
    guard number == run, preparing else {
      host.conversationEnded()
      if number == run { resuming = nil }
      // Stopped while the list was read: by the end action, by a newer recording, or by an end reason.
      if number == run, case let .closed(reason)? = indicator { return .refused(.closed(reason)) }
      return .cancelled
    }
    preparing = false
    if let refusal {
      resuming = nil
      host.conversationEnded()
      let shown = Self.indicator(refusal)
      isActive = false
      indicator = shown
      return .refused(shown)
    }
    if let resume {
      // The awaited list gave the resume's rules time to change: the scene, the loop, the consent, the hour.
      guard resumeHolds() else {
        resuming = nil
        host.conversationEnded()
        isActive = false
        indicator = nil
        return .cancelled
      }
      host.resume(resume.forHost, listFresh: Self.fresh(backend.state))
    }
    let session = VoiceAgentSession(
      host: host, speechSpeed: settings.speechSpeed, backend: backend, dependencies: dependencies)
    host.requestEndCheck = { [weak session] in session?.observe() }
    session.onIndicator = { [weak self, weak session] next in
      guard let self, let session else { return }
      self.shown(next, by: session)
    }
    session.onLevels = { [weak self, weak session] next in
      guard let self, let session, session === self.session else { return }
      self.levels = next
    }
    self.session = session
    microphone.claim(session)
    session.start()
    if let reason = session.closedBy { return .refused(.closed(reason)) }
    return .started
  }

  /// The lit circle's end action: ends the running conversation, or the start whose opening list is read.
  func end() {
    guard preparing else {
      session?.end()
      return
    }
    preparing = false
    isActive = false
    indicator = nil
    host?.conversationEnded()
  }

  /// A tap on the lit circle: while the indicator stands by it ends the standby and the conversation goes on
  /// (`VoiceAgentSessionsHost.wake()`); otherwise it ends the conversation (``end()``), also on a standby the
  /// indicator does not show (muted, or a report that plays), where the circle's label says End.
  func circleTapped() {
    if !preparing, isActive, indicator == .standby, host?.wake() == true { return }
    end()
  }

  /// The app state or the consent changed: an end rule ends the running conversation with its reason. The owner
  /// calls it itself while a conversation runs; calling it more often changes nothing.
  func observe() {
    checkAsleep()
    noteBackgroundStates()
    trackOutage()
    checkEnds()
    syncStreamHold()
    feedHost()
  }

  /// The running conversation's host sees the store's state at each observation, in front and in the background; the
  /// host's own loop flag decides whether it does anything with it.
  private func feedHost() {
    guard isActive, !preparing else { return }
    host?.sessionsChanged(backend.state)
  }

  private func checkEnds() {
    if preparing, let reason = host?.endReason() {
      // The reason may be gone when the list arrives; the start it met stays stopped.
      end()
      indicator = .closed(reason)
      return
    }
    guard let session, session.isActive else { return }
    session.observe()
  }

  /// The scene phase of the app: in the background no start begins, and the running conversation ends unless the
  /// background rule keeps it (``ownReason()``).
  func scene(_ phase: ScenePhase) {
    scenePhase = phase
    background = phase == .background
    observe()
  }

  /// A tap on the end sentence: it goes; a running conversation keeps its state.
  func dismissNotice() {
    guard !isActive, indicator != nil else { return }
    if let session, session.indicator != nil {
      session.dismissNotice()
    } else {
      indicator = nil
    }
  }

  // MARK: - Ends

  /// Every indicator of the conversation: the lit circle's state, and at the end the host learns it.
  private func shown(_ next: VoiceAgentIndicator?, by session: VoiceAgentSession) {
    guard session === self.session else { return }
    indicator = next
    defer { syncStreamHold() }
    guard isActive, !session.isActive else { return }
    isActive = false
    resuming = nil
    // Before the host's end clears its board, which holds the sessions of the conversation.
    fallAsleep(after: session)
    host?.conversationEnded()
    discussed = nil
    prompt = nil
    levels = .zero
    clearOutage()
  }

  /// The owner's end reasons for the host (``VoiceAgentSessionsHost/ownerReason``). The background ends a start, the
  /// opening list and a conversation still connecting; it keeps a ready one while the background rule says so.
  private func ownReason() -> VoiceAgentWatch.Reason? {
    if background, !settings.background.keeps(running: session?.isReady == true) { return .background }
    if !settings.sessionsAllowed { return .disabled }
    if let reason = resumeReason() { return reason }
    if background {
      if let outage, scheduler.now - outage.since >= Self.backgroundOutageGrace { return .connectionLost }
    } else if case .offline = backend.state.global {
      return .connectionLost
    }
    return nil
  }

  // MARK: - The stream in the background

  /// The store keeps the global stream open in the background while the conversation is ready and the loop is on;
  /// only a change reaches it.
  private func syncStreamHold() {
    let hold =
      isActive && session?.isReady == true
      && backend.state.loopOn(sonioxAllowed: sonioxAllowed, loopAllowed: settings.loopAllowed)
    guard hold != streamHeld else { return }
    streamHeld = hold
    holdStream(hold)
  }

  /// An offline stream in the background starts the outage's grace; the check at its end runs the end rules
  /// (``ownReason()``). Retries between (connecting, offline again) keep the first start; online, a stream stopped on
  /// purpose (idle), the foreground and the end clear it.
  private func trackOutage() {
    guard background, isActive else { return clearOutage() }
    switch backend.state.global {
    case .online, .idle:
      clearOutage()
    case .connecting:
      break
    case .offline:
      guard outage == nil else { return }
      let since = scheduler.now
      let check = scheduler.schedule(after: Self.backgroundOutageGrace) { [weak self] in self?.observe() }
      outage = (since, check)
    }
  }

  private func clearOutage() {
    outage?.check.cancel()
    outage = nil
  }

  /// One `client.log` line per session state change seen in the background while the stream is held: the state and
  /// its delay against the session's `stateSince`, in milliseconds.
  private func noteBackgroundStates() {
    let sessions = backend.state.sessions
    let states = sessions.mapValues(\.state)
    defer { seenStates = states }
    guard background, streamHeld else { return }
    for (id, state) in states.sorted(by: { $0.key < $1.key }) {
      guard let seen = seenStates[id], seen != state,
        let since = sessions[id].flatMap({ ServerTime.parse($0.stateSince) })
      else { continue }
      let delay = Int((now().timeIntervalSince(since) * 1000).rounded())
      backend.trace("voice-agent: state in background \(state.rawValue) after \(delay)", budget: .voiceAgent)
    }
  }

  /// While a conversation runs or its opening list is read, the next change of the store's state, of the consent or of
  /// the background rule's inputs (the tile, the lock) checks the end rules. The change comes before the new value is
  /// in place, so the check runs on the next turn of the main actor.
  func watch() {
    guard !watching else { return }
    watching = true
    let owner = WeakOwner(self)
    withObservationTracking {
      _ = backend.state
      _ = settings.sessionsAllowed
      _ = settings.background.keeps(running: true)
    } onChange: {
      Task { @MainActor in
        guard let self = owner.value as? VoiceAgentSessionsConversation else { return }
        self.watching = false
        // The asleep conversation follows the login and the consent too.
        guard self.isActive || self.asleep != nil else { return }
        self.observe()
        self.watch()
      }
    }
  }

  /// A refused opening list as an existing end sentence.
  private static func indicator(_ refusal: VoiceAgentSessionsHost.PrepareRefusal) -> VoiceAgentIndicator {
    switch refusal {
    case .loggedOut: .closed(.loggedOut)
    case .off: .closed(.disabled)
    case .unavailable: .ended(.unavailable)
    }
  }
}

extension VoiceAgentSessionsConversation: DictationHost {
  /// A recording or a conversation at a session takes the microphone while the opening list is read: the start is
  /// given up. A running conversation is its session's to end (`VoiceAgentSession.handOff()`).
  func handOff() {
    guard preparing else { return }
    end()
  }
}

#if os(iOS)
extension VoiceAgentSessionsConversation {
  /// The app's owner, made once at the root of the app: the store as the route to Rarog, the device's voice agent
  /// settings, the build's Soniox flag, the app's one microphone and the device's audio.
  static func live(store: RarogStore) -> VoiceAgentSessionsConversation {
    VoiceAgentSessionsConversation(
      backend: store, settings: store.voiceAgent, sonioxAllowed: store.dictation.sonioxAllowed,
      holdStream: { [weak store] keep in store?.keepGlobalStreamInBackground(keep) },
      dependencies: { keys in
        .production(
          keys: keys, audio: VoiceChatAudio(), scheduler: TaskVoiceScheduler(),
          speech: RealtimeConversation.Speech(keys: keys))
      })
  }
}
#endif
