import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The asleep conversation across sessions in its owner (`VoiceAgentSessionsConversation+Asleep.swift`): which ends
// leave a memory, what it holds, the microphone's sleep set before the end's report, and every way the memory goes.
// Fakes: the route to Rarog `FakeVoiceAgentBackend`, `VoiceAgentFakeDevice`, `ManualScheduler` with a wall clock the
// test moves, a microphone center of its own per test. All session data is synthetic. Owner: voice agent.

@MainActor
func asleepEventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// An owner with the loop over the fakes, on a phone with its tile up. Session `id-a` (atlas) waits, session `id-b`
/// (demo) works; the conversation points at demo, so demo belongs to it.
@MainActor
final class AsleepRig {
  let backend = FakeVoiceAgentBackend()
  let settings = VoiceAgentSettings(preferences: .memory(), background: BackgroundRecording(noTiles: false))
  let center = DictationCenter()
  let device = VoiceAgentFakeDevice()
  let scheduler = ManualScheduler()
  var now = Sample.now
  private(set) var owner: VoiceAgentSessionsConversation!

  init(loop: Bool = true) {
    let sessions = [atlas(), demo("running")]
    backend.state = loop ? loopState(sessions) : appState(sessions)
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-b")])
    backend.turns["id-a"] = turnsAnswer([("user", "Plan the release."), ("assistant", "Release planned.")])
    backend.turns["id-b"] = turnsAnswer([("user", "Fix the build."), ("assistant", "Build fixed.")])
    settings.acceptConsent()
    settings.acceptLoopConsent()
    settings.background.tile(shown: true)
    owner = VoiceAgentSessionsConversation(
      backend: backend, settings: settings, sonioxAllowed: true, microphone: center, now: { [unowned self] in now },
      scheduler: scheduler, dependencies: { [unowned self] in self.device.dependencies($0) })
  }

  func atlas(_ state: String = "waiting-input") -> SessionSummary {
    session("id-a", project: "project", label: "atlas", state: state)
  }
  func demo(_ state: String = "waiting-input", extra: String = "") -> SessionSummary {
    session("id-b", project: "project", label: "demo", state: state, extra: extra)
  }

  /// The store shows `sessions` with the global stream at `global`, and the owner sees the change.
  func show(_ sessions: [SessionSummary], global: ConnectionStatus = .online) {
    var state = backend.state
    state.sessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
    state.global = global
    backend.state = state
    owner.observe()
  }

  /// Starts a conversation and brings it past its readiness gate.
  func ready() async throws {
    let before = device.sockets.count
    #expect(await owner.start() == .started)
    let session = try #require(owner.session)
    await device.ready(session, socketsBefore: before)
    #expect(await asleepEventually { session.isReady })
  }

  /// A ready conversation that read demo alone, so it points at demo.
  func discussingDemo() async throws {
    try await ready()
    let host = try #require(owner.host)
    #expect(!isError(await call(host, .readSessions, #"{"handles":["s2"]}"#)))
    #expect(host.members().map(\.sessionId) == ["id-b"])
  }

  /// The system interrupts the audio: an end that puts the conversation to sleep.
  func interrupt() async throws {
    try #require(device.audio.handlers).interrupted("test interruption")
    #expect(await asleepEventually { !owner.isActive })
  }

  /// The wall clock and the monotonic clock move together by `seconds`.
  func pass(_ seconds: TimeInterval) {
    now = now.addingTimeInterval(seconds)
    scheduler.advance(seconds)
  }

  /// The sessions the last conversation's app items ordered a report on, in order.
  func reports() -> [String] {
    device.socket.sent("conversation.item.create").compactMap { event in
      guard let item = event["item"] as? [String: Any], item["role"] as? String == "system",
        let text = (item["content"] as? [[String: Any]])?.first?["text"] as? String
      else { return nil }
      return ["atlas", "demo"].first { text.contains(VoiceAgentLoopText.reportOrder(name: $0)) }
    }
  }

  func dropOwner() { owner = nil }
}

/// Dictation as the microphone center sees it.
@MainActor
final class AsleepDictation: DictationHost {
  private(set) var handedOff = false
  func handOff() { handedOff = true }
}

@MainActor
@Suite("voice conversation across sessions: the asleep conversation's memory")
struct VoiceAgentSessionsConversationAsleepTests {
  // Catches a memory that misses a session of the conversation, its token or its state, or a tile that would see the
  // end before the sleep (the first report without a recording must already carry it).
  @Test("an end that puts the conversation to sleep leaves the memory, and the microphone carries it before the end")
  func memoryAtSleep() async throws {
    let rig = AsleepRig()
    try await rig.discussingDemo()
    var firstWithoutUse: MicrophoneAsleep??
    rig.center.observe { [center = rig.center] in
      if center.use == nil, firstWithoutUse == nil { firstWithoutUse = .some(center.asleep) }
    }
    try await rig.interrupt()
    let memory = try #require(rig.owner.asleepConversation)
    #expect(memory.members == [VoiceAgentAsleepMember(sessionId: "id-b", conversation: "conv-1", state: .working)])
    #expect(memory.fresh && memory.login == rig.backend.loginEpoch && memory.since == rig.now)
    #expect(rig.center.asleep == MicrophoneAsleep(until: rig.now.addingTimeInterval(3600), value: memory.value))
    #expect(firstWithoutUse == .some(rig.center.asleep), "the sleep stood at the first report without a recording")
    #expect(!rig.backend.traces.contains { $0.contains(memory.value.text) })
  }

  // Catches an end with an asleep reason that leaves no memory, and a list taken as live after the server was lost.
  @Test("the hour and the lost server leave the memory; after the lost server the list was not live",
    arguments: [true, false])
  func memoryAtOtherEnds(hour: Bool) async throws {
    let rig = AsleepRig()
    try await rig.discussingDemo()
    if hour {
      rig.device.scheduler.advance(VoiceAgentSession.sessionLimit)
      rig.device.scheduler.advance(5)
    } else {
      rig.show([rig.atlas(), rig.demo("running")], global: .offline(since: Sample.now))
    }
    #expect(await asleepEventually { !rig.owner.isActive })
    let memory = try #require(rig.owner.asleepConversation)
    #expect(memory.fresh == hour && memory.members.map(\.sessionId) == ["id-b"])
    #expect(rig.center.asleep?.value == memory.value)
  }

  // Catches a sleep after an end the user ordered, or for a user without the loop.
  @Test("an end the user ordered, a background end and a conversation without the loop leave no memory")
  func noMemory() async throws {
    let ordered = AsleepRig()
    try await ordered.discussingDemo()
    ordered.owner.end()
    let background = AsleepRig()
    background.settings.background.tile(shown: false)
    try await background.discussingDemo()
    background.owner.scene(.background)
    let noLoop = AsleepRig(loop: false)
    try await noLoop.ready()
    try await noLoop.interrupt()
    for rig in [ordered, background, noLoop] {
      #expect(await asleepEventually { !rig.owner.isActive })
      #expect(rig.owner.asleepConversation == nil && rig.center.asleep == nil)
    }
  }

  /// What takes the memory while the conversation sleeps.
  enum Forget: String, CaseIterable, Sendable {
    case manualStart = "a manual start"
    case dictation = "dictation takes the microphone"
    case conversationAtSession = "another conversation takes the microphone"
    case logout
    case newLogin = "another login or server"
    case consentWithdrawn = "the mode's consent withdrawn"
    case loopConsentGone = "the consent to the text without the loop"
    case ownerGone = "the owner goes"
    case hour = "exactly an hour on both clocks"
    case wallClock = "an hour on the wall clock alone (a suspended process)"
    case uptime = "an hour on the monotonic clock alone (the wall clock set back)"
  }

  // Catches a memory that outlives what makes a resume wrong, or whose going the tile never learns.
  @Test("the memory goes, and the microphone's observers learn it", arguments: Forget.allCases)
  func forget(_ way: Forget) async throws {
    let rig = AsleepRig()
    try await rig.discussingDemo()
    try await rig.interrupt()
    let value = try #require(rig.owner.asleepConversation?.value)
    var told = 0
    rig.center.observe { [center = rig.center] in if center.asleep == nil { told += 1 } }
    switch way {
    case .manualStart: #expect(await rig.owner.start() == .started)
    case .dictation: rig.center.claim(AsleepDictation())
    case .conversationAtSession:
      let host = VoiceAgentSessionHost(sessionId: "id-a", backend: rig.backend)
      rig.center.claim(VoiceAgentSession(host: host, backend: rig.backend, dependencies: { rig.device.dependencies($0) }))
    case .logout:
      rig.backend.state.auth = .loggedOut(.notLoggedIn)
      rig.owner.observe()
    case .newLogin:
      rig.backend.loginEpoch += 1
      rig.owner.observe()
    case .consentWithdrawn: rig.settings.withdrawSessionsConsent()
    case .loopConsentGone: rig.settings.acceptSessionsConsent()
    case .ownerGone: rig.dropOwner()
    case .hour: rig.pass(3600)
    case .wallClock:
      rig.now = rig.now.addingTimeInterval(3600)
      rig.owner.scene(.active)
    case .uptime:
      rig.now = rig.now.addingTimeInterval(-600)
      rig.scheduler.advance(3600)
    }
    #expect(await asleepEventually { rig.center.asleep == nil })
    #expect(told >= 1)
    if let owner = rig.owner {
      #expect(owner.asleepConversation == nil)
      #expect(await owner.resume(value: value) == .unknown)
    }
  }

  // Catches the boundary of the hour taken as "at most an hour": exactly an hour after the sleep nothing resumes.
  @Test("a second before the hour the memory holds; at the hour it is gone")
  func hourBoundary() async throws {
    let rig = AsleepRig()
    try await rig.discussingDemo()
    try await rig.interrupt()
    rig.pass(3599)
    #expect(rig.owner.asleepConversation != nil && rig.center.asleep != nil)
    rig.pass(1)
    #expect(rig.owner.asleepConversation == nil && rig.center.asleep == nil)
  }
}
