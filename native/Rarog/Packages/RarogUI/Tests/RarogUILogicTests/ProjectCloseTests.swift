import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// Close Project from the header's "⋯" menu: the alert before it, the card of an open project without agents, where
// the app goes after the close and what it says when the close does not end the project. Owner: list and projects.

private let willow = "/Users/demo/Projects/willow"
private let birch = "/Users/demo/Projects/birch"

private func frame(_ json: String) -> ServerEvent {
  // swiftlint:disable:next force_try
  try! EventDecoder.decode(Data(json.utf8)).get().event
}

/// willow with a working session `run` and an idle one `idle`, birch with `other`; the server keeps willow, birch and
/// the empty project `/Users/demo/Projects/oak` open.
private func standing(open: [String] = [willow, birch, "/Users/demo/Projects/oak"]) -> AppState {
  var state = AppState(clientBuild: 1)
  for session in [
    Sample.session(id: "run", title: "willow", state: "running", createdAgo: 900),
    Sample.session(id: "idle", title: "willow", state: "idle", extra: #""seen":true"#, createdAgo: 600),
    Sample.session(id: "other", title: "birch", state: "running", createdAgo: 300),
  ] {
    state.sessions[session.id] = session
  }
  state.sessionsLoaded = true
  state.global = .online
  state.compat = .ok
  let items = open.map { #"{"key":"\#($0)"}"# }.joined(separator: ",")
  state.apply(
    .frame(frame(#"{"type":"open-projects","projects":[\#(items)]}"#), source: .global, cursor: nil), now: Sample.now)
  return state
}

/// A shell of willow on the terminal list.
private let willowShell = "00000000000000a1"

/// `standing()` with the terminal on and willow's shell on the terminal list.
private func withShell(_ base: AppState = standing()) -> AppState {
  var state = base
  state.capabilities = Capabilities(Sample.decode(
    VersionInfo.self, #"{"version":"1","protocolVersion":3,"serverStartId":"s","termEnabled":true}"#))
  let entry = Sample.decode(TerminalListEntry.self, #"""
    {"id":"\#(willowShell)","cwd":"\#(willow)","live":true,"slot":1,"proc":"zsh","role":"shell"}
    """#)
  _ = state.apply(.terminals(.loaded([entry], at: Sample.now)), now: Sample.now)
  return state
}

/// The state as the server leaves it after a full close of willow: its sessions gone, willow off the open list.
private func afterFullClose(_ base: AppState = standing(), dropping extra: [String] = []) -> AppState {
  var state = base
  for id in ["run", "idle"] + extra { state.sessions[id] = nil }
  let items = [birch, "/Users/demo/Projects/oak"].map { #"{"key":"\#($0)"}"# }.joined(separator: ",")
  state.apply(
    .frame(frame(#"{"type":"open-projects","projects":[\#(items)]}"#), source: .global, cursor: nil), now: Sample.now)
  return state
}

/// A mutable state the close's run reads while its request is under way.
@MainActor
private final class LiveState {
  var state: AppState
  init(_ state: AppState) { self.state = state }
}

@Suite("Close Project: the alert's text, en and pl")
struct ProjectCloseAlertTests {
  @Test("nothing to end: no alert, the project closes at once")
  func noAlertWhenEmpty() {
    let scope = ProjectCloseScope(key: willow, name: "willow", state: standing())
    #expect(ProjectCloseAlert(scope: scope, impact: ProjectCloseImpact(agents: 0, working: 0, terminals: 0)) == nil)
  }

  @Test("the title names the project; Cancel and the red Close; the menu item stays Close Project")
  func titleAndButtons() throws {
    let scope = ProjectCloseScope(key: willow, name: "willow", state: standing())
    let alert = try #require(
      ProjectCloseAlert(scope: scope, impact: ProjectCloseImpact(agents: 3, working: 1, terminals: 2)))
    #expect(alert.title(language: .en) == "Close Project willow?")
    #expect(alert.title(language: .pl) == "Zamknąć projekt willow?")
    #expect(alert.confirm(language: .en) == "Close")
    #expect(alert.confirm(language: .pl) == "Zamknij")
    #expect(UICopy.closeProject(language: .en) == "Close Project")
    #expect(UICopy.closeProject(language: .pl) == "Zamknij projekt")
  }

  @Test("agents: the working clause only with someone working, the terminals clause only with terminals")
  func agentsBody() throws {
    let scope = ProjectCloseScope(key: willow, name: "willow", state: standing())
    func message(_ agents: Int, _ working: Int, _ terminals: Int, _ language: CopyLanguage) throws -> String {
      try #require(ProjectCloseAlert(
        scope: scope, impact: ProjectCloseImpact(agents: agents, working: working, terminals: terminals)))
        .message(language: language)
    }
    #expect(try message(8, 2, 3, .en)
      == "You'll close 8 agents, 2 of them working, and the project's terminals. The project leaves the list.")
    #expect(try message(8, 2, 3, .pl)
      == "Zamkniesz 8 agentów, w tym 2 pracujących, oraz terminale projektu. Projekt zniknie z listy.")
    #expect(try message(8, 0, 3, .en)
      == "You'll close 8 agents and the project's terminals. The project leaves the list.")
    #expect(try message(8, 0, 3, .pl) == "Zamkniesz 8 agentów oraz terminale projektu. Projekt zniknie z listy.")
    #expect(try message(8, 2, 0, .en) == "You'll close 8 agents, 2 of them working. The project leaves the list.")
    #expect(try message(8, 2, 0, .pl) == "Zamkniesz 8 agentów, w tym 2 pracujących. Projekt zniknie z listy.")
    #expect(try message(1, 0, 0, .en) == "You'll close 1 agent. The project leaves the list.")
    #expect(try message(1, 0, 0, .pl) == "Zamkniesz 1 agenta. Projekt zniknie z listy.")
  }

  @Test("the Polish plurals of the agents and the working ones")
  func agentsPlural() throws {
    let scope = ProjectCloseScope(key: willow, name: "willow", state: standing())
    func message(_ agents: Int, _ working: Int) throws -> String {
      try #require(ProjectCloseAlert(
        scope: scope, impact: ProjectCloseImpact(agents: agents, working: working, terminals: 0))).message(language: .pl)
    }
    #expect(try message(1, 1) == "Zamkniesz 1 agenta, w tym 1 pracującego. Projekt zniknie z listy.")
    #expect(try message(2, 1) == "Zamkniesz 2 agentów, w tym 1 pracującego. Projekt zniknie z listy.")
    #expect(try message(5, 2) == "Zamkniesz 5 agentów, w tym 2 pracujących. Projekt zniknie z listy.")
    #expect(try message(22, 5) == "Zamkniesz 22 agentów, w tym 5 pracujących. Projekt zniknie z listy.")
  }

  @Test("terminals only: the Polish plural takes one, few and many")
  func terminalsOnlyPlural() throws {
    let scope = ProjectCloseScope(key: willow, name: "willow", state: standing())
    func message(_ terminals: Int, _ language: CopyLanguage) throws -> String {
      try #require(ProjectCloseAlert(
        scope: scope, impact: ProjectCloseImpact(agents: 0, working: 0, terminals: terminals))).message(language: language)
    }
    #expect(try message(1, .en) == "You'll close 1 terminal. The project leaves the list.")
    #expect(try message(5, .en) == "You'll close 5 terminals. The project leaves the list.")
    #expect(try message(1, .pl) == "Zamkniesz 1 terminal. Projekt zniknie z listy.")
    #expect(try message(2, .pl) == "Zamkniesz 2 terminale. Projekt zniknie z listy.")
    #expect(try message(5, .pl) == "Zamkniesz 5 terminali. Projekt zniknie z listy.")
    #expect(try message(22, .pl) == "Zamkniesz 22 terminale. Projekt zniknie z listy.")
  }
}

@MainActor
@Suite("Close Project: where the app goes after the close and what it says")
struct ProjectCloseNavigationTests {
  @Test("a closed project the human still stands in: the right column empties (the phone's stack returns to the list)")
  func leavesTheClosedProject() {
    let before = standing()
    let scope = ProjectCloseScope(key: willow, name: "willow", state: before)
    // The close removed willow's sessions from the list before the answer came.
    var after = before
    after.sessions["run"] = nil
    after.sessions["idle"] = nil
    for detail: RarogNavigation.Detail in [.session("run"), .project(willow), .project(willow + "/")] {
      let navigation = RarogNavigation(prefs: MemoryPreferences())
      navigation.detail = detail
      navigation.finishProjectClose(.closed(sessions: 2, terminals: 0), scope: scope, state: after)
      #expect(navigation.detail == nil, "\(detail)")
      #expect(navigation.notice == nil, "\(detail)")
    }
  }

  @Test("the human went to another project meanwhile: the route stays")
  func elsewhereStays() {
    let before = standing()
    let scope = ProjectCloseScope(key: willow, name: "willow", state: before)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("other")
    navigation.finishProjectClose(.closed(sessions: 2, terminals: 0), scope: scope, state: before)
    #expect(navigation.detail == .session("other"))
    navigation.detail = nil
    navigation.finishProjectClose(.closed(sessions: 2, terminals: 0), scope: scope, state: before)
    #expect(navigation.detail == nil)
  }

  @Test("a session that started in the project after the alert counts by its project")
  func lateSessionCounts() {
    let scope = ProjectCloseScope(key: willow, name: "willow", state: standing())
    var after = standing()
    let late = Sample.session(id: "late", title: "willow", createdAgo: 10)
    after.sessions[late.id] = late
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("late")
    navigation.finishProjectClose(.closed(sessions: 3, terminals: 0), scope: scope, state: after)
    #expect(navigation.detail == nil)
  }

  @Test("a partial close says how much is left and keeps the human on a session that outlived it")
  func partialStays() {
    let state = standing()
    let scope = ProjectCloseScope(key: willow, name: "willow", state: state)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("idle")
    navigation.finishProjectClose(
      .partial(sessions: 1, terminals: 0, left: ["idle", "t1"]), scope: scope, state: state)
    #expect(navigation.detail == .session("idle"))
    #expect(navigation.notice?.text == "Nie wszystko się zamknęło, zostało: 2. Projekt zostaje otwarty.")
  }

  @Test("a refusal shows the server's sentence; offline, a timeout and a failure their own; nothing moves")
  func failuresSay() {
    let state = standing()
    let scope = ProjectCloseScope(key: willow, name: "willow", state: state)
    let cases: [(ProjectCloseOutcome, String?)] = [
      (.refused("Zamknięcie tego projektu już trwa."), "Zamknięcie tego projektu już trwa."),
      (.refused(nil), "Nie udało się zamknąć projektu. Spróbuj ponownie."),
      (.failed, "Nie udało się zamknąć projektu. Spróbuj ponownie."),
      (.notAllowed, "Nie udało się zamknąć projektu. Spróbuj ponownie."),
      (.timedOut, "Serwer nie odpowiedział na czas. Projekt może się jeszcze zamykać."),
      (.offline, UICopy.serverSilent),
      (.loggedOut, nil),
    ]
    for (outcome, text) in cases {
      let navigation = RarogNavigation(prefs: MemoryPreferences())
      navigation.detail = .project(willow)
      navigation.finishProjectClose(outcome, scope: scope, state: state)
      #expect(navigation.detail == .project(willow), "\(outcome)")
      #expect(navigation.notice?.text == text, "\(outcome)")
    }
  }

  @Test("the project's pop-up terminal window closes with the project; another project's stays")
  func popupOfTheProjectCloses() {
    let state = standing()
    let scope = ProjectCloseScope(key: willow, name: "willow", state: state)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.sheet = .terminal(TerminalPopupRequest(cwd: willow, role: .popup), token: UUID())
    navigation.finishProjectClose(.closed(sessions: 2, terminals: 1), scope: scope, state: state)
    #expect(navigation.popup == nil)
    navigation.sheet = .terminal(TerminalPopupRequest(cwd: birch, role: .lazygit), token: UUID())
    navigation.finishProjectClose(.closed(sessions: 2, terminals: 1), scope: scope, state: state)
    #expect(navigation.popup == TerminalPopupRequest(cwd: birch, role: .lazygit))
  }
}

@MainActor
@Suite("Close Project: the count before the alert")
struct ProjectCloseRequestTests {
  @Test("a failed terminal read: a project that looks empty still gets the alert, with the generic body")
  func unconfirmedEmptyShowsAlert() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let state = standing()
    #expect(navigation.beginProjectCloseCount("/Users/demo/Projects/oak"))
    let impact = ProjectCloseImpact(agents: 0, working: 0, terminals: 0, terminalsConfirmed: false)
    let scope = navigation.endProjectCloseCount(
      key: "/Users/demo/Projects/oak", name: "oak", impact: impact, state: state)
    #expect(scope == nil, "no close without the alert")
    let alert = navigation.projectCloseAlert
    #expect(alert?.scope.key == "/Users/demo/Projects/oak")
    #expect(alert?.message(language: .en) == "The project leaves the list.")
    #expect(alert?.message(language: .pl) == "Projekt zniknie z listy.")
    #expect(!navigation.closingProjects.contains("/Users/demo/Projects/oak"))
  }

  @Test("a count whose read ended the login sets no alert")
  func loggedOutCountSetsNoAlert() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var state = standing()
    state.auth = .loggedOut(.notLoggedIn)
    #expect(navigation.beginProjectCloseCount(willow))
    let impact = ProjectCloseImpact(agents: 2, working: 1, terminals: 0, terminalsConfirmed: false)
    let scope = navigation.endProjectCloseCount(key: willow, name: "willow", impact: impact, state: state)
    #expect(scope == nil)
    #expect(navigation.projectCloseAlert == nil)
    #expect(navigation.beginProjectCloseCount(birch), "the count slot is free")
  }

  @Test("a confirmed empty project closes at once")
  func confirmedEmptyClosesAtOnce() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    #expect(navigation.beginProjectCloseCount("/Users/demo/Projects/oak"))
    let scope = navigation.endProjectCloseCount(
      key: "/Users/demo/Projects/oak", name: "oak", impact: ProjectCloseImpact(agents: 0, working: 0, terminals: 0),
      state: standing())
    #expect(scope?.key == "/Users/demo/Projects/oak")
    #expect(navigation.projectCloseAlert == nil)
  }

  @Test("a second request while a count runs, also for another project, does nothing; the alert is the first one's")
  func oneCountAtATime() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    #expect(navigation.beginProjectCloseCount(willow))
    #expect(!navigation.beginProjectCloseCount(birch), "another project during the count")
    #expect(!navigation.beginProjectCloseCount(willow), "the same project during the count")
    _ = navigation.endProjectCloseCount(
      key: willow, name: "willow", impact: ProjectCloseImpact(agents: 2, working: 1, terminals: 0), state: standing())
    #expect(navigation.projectCloseAlert?.scope.key == willow)
    #expect(!navigation.beginProjectCloseCount(birch), "while the alert stands")
    navigation.cancelProjectClose()
    #expect(navigation.beginProjectCloseCount(birch), "free again after the alert")
  }
}

@MainActor
@Suite("Close Project: the route after the answer")
struct ProjectCloseRouteTests {
  private func confirmed(
    _ navigation: RarogNavigation, before: AppState = standing(), at state: AppState
  ) throws -> ProjectCloseScope {
    #expect(navigation.beginProjectCloseCount(willow))
    _ = navigation.endProjectCloseCount(
      key: willow, name: "willow", impact: ProjectCloseImpact(agents: 2, working: 1, terminals: 1), state: before)
    let alert = try #require(navigation.projectCloseAlert)
    return try #require(navigation.beginConfirmedProjectClose(alert, state: state))
  }

  @Test("a partial close: a closed session's route opens the project's screen, in both orders of answer and list")
  func partialClosedSessionOpensProject() throws {
    for snapshotFirst in [false, true] {
      let navigation = RarogNavigation(prefs: MemoryPreferences())
      let scope = try confirmed(navigation, at: standing())
      navigation.detail = .session("idle")
      var answerState = standing()
      if snapshotFirst { answerState.sessions["idle"] = nil }
      navigation.finishProjectClose(
        .partial(sessions: 1, terminals: 0, left: ["run"]), scope: scope, state: answerState)
      #expect(navigation.detail == .project(willow), "snapshot first: \(snapshotFirst)")
    }
  }

  @Test("a partial close: a closed terminal and a terminal being opened open the project's screen; a survivor stays")
  func partialTerminals() throws {
    let cases: [(RarogNavigation.Detail, [String], RarogNavigation.Detail)] = [
      (.terminal(willowShell), ["run"], .project(willow)),
      (.openingTerminal(TerminalOpening(cwd: willow, slot: .next)), ["run"], .project(willow)),
      (.terminal(willowShell), [willowShell], .terminal(willowShell)),
      (.session("run"), ["run"], .session("run")),
      (.session("other"), ["run"], .session("other")),
    ]
    for (route, left, expected) in cases {
      let navigation = RarogNavigation(prefs: MemoryPreferences())
      let scope = try confirmed(navigation, before: withShell(), at: withShell())
      navigation.detail = route
      navigation.finishProjectClose(
        .partial(sessions: 1, terminals: 1, left: left), scope: scope, state: withShell())
      #expect(navigation.detail == expected, "\(route) left \(left)")
    }
  }

  @Test("a partial close: a terminal whose agent outlived it stays, whichever id the answer names")
  func partialHostedTerminalStays() throws {
    var state = withShell()
    let hosted = Sample.session(
      id: "hosted", title: "willow", state: "running", extra: #""termId":"\#(willowShell)""#, createdAgo: 30)
    state.sessions[hosted.id] = hosted
    for (route, left) in [
      (RarogNavigation.Detail.terminal(willowShell), ["hosted"]),
      (.terminal(willowShell), [willowShell]),
      (.session("hosted"), [willowShell]),
    ] {
      let navigation = RarogNavigation(prefs: MemoryPreferences())
      let scope = try confirmed(navigation, before: state, at: state)
      navigation.detail = route
      navigation.finishProjectClose(.partial(sessions: 1, terminals: 0, left: left), scope: scope, state: state)
      #expect(navigation.detail == route, "\(route) left \(left)")
    }
  }

  @Test("a refused close: a session of the project that left the list meanwhile opens the project's screen")
  func refusedGoneSessionOpensProject() throws {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let scope = try confirmed(navigation, at: standing())
    navigation.detail = .session("idle")
    var state = standing()
    state.sessions["idle"] = nil
    navigation.finishProjectClose(.refused(nil), scope: scope, state: state)
    #expect(navigation.detail == .project(willow))
    #expect(navigation.notice?.text == "Nie udało się zamknąć projektu. Spróbuj ponownie.")
  }

  @Test("a session added while the alert stood and opened before the answer leaves with a full close")
  func sessionAddedUnderAlert() throws {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var underAlert = standing()
    let late = Sample.session(id: "late", title: "willow", createdAgo: 10)
    underAlert.sessions[late.id] = late
    let scope = try confirmed(navigation, before: standing(), at: underAlert)
    navigation.detail = .session("late")
    navigation.finishProjectClose(
      .closed(sessions: 3, terminals: 0), scope: scope, state: afterFullClose(underAlert, dropping: ["late"]))
    #expect(navigation.detail == nil)
  }

  @Test("a session opened during the request and gone before the answer: its membership was noted when it opened")
  func sessionOpenedDuringRequest() throws {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let scope = try confirmed(navigation, at: standing())
    let live = LiveState(standing())
    navigation.startProjectCloseRun(scope, state: { live.state })
    let late = Sample.session(id: "late", title: "willow", createdAgo: 10)
    live.state.sessions[late.id] = late
    navigation.detail = .session("late")
    live.state = afterFullClose(live.state, dropping: ["late"])
    navigation.finishProjectClose(.closed(sessions: 3, terminals: 0), scope: scope, state: live.state)
    #expect(navigation.detail == nil)
    #expect(!navigation.closingProjects.contains(willow))
  }
}

@Suite("an open project without agents: its card and the list")
struct EmptyProjectCardTests {
  @Test("the card of an open project without sessions: no count, no chevron, “no agents” on the second line")
  func headerWithoutAgents() throws {
    let rows = standing().projectTreeRows(collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil)
    let header = try #require(rows.compactMap { row -> ProjectTreeHeaderModel? in
      if case let .header(header) = row, header.row.cwd == "/Users/demo/Projects/oak" { return header }
      return nil
    }.first)
    #expect(header.row.agentsBadge == nil)
    #expect(!header.collapsible)
    #expect(header.tap == .open)
    #expect(header.emptyLine == "brak agentów")
    #expect(header.spokenValue == "brak agentów")
    let willowHeader = try #require(rows.compactMap { row -> ProjectTreeHeaderModel? in
      if case let .header(header) = row, header.row.cwd == willow { return header }
      return nil
    }.first)
    #expect(willowHeader.emptyLine == nil)
  }

  @Test("the list draws the tree while an open project has a card, also with no session at all")
  func treeWithoutSessions() {
    var state = standing(open: ["/Users/demo/Projects/oak"])
    state.sessions = [:]
    let rows = state.projectTreeRows(collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil)
    #expect(rows.showsTree(state))
    // A filter segment shows no card without sessions: the list's own sentence stands.
    let filtered = state.projectTreeRows(collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil, filter: .working)
    #expect(!filtered.showsTree(state))
    var none = state
    let noOpen = frame(#"{"type":"open-projects","projects":[]}"#)
    none.apply(.frame(noOpen, source: .global, cursor: nil), now: Sample.now)
    #expect(!none.projectTreeRows(collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil).showsTree(none))
    var loading = state
    loading.sessionsLoaded = false
    #expect(!rows.showsTree(loading))
  }

  @Test("the filter segments stay tappable while an open project has a card: the way back to All and to the card")
  func segmentsWithoutSessions() {
    var state = standing(open: ["/Users/demo/Projects/oak"])
    state.sessions = [:]
    #expect(state.listFilterReady)
    var none = state
    none.apply(.frame(frame(#"{"type":"open-projects","projects":[]}"#), source: .global, cursor: nil), now: Sample.now)
    #expect(!none.listFilterReady)
    var loading = state
    loading.sessionsLoaded = false
    #expect(!loading.listFilterReady)
    #expect(standing().listFilterReady)
  }
}
