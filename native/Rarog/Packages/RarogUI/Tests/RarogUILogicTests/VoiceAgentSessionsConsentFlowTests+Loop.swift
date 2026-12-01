import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The consent of the loop across sessions in the flow from the session list and at the owner of the conversation:
// version 1 of the mode's consent on a server with the loop asks for the loop's text at a start, the loop's accept
// stores it, a decline starts the conversation without the loop, and a server without the loop asks nothing. Fakes:
// the route to Rarog `FakeVoiceAgentBackend`, `VoiceAgentFakeDevice` and the samples of
// `VoiceAgentSessionsHostTests.swift`. All session data is synthetic. Owner: voice agent.

@MainActor
private func soon(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// The app state of `appState(_:)`, with a server that also offers the loop (`companionLoop`, `companion-loop`) when
/// `loop`.
private func loopState(loop: Bool) -> AppState {
  var state = appState([session("id-a", label: "Alpha")])
  guard loop else { return state }
  state.capabilities = Capabilities(
    Sample.decode(
      VersionInfo.self,
      #"{"version":"1","protocolVersion":3,"serverStartId":"s","companionEnabled":true,"companionSpeech":true,"companionSessions":true,"companionLoop":true,"capabilities":["companion-sessions","companion-loop"]}"#
    ))
  return state
}

/// An owner of the conversation across sessions over the fakes, on a phone with its tile up (the background keeps a
/// ready conversation), with every value it gives the store's input of the background stream in ``holds``.
@MainActor
private final class OwnerRig {
  let backend = FakeVoiceAgentBackend()
  let settings = VoiceAgentSettings(preferences: .memory(), background: BackgroundRecording(noTiles: false))
  let device = VoiceAgentFakeDevice()
  private(set) var holds: [Bool] = []
  private(set) var owner: VoiceAgentSessionsConversation!

  init(loop: Bool) {
    backend.state = loopState(loop: loop)
    backend.catalog = .sessions([catalogRow("id-a")])
    settings.acceptConsent()
    settings.background.tile(shown: true)
    owner = VoiceAgentSessionsConversation(
      backend: backend, settings: settings, sonioxAllowed: true, microphone: DictationCenter(), now: { Sample.now },
      scheduler: ManualScheduler(), holdStream: { [weak self] in self?.holds.append($0) },
      dependencies: { [unowned self] in self.device.dependencies($0) })
  }

  /// Starts the conversation, brings it past its readiness gate and sends the app to the background.
  func readyInBackground() async throws {
    #expect(await owner.start() == .started)
    let session = try #require(owner.session)
    await device.ready(session)
    #expect(await soon { session.isReady })
    owner.scene(.background)
    owner.observe()
  }
}

/// A consent flow over `settings` with the server's loop offer `loop`; ``starts`` counts the starts it asked for.
@MainActor
private final class FlowRig {
  let settings: VoiceAgentSettings
  private(set) var starts = 0
  private(set) var flow: VoiceAgentSessionsConsentFlow!

  init(settings: VoiceAgentSettings, loop: Bool) {
    self.settings = settings
    flow = VoiceAgentSessionsConsentFlow(settings: settings, loopOffered: loop) { [unowned self] in self.starts += 1 }
  }
}

extension VoiceAgentSessionsConsentFlowTests {
  // Catches a question on a server without the loop: a user of the mode would be asked about something that does not
  // run.
  @Test("version 1 on a server without the loop: no question, the list button starts, the loop stays off")
  func versionOneWithoutTheLoopStarts() async {
    let rig = OwnerRig(loop: false)
    rig.settings.acceptSessionsConsent()
    let offered = rig.backend.state.companionLoopOffered(sonioxAllowed: true)
    #expect(VoiceAgentSessionsConsentFlow.firstStep(rig.settings, loopOffered: offered) == nil)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    VoiceAgentSessionsListAction.tap(
      rig.owner, navigation: navigation,
      asksLoop: VoiceAgentSessionsConsentFlow.asksLoop(rig.settings, loopOffered: offered))
    #expect(await soon { rig.owner.session != nil })
    #expect(navigation.sheet == nil && rig.settings.sessionsAllowed && !rig.settings.loopAllowed)
  }

  // Catches a start on a server with the loop that skips its question, so the loop would wait for a consent the user
  // was never shown.
  @Test("version 1 on a server with the loop: a start opens the consent sheet on the loop's page")
  func versionOneWithTheLoopAsks() async {
    let rig = OwnerRig(loop: true)
    rig.settings.acceptSessionsConsent()
    let offered = rig.backend.state.companionLoopOffered(sonioxAllowed: true)
    #expect(VoiceAgentSessionsListAction.of(rig.owner) == .start, "the button looks the same")
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    VoiceAgentSessionsListAction.tap(
      rig.owner, navigation: navigation,
      asksLoop: VoiceAgentSessionsConsentFlow.asksLoop(rig.settings, loopOffered: offered))
    guard case .voiceAgentSessionsConsent? = navigation.sheet else {
      Issue.record("the consent sheet: \(String(describing: navigation.sheet))")
      return
    }
    try? await Task.sleep(for: .milliseconds(20))
    #expect(!rig.owner.isActive && rig.backend.reads.isEmpty, "the question comes before any read")
    let flow = FlowRig(settings: rig.settings, loop: offered)
    #expect(flow.flow.step == .loop)
    let content = flow.flow.content()
    #expect(content?.paragraphs == UICopy.voiceAgentSessionsConsentParagraphs(loop: true))
    #expect(content?.accept == UICopy.voiceAgentSessionsConsentStart())
    #expect(content?.cancel == UICopy.voiceAgentSessionsConsentStartWithoutReports())
  }

  // Catches an accept of the loop's page that stores the text without the loop, or that does not start.
  @Test("accepting the loop's page allows the loop and starts once; the ready conversation holds the stream")
  func loopAcceptStarts() async throws {
    let rig = OwnerRig(loop: true)
    rig.settings.acceptSessionsConsent()
    let flow = FlowRig(settings: rig.settings, loop: true)
    flow.flow.acceptVoiceAgent()
    #expect(flow.flow.step == .loop && flow.starts == 0, "the voice agent's accept does not apply here")
    flow.flow.acceptSessions()
    #expect(flow.flow.step == nil && flow.starts == 1 && rig.settings.loopAllowed)
    flow.flow.declineLoop()
    #expect(flow.starts == 1, "an ended flow starts nothing more")
    #expect(!VoiceAgentSessionsConsentFlow.asksLoop(rig.settings, loopOffered: true), "no question at the next start")
    try await rig.readyInBackground()
    #expect(rig.holds == [true])
  }

  // Catches a decline that blocks the mode (a user of version 1 could never start on a server with the loop), stores
  // the loop's consent, or is remembered so the question never comes again.
  @Test("declining the loop's page starts the conversation without the loop, stores nothing and asks again next time")
  func loopDeclineStartsWithoutTheLoop() {
    let rig = OwnerRig(loop: true)
    rig.settings.acceptSessionsConsent()
    let flow = FlowRig(settings: rig.settings, loop: true)
    flow.flow.declineLoop()
    #expect(flow.flow.step == nil && flow.starts == 1)
    #expect(rig.settings.sessionsAllowed && !rig.settings.loopAllowed)
    #expect(VoiceAgentSessionsListAction.of(rig.owner) == .start, "the mode runs without the loop")
    #expect(FlowRig(settings: rig.settings, loop: true).flow.step == .loop, "the next start asks again")
  }

  // Catches the close button read as a decline: closing the sheet would start a conversation.
  @Test("the close button on the loop's page starts nothing and stores nothing")
  func loopCloseStartsNothing() {
    let settings = VoiceAgentSettings.memory()
    settings.acceptConsent()
    settings.acceptSessionsConsent()
    let flow = FlowRig(settings: settings, loop: true)
    flow.flow.cancel()
    #expect(flow.flow.step == nil && flow.starts == 0 && !settings.loopAllowed && settings.sessionsAllowed)
  }

  // Catches a first consent on a server with the loop that stores the text without it, or a kept mode's consent that
  // skips the loop's page after the voice agent's.
  @Test("a server with the loop: a new user's mode page names the loop; a kept version 1 gets the loop's page next")
  func loopServerPagesAfterTheVoiceAgent() {
    let fresh = FlowRig(settings: .memory(), loop: true)
    fresh.flow.acceptVoiceAgent()
    #expect(fresh.flow.step == .sessions)
    #expect(fresh.flow.content()?.paragraphs == UICopy.voiceAgentSessionsConsentParagraphs(loop: true))
    #expect(fresh.flow.content()?.cancel == UICopy.voiceAgentConsentCancel(), "declining it starts nothing")
    fresh.flow.declineLoop()
    #expect(fresh.starts == 0, "the decline without the loop belongs to the loop's page only")
    fresh.flow.acceptSessions()
    #expect(fresh.starts == 1 && fresh.settings.loopAllowed)

    let kept = VoiceAgentSettings.memory()
    kept.acceptSessionsConsent()
    let rig = FlowRig(settings: kept, loop: true)
    #expect(rig.flow.step == .voiceAgent)
    rig.flow.acceptVoiceAgent()
    #expect(rig.flow.step == .loop && rig.starts == 0)
  }

  // Catches the loop running on a consent whose text never named it: the stream held in the background is what lets
  // the app send turns nobody asked about.
  @Test("version 1 on a server with the loop: the ready conversation runs and never holds the stream")
  func versionOneNeverHoldsTheStream() async throws {
    let rig = OwnerRig(loop: true)
    rig.settings.acceptSessionsConsent()
    try await rig.readyInBackground()
    #expect(rig.owner.isActive)
    #expect(rig.holds.isEmpty)
  }
}
