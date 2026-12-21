import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The session search window scoped to a project (a tap on the siblings chip): its rows are the tabs of that project in
// the order of the bar (sessions from the oldest, then terminals), from the same list the bar draws. What a row shows.
// Owner: shortcuts.

private let willow = "/Users/demo/Projects/willow"
private let zsh = "00000000000000a1"
private let lazygit = "00000000000000b2"

/// A terminal of the list `GET /api/term`, in willow unless told otherwise.
func searchTerminal(_ id: String, slot: Int, proc: String, cwd: String = willow, visitedAt: String? = nil) -> TerminalListEntry {
  let visit = visitedAt.map { #","visitedAt":"\#($0)""# } ?? ""
  return Sample.decode(TerminalListEntry.self, #"""
    {"id":"\#(id)","cwd":"\#(cwd)","live":true,"slot":\#(slot),"proc":"\#(proc)","role":"shell"\#(visit)}
    """#)
}

/// Project willow: sessions a (the oldest), b, c, terminals zsh (slot 1) and lazygit (slot 2); `extra` sessions on
/// top, `terminals` instead of the two.
@MainActor
func searchProject(
  extra: [SessionSummary] = [], terminals: [TerminalListEntry]? = nil, sessionIds: [String] = ["a", "b", "c"]
) -> AppState {
  var state = AppState(clientBuild: 1)
  for (index, id) in sessionIds.enumerated() {
    let session = Sample.session(
      id: id, title: "willow", label: "tab \(id)", createdAgo: TimeInterval(9000 - index * 100))
    state.sessions[id] = session
  }
  for session in extra { state.sessions[session.id] = session }
  state.sessionsLoaded = true
  state.global = .online
  state.compat = .ok
  state.capabilities = Capabilities(
    Sample.decode(VersionInfo.self, #"{"version":"1","protocolVersion":3,"serverStartId":"s","termEnabled":true}"#))
  let list = terminals ?? [searchTerminal(lazygit, slot: 2, proc: "lazygit"), searchTerminal(zsh, slot: 1, proc: "zsh")]
  _ = state.apply(.terminals(.loaded(list, at: Sample.now)), now: Sample.now)
  return state
}

@MainActor
@Suite("session search: rows are the tabs of the project")
struct SessionSearchRowsTests {
  private func navigation(_ state: AppState, on tab: ProjectTabRef) -> RarogNavigation {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.open(tab, state: state)
    return navigation
  }

  private func rows(_ state: AppState, _ navigation: RarogNavigation) -> [SessionSearchRow] {
    SessionSearchRows.rows(opened(state, navigation), state: state)
  }

  /// The machine opened as a tap on the siblings chip opens it.
  private func opened(_ state: AppState, _ navigation: RarogNavigation, keyboard: Bool = true) -> SessionSearchMachine {
    var machine = SessionSearchMachine()
    _ = machine.openScoped(
      keyboard: keyboard, entries: navigation.searchEntries(state), current: navigation.currentTab(state))
    return machine
  }

  @Test("sessions a, b, c and terminals zsh, lazygit, current b: rows in the bar's order, b selected")
  func barOrder() {
    let state = searchProject()
    let nav = navigation(state, on: .session("b"))
    let rows = rows(state, nav)
    #expect(rows.map(\.tab) == [.session("a"), .session("b"), .session("c"), .terminal(zsh), .terminal(lazygit)])
    #expect(rows.map(\.key) == ["a", "b", "c", "term.\(zsh)", "term.\(lazygit)"], "the bar's identities")
    #expect(rows.map(\.isCurrent) == [false, true, false, false, false])
    let machine = opened(state, nav)
    #expect(machine.isOpen && machine.selected == .session("b") && machine.rows == rows.map(\.tab))
    #expect(machine.rows == nav.tabRefs(state), "the scoped window and the bar have one list")
  }

  @Test("the Cmd keys of the rows are the command menu's numbers, by tab; none without a hardware keyboard")
  func rowKeys() {
    let state = searchProject()
    let nav = navigation(state, on: .session("b"))
    let keys = SessionSearchRows.keys(nav, state: state, hardwareKeyboard: true)
    let menu = nav.shortcutMenu(state)
    #expect(keys == Dictionary(uniqueKeysWithValues: menu.tabs.map { ($0.target, $0.number) }))
    #expect(opened(state, nav).rows.map { keys[$0] } == [nil, 1, nil, 2, 3], "Cmd+1 the open session, then terminals")
    #expect(SessionSearchRows.keys(nav, state: state, hardwareKeyboard: false).isEmpty, "a digit without Cmd")  }

  @Test("the line before the terminals: in the bar's order only, after at least one session")
  func terminalsDivider() {
    let state = searchProject()
    let nav = navigation(state, on: .session("b"))
    var machine = opened(state, nav)
    #expect(SessionSearchRows.divider(machine) == .terminal(zsh), "before the first terminal")
    machine.queryChanged("z")
    #expect(SessionSearchRows.divider(machine) == nil, "a query ranks the rows: no line")
    let terminalsOnly = searchProject(sessionIds: [])
    let onTerminal = navigation(terminalsOnly, on: .terminal(zsh))
    #expect(SessionSearchRows.divider(opened(terminalsOnly, onTerminal)) == nil, "no session above: no line")
    var global = SessionSearchMachine()
    _ = global.openGlobal(keyboard: true, entries: nav.searchEntries(state), current: .session("b"))
    #expect(SessionSearchRows.divider(global) == nil, "the global window goes by attention")
  }

  @Test("a terminal row: the label over \"project · slot\"; VoiceOver hears name, project, slot; an agent inside")
  func terminalRow() throws {
    let state = searchProject()
    let rows = rows(state, navigation(state, on: .terminal(zsh)))
    let terminal = try #require(rows.first { $0.tab == .terminal(zsh) })
    #expect(terminal.content == .terminal(slot: UICopy.terminalSlotName(1), running: true))
    #expect(terminal.title == "zsh" && !terminal.hostsSession)
    #expect(terminal.detailRuns.text == UICopy.list(["willow", UICopy.terminalSlotName(1)], .dot))
    let parts = ["zsh", "willow", UICopy.terminalSlotName(1), UICopy.terminalRunning, UICopy.searchHere]
    #expect(terminal.spoken(now: Sample.now) == UICopy.list(parts, .comma))
    #expect(rows.first?.session?.status.tone == .working, "a session row keeps its state")

    let agent = Sample.session(
      id: "agent", title: "willow", label: "claude", extra: #""termId":"\#(zsh)""#, createdAgo: 50)
    let hosted = searchProject(extra: [agent])
    let row = try #require(
      self.rows(hosted, navigation(hosted, on: .terminal(zsh))).first { $0.tab == .terminal(zsh) })
    #expect(row.hostsSession && row.title == "claude", "the terminal's row speaks for the agent inside")
  }

  @Test("current terminal zsh, also with an agent inside: zsh selected; the agent has no row of its own")
  func currentTerminal() {
    let state = searchProject()
    #expect(opened(state, navigation(state, on: .terminal(zsh))).selected == .terminal(zsh))

    let agent = Sample.session(
      id: "agent", title: "willow", label: "claude", extra: #""termId":"\#(zsh)""#, createdAgo: 50)
    let hosted = searchProject(extra: [agent])
    let nav = RarogNavigation(prefs: MemoryPreferences())
    nav.selectSession("agent")
    #expect(nav.currentTab(hosted) == .terminal(zsh), "the agent's entry stands on its terminal's tab")
    let machine = opened(hosted, nav)
    #expect(machine.selected == .terminal(zsh))
    #expect(!machine.rows.contains(.session("agent")))
  }

  @Test("a project with one tab: one row, the current one")
  func oneTab() {
    let state = searchProject(terminals: [], sessionIds: ["solo"])
    let nav = navigation(state, on: .session("solo"))
    let rows = rows(state, nav)
    #expect(rows.map(\.tab) == [.session("solo")] && rows[0].isCurrent, "the invite is no row")
    #expect(opened(state, nav).selected == .session("solo"))
  }

  @Test("12 tabs, the eleventh current: 12 rows, the eleventh selected")
  func twelveTabs() {
    let ids = (1...10).map { "s\($0)" }
    let state = searchProject(sessionIds: ids)
    let nav = navigation(state, on: .terminal(zsh))
    let rows = rows(state, nav)
    #expect(rows.count == 12 && rows[10].tab == .terminal(zsh))
    #expect(opened(state, nav).selected == .terminal(zsh))
    #expect(nav.tabRefs(state) == rows.map(\.tab), "the window and the bar have one list")
  }

  @Test("the invite and a terminal being opened are no rows; a tap on the opening tab opens no window")
  func noTargetNoRow() {
    let bare = searchProject(terminals: [])
    let onSession = navigation(bare, on: .session("a"))
    #expect(onSession.stripTabs(bare).contains { $0.kind == .invite(enabled: true) })
    #expect(rows(bare, onSession).map(\.tab) == [.session("a"), .session("b"), .session("c")])
    #expect(onSession.stripTabs(bare).first { $0.current }?.tap == .search)

    let state = searchProject()
    let opening = RarogNavigation(prefs: MemoryPreferences())
    opening.openTerminal(.next, in: willow, state: state)
    let current = opening.stripTabs(state).first { $0.current }
    #expect(current?.target == nil && current?.tap == ProjectTabModel.Tap.none, "the opening tab: no window")
    #expect(!opening.searchEntries(state).contains { $0.key == "terminal-opening" }, "the opening terminal is no row")
    var machine = SessionSearchMachine()
    #expect(machine.openScoped(
      keyboard: true, entries: opening.searchEntries(state), current: opening.currentTab(state)).isEmpty)
    #expect(!machine.isOpen, "no current tab: the window stays shut")
  }

  @Test("a session row: the name over \"project · branch\"; VoiceOver hears the name, the project, then the state")
  func sessionRow() throws {
    let branched = Sample.session(
      id: "d", title: "willow", label: "tab d", extra: #""branch":"feature/login""#, createdAgo: 10)
    let state = searchProject(extra: [branched])
    let rows = rows(state, navigation(state, on: .session("b")))
    #expect(rows.map(\.title) == ["tab a", "tab b", "tab c", "tab d", "zsh", "lazygit"])
    let row = try #require(rows.first { $0.tab == .session("d") })
    #expect(row.detailRuns.text == UICopy.list(["willow", "feature/login"], .dot))
    let spoken = row.spoken(now: Sample.now)
    #expect(spoken.hasPrefix("tab d, willow, \(row.session?.status.text ?? "-")"), "\(spoken)")
    #expect(rows[0].detailRuns.text == "willow", "no branch: the project alone")

    let unnamed = Sample.session(id: "d00d", title: "willow", label: nil, createdAgo: 10)
    let bare = searchProject(extra: [unnamed])
    let short = try #require(
      self.rows(bare, navigation(bare, on: .session("d00d"))).first { $0.tab == .session("d00d") })
    #expect(short.title == "#d00d", "a session without a name: the tab's short id, never an empty row")
  }

  @Test("a fresh unread result rings the dot, also of a terminal with the agent inside; one marked unread by hand not")
  func freshResultRing() {
    let fresh = Sample.session(id: "d", title: "willow", label: "tab d", state: "waiting-input", createdAgo: 10)
    let marked = Sample.session(
      id: "e", title: "willow", label: "tab e", state: "waiting-input", extra: #""markedUnseen":true"#, createdAgo: 10)
    let agent = Sample.session(
      id: "agent", title: "willow", label: "claude", state: "waiting-input", extra: #""termId":"\#(zsh)""#,
      createdAgo: 50)
    let state = searchProject(extra: [fresh, marked, agent])
    let rows = rows(state, navigation(state, on: .session("b")))
    let pulses = { (tab: ProjectTabRef) in rows.first { $0.tab == tab }?.session?.dotPulses }
    #expect(pulses(.session("d")) == true, "a result nobody has taken yet")
    #expect(pulses(.session("e")) == false, "a result marked unread by hand: a still dot")
    #expect(pulses(.terminal(zsh)) == true, "the agent inside a Rarog terminal")
    #expect(pulses(.session("b")) == false, "a working session")
  }

  @Test("a session with armed crons: VoiceOver hears the scheduled tasks, as on the list")
  func scheduledSpoken() throws {
    let task = { (id: String) in #"{"id":"\#(id)","cron":"*/5 * * * *","recurring":true,"prompt":"Check CI"}"# }
    let cron = Sample.session(
      id: "d", title: "willow", label: "tab d", extra: #""scheduledTasks":[\#(task("t1")),\#(task("t2"))]"#,
      createdAgo: 10)
    let state = searchProject(extra: [cron])
    let row = try #require(rows(state, navigation(state, on: .session("b"))).first { $0.tab == .session("d") })
    #expect(row.session?.scheduledText(now: Sample.now, separator: .dot) != nil, "the row draws the clock")
    #expect(row.spoken(now: Sample.now).contains("2 zaplanowane zadania"), "\(row.spoken(now: Sample.now))")
  }

  /// The ranges of a match point into the entry's name, project and branch. The row shows the name with `#n` of a
  /// repeated name after it; the matched parts are cut from the name itself, so `#n` is never marked and a range is
  /// never applied to a different string.
  @Test("a match on a repeated name: the name's own parts are marked, #n stays plain; project and branch too")
  func matchedRuns() throws {
    let twins = ["older", "newer"].enumerated().map { index, id in
      Sample.session(
        id: id, title: "willow", label: "Fix login redirect loop", extra: #""branch":"feature/login""#,
        createdAgo: TimeInterval(500 - index * 100))
    }
    let state = searchProject(extra: twins)
    let nav = navigation(state, on: .session("a"))
    var machine = SessionSearchMachine()
    _ = machine.openGlobal(keyboard: true, entries: nav.searchEntries(state), current: nav.currentTab(state))
    machine.queryChanged("fix log wil feat")
    let row = try #require(SessionSearchRows.rows(machine, state: state).first { $0.tab == .session("newer") })
    let ordinal = try #require(row.session?.ordinal, "a repeated name carries #n")
    #expect(row.title == "Fix login redirect loop #\(ordinal)")
    #expect(row.titleRuns.filter(\.matched).map(\.text) == ["Fix", "log"])
    #expect(row.titleRuns.last == SessionSearchRun(" #\(ordinal)"), "#n is plain")
    #expect(row.detailRuns.filter(\.matched).map(\.text) == ["wil", "feat"])
    #expect(row.detailRuns.text == UICopy.list(["willow", "feature/login"], .dot))
  }

  @Test("highlight runs: whole characters of a composed name, ranges in any order or overlapping, foreign ones dropped")
  func highlightRuns() {
    let name = "Łódź 🇵🇱 timezone bug"
    let candidate = SessionSearchCandidate(
      id: 1, name: name, project: "atlas", attention: 3, lastActivity: nil, barOrder: 0)
    let match = SessionSearchRanking.rank([candidate], query: SessionSearchQuery("lodz bug"))
    let runs = SessionSearchHighlight.runs(name, match.first?.highlights[.name] ?? [])
    #expect(runs.filter(\.matched).map(\.text) == ["Łódź", "bug"])
    #expect(runs.text == name)
    let flag = name.firstIndex(of: "🇵🇱").map { [$0..<name.index(after: $0)] } ?? []
    #expect(SessionSearchHighlight.runs(name, flag).filter(\.matched).map(\.text) == ["🇵🇱"])

    let text = "harbor"
    func range(_ from: Int, _ to: Int) -> Range<String.Index> {
      text.index(text.startIndex, offsetBy: from)..<text.index(text.startIndex, offsetBy: to)
    }
    #expect(
      SessionSearchHighlight.runs(text, [range(2, 5), range(0, 3)])
        == [SessionSearchRun("harbo", matched: true), SessionSearchRun("r")])
    let longer = "harbor and ledger"
    let foreign = longer.index(longer.startIndex, offsetBy: 11)..<longer.endIndex
    #expect(SessionSearchHighlight.runs(text, [foreign]) == [SessionSearchRun("harbor")], "a range past the end")
    #expect(SessionSearchHighlight.runs("", [range(0, 3)]).isEmpty)
  }

  @Test("the window's name, the empty notes and the count for VoiceOver, the key hints of both scopes")
  func windowTexts() {
    #expect(SessionSearchRows.label(scope: nil) == UICopy.searchLabel)
    #expect(
      SessionSearchRows.label(scope: willow) == UICopy.list([UICopy.searchLabel, UICopy.searchScope("willow")], .comma),
      "the scope after the name")
    let state = searchProject()
    let nav = navigation(state, on: .session("b"))
    var machine = SessionSearchMachine()
    _ = machine.openGlobal(keyboard: true, entries: nav.searchEntries(state), current: nav.currentTab(state))
    #expect(SessionSearchRows.empty(machine, count: machine.rows.count) == nil)
    #expect(SessionSearchRows.countSpoken(machine, count: 5) == UICopy.searchResults(5))
    #expect(SessionSearchRows.empty(machine, count: 0) == UICopy.searchEmptyAll, "no tab anywhere")
    machine.queryChanged("zzz")
    #expect(machine.rows.isEmpty)
    #expect(SessionSearchRows.countSpoken(machine, count: 0) == UICopy.searchNoMatch, "VoiceOver hears no match")
    machine.queryChanged("")
    _ = machine.key(.scope)
    #expect(SessionSearchRows.empty(machine, count: 0) == UICopy.searchEmptyProject)
    #expect(UICopy.searchHints(scoped: false).map(\.key) == ["↑↓", "↩", "⌥↩", "tab", "esc"])
    #expect(UICopy.searchHints(scoped: true).map(\.key) == ["↑↓", "↩", "⌥↩", "⌫", "esc"])
    #expect(UICopy.searchHints(scoped: false, terminal: false).map(\.key) == ["↑↓", "↩", "tab", "esc"],
            "a footer too narrow drops only the Option+Return hint")
  }
}

