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

  @Test("the menu's pencil: each edit gets a new number, also the same terminal again; ending keeps the menu")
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
