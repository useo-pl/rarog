import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The presses of the tile's Resume and the notification taps that resume the asleep conversation across sessions
// (`VoiceAgentResumeTrigger`): they wait for the active scene, a return to the background drops them, a tap counts once
// by its serial, and only a question, permission or error delivered after the sleep reaches the session's entry. The
// owner's entries are fakes here; the last test runs the app's owner (`AsleepRig`). Owner: voice agent.

@MainActor
private final class Entries {
  var since: Date?
  var calls: [String] = []

  /// Added to the trigger's clock.
  var passed: TimeInterval = 0

  func trigger(now: Date) -> VoiceAgentResumeTrigger {
    VoiceAgentResumeTrigger(
      entries: .init(
        asleepSince: { [unowned self] in self.since },
        press: { [unowned self] value in self.calls.append("press \(value == Self.value ? "tile" : "other")") },
        session: { [unowned self] id in self.calls.append("session \(id)") }),
      now: { [unowned self] in now + self.passed })
  }

  static let value = MicrophoneResumeValue(text: "0b7e4d2a-5c1f-4e8a-9d3b-6f2a1c0e9b47")!
}

@MainActor
@Suite("voice conversation across sessions: Resume and notification taps wait for the active scene")
struct VoiceAgentResumeTriggerTests {
  static let sleep = Date(timeIntervalSince1970: 10_000)
  static let now = sleep + 600

  static func tap(_ kind: ApnsPushKind, serial: Int, at delivered: Date = sleep + 60) -> PushTap {
    PushTap(kind: kind, target: PushTarget(sessionId: "id-b"), deliveredAt: delivered, serial: serial)
  }

  private func rig() -> (Entries, VoiceAgentResumeTrigger) {
    let entries = Entries()
    entries.since = Self.sleep
    return (entries, entries.trigger(now: Self.now))
  }

  // Catches a press that does nothing in front, or that calls the entry before the scene is active (the entry would
  // use the asleep conversation up and refuse): in front it resumes at once, before the active scene it waits for it.
  @Test("a press resumes at once in front, and waits for the active scene otherwise")
  func pressWaitsForActive() {
    let (entries, trigger) = rig()
    trigger.pressed(Entries.value)
    #expect(entries.calls == ["press tile"])
    trigger.scene(.inactive)
    trigger.pressed(Entries.value)
    #expect(entries.calls == ["press tile"], "the unlock still runs")
    trigger.scene(.active)
    #expect(entries.calls == ["press tile", "press tile"])
    trigger.scene(.inactive)
    trigger.scene(.active)
    #expect(entries.calls.count == 2, "a press resumes once")
  }

  // Catches a press or a tap that came while the app stood in the background and never came forward then (no scene
  // change drops it), and opens the microphone when the user opens the app for something else much later.
  @Test("a press or a tap that waited longer than the trigger's patience opens nothing")
  func staleWaitDrops() {
    let (entries, trigger) = rig()
    trigger.scene(.background)
    trigger.pressed(Entries.value)
    entries.passed = VoiceAgentResumeTrigger.patience + 1
    trigger.scene(.inactive)
    trigger.scene(.active)
    #expect(entries.calls.isEmpty)
    trigger.scene(.background)
    trigger.tapped(Self.tap(.question, serial: 1))
    entries.passed += VoiceAgentResumeTrigger.patience + 1
    trigger.scene(.active)
    #expect(entries.calls.isEmpty)
    trigger.scene(.background)
    trigger.pressed(Entries.value)
    entries.passed += VoiceAgentResumeTrigger.patience - 1
    trigger.scene(.active)
    #expect(entries.calls == ["press tile"], "an unlock that takes its time still resumes")
  }

  // Catches a cancelled unlock or a return to the background that still opens the microphone later: a scene that goes
  // to the background drops what waits, for a press and for a tap.
  @Test("a cancelled unlock or a return to the background drops the waiting press or tap")
  func backgroundDrops() {
    let (entries, trigger) = rig()
    trigger.scene(.inactive)
    trigger.pressed(Entries.value)
    trigger.scene(.background)
    trigger.scene(.inactive)
    trigger.tapped(Self.tap(.question, serial: 1))
    trigger.scene(.background)
    trigger.scene(.active)
    #expect(entries.calls.isEmpty)
  }

  // Catches a tap that resumes from a notification the conversation never slept through, from one that asks nothing
  // of the user, or with a clock ahead of now: only a question, permission or error delivered after the sleep reaches
  // the session's entry; `done` and the others only navigate.
  @Test("a question, permission or error delivered after the sleep resumes from its session; nothing else does")
  func tapFilter() {
    let (entries, trigger) = rig()
    var serial = 0
    func next(_ kind: ApnsPushKind, at delivered: Date = Self.sleep + 60) {
      serial += 1
      trigger.tapped(Self.tap(kind, serial: serial, at: delivered))
    }
    next(.done)
    next(.blocked)
    next(.question, at: Self.sleep - 60)
    next(.permission, at: Self.now + 60)
    #expect(entries.calls.isEmpty)
    for kind: ApnsPushKind in [.question, .permission, .error] { next(kind) }
    #expect(entries.calls == ["session id-b", "session id-b", "session id-b"])
    entries.since = nil
    next(.question)
    #expect(entries.calls.count == 3, "nothing asleep")
  }

  // Catches a tap handled again when the root reads the same last tap twice (a new root, another observation), and a
  // tap refused while the conversation ran that wakes a later sleep: the serial counts once, at first sight, also when
  // the tap resumed nothing; a later serial is a new tap.
  @Test("a tap counts once by its serial, also when it resumed nothing")
  func serialOnce() {
    let (entries, trigger) = rig()
    entries.since = nil
    let early = Self.tap(.question, serial: 7)
    trigger.tapped(early)
    entries.since = Self.sleep
    trigger.tapped(early)
    trigger.tapped(nil)
    #expect(entries.calls.isEmpty, "seen while nothing slept")
    trigger.tapped(Self.tap(.question, serial: 8))
    trigger.tapped(Self.tap(.question, serial: 8))
    #expect(entries.calls == ["session id-b"])
  }

  // Catches a tap waiting for the active scene that is judged against the sleep at the tap rather than at the moment
  // it fires: a conversation that fell asleep meanwhile, after the notification came, is not resumed by it.
  @Test("a waiting tap is judged against the sleep remembered when it fires")
  func tapJudgedWhenItFires() {
    let (entries, trigger) = rig()
    trigger.scene(.inactive)
    // Delivered after the sleep remembered at the tap.
    trigger.tapped(Self.tap(.error, serial: 1))
    entries.since = Self.sleep + 120
    trigger.scene(.active)
    #expect(entries.calls.isEmpty, "a newer sleep came after the notification")
    trigger.scene(.inactive)
    trigger.tapped(Self.tap(.error, serial: 2, at: Self.sleep + 180))
    trigger.scene(.active)
    #expect(entries.calls == ["session id-b"], "delivered after the newer sleep")
  }

  // Catches two conversations from one preparation: the tile's Resume and a question's tap that come together (or
  // while the first resume reads its opening list) start one conversation; the second entry finds nothing asleep.
  @Test("a press and a tap of one preparation start one conversation")
  func pressAndTapOneConversation() async throws {
    let rig = AsleepRig()
    try await rig.discussingDemo()
    try await rig.interrupt()
    let memory = try #require(rig.owner.asleepConversation)
    rig.show([rig.atlas(), rig.demo()])
    rig.now = memory.since + 10
    let trigger = VoiceAgentResumeTrigger.live(owner: rig.owner)
    let sockets = rig.device.sockets.count
    trigger.scene(.inactive)
    rig.owner.scene(.inactive)
    trigger.pressed(memory.value)
    trigger.tapped(PushTap(
      kind: .question, target: PushTarget(sessionId: "id-b"), deliveredAt: memory.since + 1, serial: 1))
    rig.owner.scene(.active)
    trigger.scene(.active)
    trigger.pressed(memory.value)
    #expect(await asleepEventually { rig.owner.session != nil })
    let session = try #require(rig.owner.session)
    await rig.device.ready(session, socketsBefore: sockets)
    #expect(rig.device.sockets.count == sockets + 1)
    #expect(rig.owner.asleepConversation == nil)
  }
}
