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

@MainActor
@Suite("session search: the tabs of all projects")
struct SessionSearchEntriesTests {
  @Test("every project's bar tabs, project after project in the list's order, each in the order of its bar")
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
    #expect(machine.selected == .terminal(zsh), "the tab on screen is the newest visit: the previous one is selected")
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
    #expect(entries.last?.tab == .terminal(dockShell), "after the projects of the list")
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
      #expect(search.machine.selected == .session("h1"), "\(pick): the waiting harbor session first")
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
