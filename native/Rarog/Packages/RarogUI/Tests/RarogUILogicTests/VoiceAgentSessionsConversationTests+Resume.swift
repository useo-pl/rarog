import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The resume entries of the asleep conversation across sessions (`VoiceAgentSessionsConversation+Asleep.swift`): the
// tile's value and a session's notification, the report the resumed conversation orders first, and the rules that
// keep a resume from starting or taking the microphone. Fakes and rig: `VoiceAgentSessionsConversationTests+Asleep`.
// All session data is synthetic. Owner: voice agent.

private let buildQuestion = #""waitingFor":{"kind":"question","text":"Which branch should I use?"}"#

@MainActor
@Suite("voice conversation across sessions: the resume of the asleep conversation")
struct VoiceAgentSessionsConversationResumeTests {
  /// A conversation that points at demo while it works, then falls asleep; returns the resume value.
  private func asleep(_ rig: AsleepRig) async throws -> MicrophoneResumeValue {
    try await rig.discussingDemo()
    try await rig.interrupt()
    return try #require(rig.owner.asleepConversation?.value)
  }

  /// The resumed conversation gets ready on a new socket.
  private func readyAgain(_ rig: AsleepRig, socketsBefore: Int) async throws {
    let session = try #require(rig.owner.session)
    await rig.device.ready(session, socketsBefore: socketsBefore)
  }

  // Catches a resume that starts without the report of the session that finished while it slept, a value usable twice,
  // or a value still standing while the opening list is read.
  @Test("the tile's value resumes once: used up before the list, then the report of the session that finished")
  func resumeWithReport() async throws {
    let rig = AsleepRig()
    let value = try await asleep(rig)
    rig.show([rig.atlas(), rig.demo()])
    var duringCatalog: (owner: Bool, center: Bool)?
    rig.backend.onCatalog = { [unowned rig] in
      duringCatalog = (rig.owner.asleep != nil, rig.center.asleep != nil)
    }
    let sockets = rig.device.sockets.count
    #expect(await rig.owner.resume(value: value) == .started)
    #expect(duringCatalog?.owner == false && duringCatalog?.center == false)
    try await readyAgain(rig, socketsBefore: sockets)
    #expect(await asleepEventually { rig.reports() == ["demo"] })
    #expect(await rig.owner.resume(value: value) == .unknown, "a used value")
    #expect(rig.device.sockets.count == sockets + 1)
  }

  // Catches a report from a picture that does not prove the turn ended while the conversation slept.
  @Test(
    "no report: the session finished before the sleep, works again, has a new conversation, or a picture was not fresh",
    arguments: [
      "finished before", "works again", "new conversation", "stale at the sleep", "stale now", "removed",
      "outside the memory",
    ])
  func resumeWithoutReport(_ case_: String) async throws {
    let rig = AsleepRig()
    if case_ == "finished before" { rig.show([rig.atlas(), rig.demo()]) }
    if case_ == "outside the memory" { rig.show([rig.atlas("running"), rig.demo("running")]) }
    if case_ == "stale at the sleep" {
      try await rig.discussingDemo()
      rig.show([rig.atlas(), rig.demo("running")], global: .connecting(since: Sample.now))
      try await rig.interrupt()
    } else {
      _ = try await asleep(rig)
    }
    let value = try #require(rig.owner.asleepConversation?.value)
    switch case_ {
    case "works again": rig.show([rig.atlas(), rig.demo("running")])
    case "new conversation":
      rig.backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-b", conversation: "conv-2")])
      rig.show([rig.atlas(), rig.demo()])
    case "stale now": rig.show([rig.atlas(), rig.demo()], global: .connecting(since: Sample.now))
    case "removed":
      rig.backend.catalog = .sessions([catalogRow("id-a")])
      rig.show([rig.atlas()])
    case "outside the memory": rig.show([rig.atlas(), rig.demo("running")])
    default: rig.show([rig.atlas(), rig.demo()])
    }
    let sockets = rig.device.sockets.count
    #expect(await rig.owner.resume(value: value) == .started)
    try await readyAgain(rig, socketsBefore: sockets)
    try await Task.sleep(for: .milliseconds(50))
    #expect(rig.reports().isEmpty)
  }

  // Catches a stale or forged value that starts the microphone or takes a newer memory away.
  @Test("a wrong value starts nothing and the memory stays; a value after a refused resume starts nothing")
  func wrongValue() async throws {
    let rig = AsleepRig()
    let value = try await asleep(rig)
    let sockets = rig.device.sockets.count
    #expect(await rig.owner.resume(value: try #require(MicrophoneResumeValue(text: "forged"))) == .unknown)
    #expect(rig.owner.asleepConversation?.value == value && rig.center.asleep?.value == value)
    rig.owner.scene(.inactive)
    #expect(await rig.owner.resume(value: value) == .refused)
    rig.owner.scene(.active)
    #expect(await rig.owner.resume(value: value) == .unknown)
    #expect(rig.device.sockets.count == sockets && !rig.owner.isActive)
  }

  /// A rule that keeps a resume from starting at its call.
  enum Blocked: String, CaseIterable, Sendable {
    case inactive = "the scene is inactive"
    case background = "the app is in the background"
    case loopOff = "the server stops offering the loop"
  }

  // Catches a resume that opens the microphone where a manual start could not, or keeps the memory after it.
  @Test("a resume while a rule blocks it starts nothing and uses the memory up", arguments: Blocked.allCases)
  func blocked(_ rule: Blocked) async throws {
    let rig = AsleepRig()
    let value = try await asleep(rig)
    switch rule {
    case .inactive: rig.owner.scene(.inactive)
    case .background: rig.owner.scene(.background)
    case .loopOff:
      var state = appState([rig.atlas(), rig.demo()])
      state.global = .online
      rig.backend.state = state
    }
    let reads = rig.backend.reads.count
    #expect(await rig.owner.resume(value: value) == .refused)
    #expect(rig.backend.reads.count == reads && rig.owner.session?.isActive != true)
    #expect(rig.owner.asleepConversation == nil && rig.center.asleep == nil)
  }

  // Catches a resume that takes the microphone from a recording that started after the sleep, also one that still
  // prepares, and the manual start that this must not block.
  @Test("dictation that took the microphone, even preparing, keeps it: the resume starts nothing; a manual start works")
  func microphoneTaken() async throws {
    let rig = AsleepRig()
    let value = try await asleep(rig)
    let dictation = AsleepDictation()
    rig.center.claim(dictation)
    #expect(await rig.owner.resume(value: value) == .unknown)
    #expect(!dictation.handedOff && rig.owner.session?.isActive != true)
    #expect(await rig.owner.start() == .started)
    #expect(dictation.handedOff)
  }

  // Catches a start that goes on after the scene, the loop or the hour changed while the opening list was read.
  @Test(
    "a change while the opening list is read stops the resume with no conversation",
    arguments: ["scene inactive", "loop consent gone", "the hour passes", "catalog failed"])
  func changeWhilePreparing(_ change: String) async throws {
    let rig = AsleepRig()
    let value = try await asleep(rig)
    rig.show([rig.atlas(), rig.demo()])
    rig.backend.onCatalog = { [unowned rig] in
      switch change {
      case "scene inactive": rig.owner.scene(.inactive)
      case "loop consent gone": rig.settings.acceptSessionsConsent()
      case "the hour passes": rig.pass(3600)
      default: rig.backend.catalog = .failed(code: nil, message: nil)
      }
    }
    let sockets = rig.device.sockets.count
    let outcome = await rig.owner.resume(value: value)
    if change == "catalog failed" {
      #expect(outcome == .start(.refused(.ended(.unavailable))), "refused as a manual start")
    } else {
      #expect(outcome != .started)
    }
    #expect(rig.owner.session == nil && !rig.owner.isActive && rig.device.sockets.count == sockets)
  }

  // Catches a resumed start whose microphone stays open after the scene or the loop went during the audio start.
  @Test(
    "the scene or the loop going while the audio starts ends the resumed conversation and closes the microphone",
    arguments: [true, false])
  func changeWhileAudioStarts(scene: Bool) async throws {
    let rig = AsleepRig()
    let value = try await asleep(rig)
    let starts = rig.device.audio.starts
    #expect(await rig.owner.resume(value: value) == .started)
    let session = try #require(rig.owner.session)
    #expect(await asleepEventually { rig.device.audio.starts > starts })
    #expect(!session.isReady)
    let stops = rig.device.audio.stops
    if scene {
      rig.owner.scene(.inactive)
    } else {
      rig.settings.acceptSessionsConsent()
    }
    #expect(await asleepEventually { !session.isActive })
    #expect(await asleepEventually { rig.device.audio.stops > stops })
    #expect(!rig.owner.isActive && rig.center.use == nil)
  }

  // Catches two conversations from one sleep: a second press while the first resume reads its list.
  @Test("a second entry while the resume reads its list starts nothing: one conversation")
  func secondEntry() async throws {
    let rig = AsleepRig()
    let value = try await asleep(rig)
    var second: VoiceAgentSessionsConversation.ResumeOutcome?
    var manual: VoiceAgentSessionsConversation.StartOutcome?
    let catalogs = rig.backend.reads.filter { $0 == "catalog" }.count
    rig.backend.holdCatalog = true
    let first = Task { await rig.owner.resume(value: value) }
    #expect(await asleepEventually { rig.backend.catalogPending })
    second = await rig.owner.resume(value: value)
    manual = await rig.owner.start()
    rig.backend.releaseCatalog()
    #expect(await first.value == .started)
    #expect(second == .unknown && manual == .running)
    #expect(rig.backend.reads.filter { $0 == "catalog" }.count == catalogs + 1, "one opening list")
  }

  // Catches a memory tied to the tile: a device without the tile, or a tile the system refused, still resumes from a
  // notification.
  @Test("without the tile the memory still stands, and a notification resumes the conversation")
  func noTile() async throws {
    let rig = AsleepRig()
    rig.settings.background.tile(shown: false)
    _ = try await asleep(rig)
    rig.show([rig.atlas(), rig.demo()])
    let sockets = rig.device.sockets.count
    #expect(await rig.owner.resume(fromSession: "id-b") == .started)
    try await readyAgain(rig, socketsBefore: sockets)
    #expect(await asleepEventually { rig.reports() == ["demo"] })
  }

  // Catches a notification's resume whose first order is the dialog notice (the board's own priority) or another
  // session's report.
  @Test("a notification's session resumes from its report, also on a dialog; a session outside the memory starts nothing")
  func resumeFromSession() async throws {
    let rig = AsleepRig()
    _ = try await asleep(rig)
    let sockets = rig.device.sockets.count
    #expect(await rig.owner.resume(fromSession: "id-a") == .unknown)
    #expect(rig.owner.asleepConversation != nil && rig.device.sockets.count == sockets)
    rig.show([rig.atlas(), rig.demo("waiting-question", extra: buildQuestion)])
    #expect(await rig.owner.resume(fromSession: "id-b") == .started)
    try await readyAgain(rig, socketsBefore: sockets)
    #expect(await asleepEventually { rig.reports() == ["demo"] })
    #expect(rig.owner.asleepConversation == nil)
  }
}
