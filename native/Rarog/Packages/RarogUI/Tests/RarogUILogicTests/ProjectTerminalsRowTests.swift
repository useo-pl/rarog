import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// A terminal's name in the app and the terminals row at the end of an expanded project card: the label every place
// shows, the row's texts, when the row stands, its slice of the card, and the rename field's save and keystroke rules.

private let rarog = "/Users/demo/Projects/rarog"

private func entry(_ id: String, slot: Int, proc: String = "zsh", name: String? = nil) -> TerminalListEntry {
  let named = name.map { #","name":"\#($0)""# } ?? ""
  return Sample.decode(TerminalListEntry.self, #"""
    {"id":"\#(id)","cwd":"\#(rarog)","live":true,"slot":\#(slot),"proc":"\#(proc)","role":"shell"\#(named)}
    """#)
}

/// rarog with two agents and the given terminals; `termEnabled` as given.
@MainActor
private func state(_ terminals: [TerminalListEntry], enabled: Bool = true) -> AppState {
  var state = AppState(clientBuild: 1)
  for (id, ago) in [("r1", 900.0), ("r2", 600.0)] {
    state.sessions[id] = Sample.session(id: id, title: "rarog", label: id, state: "waiting-input", createdAgo: ago)
  }
  state.sessionsLoaded = true
  state.capabilities = Capabilities(Sample.decode(
    VersionInfo.self, #"{"version":"1","protocolVersion":3,"serverStartId":"s","termEnabled":\#(enabled)}"#))
  _ = state.apply(.terminals(.loaded(terminals, at: Sample.now)), now: Sample.now)
  return state
}

private let named = entry("00000000000000a1", slot: 1, proc: "tail", name: "bench-logs")
private let plain = entry("00000000000000b2", slot: 2)

@MainActor
@Suite("terminal names and the terminals row of a project card")
struct ProjectTerminalsRowTests {
  @Test("a name the user gave is the terminal's label; without one the process stays")
  func label() {
    #expect(UICopy.terminalTabLabel(named) == "bench-logs")
    #expect(UICopy.terminalTabLabel(plain) == "zsh")
    #expect(UICopy.terminalTabLabel(entry("00000000000000c3", slot: 3, proc: "")) == UICopy.terminalTabFallback)
    #expect(UICopy.terminalTabSpoken(named, current: false).contains("bench-logs"))
    let named40 = String(repeating: "n", count: 40)
    #expect(UICopy.terminalTabLabel(entry("00000000000000d4", slot: 4, name: named40)) == named40, "a name is not cut")
  }

  @Test("the tab in the session's bar shows the name; nil shows the default label")
  func tabLabel() {
    let tabs = state([named, plain]).projectTabModels(cwd: rarog, current: nil)
    #expect(tabs.filter { $0.kind == .terminal }.map(\.label) == ["bench-logs", "zsh"])
  }

  @Test("the row: the count, then the labels joined in slot order")
  func rowTexts() throws {
    let rows = state([plain, named]).projectTreeRows(collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil)
    guard case let .terminals(row)? = rows.last else {
      Issue.record("the card ends with its terminals row: \(rows.map(\.id))")
      return
    }
    #expect(row.cwd == rarog && row.project == "rarog")
    #expect(row.countText == "2 terminale")
    #expect(row.namesText == "bench-logs, zsh")
    #expect(UICopy.terminalRowCount(1) == "1 terminal" && UICopy.terminalRowCount(5) == "5 terminali")
  }

  @Test("the row stands only under an expanded card, with shell terminals, the terminal on and the All segment")
  func rowPresence() {
    func ids(_ state: AppState, collapsed: Bool = false, filter: ListFilter = .all) -> [ProjectTreeID] {
      var memory = CollapsedProjects()
      memory.set([rarog], collapsed: collapsed)
      return state.projectTreeRows(collapsed: memory, openCwd: nil, jumpCwd: nil, filter: filter).map(\.id)
    }
    #expect(ids(state([named])) == [.project(rarog), .session("r1"), .session("r2"), .terminals(rarog)])
    #expect(!ids(state([named]), collapsed: true).contains(.terminals(rarog)), "collapsed card")
    #expect(!ids(state([])).contains(.terminals(rarog)), "no terminals")
    let popup = Sample.decode(TerminalListEntry.self, #"""
      {"id":"00000000000000e5","cwd":"\#(rarog)","live":true,"slot":0,"proc":"lazygit","role":"lazygit"}
      """#)
    #expect(!ids(state([popup])).contains(.terminals(rarog)), "a pop-up window is no shell terminal")
    #expect(!ids(state([named], enabled: false)).contains(.terminals(rarog)), "terminal off on the server")
    #expect(!ids(state([named]), filter: .needsYou).contains(.terminals(rarog)), "a filter segment lists sessions only")
  }

  @Test("the row closes the card: the last agent becomes a middle slice, the row the bottom one")
  func cardSlices() {
    let rows = state([named]).projectTreeRows(collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil)
    #expect(ProjectTreeRowLayout.layout(rows).map(\.card) == [.top, .middle, .middle, .bottom])
  }

  @Test("unfolded, the card's terminals are its rows under the terminals row, New Terminal after them; the last rounds")
  func unfoldedRows() {
    let state = state([named, plain])
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.terminalMenu = TerminalMenuState(cwd: rarog)
    let rows = navigation.treeRows(state, openCwd: nil, jumpCwd: nil)
    #expect(rows.map(\.id) == [
      .project(rarog), .session("r1"), .session("r2"), .terminals(rarog), .terminal(named.id), .terminal(plain.id),
      .newTerminal(rarog),
    ], "New Terminal is the only action: the pop-up window keeps its shortcut and menu command")
    let layouts = ProjectTreeRowLayout.layout(rows)
    #expect(layouts.map(\.card) == [.top, .middle, .middle, .middle, .middle, .middle, .bottom])
    #expect(layouts.map(\.bottomPadding).filter { $0 > 0 }.count == 1 && layouts.last?.bottomPadding ?? 0 > 0)
    #expect(rows.filter(\.isUnfoldedTerminal).count == 3)
    let leads = rows.compactMap { row -> Bool? in
      if case let .terminal(model) = row { return model.leadsGroup }
      return nil
    }
    #expect(leads == [true, false], "only the first terminal's row names the group for VoiceOver")

    navigation.terminalMenu = TerminalMenuState(cwd: "/Users/demo/Projects/atlas")
    #expect(navigation.treeRows(state, openCwd: nil, jumpCwd: nil).count == 4, "another card's: none here")
    navigation.terminalMenu = TerminalMenuState(cwd: rarog)
    navigation.selectListFilter(.needsYou, state: state)
    #expect(navigation.treeRows(state, openCwd: nil, jumpCwd: nil).filter(\.isUnfoldedTerminal).isEmpty, "filter")
    navigation.selectListFilter(.all, state: state)
    navigation.setProjectsCollapsed([rarog], collapsed: true)
    #expect(navigation.treeRows(state, openCwd: nil, jumpCwd: nil).filter(\.isUnfoldedTerminal).isEmpty, "collapsed")
  }

  @Test("the row of the terminal on screen takes the selection; folded, the terminals row holding it does")
  func terminalsRowSelection() throws {
    let state = state([named, plain])
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    func selected() -> [ProjectTreeID] {
      navigation.treeRows(state, openCwd: nil, jumpCwd: nil)
        .filter { navigation.showsTerminalSelection($0, state: state) }.map(\.id)
    }
    #expect(selected().isEmpty, "folded, nothing on screen")
    navigation.terminalMenu = TerminalMenuState(cwd: rarog)
    #expect(selected().isEmpty, "unfolded: the row only turns its chevron")
    navigation.open(.terminal(plain.id), state: state)
    #expect(selected() == [.terminal(plain.id)], "unfolded: the terminal on screen")
    navigation.terminalMenu = nil
    #expect(selected() == [.terminals(rarog)], "folded: the terminals row stands for the terminal on screen")
    navigation.open(.terminal("00000000000000c3"), state: state)
    #expect(selected().isEmpty, "a terminal of no card's terminals: nothing")
  }

  @Test("a collapsed card's header takes the selection while one of its terminals is on screen; expanded, a row does")
  func collapsedHeaderSelection() {
    let state = state([named, plain])
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    func selected() -> [ProjectTreeID] {
      navigation.treeRows(state, openCwd: nil, jumpCwd: nil)
        .filter { navigation.showsTerminalSelection($0, state: state) }.map(\.id)
    }
    navigation.setProjectsCollapsed([rarog], collapsed: true)
    #expect(selected().isEmpty, "collapsed, nothing on screen")
    navigation.open(.terminal(plain.id), state: state)
    #expect(selected() == [.project(rarog)], "collapsed: no row of the terminal stands, the header holds it")
    navigation.terminalMenu = TerminalMenuState(cwd: rarog)
    #expect(selected() == [.project(rarog)], "terminals left unfolded in memory stand nowhere while the card is folded")
    navigation.setProjectsCollapsed([rarog], collapsed: false)
    #expect(selected() == [.terminal(plain.id)], "expanded with its terminals unfolded: the terminal's own row")
    navigation.terminalMenu = nil
    #expect(selected() == [.terminals(rarog)], "expanded, terminals folded: the terminals row")
  }

  @Test("a collapsed card's header leaves the selection alone for another project's terminal")
  func collapsedHeaderOtherProject() {
    let atlas = "/Users/demo/Projects/atlas"
    let other = Sample.decode(TerminalListEntry.self, #"""
      {"id":"00000000000000d4","cwd":"\#(atlas)","live":true,"slot":1,"proc":"zsh","role":"shell"}
      """#)
    var state = state([named, other])
    state.sessions["a1"] = Sample.session(id: "a1", title: "atlas", label: "a1", state: "waiting-input")
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.setProjectsCollapsed([rarog, atlas], collapsed: true)
    navigation.open(.terminal(other.id), state: state)
    let selected = navigation.treeRows(state, openCwd: nil, jumpCwd: nil)
      .filter { navigation.showsTerminalSelection($0, state: state) }.map(\.id)
    #expect(selected == [.project(atlas)])
  }

  @Test("a terminal an agent stands in leaves the selection to the agent's row, not to the terminals row or the header")
  func terminalsRowYieldsToAgent() {
    var state = state([named, plain])
    state.sessions["r1"] = Sample.session(
      id: "r1", title: "rarog", label: "r1", state: "waiting-input", extra: #""termId":"\#(plain.id)""#,
      createdAgo: 900)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.open(.terminal(plain.id), state: state)
    #expect(navigation.listSelection(state) == "r1", "precondition: the agent's row holds the plate")
    func selected() -> [ProjectTreeRow] {
      navigation.treeRows(state, openCwd: nil, jumpCwd: nil)
        .filter { navigation.showsTerminalSelection($0, state: state) }
    }
    #expect(selected().isEmpty)
    navigation.setProjectsCollapsed([rarog], collapsed: true)
    #expect(selected().isEmpty, "collapsed: the header leaves it to the agent's row too")
  }

  @Test("a fold of the terminals hides first their rows, a move to another card only the rows that go, an unfold none")
  func rowsFoldingAwayWithTerminals() {
    let state = state([named, plain])
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let open = TerminalMenuState(cwd: rarog)
    let unfolded: Set<ProjectTreeID> = [
      .terminal(named.id), .terminal(plain.id), .newTerminal(rarog),
    ]
    #expect(navigation.rowsFoldingAway(terminals: open, state: state).isEmpty, "an unfold takes nothing away")
    navigation.terminalMenu = open
    #expect(navigation.rowsFoldingAway(terminals: nil, state: state) == unfolded)
    #expect(navigation.rowsFoldingAway(
      terminals: TerminalMenuState(cwd: "/Users/demo/Projects/atlas"), state: state) == unfolded, "moved away")
    #expect(navigation.rowsFoldingAway(terminals: open, state: state).isEmpty, "unchanged")
    // Folding the card takes its unfolded terminals with its agents.
    #expect(navigation.rowsFoldingAway([rarog], state: state, present: [])
      == unfolded.union([.session("r1"), .session("r2"), .terminals(rarog)]))
  }

  @Test("a menu row's quiet line is the process, only under a name the user gave")
  func menuDetail() {
    #expect(ProjectTerminalsRowModel.detail(named) == "tail")
    #expect(ProjectTerminalsRowModel.detail(plain) == nil, "the label already is the process")
  }

  @Test("Return: empty clears a name, the same name or empty without one sends nothing, the rest goes trimmed")
  func save() {
    #expect(TerminalRename.save("", current: "bench-logs") == .send(name: nil))
    #expect(TerminalRename.save("   ", current: "bench-logs") == .send(name: nil))
    #expect(TerminalRename.save("", current: nil) == .cancel)
    #expect(TerminalRename.save(" bench-logs ", current: "bench-logs") == .cancel)
    #expect(TerminalRename.save(" logs ", current: nil) == .send(name: "logs"))
  }

  @Test("keystrokes: a full field refuses more, a paste keeps what fits, control characters never go in")
  func edit() {
    let full = String(repeating: "a", count: TerminalRename.limit)
    let typed = TerminalRename.edit(full, replacing: NSRange(location: 3, length: 0), with: "b")
    #expect(typed.text == full && typed.caret == 3)
    let pasted = TerminalRename.edit("ab", replacing: NSRange(location: 1, length: 0), with: "x\ny\u{1b}z")
    #expect(pasted.text == "axyzb" && pasted.caret == 4)
    let wide = TerminalRename.edit("", replacing: NSRange(location: 0, length: 0), with: String(repeating: "é", count: 50))
    #expect(TerminalRename.count(wide.text) == TerminalRename.limit)
  }

  @Test("a tap on the row unfolds its section, a second folds it, another card's row unfolds that card instead")
  func sectionToggle() {
    let other = "/Users/demo/Projects/atlas"
    let open = TerminalMenuState.toggled(nil, cwd: rarog)
    #expect(open?.cwd == rarog && open?.renaming == nil)
    #expect(TerminalMenuState.toggled(open, cwd: rarog) == nil, "second tap: folded")
    #expect(TerminalMenuState.toggled(open, cwd: other)?.cwd == other, "one section at a time")
  }

  @Test("a fold's second step keeps a state that already names its card, with its rename; else a fresh one or none")
  func settledAtSecondStep() {
    let other = "/Users/demo/Projects/atlas"
    var renaming = TerminalMenuState(cwd: rarog)
    renaming.beginRename(named.id)
    #expect(TerminalMenuState.settled(renaming, target: rarog) == renaming, "a rename made between the steps stays")
    #expect(TerminalMenuState.settled(renaming, target: other) == TerminalMenuState(cwd: other), "another card")
    #expect(TerminalMenuState.settled(nil, target: other) == TerminalMenuState(cwd: other))
    #expect(TerminalMenuState.settled(renaming, target: nil) == nil, "a fold")
  }

  @Test("folding the card folds its section, a field in it too; folding another card keeps it")
  func sectionFoldsWithCard() {
    var open = TerminalMenuState(cwd: rarog)
    open.beginRename(named.id)
    #expect(TerminalMenuState.folding(open, cwds: [rarog]) == nil)
    #expect(TerminalMenuState.folding(open, cwds: ["/Users/demo/Projects/atlas"]) == open)
    #expect(TerminalMenuState.folding(nil, cwds: [rarog]) == nil)
  }

  @Test("the list changes under an unfolded section: the field stays while its terminal does, and ends once it is gone")
  func sectionKeepsListedTerminal() {
    var open = TerminalMenuState(cwd: rarog)
    open.beginRename(plain.id)
    let editing = open.renaming
    open.keep([named, plain, entry("00000000000000c3", slot: 3)])
    #expect(open.renaming == editing, "a terminal added beside it keeps the field")
    open.keep([named])
    #expect(open.renaming == nil && open.cwd == rarog, "its terminal gone: the field ends, the section stays")
  }

  @Test("the pencil: each edit gets a new number, also the same terminal again; ending keeps the section")
  func menuRename() {
    var menu = TerminalMenuState(cwd: rarog)
    #expect(menu.renaming == nil)
    menu.beginRename(named.id)
    let first = menu.renaming
    menu.endRename()
    #expect(menu.renaming == nil && menu.cwd == rarog)
    menu.beginRename(named.id)
    #expect(menu.renaming?.id == named.id && menu.renaming != first, "the field starts over on a new edit")
    menu.beginRename(plain.id)
    #expect(menu.renaming?.id == plain.id, "one field at a time")
  }
}
