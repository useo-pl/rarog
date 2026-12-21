import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The set of the session search: the tabs of the bars of all projects (`RarogNavigation.searchEntries`) and the
// checked jump to a tab of any project (`RarogNavigation.openSearchTab`). Owner: shortcuts.

private let willow = "/Users/demo/Projects/willow"
private let harbor = "/Users/demo/Projects/harbor"
private let dock = "/Users/demo/Projects/dock"
private let zsh = "00000000000000a1"
private let dockShell = "00000000000000d4"
private let unknown = "00000000000000c3"
private let lazygit = "00000000000000b2"

/// Willow (sessions a, b, c, terminals zsh and lazygit), harbor (session h1, waiting for a decision, on branch
/// `main`) and `extra` on top.
@MainActor
private func twoProjects(extra: [SessionSummary] = [], terminals: [TerminalListEntry]? = nil) -> AppState {
  let h1 = Sample.session(
    id: "h1", title: "harbor", label: "Retry webhooks", state: "waiting-permission", extra: #""branch":"main""#,
    createdAgo: 500, activityAgo: 5)
  return searchProject(extra: [h1] + extra, terminals: terminals)
}

@MainActor
private func navigation(on tab: ProjectTabRef, _ state: AppState) -> RarogNavigation {
  let navigation = RarogNavigation(prefs: MemoryPreferences())
  navigation.open(tab, state: state)
  return navigation
}

/// Sessions `ids`, each alone in the project of its name (`/Users/demo/Projects/<id>`), all running and equally
/// recent, brought by the global stream with the server's `visitedAt` from `visits`; `capability` = the server keeps
/// visits; `inFlight` = the session whose visit is on its way; `hosted` = the terminal a session stands in.
@MainActor
private func visitState(
  _ ids: [String], visits: [String: String] = [:], capability: Bool, inFlight: String? = nil,
  hosted: [String: String] = [:], terminals: [TerminalListEntry] = []
) -> AppState {
  var state = AppState(clientBuild: 1)
  let summaries = ids.map { id in
    let visit = visits[id].map { #","visitedAt":"\#($0)""# } ?? ""
    let host = hosted[id].map { #","termId":"\#($0)""# } ?? ""
    return #"""
      {"id":"\#(id)","cwd":"/Users/demo/Projects/\#(id)","title":"\#(id)","label":"tab \#(id)","state":"running",
       "stateSince":"\#(Sample.iso(30))","createdAt":"\#(Sample.iso(600))","lastActivityAt":"\#(Sample.iso(60))"\#(visit)\#(host)}
      """#
  }
  let snapshot = #"{"type":"sessions-snapshot","sessions":[\#(summaries.joined(separator: ","))]}"#
  state.apply(.frame(Sample.decode(ServerEvent.self, snapshot), source: .global, cursor: nil), now: Sample.now)
  state.global = .online
  state.compat = .ok
  let list = capability ? #""session-visits""# : ""
  state.capabilities = Capabilities(Sample.decode(
    VersionInfo.self, #"{"version":"1","protocolVersion":3,"serverStartId":"s","termEnabled":true,"capabilities":[\#(list)]}"#))
  state.apply(.terminals(.loaded(terminals, at: Sample.now)), now: Sample.now)
  if let inFlight { state.apply(.visits(.started(SessionVisitAttempt(.session(inFlight)))), now: Sample.now) }
  return state
}

/// A navigation of a device that visited `history` (oldest first) and stands on no screen.
@MainActor
private func device(history: [String], _ state: AppState) -> RarogNavigation {
  let navigation = RarogNavigation(prefs: MemoryPreferences())
  for id in history {
    navigation.selectSession(id)
    navigation.noteSessionVisit(state)
  }
  navigation.selectSession(nil)
  return navigation
}

/// One row of the visit order: the server's capability, the visit on its way, the server's times, this device's
/// history (newest first) and the sessions in the order of their visits; a session left out has no visit.
struct VisitOrderCase: Sendable, CustomTestStringConvertible {
  let capability: Bool
  let inFlight: String?
  let visits: [String: String]
  let history: [String]
  let expected: [String]

  var testDescription: String {
    "capability \(capability), in flight \(inFlight ?? "-"), history \(history) → \(expected)"
  }
}

@MainActor
@Suite("session search: the tabs of all projects")
struct SessionSearchEntriesTests {
  @Test("every project's bar tabs, project after project in the order of their paths, each in the order of its bar")
  func allProjects() throws {
    let state = twoProjects()
    let nav = navigation(on: .session("b"), state)
    let entries = nav.searchEntries(state)
    #expect(entries.map(\.tab) == [
      .session("h1"), .session("a"), .session("b"), .session("c"), .terminal(zsh), .terminal("00000000000000b2"),
    ])
    let h1 = try #require(entries.first)
    #expect(h1.cwd == harbor && h1.project == "harbor" && h1.name == "Retry webhooks" && h1.branch == "main")
    #expect(h1.attention == 0 && h1.lastActivity != nil && h1.session == "h1")
    let shell = try #require(entries.first { $0.tab == .terminal(zsh) })
    #expect(shell.name == "zsh" && shell.attention == SessionSearchRanking.terminalAttention)
    #expect(shell.lastActivity == nil && shell.session == nil && shell.key == "term.\(zsh)")
    #expect(Array(entries.filter { $0.cwd == willow }.map(\.tab)) == nav.tabRefs(state),
            "a project's entries are its bar")
  }

  @Test("a session in a Rarog terminal: the terminal's row with the session's name and state, found by its name")
  func hostedSession() throws {
    let agent = Sample.session(
      id: "fix", title: "willow", label: "Fix login redirect loop", state: "waiting-permission",
      extra: #""termId":"\#(zsh)","branch":"auth""#, createdAgo: 50, activityAgo: 2)
    let state = twoProjects(extra: [agent])
    let nav = navigation(on: .session("b"), state)
    let entries = nav.searchEntries(state)
    #expect(!entries.contains { $0.tab == .session("fix") }, "the session has no row of its own")
    let row = try #require(entries.first { $0.tab == .terminal(zsh) })
    #expect(row.name == "Fix login redirect loop" && row.branch == "auth" && row.attention == 0 && row.session == "fix")

    var machine = SessionSearchMachine()
    _ = machine.openGlobal(keyboard: true, entries: entries, current: nav.currentTab(state))
    #expect(machine.rows.prefix(2).contains(.terminal(zsh)), "it stands among the waiting rows")
    machine.queryChanged("fix log")
    #expect(machine.rows.first == .terminal(zsh))
    let shown = try #require(SessionSearchRows.rows(machine, state: state).first)
    #expect(shown.title == "Fix login redirect loop" && shown.session?.status.tone == .waiting)
  }

  @Test("the visit of a row: the session's place in this device's history, through the agent of a Rarog terminal")
  func visits() throws {
    let agent = Sample.session(
      id: "fix", title: "willow", label: "Fix login redirect loop", extra: #""termId":"\#(zsh)""#, createdAgo: 50)
    let state = twoProjects(extra: [agent])
    let nav = RarogNavigation(prefs: MemoryPreferences())
    for id in ["a", "fix", "b"] {
      nav.selectSession(id)
      nav.noteSessionVisit(state)
    }
    #expect(nav.currentTab(state) == .session("b"))
    let entries = nav.searchEntries(state)
    let visit = { (tab: ProjectTabRef) in entries.first { $0.tab == tab }?.visit }
    #expect(visit(.session("b")) == 0 && visit(.terminal(zsh)) == 1 && visit(.session("a")) == 2)
    #expect(visit(.session("h1")) == nil && visit(.session("c")) == nil, "never visited")
    #expect(entries.contains { $0.tab == .terminal(lazygit) } && visit(.terminal(lazygit)) == nil, "a bare terminal")

    var machine = SessionSearchMachine()
    _ = machine.openGlobal(keyboard: true, entries: entries, current: nav.currentTab(state))
    #expect(
      Array(machine.rows.prefix(4)) == [.session("b"), .terminal(zsh), .session("a"), .session("h1")],
      "visited first, newest first, then the waiting h1 before the calm rows")
    #expect(machine.selected == .session("b"), "the tab on screen is the newest visit and the selection")
  }

  @Test("the visit of a row follows the server's order, or this device's history without it", arguments: [
    VisitOrderCase(capability: false, inFlight: nil, visits: [:], history: ["c", "b", "a"], expected: ["c", "b", "a"]),
    VisitOrderCase(
      capability: true, inFlight: nil, visits: ["a": "2026-12-17T10:00:00.010Z", "b": "2026-12-17T10:00:00.020Z"],
      history: ["a", "b"], expected: ["b", "a"]),
    VisitOrderCase(
      capability: true, inFlight: "a", visits: ["a": "2026-12-17T10:00:00.010Z", "b": "2026-12-17T10:00:00.020Z"],
      history: ["a", "b"], expected: ["a", "b"]),
    VisitOrderCase(
      capability: true, inFlight: nil, visits: ["b": "2026-12-17T10:00:00.020Z"], history: ["c", "b"],
      expected: ["b"]),
  ])
  func visitOrder(_ row: VisitOrderCase) {
    let state = visitState(["a", "b", "c"], visits: row.visits, capability: row.capability, inFlight: row.inFlight)
    let nav = device(history: row.history.reversed(), state)
    let entries = nav.searchEntries(state)
    let visited = entries.filter { $0.visit != nil }.sorted { $0.visit! < $1.visit! }.compactMap(\.session)
    #expect(visited == row.expected)
  }

  @Test("two devices with other histories and pins see one order of the global window over the same server")
  func orderSharedByDevices() {
    let state = visitState(
      ["a", "b", "c", "d"], visits: ["a": "2026-12-17T10:00:00.010Z", "b": "2026-12-17T10:00:00.020Z"],
      capability: true)
    let ipad = device(history: ["a", "c", "b"], state)
    ipad.setProjectPinned("/Users/demo/Projects/d", pinned: true)
    let phone = device(history: ["d", "a"], state)
    phone.setProjectPinned("/Users/demo/Projects/c", pinned: true)
    let rows = [ipad, phone].map { nav in
      var machine = SessionSearchMachine()
      _ = machine.openGlobal(keyboard: true, entries: nav.searchEntries(state), current: nav.currentTab(state))
      return machine.rows
    }
    #expect(rows[0] == [.session("b"), .session("a"), .session("c"), .session("d")])
    #expect(rows[1] == rows[0])
  }

  @Test("a bare terminal stands among the sessions by its visit; never opened, it goes after every visited row")
  func terminalsInTheVisitOrder() {
    let terminals = [
      searchTerminal(zsh, slot: 1, proc: "zsh", visitedAt: "2026-12-17T10:00:00.020Z"),
      searchTerminal(lazygit, slot: 2, proc: "lazygit"),
    ]
    let state = visitState(
      ["a", "b"], visits: ["a": "2026-12-17T10:00:00.010Z", "b": "2026-12-17T10:00:00.030Z"], capability: true,
      terminals: terminals)
    let nav = device(history: ["a"], state)
    var machine = SessionSearchMachine()
    _ = machine.openGlobal(keyboard: true, entries: nav.searchEntries(state), current: nil)
    #expect(machine.rows == [.session("b"), .terminal(zsh), .session("a"), .terminal(lazygit)])
  }

  @Test("a terminal with an agent takes the newer of the two visits and keeps its own after the agent leaves")
  func hostedTerminalVisit() {
    for (agentVisit, expected) in [
      ("2026-12-17T10:00:00.040Z", [ProjectTabRef.terminal(zsh), .session("b")]),
      ("2026-12-17T10:00:00.001Z", [.session("b"), .terminal(zsh)]),
    ] {
      let shell = searchTerminal(zsh, slot: 1, proc: "claude", visitedAt: "2026-12-17T10:00:00.020Z")
      let order = { (ids: [String]) in
        let state = visitState(
          ids, visits: ["b": "2026-12-17T10:00:00.030Z", "fix": agentVisit], capability: true,
          hosted: ["fix": zsh], terminals: [shell])
        return device(history: [], state).searchEntries(state)
          .filter { $0.visit != nil }.sorted { $0.visit! < $1.visit! }.map(\.tab)
      }
      #expect(order(["b", "fix"]) == expected)
      #expect(order(["b"]) == [.session("b"), .terminal(zsh)], "the bare shell keeps its own visit")
    }
  }

  @Test("an agent of another directory standing in a listed terminal: the terminal is one entry, in its project")
  func hostedSessionOfAnotherProject() throws {
    let agent = Sample.session(
      id: "agent", title: "harbor", label: "Retry webhooks", extra: #""termId":"\#(zsh)""#, createdAgo: 50)
    let state = twoProjects(extra: [agent])
    let nav = RarogNavigation(prefs: MemoryPreferences())
    nav.selectSession("agent")
    #expect(nav.currentTab(state) == .terminal(zsh))
    let shells = nav.searchEntries(state).filter { $0.tab == .terminal(zsh) }
    #expect(shells.map(\.cwd) == [willow])
    #expect(shells.first?.session == "agent")
  }

  @Test("the current terminal unknown to the list stands in its own project only")
  func unknownCurrentTerminal() {
    let state = twoProjects()
    let nav = RarogNavigation(prefs: MemoryPreferences())
    nav.terminalCwds[unknown] = willow
    nav.detail = .terminal(unknown)
    let entries = nav.searchEntries(state).filter { $0.tab == .terminal(unknown) }
    #expect(entries.map(\.cwd) == [willow])

    let quay = "/Users/demo/Projects/quay"
    nav.terminalCwds[unknown] = quay
    #expect(nav.searchEntries(state).filter { $0.tab == .terminal(unknown) }.map(\.cwd) == [quay],
            "a project with neither sessions nor listed terminals: the one on screen")
  }

  @Test("a project with only a terminal is in the set")
  func terminalOnlyProject() throws {
    let state = twoProjects(terminals: [
      searchTerminal(zsh, slot: 1, proc: "zsh"), searchTerminal(dockShell, slot: 1, proc: "lazygit", cwd: dock),
    ])
    let entries = navigation(on: .session("a"), state).searchEntries(state)
    let shell = try #require(entries.first { $0.tab == .terminal(dockShell) })
    #expect(shell.cwd == dock && shell.project == "dock" && shell.name == "lazygit")
    #expect(entries.first?.tab == .terminal(dockShell), "projects stand by path: dock before harbor and willow")
  }

  @Test("the projects of the project rows: the list's order with its pins, then projects with only a terminal")
  func projectsInListOrder() {
    let state = twoProjects(terminals: [
      searchTerminal(zsh, slot: 1, proc: "zsh"), searchTerminal(dockShell, slot: 1, proc: "zsh", cwd: dock),
    ])
    let nav = navigation(on: .session("a"), state)
    #expect(nav.searchProjects(state).map(\.cwd) == [harbor, willow, dock], "harbor and willow by name, dock last")
    #expect(nav.searchProjects(state).map(\.name) == ["harbor", "willow", "dock"])
    _ = nav.setProjectPinned(willow, pinned: true, present: [harbor, willow])
    #expect(nav.searchProjects(state).map(\.cwd) == [willow, harbor, dock], "a pinned project first, as on the list")
  }

  @Test("a project being closed is no project row and starts nothing, also while its terminal is still listed")
  func closingProject() {
    let harborShell = "00000000000000e5"
    var state = twoProjects(terminals: [
      searchTerminal(zsh, slot: 1, proc: "zsh"), searchTerminal(harborShell, slot: 1, proc: "zsh", cwd: harbor),
      searchTerminal(dockShell, slot: 1, proc: "zsh", cwd: dock),
    ])
    let open = #"{"key":"\#(willow)"},{"key":"\#(harbor)","closing":true},{"key":"\#(dock)"}"#
    state.apply(
      .frame(Sample.decode(ServerEvent.self, #"{"type":"open-projects","projects":[\#(open)]}"#), source: .global,
        cursor: nil), now: Sample.now)
    let nav = navigation(on: .session("a"), state)
    #expect(nav.searchProjects(state).map(\.cwd) == [dock, willow], "harbor's shell does not bring it back")
    #expect(!nav.searchCanStart(in: harbor, state: state), "no session and no terminal in a project being closed")
    #expect(!nav.searchCanStart(in: harbor + "/.claude/worktrees/fix", state: state), "nor in its worktree")
    #expect(nav.searchCanStart(in: dock, state: state) && nav.searchCanStart(in: willow, state: state))
    #expect(!nav.searchCanStart(in: "/Users/demo/Projects/gone", state: state), "a project the app no longer knows")
  }

  @Test("Option+Return on a row closed before the window caught up starts nothing; the window reads its rows again")
  func terminalFromRowGoneBeforeStart() {
    var state = twoProjects()
    let nav = navigation(on: .session("b"), state)
    let search = SessionSearch()
    var started: [SessionSearchStart] = []
    search.onStart = { start in
      let cwd = switch start {
      case let .session(cwd), let .terminal(cwd): cwd
      }
      guard nav.searchCanStart(in: cwd, state: state) else { return false }
      started.append(start)
      return true
    }
    search.entries = { nav.searchEntries(state) }
    search.projects = { nav.searchProjects(state) }
    search.openGlobal(
      keyboard: true, entries: nav.searchEntries(state), current: nav.currentTab(state),
      projects: nav.searchProjects(state))
    for _ in search.machine.rows where search.machine.selected != .session("a") { search.key(.down) }
    #expect(search.machine.selected == .session("a"), "willow's session a selected")
    // Session a closes on the Mac; willow keeps its other tabs, so the project itself still takes a terminal.
    state.sessions["a"] = nil
    search.key(.terminal)
    #expect(started.isEmpty, "no terminal for a row that is gone")
    #expect(search.windowShown, "the window stands")
    #expect(!search.machine.rows.contains(.session("a")), "the rows read again")
    #expect(search.machine.selected != nil && search.machine.selected != .session("a"), "the selection moved on")
    let next = search.machine.selection
    search.key(.terminal)
    #expect(started.count == 1 && !search.windowShown, "Option+Return on the row now selected starts: \(String(describing: next))")
  }

  @Test("a jump to a tab of another project goes; the bar's own entry still refuses it")
  func jumpAcrossProjects() {
    let state = twoProjects(terminals: [
      searchTerminal(zsh, slot: 1, proc: "zsh"), searchTerminal(dockShell, slot: 1, proc: "zsh", cwd: dock),
    ])
    let nav = navigation(on: .session("b"), state)
    #expect(!nav.openTab(.session("h1"), state: state), "the bar opens only its own project's tabs")
    #expect(nav.openSearchTab(.session("h1"), state: state))
    #expect(nav.detail == .session("h1"))
    #expect(nav.openSearchTab(.terminal(dockShell), state: state))
    #expect(nav.detail == .terminal(dockShell))
    #expect(nav.openSearchTab(.terminal(dockShell), state: state), "the tab on screen: nothing to do, but it is a row")
    #expect(!nav.openSearchTab(.session("gone"), state: state) && nav.detail == .terminal(dockShell))

    let search = SessionSearch()
    let back = navigation(on: .session("b"), state)
    search.onOpen = { back.openSearchTab($0, state: state) }
    search.openGlobal(keyboard: true, entries: back.searchEntries(state), current: back.currentTab(state))
    search.queryChanged("retry")
    search.key(.confirm)
    #expect(back.detail == .session("h1") && !search.windowShown)
  }

  @Test("the target closed right before Return or a tap: no jump, the window stands with the set read again")
  func targetGoneBeforePick() {
    for pick in ["return", "tap"] {
      var state = twoProjects()
      let nav = navigation(on: .session("b"), state)
      let search = SessionSearch()
      search.onOpen = { nav.openSearchTab($0, state: state) }
      search.entries = { nav.searchEntries(state) }
      search.openGlobal(keyboard: true, entries: nav.searchEntries(state), current: nav.currentTab(state))
      #expect(search.machine.rows.first == .session("h1"), "\(pick): the waiting harbor session first")
      // The selection starts on the tab on screen; the arrows take it to the waiting session.
      for _ in search.machine.rows where search.machine.selected != .session("h1") { search.key(.down) }
      #expect(search.machine.selected == .session("h1"), "\(pick): the waiting harbor session selected")
      // The session closes on the Mac; the window has not seen the change yet.
      state.sessions["h1"] = nil
      if pick == "return" { search.key(.confirm) } else { search.tapRow(.session("h1")) }
      #expect(nav.detail == .session("b"), "\(pick): no jump")
      #expect(search.windowShown, "\(pick): the window stands")
      #expect(!search.machine.rows.contains(.session("h1")), "\(pick): the set read again")
      #expect(search.machine.selected != nil && search.machine.selected != .session("h1"))
    }
  }
}
