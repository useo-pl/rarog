import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// A resumed conversation in the host across sessions (`VoiceAgentSessionsHost+Resume.swift`): the remembered sessions
// join it, what changed while it slept waits in the queue, the lead goes first as a report at the first boundary,
// before a dialog and without the quiet, and nothing repeats after the next picture. The conversation is the loop's
// fake port (`LoopPort`, `LoopRig` in `VoiceAgentSessionsHostTests+Loop.swift`), which records what the host orders in
// order. All session data is synthetic. Owner: voice agent.

private let branchQuestion = #""waitingFor":{"kind":"question","text":"Which branch should I use?"}"#

private func project(_ id: String, _ label: String, _ state: String = "waiting-input", ago: TimeInterval = 120)
  -> SessionSummary
{
  session(id, project: "atlas", label: label, state: state, stateAgo: ago)
}

private func asking(_ id: String, _ label: String, ago: TimeInterval = 60) -> SessionSummary {
  session(id, project: "atlas", label: label, state: "waiting-question", extra: branchQuestion, stateAgo: ago)
}

private func member(_ id: String, _ state: VoiceAgentListState, conversation: String? = "conv-1")
  -> VoiceAgentAsleepMember
{
  VoiceAgentAsleepMember(sessionId: id, conversation: conversation, state: state)
}

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<500 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

@MainActor
private func settle() async {
  for _ in 0..<20 { await Task.yield() }
  try? await Task.sleep(for: .milliseconds(20))
}

@MainActor
@Suite("voice conversation across sessions: the host of a resumed conversation")
struct VoiceAgentSessionsHostResumeTests {
  private func rig(_ sessions: [SessionSummary]) async -> LoopRig {
    let rig = LoopRig(sessions, catalog: sessions.map(\.id))
    for item in sessions {
      rig.backend.turns[item.id] = turnsAnswer([("user", "Work on \(item.id)."), ("assistant", "Done with it.")])
    }
    await rig.start()
    return rig
  }

  // Catches a resumed conversation that starts with the dialog notice of another session, waits for the quiet that
  // follows an answer nobody gave, or reports a session twice.
  @Test("the oldest finished session goes first as a report, before a dialog and without the quiet; the rest once")
  func leadBeforeDialog() async {
    let sessions = [project("id-x", "Release notes", ago: 300), project("id-y", "Docs"), asking("id-z", "Zebra")]
    let rig = await rig(sessions)
    rig.host.resume(
      VoiceAgentResume(
        members: [member("id-x", .working), member("id-y", .finished), member("id-z", .working)], freshAtSleep: true,
        lead: nil),
      listFresh: true)
    rig.arrive()
    #expect(await eventually { rig.port.orders.count == 1 })
    #expect(rig.port.orders.first?.name == "Release notes")
    #expect(rig.port.orders.first?.text.contains(VoiceAgentLoopText.reportOrder(name: "Release notes")) == true)
    rig.answer(.playedWhole, .app, audible: true)
    rig.arrive()
    rig.pass(VoiceAgentSessionsHost.quiet + 1)
    #expect(await eventually { rig.port.orders.count == 2 })
    #expect(rig.port.orders.last?.name == nil, "the dialog notice, which the model tells")
    #expect(rig.port.orders.last?.text.contains(VoiceAgentLoopText.dialogOrder) == true)
    rig.answer(.playedWhole, .app, audible: true)
    rig.change(sessions)
    rig.arrive()
    rig.pass(VoiceAgentSessionsHost.quiet + 1)
    await settle()
    #expect(rig.port.orders.count == 2 && rig.port.sentences.isEmpty, "Docs finished before the sleep")
  }

  // Catches a notification's session that the board's dialog priority turns into a dialog notice, or whose dialog
  // comes back as a notice after the next full picture.
  @Test("a notification's session goes first as a report on its own dialog, and the next picture does not repeat it")
  func leadFromNotification() async {
    let sessions = [project("id-x", "Release notes"), asking("id-z", "Zebra")]
    let rig = await rig(sessions)
    rig.host.resume(
      VoiceAgentResume(members: [member("id-z", .dialog)], freshAtSleep: false, lead: "id-z"), listFresh: false)
    rig.arrive()
    #expect(await eventually { rig.port.orders.count == 1 })
    #expect(rig.port.orders.first?.name == "Zebra")
    #expect(rig.port.orders.first?.text.contains(VoiceAgentLoopText.reportOrder(name: "Zebra")) == true)
    rig.answer(.playedWhole, .app, audible: true)
    rig.change(sessions)
    rig.pass(VoiceAgentSessionsBoard.debounce + 1)
    rig.change(sessions)
    rig.arrive()
    rig.pass(VoiceAgentSessionsHost.quiet + 1)
    await settle()
    #expect(rig.port.orders.count == 1 && rig.port.sentences.isEmpty)
  }

  // Catches a remembered session whose later news goes to the app's sentence, and reports from a picture of the sleep
  // or a list that did not come from the live stream.
  @Test("without fresh pictures nothing waits, and a remembered session's later end of turn is a report")
  func membersWithoutFreshPictures() async {
    let rig = await rig([project("id-x", "Release notes"), project("id-y", "Docs")])
    for (atSleep, now) in [(false, true), (true, false)] {
      rig.host.resume(
        VoiceAgentResume(members: [member("id-y", .working)], freshAtSleep: atSleep, lead: nil), listFresh: now)
      #expect(rig.host.board.queue.isEmpty && rig.host.loopRun.lead == nil)
    }
    rig.change([project("id-x", "Release notes"), project("id-y", "Docs", "running")])
    rig.pass(VoiceAgentSessionsBoard.debounce + 1)
    rig.change([project("id-x", "Release notes"), project("id-y", "Docs")])
    rig.pass(VoiceAgentSessionsBoard.debounce + 1)
    rig.arrive()
    rig.pass(VoiceAgentSessionsHost.quiet + 1)
    #expect(await eventually { rig.port.orders.count == 1 })
    #expect(rig.port.orders.first?.name == "Docs" && rig.port.sentences.isEmpty)
  }

  // Catches a report that tells the turn of a conversation the session started after the catalog was read: the event
  // stands for the conversation of the sleep, and the new host has no read record to compare with.
  @Test("a session that started another conversation before its turn was read gets no report")
  func newConversationAtTheRead() async {
    let rig = await rig([project("id-x", "Release notes")])
    rig.backend.turns["id-x"] = turnsAnswer([("user", "Start over."), ("assistant", "Started.")], conversation: "conv-2")
    rig.host.resume(VoiceAgentResume(members: [member("id-x", .working)], freshAtSleep: true, lead: nil), listFresh: true)
    #expect(rig.host.board.queue.count == 1)
    rig.arrive()
    #expect(await eventually { rig.host.board.queue.isEmpty })
    await settle()
    #expect(rig.port.orders.isEmpty && rig.host.loopRun.lead == nil)
  }

  // Catches a membership taken from the wrong lines: the owner remembers exactly the sessions of the conversation.
  @Test("the members are the sessions a prompt went to or the conversation pointed at, with their tokens")
  func membersOfConversation() async {
    let rig = await rig([project("id-x", "Release notes"), project("id-y", "Docs")])
    #expect(rig.host.members().isEmpty)
    await rig.read("Docs")
    let members = rig.host.members()
    #expect(members.map(\.sessionId) == ["id-y"] && members.map(\.conversation) == ["conv-1"])
  }
}
