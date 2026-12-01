import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// Notes of the voice loop in the host across sessions (`VoiceAgentSessionsHost+Notes.swift`): a session change from
// the owner's state becomes one `<session-update>` line of the content's `update`, once; a session without a handle
// gets the next one; a change of a session outside the catalog waits for a catalog read, and a read that lists the
// session hands it to the board's rules (window, dropped when stale); without the loop `update` gives nothing.
// Fakes and samples: `VoiceAgentSessionsHostTests`. All session data is synthetic. Owner: voice agent.

/// The host's clock, moved by the test past the board's window.
@MainActor
private final class Clock {
  var now = Sample.now
  func pass(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

@MainActor
private func prepared(
  _ backend: FakeVoiceAgentBackend, clock: Clock, loop: Bool = true
) async -> VoiceAgentSessionsHost {
  let host = VoiceAgentSessionsHost(backend: backend, sonioxAllowed: true, loop: loop, now: { clock.now })
  #expect(await host.prepare() == nil)
  return host
}

/// The update item with these lines, as the gate's harness builds it.
private func item(_ lines: String...) -> String {
  ([VoiceAgentLoopText.updateHeader, "<session-update>"] + lines + ["</session-update>"]).joined(separator: "\n")
}

@MainActor
@Suite("voice conversation across sessions: notes of the loop")
struct VoiceAgentSessionsHostNotesTests {
  /// The app's state with `sessions`, and the owner tells the host.
  private func change(_ backend: FakeVoiceAgentBackend, _ host: VoiceAgentSessionsHost, _ sessions: [SessionSummary]) {
    backend.state = appState(sessions)
    host.sessionsChanged(backend.state)
  }

  @Test("a state change gives one line before the next order, once the board's window passed")
  func changeGivesOneLine() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([session("id-a", label: "Build pipeline", state: "running")])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    let content = host.content()
    #expect(content.updateBeforeEveryOrder, "with the loop the note goes before every order")
    #expect(content.update() == nil, "nothing changed since the opening list")
    change(backend, host, [session("id-a", label: "Build pipeline")])
    clock.pass(1)
    #expect(content.update() == nil, "a change inside the window is no news yet")
    clock.pass(VoiceAgentSessionsBoard.debounce)
    #expect(content.update() == item("s1 orbit · Build pipeline: finished"))
  }

  @Test("the same change does not come back; a later change of the same session is a new line")
  func sameChangeOnce() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([session("id-a", label: "Build pipeline", state: "running")])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(backend, host, [session("id-a", label: "Build pipeline")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(host.content().update() == item("s1 orbit · Build pipeline: finished"))
    #expect(host.content().update() == nil)
    change(backend, host, [session("id-a", label: "Build pipeline")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(host.content().update() == nil, "the same picture again is no news")
    change(backend, host, [session("id-a", label: "Build pipeline", state: "running")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    change(backend, host, [session("id-a", label: "Build pipeline")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(host.content().update() == item("s1 orbit · Build pipeline: finished"), "the second finish is news")
  }

  @Test("a catalog session the app got after the opening list gets the next handle in its note and in the list")
  func newSessionGetsHandle() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([session("id-a", label: "Build pipeline")])
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-new")])
    let host = await prepared(backend, clock: clock)
    change(
      backend, host,
      [session("id-a", label: "Build pipeline"), session("id-new", label: "New task", state: "running")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    change(backend, host, [session("id-a", label: "Build pipeline"), session("id-new", label: "New task")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(host.content().update() == item("s2 orbit · New task: finished"))
    let listed = rows(await call(host, .listSessions))
    #expect(listed.contains { $0["handle"] as? String == "s2" && $0["name"] as? String == "New task" })
  }

  @Test("an event of a session outside the catalog waits for a catalog read that lists it")
  func outsideWaitsForCatalog() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([
      session("id-a", label: "Build pipeline"), session("id-out", label: "Late task", state: "running"),
    ])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(backend, host, [session("id-a", label: "Build pipeline"), session("id-out", label: "Late task")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    host.sessionsChanged(backend.state)
    #expect(host.content().update() == nil, "outside the catalog the event waits")
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-out")])
    _ = await call(host, .listSessions)
    #expect(host.content().update() == item("s2 orbit · Late task: finished"))
    #expect(host.content().update() == nil)
  }

  @Test("an event of a session outside the catalog goes when a catalog read does not list it")
  func outsideDroppedWithoutCatalog() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([
      session("id-a", label: "Build pipeline"),
      session("id-out", project: "hiddenproj", label: "Hidden", state: "running"),
    ])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(
      backend, host,
      [session("id-a", label: "Build pipeline"), session("id-out", project: "hiddenproj", label: "Hidden")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    host.sessionsChanged(backend.state)
    _ = await call(host, .listSessions)
    #expect(host.content().update() == nil, "a read without the session drops its event")
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-out")])
    _ = await call(host, .listSessions)
    #expect(host.content().update() == nil, "a dropped event does not come back with a later read")
  }

  // Catches: a change of an outside session that had not held for the window yet, lost when a catalog read lists it.
  @Test("a session the catalog lists before its change held for the window gives one line once the window passed")
  func listedBeforeWindow() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([
      session("id-a", label: "Build pipeline"), session("id-out", label: "Late task", state: "running"),
    ])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(backend, host, [session("id-a", label: "Build pipeline"), session("id-out", label: "Late task")])
    clock.pass(1)
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-out")])
    _ = await call(host, .listSessions)
    #expect(host.content().update() == nil, "the change has not held for the window yet")
    clock.pass(1.5)
    #expect(host.content().update() == nil, "the window counts from the change, not before it ends")
    clock.pass(0.5)
    #expect(
      host.content().update() == item("s2 orbit · Late task: finished"),
      "the window counts from the change itself, not from the read that listed the session")
    #expect(host.content().update() == nil)
  }

  // Catches: an outside session's event, adopted by a catalog read, reported although the session works again.
  @Test("an adopted event whose session works again before the note gives no line")
  func adoptedThenWorksAgain() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([
      session("id-a", label: "Build pipeline"), session("id-out", label: "Late task", state: "running"),
    ])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(backend, host, [session("id-a", label: "Build pipeline"), session("id-out", label: "Late task")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-out")])
    _ = await call(host, .listSessions)
    change(
      backend, host,
      [session("id-a", label: "Build pipeline"), session("id-out", label: "Late task", state: "running")])
    #expect(host.content().update() == nil, "the session works again: its end of turn is no news")
  }

  // Catches: an outside session's dialog, adopted by a catalog read, reported after the dialog went away.
  @Test("an adopted dialog that goes away before the note gives no line")
  func adoptedDialogGone() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([
      session("id-a", label: "Build pipeline"), session("id-out", label: "Late task", state: "running"),
    ])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(backend, host, [
      session("id-a", label: "Build pipeline"),
      session(
        "id-out", label: "Late task", state: "waiting-question",
        extra: #""waitingFor":{"kind":"question","text":"Which branch should I use?"}"#),
    ])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-out")])
    _ = await call(host, .listSessions)
    change(backend, host, [session("id-a", label: "Build pipeline"), session("id-out", label: "Late task")])
    #expect(host.content().update() == nil, "the dialog is gone: it is no news")
  }

  // Catches: an outside session's event, adopted by a catalog read, reported after the session changed conversation.
  @Test("an adopted event whose session starts a new conversation before the note gives no line")
  func adoptedThenNewConversation() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([
      session("id-a", label: "Build pipeline"), session("id-out", label: "Late task", state: "running"),
    ])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(backend, host, [session("id-a", label: "Build pipeline"), session("id-out", label: "Late task")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-out", conversation: "conv-1")])
    _ = await call(host, .listSessions)
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-out", conversation: "conv-2")])
    _ = await call(host, .listSessions)
    #expect(host.content().update() == nil, "nothing of the old conversation is news")
  }

  // Catches: an idle outside session whose first catalog read says it asks the owner announced as if it just began to
  // ask, although nothing changed in it.
  @Test("an idle outside session the catalog starts listing as asking the owner is a baseline; a later change is news")
  func idleListedIsBaseline() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([session("id-a", label: "Build pipeline"), session("id-out", label: "Late task")])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    host.sessionsChanged(backend.state)
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-out", asksOwner: true)])
    _ = await call(host, .listSessions)
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(host.content().update() == nil, "nothing changed in the session: the catalog's picture is its baseline")
    change(
      backend, host,
      [session("id-a", label: "Build pipeline"), session("id-out", label: "Late task", state: "running")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    change(backend, host, [session("id-a", label: "Build pipeline"), session("id-out", label: "Late task")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(host.content().update() == item("s2 orbit · Late task: asks the user"))
    #expect(host.content().update() == nil)
  }

  // Catches: an outside session's dialog that has held for the window, announced late or without its kind and first
  // line once a catalog read lists the session.
  @Test("an outside session's dialog that held for the window gives its line at the read that lists the session")
  func adoptedDialogAtOnce() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([
      session("id-a", label: "Build pipeline"), session("id-out", label: "Late task", state: "running"),
    ])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(backend, host, [
      session("id-a", label: "Build pipeline"),
      session(
        "id-out", label: "Late task", state: "waiting-question",
        extra: #""waitingFor":{"kind":"question","text":"Which branch should I use?"}"#),
    ])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    backend.catalog = .sessions([catalogRow("id-a"), catalogRow("id-out")])
    _ = await call(host, .listSessions)
    #expect(
      host.content().update()
        == item("s2 orbit · Late task: stands on a dialog (question): Which branch should I use?"))
    #expect(host.content().update() == nil)
  }

  @Test("a dialog's line names its kind and first line")
  func dialogLine() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([session("id-a", label: "Release notes", state: "running")])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(backend, host, [
      session(
        "id-a", label: "Release notes", state: "waiting-question",
        extra: #""waitingFor":{"kind":"question","text":"Which branch should I use?\nmain or next"}"#),
    ])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(
      host.content().update()
        == item("s1 orbit · Release notes: stands on a dialog (question): Which branch should I use?"))
  }

  @Test("a dialog without a first line ends at its kind")
  func dialogWithoutLine() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([session("id-a", label: "Release notes", state: "running")])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock)
    change(backend, host, [session("id-a", label: "Release notes", state: "waiting-permission")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(host.content().update() == item("s1 orbit · Release notes: stands on a dialog (dialog)"))
  }

  @Test("without the loop update gives nothing and the note keeps its place before the answer")
  func withoutLoop() async {
    let clock = Clock()
    let backend = FakeVoiceAgentBackend()
    backend.state = appState([session("id-a", label: "Build pipeline", state: "running")])
    backend.catalog = .sessions([catalogRow("id-a")])
    let host = await prepared(backend, clock: clock, loop: false)
    let content = host.content()
    #expect(!content.updateBeforeEveryOrder)
    change(backend, host, [session("id-a", label: "Build pipeline")])
    clock.pass(VoiceAgentSessionsBoard.debounce + 1)
    #expect(content.update() == nil)
  }
}
