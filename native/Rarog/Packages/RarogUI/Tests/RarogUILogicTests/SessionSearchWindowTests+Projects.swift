import Foundation
import RarogCore
@testable import RarogUI
import Testing

// The session search window's project rows: "New Session · project" with its Terminal button, offered for a query of
// three characters or more that names a project, and always for the project Tab scoped the window to. Which rows
// stand, where they stand, what the keys do on them. The name matching itself is RarogCore's
// (`SessionSearchProjectRankingTests`). Owner: shortcuts.

private let harbor = "/p/harbor"
private let harborAPI = "/p/harbor-api"
private let ledger = "/p/ledger"
private let quay = "/p/quay"
private let webHarbor = "/p/web-harbor"

private func s(_ id: String) -> ProjectTabRef { .session(id) }

private func entry(_ tab: ProjectTabRef, _ cwd: String, _ name: String, attention: Int = 3) -> SessionSearchEntry {
  let key: String
  switch tab {
  case let .session(id): key = id
  case let .terminal(id): key = "term.\(id)"
  }
  return SessionSearchEntry(
    tab: tab, key: key, cwd: cwd, name: name, project: ProjectPath.name(cwd), branch: nil, attention: attention,
    lastActivity: nil, session: { if case let .session(id) = tab { id } else { nil } }(), visit: nil)
}

/// Sessions in harbor and ledger, a terminal in ledger; harbor's first session has "login" in its title.
private let entries = [
  entry(s("h1"), harbor, "Fix login redirect loop", attention: 0),
  entry(s("h2"), harbor, "Migrate to Postgres 17"),
  entry(s("l1"), ledger, "Fix rounding in VAT"),
  entry(.terminal("lt"), ledger, "nvim", attention: SessionSearchRanking.terminalAttention),
]

/// The projects in the order of the list; quay is open with no tab, web-harbor and harbor-api have none either.
private let projects = [
  SessionSearchProject(cwd: harbor, name: "harbor"),
  SessionSearchProject(cwd: harborAPI, name: "harbor-api"),
  SessionSearchProject(cwd: ledger, name: "ledger"),
  SessionSearchProject(cwd: quay, name: "quay"),
  SessionSearchProject(cwd: webHarbor, name: "web-harbor"),
]

private func global(fieldAtBottom: Bool = false) -> SessionSearchMachine {
  var machine = SessionSearchMachine()
  _ = machine.openGlobal(
    keyboard: true, entries: entries, current: s("h1"), projects: projects, fieldAtBottom: fieldAtBottom)
  return machine
}

private func projectRows(_ machine: SessionSearchMachine) -> [String] {
  machine.projectRows.map(\.id)
}

@Suite("session search: project rows")
struct SessionSearchProjectRowsTests {
  @Test("an empty field and a query under three characters: the window as without project rows")
  func emptyAndShortQuery() {
    var machine = global()
    #expect(projectRows(machine).isEmpty)
    #expect(machine.items == machine.rows.map(SessionSearchItem.tab), "only the tabs")
    #expect(machine.rows == [s("h1"), s("h2"), s("l1"), .terminal("lt")])
    #expect(machine.selected == s("h1"), "the tab on screen, as always")
    machine.queryChanged("ha")
    #expect(projectRows(machine).isEmpty, "two characters name no project")
    machine.queryChanged("har")
    #expect(projectRows(machine) == [harbor, harborAPI], "three characters do")
  }

  @Test("only project names count: a session title holding the query adds no project row")
  func projectNameOnly() {
    var machine = global()
    machine.queryChanged("login")
    #expect(machine.rows == [s("h1")], "the session is found")
    #expect(projectRows(machine).isEmpty, "no project is named login")
  }

  @Test("exact name, prefix, inside; at most two rows, after the session rows when the field is on top")
  func rankingAndCap() {
    var machine = global()
    machine.queryChanged("harbor")
    #expect(projectRows(machine) == [harbor, harborAPI], "web-harbor, matched inside, is the third and stays out")
    #expect(machine.items == [.tab(s("h1")), .tab(s("h2")), .project(harbor), .project(harborAPI)])
    #expect(machine.selected == s("h1"), "the best session stays the first selection")
  }

  @Test("on the phone, where the rows run up from the field, the project rows stand nearest the field")
  func phoneOrder() {
    var machine = global(fieldAtBottom: true)
    machine.queryChanged("harbor")
    #expect(machine.items == [.project(harbor), .project(harborAPI), .tab(s("h1")), .tab(s("h2"))],
            "the order outward from the field")
    #expect(machine.selection == .tab(s("h1")), "the selection starts on the best session")
    _ = machine.key(SessionSearchKey.down.onScreen(rowsBottomUp: true))
    #expect(machine.selection == .project(harborAPI), "down on screen from the best session: the project row under it")
    var scoped = SessionSearchMachine()
    _ = scoped.openScoped(
      keyboard: true, entries: entries, current: s("h2"), anchor: CGRect(x: 0, y: 0, width: 300, height: 44),
      projects: projects, fieldAtBottom: true)
    scoped.queryChanged("harbor")
    #expect(scoped.items.last == .project(harbor), "under the tab bar the field is on top: after the sessions")
  }

  @Test("the line between the results and the project rows: on the side facing the results, only with both on screen")
  func projectsLine() {
    var top = global()
    top.queryChanged("harbor")
    #expect(SessionSearchRows.projectsLine(top, tabs: 2) == harbor, "field on top: above the first project row")
    var phone = global(fieldAtBottom: true)
    phone.queryChanged("harbor")
    #expect(
      SessionSearchRows.projectsLine(phone, tabs: 2) == harborAPI,
      "the phone draws the project rows reversed: above harbor-api, the one under the results")
    #expect(SessionSearchRows.projectsLine(top, tabs: 0) == nil, "no result drawn (a session gone): no line")
    top.queryChanged("quay")
    #expect(top.rows.isEmpty && SessionSearchRows.projectsLine(top, tabs: 0) == nil, "project rows alone: no line")
    top.queryChanged("fix")
    #expect(projectRows(top).isEmpty && SessionSearchRows.projectsLine(top, tabs: 2) == nil, "no project row: no line")
  }

  @Test("the arrows walk through the project rows like through the session rows, wrapping")
  func arrows() {
    var machine = global()
    machine.queryChanged("harbor")
    _ = machine.key(.down)
    _ = machine.key(.down)
    #expect(machine.selection == .project(harbor) && machine.selected == nil, "a project row is no tab")
    _ = machine.key(.down)
    #expect(machine.selection == .project(harborAPI))
    _ = machine.key(.down)
    #expect(machine.selection == .tab(s("h1")), "down from the last project row: the first row")
    _ = machine.key(.up)
    #expect(machine.selection == .project(harborAPI), "up from the first row: the last project row")
  }

  @Test("Return on a project row asks for a new session in its project; a query naming only a project selects it")
  func enterOnProject() {
    var machine = global()
    machine.queryChanged("quay")
    #expect(machine.rows.isEmpty && projectRows(machine) == [quay])
    #expect(machine.selection == .project(quay), "no session row: the project row is the first selection")
    #expect(machine.key(.confirm) == [.start(.session(cwd: quay))])
    #expect(machine.isOpen, "the window stands until the action went")
    #expect(machine.jumped() == [.releaseFocus(restore: false), .watch(false)], "then closes without giving focus back")
  }

  @Test("Option+Return starts a terminal in the selected row's project: a session, a terminal, a project row")
  func optionEnter() {
    var machine = global()
    #expect(machine.key(.terminal) == [.start(.terminal(cwd: harbor))], "the session on screen: its project")
    machine.queryChanged("nvim")
    #expect(machine.key(.terminal) == [.start(.terminal(cwd: ledger))], "a terminal row: its project")
    machine.queryChanged("quay")
    #expect(machine.key(.terminal) == [.start(.terminal(cwd: quay))], "a project row: that project")
    machine.queryChanged("zzz")
    #expect(machine.key(.terminal).isEmpty, "nothing selected: nothing")
  }

  @Test("a tap on a project row and on its Terminal button")
  func taps() {
    var machine = global()
    machine.queryChanged("ledger")
    #expect(machine.tapProject(ledger) == [.start(.session(cwd: ledger))])
    #expect(machine.tapProjectTerminal(ledger) == [.start(.terminal(cwd: ledger))])
    #expect(machine.tapProject(quay).isEmpty, "a project that is no row: nothing")
  }

  @Test("after Tab the scoped project's row always stands; Backspace takes it away with the scope")
  func scopeByTab() {
    var machine = global()
    _ = machine.key(.scope)
    #expect(machine.scope == harbor && machine.query.isEmpty)
    #expect(projectRows(machine) == [harbor], "with an empty field")
    #expect(machine.items == [.tab(s("h1")), .tab(s("h2")), .project(harbor)])
    machine.queryChanged("mi")
    #expect(projectRows(machine) == [harbor], "with a short query")
    machine.queryChanged("migrate")
    #expect(machine.rows == [s("h2")] && projectRows(machine) == [harbor], "with a query that names no project")
    machine.queryChanged("")
    _ = machine.key(.backspace)
    #expect(machine.scope == nil && projectRows(machine).isEmpty, "the global empty field again")
  }

  @Test("the window from the siblings chip with an empty field: no project row; a query names only its project")
  func chipScope() {
    var machine = SessionSearchMachine()
    _ = machine.openScoped(keyboard: true, entries: entries, current: s("h2"), projects: projects)
    #expect(machine.scope == harbor && projectRows(machine).isEmpty)
    machine.queryChanged("harbor")
    #expect(projectRows(machine) == [harbor], "harbor-api is another project, outside the scope")
  }

  @Test("what a project row shows: the action, then the name with the matched part; VoiceOver hears a comma")
  func rowText() throws {
    var machine = global()
    machine.queryChanged("arbo")
    let rows = SessionSearchRows.projectRows(machine)
    #expect(rows.map(\.cwd) == [harbor, harborAPI], "matched inside: the list order, web-harbor cut off")
    let row = try #require(rows.first)
    #expect(row.titleRuns.text.hasSuffix(" · harbor"), "the name after the list's dot")
    #expect(row.titleRuns.filter(\.matched).map(\.text) == ["arbo"], "the matched part of the name only")
    #expect(row.spoken.hasSuffix(", harbor") && !row.spoken.contains("·"), "a comma, no dot read aloud")
    #expect(row.terminalSpoken.contains("harbor"), "the Terminal button names its project")
    _ = machine.key(.scope)
    #expect(SessionSearchRows.projectRows(machine).first?.titleRuns.contains(where: \.matched) == false,
            "the Tab scope's own row without a query: nothing marked")
  }

  @Test("two projects of one name: each row adds its short path to the text and both labels; only the name matches")
  func sameNamedProjects() throws {
    let work = "/Users/demo/work/atlas"
    let client = "/Users/demo/client/atlas"
    var machine = SessionSearchMachine()
    _ = machine.openGlobal(
      keyboard: true, entries: entries, current: s("h1"),
      projects: projects + [
        SessionSearchProject(cwd: work, name: "atlas"), SessionSearchProject(cwd: client, name: "atlas"),
      ])
    machine.queryChanged("atlas")
    let rows = SessionSearchRows.projectRows(machine)
    #expect(rows.map(\.cwd) == [work, client], "both match by the name, in the list's order")
    let first = try #require(rows.first)
    let second = try #require(rows.last)
    #expect(first.path == "~/work/atlas" && second.path == "~/client/atlas", "the home directory shortened")
    #expect(first.spoken.hasSuffix(", atlas, ~/work/atlas"), "the action, the name, the path: \(first.spoken)")
    #expect(second.spoken.hasSuffix(", atlas, ~/client/atlas"), "\(second.spoken)")
    #expect(first.terminalSpoken.hasSuffix(" atlas, ~/work/atlas"), "the button, then the path: \(first.terminalSpoken)")
    #expect(second.terminalSpoken.hasSuffix(" atlas, ~/client/atlas"), "\(second.terminalSpoken)")
    #expect(machine.tapProjectTerminal(second.cwd) == [.start(.terminal(cwd: client))], "the second row's own project")
    machine.queryChanged("client")
    #expect(SessionSearchRows.projectRows(machine).isEmpty, "the path is shown, never matched")
    machine.queryChanged("harbor")
    #expect(SessionSearchRows.projectRows(machine).allSatisfy { $0.path == nil }, "a name of its own: no path")
  }

  @Test("a project change ranks only the project rows: a session that changed only its attention keeps its place")
  func projectChangeKeepsSessionRows() {
    var machine = global()
    let before = machine.rows
    var changed = entries
    changed[2] = entry(s("l1"), ledger, "Fix rounding in VAT", attention: 0)
    machine.setChanged(changed)
    #expect(machine.rows == before, "a change of attention alone moves no row")
    machine.projectsChanged(projects + [SessionSearchProject(cwd: "/p/new", name: "new")])
    #expect(machine.rows == before, "a new project moves no session row either")
  }

  @Test("projects that come while the window stands rank again; a selected project row that left hands over")
  func liveProjects() {
    var machine = global()
    machine.queryChanged("quay")
    #expect(machine.selection == .project(quay))
    machine.projectsChanged(projects.filter { $0.cwd != quay } + [SessionSearchProject(cwd: "/p/quays", name: "quays")])
    #expect(projectRows(machine) == ["/p/quays"] && machine.selection == .project("/p/quays"))
  }
}
