import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The owner of the voice conversation across sessions feeds its host (`VoiceAgentSessionsConversation`): each change
// of the store's state it observes reaches the host's notes, in front and in the background, and the picture the
// store shows after the global stream came back gives one note per changed session. Fakes: the route to Rarog
// `FakeVoiceAgentBackend`, `VoiceAgentFakeDevice` and the samples of `VoiceAgentSessionsHostTests.swift`,
// `ManualScheduler` as the outage's clock, a microphone center of its own per test. All session data is synthetic.
// Owner: voice agent.

@MainActor
private func soon(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// The app state of `appState(_:)` with a server that also offers the loop (`companionLoop`, `companion-loop`).
func loopState(_ sessions: [SessionSummary]) -> AppState {
  var state = appState(sessions)
  state.capabilities = Capabilities(
    Sample.decode(
      VersionInfo.self,
      #"{"version":"1","protocolVersion":3,"serverStartId":"s","companionEnabled":true,"companionSpeech":true,"companionSessions":true,"companionLoop":true,"capabilities":["companion-sessions","companion-loop"]}"#
    ))
  return state
}

/// The update item with these lines, as the gate's harness builds it.
private func item(_ lines: String...) -> String {
  ([VoiceAgentLoopText.updateHeader, "<session-update>"] + lines + ["</session-update>"]).joined(separator: "\n")
}

/// An owner over the fakes on a phone with its tile up (the background keeps a ready conversation), with a clock the
/// test moves past the board's window. Session `id-a` (atlas) waits, session `id-b` (demo) works.
@MainActor
private final class Rig {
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
    settings.acceptConsent()
    settings.acceptLoopConsent()
    settings.background.tile(shown: true)
    owner = VoiceAgentSessionsConversation(
      backend: backend, settings: settings, sonioxAllowed: true, microphone: center, now: { [unowned self] in now },
      scheduler: scheduler, dependencies: { [unowned self] in self.device.dependencies($0) })
  }

  func atlas() -> SessionSummary { session("id-a", project: "project", label: "atlas") }
  func demo(_ state: String) -> SessionSummary { session("id-b", project: "project", label: "demo", state: state) }

  /// Starts the conversation across sessions and brings it past its readiness gate.
  func ready() async throws {
    #expect(await owner.start() == .started)
    let session = try #require(owner.session)
    await device.ready(session)
    #expect(await soon { session.isReady })
  }

  /// The store shows `sessions` with the global stream at `global`, and the owner sees the change.
  func show(_ sessions: [SessionSummary], global: ConnectionStatus = .online) {
    var state = backend.state
    state.sessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
    state.global = global
    backend.state = state
    owner.observe()
  }

  func pass(_ seconds: TimeInterval) {
    now = now.addingTimeInterval(seconds)
    scheduler.advance(seconds)
  }

  /// The host's note before the next order; `nil` = none.
  func note() throws -> String? {
    try #require(owner.host).content().update()
  }
}

@MainActor
@Suite("voice conversation across sessions: the owner feeds the host")
struct VoiceAgentSessionsConversationFeedTests {
  // Catches a host that never hears of a change while the conversation runs: the model would only learn of it when
  // it reads the list again.
  @Test("a change of the app state reaches the host, in front and in the background", arguments: [false, true])
  func changeReachesHost(background: Bool) async throws {
    let rig = Rig()
    try await rig.ready()
    if background { rig.owner.scene(.background) }
    #expect(rig.owner.isActive)
    #expect(try rig.note() == nil, "nothing changed since the opening list")
    rig.show([rig.atlas(), rig.demo("waiting-input")])
    rig.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(try rig.note() == item("s2 project · demo: finished"))
    #expect(try rig.note() == nil, "the change is given once")
  }

  // Catches a picture after a stream outage in the background that is lost, or one that reaches the model twice
  // because the store shows the return in several steps.
  @Test("the full picture after the stream returns reaches the host once")
  func pictureAfterReturnOnce() async throws {
    let rig = Rig()
    try await rig.ready()
    rig.owner.scene(.background)
    rig.show([rig.atlas(), rig.demo("running")], global: .offline(since: Sample.now))
    rig.pass(10)
    rig.show([rig.atlas(), rig.demo("running")], global: .connecting(since: Sample.now))
    rig.show([rig.atlas(), rig.demo("running")])
    // The session list of the reconnect: the session finished its turn while the stream was down.
    rig.show([rig.atlas(), rig.demo("waiting-input")])
    rig.owner.observe()
    #expect(rig.owner.isActive)
    rig.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(try rig.note() == item("s2 project · demo: finished"))
    rig.show([rig.atlas(), rig.demo("waiting-input")])
    rig.owner.scene(.active)
    rig.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(try rig.note() == nil, "the same picture again gives nothing new")
  }

  // Catches the loop's notes leaking to a user without the loop: the conversation stays as without it.
  @Test("without the loop a change of the app state gives the host no note")
  func noLoopNoNote() async throws {
    let rig = Rig(loop: false)
    try await rig.ready()
    let content = try #require(rig.owner.host).content()
    #expect(!content.updateBeforeEveryOrder)
    rig.show([rig.atlas(), rig.demo("waiting-input")])
    rig.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(content.update() == nil)
  }
}
