import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The owner of the voice conversation across sessions and the global stream in the background
// (`VoiceAgentSessionsConversation`): what it feeds the store's input, the grace of a stream outage in the background,
// and the background state lines in `client.log`. Fakes: the route to Rarog `FakeVoiceAgentBackend`,
// `VoiceAgentFakeDevice` and the samples of `VoiceAgentSessionsHostTests.swift`, `ManualScheduler` as the outage's
// clock, a microphone center of its own per test. All session data is synthetic. Owner: voice agent.

@MainActor
private func soon(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// The app state of `appState(_:)` with a server that also offers the loop (`companionLoop`, `companion-loop`).
private func loopState(_ sessions: [SessionSummary]) -> AppState {
  var state = appState(sessions)
  state.capabilities = Capabilities(
    Sample.decode(
      VersionInfo.self,
      #"{"version":"1","protocolVersion":3,"serverStartId":"s","companionEnabled":true,"companionSpeech":true,"companionSessions":true,"companionLoop":true,"capabilities":["companion-sessions","companion-loop"]}"#
    ))
  return state
}

/// Dictation as the microphone center sees it.
@MainActor
private final class Recording: DictationHost {
  func handOff() {}
}

/// An owner over the fakes on a phone with its tile up (the background keeps a ready conversation), with every value
/// it gives the store's input in ``holds``.
@MainActor
private final class Rig {
  let backend = FakeVoiceAgentBackend()
  let settings = VoiceAgentSettings(preferences: .memory(), background: BackgroundRecording(noTiles: false))
  let center = DictationCenter()
  let device = VoiceAgentFakeDevice()
  let clock = ManualScheduler()
  private(set) var holds: [Bool] = []
  private(set) var owner: VoiceAgentSessionsConversation!

  init(loop: Bool = true) {
    let sessions = [session("id-a", label: "Alpha"), session("id-b", label: "Birch", state: "running", stateAgo: 4)]
    backend.state = loop ? loopState(sessions) : appState(sessions)
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-b")])
    settings.acceptConsent()
    settings.acceptLoopConsent()
    settings.background.tile(shown: true)
    owner = VoiceAgentSessionsConversation(
      backend: backend, settings: settings, sonioxAllowed: true, microphone: center, now: { Sample.now },
      scheduler: clock, holdStream: { [weak self] in self?.holds.append($0) },
      dependencies: { [unowned self] in self.device.dependencies($0) })
  }

  /// Starts the conversation across sessions and brings it past its readiness gate.
  func ready() async throws -> VoiceAgentSession {
    #expect(await owner.start() == .started)
    let session = try #require(owner.session)
    await device.ready(session)
    #expect(await soon { session.isReady })
    return session
  }

  /// The global stream's status as the store would show it, and the owner told of the change.
  func stream(_ status: ConnectionStatus) {
    backend.state.global = status
    owner.observe()
  }

  /// Session `id-b` changed its state `secondsAgo` before now, and the owner told of the change.
  func change(_ state: String, secondsAgo: TimeInterval) {
    var app = backend.state
    app.sessions["id-b"] = session("id-b", label: "Birch", state: state, stateAgo: secondsAgo)
    backend.state = app
    owner.observe()
  }

  var held: Bool { holds.last ?? false }
}

@MainActor
@Suite("voice conversation across sessions: the global stream in the background")
struct VoiceAgentSessionsBackgroundStreamTests {
  // Catches a stream held for a conversation that cannot use it (not ready, the loop off) or one released while the
  // conversation still needs it in the background.
  @Test("the store's input is on while the conversation is ready with the loop on, and off at the end")
  func holdFollowsReadinessAndLoop() async throws {
    let rig = Rig()
    #expect(await rig.owner.start() == .started)
    rig.owner.observe()
    #expect(!rig.held, "not ready yet")
    await rig.device.ready(try #require(rig.owner.session))
    rig.owner.scene(.background)
    #expect(rig.holds == [true])
    rig.owner.end()
    #expect(await soon { !rig.owner.isActive })
    #expect(rig.holds == [true, false])
  }

  @Test("without the loop the ready conversation never holds the stream")
  func noLoopNoHold() async throws {
    let rig = Rig(loop: false)
    _ = try await rig.ready()
    rig.owner.scene(.background)
    rig.owner.observe()
    #expect(rig.holds.isEmpty)
  }

  // Catches a stream that stays held after the loop went away in the background: the store would keep a connection
  // nobody reads.
  @Test("the loop gone in the background clears the input; the conversation goes on")
  func loopGoneInBackground() async throws {
    let rig = Rig()
    _ = try await rig.ready()
    rig.owner.scene(.background)
    #expect(rig.held)
    var state = rig.backend.state
    state.capabilities = appState([]).capabilities
    rig.backend.state = state
    rig.owner.observe()
    #expect(rig.holds == [true, false])
    #expect(rig.owner.isActive)
  }

  // Catches the input fed by another place that records: only the conversation across sessions may hold the stream.
  @Test("dictation and the conversation at a session never hold the stream, also with the loop on in the background")
  func othersNeverHold() async throws {
    let rig = Rig()
    let device = VoiceAgentFakeDevice()
    let host = VoiceAgentSessionHost(sessionId: "id-a", backend: rig.backend)
    host.watchInput = { [unowned rig] in
      VoiceAgentWatch.Input(
        state: rig.backend.state, sessionId: "id-a", login: rig.backend.loginEpoch, enabled: rig.settings.enabled,
        sonioxAllowed: true, selected: "id-a", background: false)
    }
    let atSession = VoiceAgentSession(host: host, backend: rig.backend, dependencies: { device.dependencies($0) })
    rig.center.claim(atSession)
    atSession.start()
    await device.ready(atSession)
    rig.owner.scene(.background)
    rig.owner.observe()
    rig.center.claim(Recording())
    rig.owner.observe()
    rig.owner.scene(.active)
    #expect(rig.holds.isEmpty)
    atSession.end()
  }

  // Catches a change of network on a locked phone ending the conversation at once: the stream's retries bring it back
  // within the grace.
  @Test("a drop in the background that comes back online within the grace keeps the conversation")
  func outageWithinGrace() async throws {
    let rig = Rig()
    let session = try await rig.ready()
    rig.owner.scene(.background)
    rig.stream(.offline(since: Sample.now))
    #expect(rig.owner.isActive)
    rig.clock.advance(10)
    rig.stream(.connecting(since: Sample.now))
    rig.clock.advance(10)
    rig.stream(.offline(since: Sample.now))
    rig.clock.advance(VoiceAgentSessionsConversation.backgroundOutageGrace - 21)
    rig.stream(.online)
    rig.clock.advance(VoiceAgentSessionsConversation.backgroundOutageGrace * 2)
    #expect(rig.owner.isActive && session.isActive)
    #expect(rig.held)
  }

  // Catches a conversation that outlives its server in the background, or one that a retry between restarts the grace
  // for (offline, connecting, offline again would never end).
  @Test("no return online within the grace of the first offline ends the conversation with the lost connection")
  func outageOutlastsGrace() async throws {
    let rig = Rig()
    _ = try await rig.ready()
    rig.owner.scene(.background)
    rig.stream(.offline(since: Sample.now))
    rig.clock.advance(VoiceAgentSessionsConversation.backgroundOutageGrace - 5)
    rig.stream(.connecting(since: Sample.now))
    rig.stream(.offline(since: Sample.now))
    #expect(rig.owner.isActive)
    rig.clock.advance(5)
    #expect(await soon { !rig.owner.isActive })
    #expect(rig.owner.indicator == .closed(.connectionLost))
    #expect(rig.holds == [true, false])
  }

  // Catches the background grace leaking into the foreground: in front an offline stream still ends the conversation
  // at once.
  @Test("in front an offline stream ends the conversation at once")
  func foregroundOfflineEndsAtOnce() async throws {
    let rig = Rig()
    _ = try await rig.ready()
    rig.stream(.offline(since: Sample.now))
    #expect(await soon { !rig.owner.isActive })
    #expect(rig.owner.indicator == .closed(.connectionLost))
  }

  // Catches a stream stopped on purpose in the background (the input cleared) read as an outage.
  @Test("a stream stopped on purpose in the background is no outage")
  func idleIsNoOutage() async throws {
    let rig = Rig()
    _ = try await rig.ready()
    rig.owner.scene(.background)
    rig.stream(.offline(since: Sample.now))
    rig.stream(.idle)
    rig.clock.advance(VoiceAgentSessionsConversation.backgroundOutageGrace * 2)
    #expect(rig.owner.isActive)
  }

  // Catches a session change that leaves no trace in `client.log`, or a line that carries the session's
  // name or comes for a state that did not change.
  @Test("each session state change seen in the background writes one line with the state and its delay")
  func backgroundStateLines() async throws {
    let rig = Rig()
    _ = try await rig.ready()
    rig.change("waiting-input", secondsAgo: 2)
    #expect(!rig.backend.traces.contains { $0.contains("state in background") }, "in front: no line")
    rig.owner.scene(.background)
    let before = rig.backend.traces.count
    rig.change("running", secondsAgo: 1.5)
    rig.change("running", secondsAgo: 1.5)
    rig.change("waiting-permission", secondsAgo: 0.25)
    let lines = rig.backend.traces[before...].filter { $0.contains("state in background") }
    #expect(lines == ["voice-agent: state in background running after 1500",
                      "voice-agent: state in background waiting-permission after 250"])
    let budgets = zip(rig.backend.traces, rig.backend.traceBudgets).filter { $0.0.contains("state in background") }
    #expect(budgets.allSatisfy { $0.1 == .voiceAgent })
    #expect(!lines.contains { $0.contains("Birch") || $0.contains("id-b") })
  }
}
