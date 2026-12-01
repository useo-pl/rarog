#if DEBUG
import Foundation
import RarogContract
import RarogContractFixtures
@testable import RarogCore
import RarogTransport
import Testing

// The server's fields of the Live Activity in UI test mode (`RarogStore+LiveActivityScript.swift`): the start content
// carries the scripted workflows, limits and Mac load next to the app's own counters, counter writes keep them, and a
// script the contract refuses leaves the plain tile. The lifecycle itself: `LiveActivityTests.swift`.

@MainActor
@Suite("Live Activity: scripted server fields in UI test mode")
struct LiveActivityScriptTests {
  struct Rig {
    let store: RarogStore
    let transport: FakeTransport
    let activities: FakeActivities
    let clock: VirtualClock
  }

  /// A recording's state: one session waits, two work, one result unread; the release-notes run of admin-panel in
  /// phase 2 of 3, the plan limits and the Mac load of the demo's list footer.
  static let script = #"""
    {"waiting":9,"working":9,"finished":9,"top":{"sessionId":"server-top"},
    "workflows":[{"sessionId":"admin-notes","project":"admin-panel","name":"release-notes","agents":7,"done":5,
    "phase":{"index":2,"count":3,"title":"Draft"},"segments":[100,50,0],"states":["done","running","pending"]}],
    "moreWorkflows":1,"limits":{"fiveHour":27,"weekly":64},"mac":{"cpu":35,"ram":80,"disk":95},"updatedEpoch":1}
    """#

  private func rig() -> Rig {
    let clock = VirtualClock()
    let transport = FakeTransport(credential: true)
    let rules = MutationRules(timing: fastTiming)
    transport.gate = MutationGate(policy: rules)
    let store = RarogStore(
      transport: transport, rules: rules, outboxDirectory: temporaryOutbox(), clientBuild: 7, timing: fastTiming,
      clock: { clock.now })
    store.attachSystem(
      push: FakePushSystem(status: .authorized), background: FakeBackgroundWork(log: EventLog()),
      preferences: MemoryPreferences())
    let activities = FakeActivities()
    store.liveActivityTiming = LiveActivityTiming(sleep: { await clock.sleep($0) })
    store.attachActivities(activities)
    store.simulateApnsChannelForUITests()
    return Rig(store: store, transport: transport, activities: activities, clock: clock)
  }

  private func online(_ rig: Rig, _ sessions: [String]) async {
    rig.store.deviceTokenReceived(Data((0..<16).map { UInt8($0 * 17) }))
    await rig.store.start()
    await until("global stream") { rig.store.state.global == .online }
    rig.transport.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s1"}"#)
    rig.transport.push(.global, json: #"{"type":"sessions-snapshot","sessions":[\#(sessions.joined(separator: ","))]}"#)
    await until("fresh list") { rig.store.state.listLive && rig.store.state.compat == .ok }
  }

  private static let sessions = [
    Frames.summary("s1", state: "running", stateSince: "2026-10-03T07:00:00.000Z"),
    Frames.summary("s2", state: "waiting-permission"),
    Frames.summary("s3", state: "waiting-input"),
  ]

  @Test("the start content carries the scripted runs, limits and Mac load with the app's counters and target")
  func startCarriesServerFields() async throws {
    let rig = rig()
    try rig.store.scriptLiveActivityServerFields(Data(Self.script.utf8))
    await online(rig, Self.sessions)
    await until("start") { rig.activities.requests.count == 1 }
    let start = rig.activities.requests[0]
    let state = start.state
    #expect(LiveActivityLifecycleTests.counts(state) == [1, 1, 1], "counters from the list, not the script")
    #expect(state.top?.sessionId == "s2" && state.updatedEpoch != 1, "target and epoch stay the app's")
    #expect(start.staleDate == rig.clock.now.addingTimeInterval(900))
    let run = try #require(state.workflows?.first)
    #expect(run.name == "release-notes" && run.project == "admin-panel")
    #expect(run.phase == .init(index: 2, count: 3, title: "Draft") && run.segments == [100, 50, 0])
    #expect(state.moreWorkflows == 1)
    #expect(state.limits == .init(fiveHour: 27, weekly: 64))
    #expect(state.mac == .init(cpu: 35, ram: 80, disk: 95))
  }

  @Test("a counter write after the start keeps the scripted fields on the tile")
  func writeKeepsServerFields() async throws {
    let rig = rig()
    try rig.store.scriptLiveActivityServerFields(Data(Self.script.utf8))
    await online(rig, Self.sessions)
    await until("start") { rig.activities.requests.count == 1 }
    rig.clock.advance(by: .seconds(5))
    rig.transport.push(
      .global,
      json: #"{"type":"session-changed","session":\#(Frames.summary("s1", state: "waiting-question", stateSince: "2026-10-03T08:02:00.000Z"))}"#)
    await until("counter write") {
      rig.activities.updates.last.map { LiveActivityLifecycleTests.counts($0.content.state) } == [2, 0, 1]
    }
    let written = try #require(rig.activities.updates.last).content.state
    #expect(written.workflows?.first?.name == "release-notes")
    #expect(written.limits == .init(fiveHour: 27, weekly: 64) && written.mac == .init(cpu: 35, ram: 80, disk: 95))
  }

  @Test("a script the contract refuses throws and the tile starts with the counters only")
  func refusedScriptLeavesPlainTile() async throws {
    let rig = rig()
    let broken = Self.script.replacingOccurrences(of: #""cpu":35"#, with: #""cpu":120"#)
    #expect(throws: (any Error).self) { try rig.store.scriptLiveActivityServerFields(Data(broken.utf8)) }
    await online(rig, Self.sessions)
    await until("start") { rig.activities.requests.count == 1 }
    let state = rig.activities.requests[0].state
    #expect(state.workflows == nil && state.limits == nil && state.mac == nil)
  }
}
#endif
