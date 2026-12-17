import Foundation
import RarogCore
@testable import RarogUI
import Testing

// The session search window: the machine over prepared entries (the tabs of all projects), opened global (Cmd+K, the
// magnifier, a tap on the current tab) or scoped to the project on screen (a tap on the siblings chip). The matching
// itself is RarogCore's (`SessionSearchTests`); here the window: which rows stand, which one is selected, what the
// keys do, how the set lives while the window stands. Owner: shortcuts.

private typealias Effect = SessionSearchMachine.Effect

private let harbor = "/p/harbor"
private let ledger = "/p/ledger"

private func s(_ id: String) -> ProjectTabRef { .session(id) }

/// An entry of the set; `activity` in seconds after a fixed moment (larger = fresher).
private func entry(
  _ tab: ProjectTabRef, _ cwd: String, _ name: String, attention: Int = 3, activity: TimeInterval? = nil,
  branch: String? = nil, visit: Int? = nil
) -> SessionSearchEntry {
  let key: String
  switch tab {
  case let .session(id): key = id
  case let .terminal(id): key = "term.\(id)"
  }
  return SessionSearchEntry(
    tab: tab, key: key, cwd: cwd, name: name, project: ProjectPath.name(cwd), branch: branch, attention: attention,
    lastActivity: activity.map { Date(timeIntervalSince1970: 1_000_000 + $0) },
    session: { if case let .session(id) = tab { id } else { nil } }(), visit: visit)
}

/// Two projects in the order of their bars: harbor (h1 waits, h2 works), ledger (l1 calm, terminal nvim).
private func world(
  h1Attention: Int = 0, h2Attention: Int = 2, h2Activity: TimeInterval = 50, terminal: String = "nvim"
) -> [SessionSearchEntry] {
  [
    entry(s("h1"), harbor, "Fix login redirect loop", attention: h1Attention, activity: 10),
    entry(s("h2"), harbor, "Migrate to Postgres 17", attention: h2Attention, activity: h2Activity),
    entry(s("l1"), ledger, "Fix rounding in VAT", attention: 3, activity: 30),
    entry(.terminal("lt"), ledger, terminal, attention: SessionSearchRanking.terminalAttention),
  ]
}

private func global(
  current: ProjectTabRef? = s("h1"), keyboard: Bool = true, entries: [SessionSearchEntry] = world()
) -> SessionSearchMachine {
  var machine = SessionSearchMachine()
  _ = machine.openGlobal(keyboard: keyboard, entries: entries, current: current)
  return machine
}

private func scoped(
  current: ProjectTabRef = s("h2"), keyboard: Bool = true, entries: [SessionSearchEntry] = world()
) -> SessionSearchMachine {
  var machine = SessionSearchMachine()
  _ = machine.openScoped(keyboard: keyboard, entries: entries, current: current)
  return machine
}

@Suite("session search: window machine")
struct SessionSearchMachineTests {
  @Test("Cmd+K over the tab on screen: it keeps its place in the rows and is the selection")
  func globalSelectsCurrent() {
    var machine = SessionSearchMachine()
    #expect(
      machine.openGlobal(keyboard: false, entries: world(), current: s("h1")) == [.watch(true), .takeFocus(.field)],
      "the field takes the focus at once, with or without a hardware keyboard")
    #expect(machine.isOpen && machine.scope == nil && machine.query.text.isEmpty)
    #expect(machine.rows == [s("h1"), s("h2"), s("l1"), .terminal("lt")], "attention, then time, terminals last")
    #expect(machine.current == s("h1") && machine.selected == s("h1"))
    #expect(global(current: s("l1")).selected == s("l1"), "the tab on screen lower down: still the selection")
    #expect(global(current: nil).selected == s("h1"), "no tab on screen (the inbox): the first row")
    #expect(global(current: .terminal("opening")).selected == s("h1"), "the tab on screen is no row: the first row")
    #expect(global(entries: [entry(s("h1"), harbor, "only")]).selected == s("h1"), "only the current row: it")
  }

  @Test("a tap on the siblings chip: its project in the order of the bar, the current tab selected")
  func tapScoped() {
    var machine = SessionSearchMachine()
    #expect(
      machine.openScoped(keyboard: false, entries: world(), current: s("h2")) == [.watch(true), .takeFocus(.window)],
      "without a hardware keyboard the window's receiver takes the focus, not the field")
    #expect(machine.scope == harbor && machine.rows == [s("h1"), s("h2")] && machine.selected == s("h2"))
    #expect(machine.focus == .window && !machine.keyboard)
    var keyboard = SessionSearchMachine()
    #expect(
      keyboard.openScoped(keyboard: true, entries: world(), current: s("h2")) == [.watch(true), .takeFocus(.field)])
    var terminal = SessionSearchMachine()
    _ = terminal.openScoped(keyboard: false, entries: world(), current: .terminal("lt"))
    #expect(terminal.rows == [s("l1"), .terminal("lt")] && terminal.selected == .terminal("lt"))
    var none = SessionSearchMachine()
    #expect(none.openScoped(keyboard: true, entries: world(), current: nil).isEmpty && !none.isOpen,
            "no tab on screen (a terminal being opened): no window")
    #expect(none.openScoped(keyboard: true, entries: world(), current: s("gone")).isEmpty && !none.isOpen,
            "the tab on screen is no entry: no window")
    var standing = scoped()
    #expect(standing.openScoped(keyboard: true, entries: world(), current: s("l1")).isEmpty, "the window stands")
    #expect(standing.scope == harbor)
  }

  @Test("the chip with no current tab (a terminal being opened, a terminal on screen): the project from the caller")
  func scopedWithoutCurrentTab() {
    var machine = SessionSearchMachine()
    #expect(
      machine.openScoped(keyboard: false, entries: world(), current: nil, scope: harbor + "/")
        == [.watch(true), .takeFocus(.window)], "the project from the caller opens the window")
    #expect(machine.scope == harbor && machine.rows == [s("h1"), s("h2")], "scoped to the normalized directory")
    #expect(machine.selected == nil, "no current row: no selection")
    var elsewhere = SessionSearchMachine()
    _ = elsewhere.openScoped(keyboard: false, entries: world(), current: .terminal("lt"), scope: harbor)
    #expect(elsewhere.scope == harbor && elsewhere.selected == nil, "the tab on screen is no row of the project")
    var current = SessionSearchMachine()
    _ = current.openScoped(keyboard: true, entries: world(), current: s("h2"), scope: harbor)
    #expect(current.rows == [s("h1"), s("h2")] && current.selected == s("h2"), "a current row: selected as before")
  }

  @Test("the place of the window: under the anchor for the opening from the bar, centred for Cmd+K")
  func anchorPerOpening() {
    let bar = CGRect(x: 320, y: 60, width: 700, height: 44)
    var machine = SessionSearchMachine()
    _ = machine.openScoped(keyboard: false, entries: world(), current: s("h2"), scope: harbor, anchor: bar)
    #expect(machine.anchor == bar)
    _ = machine.key(.scope)
    _ = machine.key(.backspace)
    #expect(machine.anchor == bar, "a change of scope keeps it")
    _ = machine.cancel(.outside)
    _ = machine.openGlobal(keyboard: true, entries: world(), current: s("h2"))
    #expect(machine.anchor == nil, "Cmd+K after it: centred")
    _ = machine.cancel(.outside)
    _ = machine.openScoped(keyboard: false, entries: world(), current: s("h2"))
    #expect(machine.anchor == nil, "a scoped opening without an anchor: centred")
  }

  @Test("typing filters at once and the selection goes back to the first row; punctuation alone is an empty field")
  func typing() {
    var machine = global(current: s("l1"))
    _ = machine.key(.down)
    machine.queryChanged("fix")
    #expect(machine.rows == [s("h1"), s("l1")] && machine.selected == s("h1"), "a query: the first row, not the current")
    #expect(machine.results.first?.highlights[.name]?.isEmpty == false, "the rows carry the matched parts")
    machine.queryChanged("led ro")
    #expect(machine.rows.first == s("l1"))
    machine.queryChanged(".,")
    #expect(machine.rows == [s("h1"), s("h2"), s("l1"), .terminal("lt")] && machine.selected == s("l1"),
            "dictation punctuation alone: the empty-field order, the selection back on the row on screen")
  }

  @Test("down and up move without a rate limit and wrap around the ends")
  func moves() {
    var machine = global()
    #expect(machine.key(.down) == [] && machine.selected == s("h2"))
    #expect(machine.key(.down) == [] && machine.selected == s("l1"), "two moves in a row both count")
    _ = machine.key(.up)
    _ = machine.key(.up)
    _ = machine.key(.up)
    #expect(machine.selected == .terminal("lt"), "up from the first row: the last one")
    _ = machine.key(.down)
    #expect(machine.selected == s("h1"), "down from the last row: the first one")
    let serial = machine.selectionSerial
    _ = machine.key(.up)
    _ = machine.key(.down)
    #expect(machine.selectionSerial == serial + 2, "each change has its own number for VoiceOver")
  }

  @Test("Tab scopes the window to the selected row's project and clears the field; the first row is selected")
  func tabScopes() {
    var machine = global()
    machine.queryChanged("fix")
    _ = machine.key(.down)
    #expect(machine.selected == s("l1"))
    #expect(machine.key(.scope) == [])
    #expect(machine.scope == ledger && machine.query.text.isEmpty)
    #expect(machine.rows == [s("l1"), .terminal("lt")] && machine.selected == s("l1"))
    var empty = global()
    empty.queryChanged("zzz")
    _ = empty.key(.scope)
    #expect(empty.scope == nil, "no row selected: Tab does nothing")
  }

  @Test("Backspace in an empty field drops the scope; with text it is no key of the window")
  func backspaceUnscopes() {
    var machine = scoped()
    machine.queryChanged("mig")
    _ = machine.key(.backspace)
    #expect(machine.scope == harbor, "text in the field: the scope stays")
    machine.queryChanged("")
    _ = machine.key(.backspace)
    #expect(machine.scope == nil && machine.rows == [s("h1"), s("h2"), s("l1"), .terminal("lt")])
    #expect(machine.selected == s("h2"), "the global empty field: the selection on the row on screen")
    var global = global()
    _ = global.key(.backspace)
    #expect(global.isOpen && global.scope == nil, "nothing to drop")
  }

  @Test("Esc with text empties the field and the window stays; Esc on an empty field closes and gives focus back")
  func escape() {
    var machine = global(current: s("h2"))
    machine.queryChanged("led")
    #expect(machine.selected == s("l1"))
    #expect(machine.key(.close) == [])
    #expect(machine.isOpen && machine.query.text.isEmpty && machine.selected == s("h2"), "back on the row on screen")
    #expect(machine.key(.close) == [.releaseFocus(restore: true), .watch(false)])
    #expect(!machine.isOpen)
    var scope = scoped()
    _ = scope.key(.close)
    #expect(!scope.isOpen, "an empty field closes a scoped window too, the scope does not hold it")
  }

  @Test("Return with no match: nothing, the window stands")
  func returnOnNothing() {
    var machine = global()
    machine.queryChanged("zzz")
    #expect(machine.rows.isEmpty && machine.selected == nil)
    #expect(machine.key(.confirm) == [] && machine.isOpen)
    #expect(machine.tapRow(s("h1")) == [], "a row that is not on screen: no tap")
  }

  @Test("Return and a tap ask for the jump and keep the window until it went; the current row only closes")
  func jump() {
    var here = global()
    #expect(here.key(.confirm) == [.releaseFocus(restore: true), .watch(false)], "the row on screen: only the close")
    var machine = global()
    _ = machine.key(.down)
    #expect(machine.key(.confirm) == [.open(s("h2"))], "down, then Return: the next row")
    #expect(machine.isOpen, "the window waits for the jump")
    #expect(machine.jumped() == [.releaseFocus(restore: false), .watch(false)] && !machine.isOpen)
    #expect(machine.jumped().isEmpty, "a closed window has nothing to close")
    var tap = global()
    #expect(tap.tapRow(.terminal("lt")) == [.open(.terminal("lt"))])
    var current = global()
    #expect(current.tapRow(s("h1")) == [.releaseFocus(restore: true), .watch(false)], "the row on screen")
    var scope = scoped()
    #expect(scope.key(.confirm) == [.releaseFocus(restore: true), .watch(false)], "selected at the opening: current")
  }

  @Test("a second Cmd+K closes the window and gives the focus back")
  func secondCommand() {
    var machine = global()
    #expect(machine.openGlobal(keyboard: true, entries: world(), current: s("h1"))
      == [.releaseFocus(restore: true), .watch(false)])
    #expect(!machine.isOpen)
  }

  @Test(
    "Esc, Cmd+period, a tap outside and another menu shortcut close without a jump and give the focus back",
    arguments: [SessionSearchMachine.Cancel.escapeKey, .outside, .otherCommand])
  func humanClose(reason: SessionSearchMachine.Cancel) {
    var machine = global()
    #expect(machine.cancel(reason) == [.releaseFocus(restore: true), .watch(false)])
    #expect(machine.phase == .idle)
  }

  @Test(
    "a screen change, a presentation, the scene, logout and a lost responder close without giving the focus back",
    arguments: [SessionSearchMachine.Cancel.screenChange, .presentation, .sceneInactive, .loggedOut, .responderLost])
  func eventClose(reason: SessionSearchMachine.Cancel) {
    var machine = scoped(keyboard: false)
    #expect(machine.cancel(reason) == [.releaseFocus(restore: false), .watch(false)],
            "the window took the focus also without a hardware keyboard")
    var refused = global()
    refused.focusRefused()
    #expect(refused.cancel(reason) == [.watch(false)], "a window without the focus has none to give up")
    var idle = SessionSearchMachine()
    #expect(idle.cancel(reason) == [], "nothing to close")
  }

  @Test("Esc belongs to the search window while the window is open — not after it")
  func absorbsEscape() {
    #expect(!SessionSearchMachine().absorbsEscape)
    var machine = scoped(keyboard: false)
    #expect(machine.absorbsEscape)
    _ = machine.cancel(.escapeKey)
    #expect(!machine.absorbsEscape, "no grace window after the close")
  }

  @Test("a hardware keyboard connected while the window stands gives the field the focus, once; the selection stays")
  func keyboardConnectedLater() {
    var idle = SessionSearchMachine()
    #expect(idle.keyboardConnected().isEmpty, "no window: nothing to take it")
    var machine = scoped(keyboard: false)
    _ = machine.key(.up)
    #expect(machine.focus == .window && machine.selected == s("h1"))
    #expect(machine.keyboardConnected() == [.takeFocus(.field)])
    #expect(machine.keyboard && machine.focus == .field && machine.selected == s("h1"))
    #expect(machine.keyboardConnected().isEmpty, "once")
    var field = global(keyboard: false)
    #expect(field.keyboardConnected().isEmpty && field.keyboard, "the field holds the focus already")
    machine.focusRefused()
    #expect(machine.isOpen && !machine.holdsFocus, "UIKit refused: the window stays without it")
  }

  @Test("a change of a session's state while the window stands keeps the order; a text change ranks again")
  func stateChangeKeepsOrder() {
    var machine = global(current: s("h2"))
    #expect(machine.rows == [s("h1"), s("h2"), s("l1"), .terminal("lt")])
    let serial = machine.selectionSerial
    machine.setChanged(world(h1Attention: 3, h2Attention: 0, h2Activity: 90))
    #expect(machine.rows == [s("h1"), s("h2"), s("l1"), .terminal("lt")], "the rows do not jump under the eyes")
    #expect(machine.selected == s("h2") && machine.selectionSerial == serial)
    #expect(machine.entry(s("h2"))?.attention == 0, "the row reads its new state")
    var before = global()
    before.queryChanged("harbor")
    #expect(before.rows == [s("h1"), s("h2")], "a project match ties, the waiting h1 first")
    machine.queryChanged("harbor")
    #expect(machine.rows == [s("h2"), s("h1")], "the next ranking sees the new attention")
  }

  @Test("the empty global field: visited rows first, newest first; the tab on screen as the newest keeps its place")
  func globalVisitedFirst() {
    let visited = world().map { row -> SessionSearchEntry in
      let visit: Int? = [s("h2"): 0, s("l1"): 1][row.tab]
      return entry(row.tab, row.cwd, row.name, attention: row.attention, activity: 10, visit: visit)
    }
    let machine = global(current: s("h2"), entries: visited)
    #expect(machine.rows == [s("h2"), s("l1"), s("h1"), .terminal("lt")], "the waiting h1 after the visited rows")
    #expect(machine.selected == s("h2"), "the tab on screen")
    #expect(scoped(entries: visited).rows == [s("h1"), s("h2")], "the scoped window keeps the bar")
  }

  @Test("a tap on the current tab: the global window, the field only with a hardware keyboard, visited rows first")
  func currentTabTapGlobal() {
    let visited = world().map { row in
      entry(row.tab, row.cwd, row.name, attention: row.attention, activity: 10, visit: row.tab == s("l1") ? 0 : nil)
    }
    var touch = SessionSearchMachine()
    #expect(
      touch.openGlobal(keyboard: false, entries: visited, current: s("h2"), focus: .window)
        == [.watch(true), .takeFocus(.window)], "without a hardware keyboard the receiver: no on-screen keyboard")
    #expect(touch.scope == nil && touch.anchor == nil && touch.focus == .window)
    #expect(touch.rows == [s("l1"), s("h1"), s("h2"), .terminal("lt")] && touch.selected == s("h2"))
    var keys = SessionSearchMachine()
    #expect(
      keys.openGlobal(keyboard: true, entries: visited, current: s("h2"), focus: .field)
        == [.watch(true), .takeFocus(.field)])
    #expect(keys.scope == nil && keys.rows == touch.rows)
    #expect(touch.openGlobal(keyboard: false, entries: visited, current: s("h2"), focus: .window)
      == [.releaseFocus(restore: true), .watch(false)], "a second call closes")
  }

  @Test("a change of the visits alone while the window stands keeps the order; the next opening reads it")
  func visitChangeKeepsOrder() {
    var machine = global()
    let rows = machine.rows
    let serial = machine.selectionSerial
    let visited = world().map { row in
      entry(row.tab, row.cwd, row.name, attention: row.attention, activity: 10, visit: row.tab == s("l1") ? 0 : nil)
    }
    let revisited = world().map { row in
      entry(
        row.tab, row.cwd, row.name, attention: row.attention,
        activity: row.lastActivity.map { $0.timeIntervalSince1970 - 1_000_000 }, visit: row.tab == s("l1") ? 0 : nil)
    }
    machine.setChanged(revisited)
    #expect(machine.rows == rows && machine.selectionSerial == serial, "the rows do not jump under the eyes")
    #expect(machine.entry(s("l1"))?.visit == 0, "the entry holds the new visit")
    #expect(global(entries: visited).rows.first == s("l1"), "a new opening puts it first")
  }

  @Test("a tab moving to another directory with the same project name leaves the scoped window")
  func tabMovesToSameNamedProject() {
    var machine = scoped()
    #expect(machine.rows == [s("h1"), s("h2")])
    let moved = world().map {
      $0.tab == s("h1") ? entry(s("h1"), "/q/harbor", $0.name, attention: $0.attention, activity: 10) : $0
    }
    machine.setChanged(moved)
    #expect(machine.rows == [s("h2")], "the scope is the directory, not the project name")
  }

  @Test("the selected tab leaves: the selection goes to the next row, from the last one to the previous one")
  func selectedTabLeaves() {
    var machine = global(current: s("h2"))
    #expect(machine.selected == s("h2"))
    machine.setChanged(world().filter { $0.tab != s("h2") })
    #expect(machine.rows == [s("h1"), s("l1"), .terminal("lt")] && machine.selected == s("l1"))
    var last = global(current: s("h2"))
    _ = last.key(.up)
    _ = last.key(.up)
    #expect(last.selected == .terminal("lt"))
    last.setChanged(world().filter { $0.tab != .terminal("lt") })
    #expect(last.selected == s("l1"), "the last row left: the previous one")
    var other = global(current: s("h2"))
    let serial = other.selectionSerial
    other.setChanged(world().filter { $0.tab != s("l1") })
    #expect(other.selected == s("h2") && other.selectionSerial == serial, "another tab left: the selection stays")
    var added = global(current: s("h2"))
    added.setChanged(world() + [entry(s("l2"), ledger, "New", attention: 0, activity: 99)])
    #expect(added.rows.first == s("l2") && added.selected == s("h2"), "a new tab comes in, the selection stays")
    var idle = SessionSearchMachine()
    idle.setChanged(world())
    #expect(idle.entries.isEmpty, "a closed window does not follow the set")
  }

  @Test("a terminal's process changes under a query: its row drops out, and comes back with the process")
  func terminalProcessChange() {
    var machine = global()
    machine.queryChanged("nvim")
    #expect(machine.rows == [.terminal("lt")] && machine.selected == .terminal("lt"))
    machine.setChanged(world(terminal: "zsh"))
    #expect(machine.rows.isEmpty && machine.selected == nil)
    machine.setChanged(world(terminal: "nvim"))
    #expect(machine.rows == [.terminal("lt")] && machine.selected == .terminal("lt"))
  }

  @Test("a query in a scoped window looks only inside the project")
  func scopedQuery() {
    var machine = scoped()
    machine.queryChanged("fix")
    #expect(machine.rows == [s("h1")], "ledger's Fix rounding is outside the scope")
  }

  @Test("rows drawn bottom-up (field at the bottom): the down arrow moves the selection down on screen")
  func arrowsFollowTheScreen() {
    var machine = global(current: s("h2"))
    #expect(machine.selected == s("h2"))
    // Bottom-up, h2 stands above h1 (index 0, nearest the field): down on screen is h1.
    _ = machine.key(SessionSearchKey.down.onScreen(rowsBottomUp: true))
    #expect(machine.selected == s("h1"))
    _ = machine.key(SessionSearchKey.up.onScreen(rowsBottomUp: true))
    #expect(machine.selected == s("h2"))
    #expect(SessionSearchKey.down.onScreen(rowsBottomUp: false) == .down)
    #expect(SessionSearchKey.confirm.onScreen(rowsBottomUp: true) == .confirm)
  }
}

@MainActor
@Suite("session search: effects")
struct SessionSearchWindowTests {
  @MainActor
  final class Bench {
    var opened: [ProjectTabRef] = []
    var watching: [Bool] = []
    var focus: [String] = []
    var refuse = false
    /// The answer of the checked jump.
    var jumps = true
    let search = SessionSearch()

    init() {
      search.onOpen = { [unowned self] tab in
        guard self.jumps else { return false }
        self.opened.append(tab)
        return true
      }
      search.onWatch = { [unowned self] in self.watching.append($0) }
      search.onTakeFocus = { [unowned self] target in
        self.focus.append("take \(target)")
        return !self.refuse
      }
      search.onReleaseFocus = { [unowned self] in self.focus.append($0 ? "release+restore" : "release") }
    }
  }

  @Test("open, keys and Return go through the machine: watch, focus, the jump, then the close")
  func flow() {
    let bench = Bench()
    bench.search.openGlobal(keyboard: true, entries: world(), current: s("h1"))
    #expect(bench.watching == [true] && bench.focus == ["take field"] && bench.search.holdsFocus)
    #expect(bench.search.windowShown && bench.search.hasKeyboard && bench.search.absorbsEscape)
    bench.search.queryChanged("vat")
    bench.search.key(.confirm)
    #expect(bench.opened == [s("l1")] && bench.watching == [true, false] && bench.focus == ["take field", "release"])
    #expect(!bench.search.windowShown && !bench.search.hasKeyboard)
  }

  @Test("a refused jump: the window stands with the set read again, the selection on the next row")
  func refusedJump() {
    let bench = Bench()
    var now = world()
    bench.search.entries = { now }
    bench.search.openGlobal(keyboard: false, entries: now, current: s("h1"))
    bench.search.key(.down)
    #expect(bench.search.machine.selected == s("h2"))
    now.removeAll { $0.tab == s("h2") }
    bench.jumps = false
    bench.search.key(.confirm)
    #expect(bench.search.windowShown && bench.watching == [true] && bench.focus == ["take field"])
    #expect(bench.search.machine.rows == [s("h1"), s("l1"), .terminal("lt")])
    #expect(bench.search.machine.selected == s("l1"))
    #expect(bench.opened.isEmpty)
  }

  @Test("Esc gives the focus back; a refused focus leaves the window open without it")
  func escapeAndRefusal() {
    let bench = Bench()
    bench.search.openScoped(keyboard: false, entries: world(), current: s("h2"))
    bench.search.key(.close)
    #expect(bench.focus == ["take window", "release+restore"] && bench.opened.isEmpty)

    let refused = Bench()
    refused.refuse = true
    refused.search.openScoped(keyboard: true, entries: world(), current: s("h2"))
    #expect(refused.search.windowShown && !refused.search.holdsFocus)
    refused.search.cancel(.outside)
    #expect(refused.focus == ["take field"], "nothing to give up")
  }

  @Test("a tap on a row and a change of the set go through the machine")
  func tapAndSync() {
    let bench = Bench()
    bench.search.openScoped(keyboard: false, entries: world(), current: s("h2"))
    bench.search.setChanged(world().filter { $0.tab != s("h1") })
    #expect(bench.search.machine.rows == [s("h2")] && bench.search.machine.selected == s("h2"))
    bench.search.key(.backspace)
    bench.search.tapRow(s("l1"))
    #expect(bench.opened == [s("l1")] && bench.watching == [true, false])
  }

  /// The iPad window narrows while the project's window stands and the list column hides: the bar moves to the
  /// window's leading edge, and the project's window follows it instead of standing where the bar was.
  @Test("the bar moves while the window stands under it: the window follows it; closed or centred, nothing moves")
  func anchorFollowsTheBar() throws {
    let container = CGRect(x: 0, y: 24, width: 600, height: 900)
    let beside = CGRect(x: 324, y: 80, width: 260, height: 44)
    let alone = CGRect(x: 16, y: 80, width: 568, height: 44)
    let bench = Bench()
    bench.search.openScoped(keyboard: false, entries: world(), current: s("h2"), scope: harbor, anchor: beside)
    let opening = bench.search.machine.opening
    #expect(SessionSearchPlacement.anchored(under: beside, in: container).origin.x == 252, "beside the list")
    bench.search.anchorMoved(alone)
    let machine = bench.search.machine
    #expect(machine.anchor == alone && machine.isOpen && machine.opening == opening, "the same opening, re-anchored")
    let place = SessionSearchPlacement.anchored(under: try #require(machine.anchor), in: container)
    #expect(place.origin.x == alone.minX, "under the bar's new leading edge")
    #expect(bench.watching == [true] && bench.focus == ["take window"], "no effect: the window only moves")

    bench.search.cancel(.outside)
    bench.search.anchorMoved(beside)
    #expect(bench.search.machine.anchor == alone, "closed: nothing moves")
    bench.search.openGlobal(keyboard: true, entries: world(), current: s("h2"))
    bench.search.anchorMoved(beside)
    #expect(bench.search.machine.anchor == nil, "the centred window stays centred")
  }
}
