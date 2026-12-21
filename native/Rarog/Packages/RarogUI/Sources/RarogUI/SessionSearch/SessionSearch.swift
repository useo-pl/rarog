import Foundation
import Observation
import RarogCore

// The session search window: its state machine. No UIKit — keys, the text of the field and the jump come from
// outside, so the tests run on macOS. Owner: shortcuts.
//
// The rows are the tabs of the bars of all projects (`SessionSearchEntry`, built by
// `RarogNavigation.searchEntries`), kept live by the host (`setChanged`). The window opens global (Cmd+K, the
// magnifier, a tap on the current tab: every project, the sessions this device visited most recently first, then the
// most urgent, centred) or scoped to the project on screen (a tap on the siblings chip: the order of the bar, the
// selection on the current tab, standing under the tab bar and following it when it moves). The
// query filters and ranks the rows (`SessionSearchRanking` from RarogCore); Tab scopes the window to the selected
// row's project, Backspace in an empty field drops the scope. A query that names projects, and a Tab scope, add
// project rows that start a new session or terminal there (`SessionSearchMachine+Projects`); Option+Return starts a
// terminal in the selected row's project.
// The window STAYS until a human picks a row (Return, a tap) and the jump goes, closes it (Esc on an empty field,
// Cmd+period, a tap outside, a menu shortcut, a second Cmd+K) or something takes the screen away (a screen change, a
// presentation, the scene going inactive, logout, another responder taking the focus).
//
// At the opening the window always takes the focus from the responder before it (the message field, the terminal),
// also without a hardware keyboard, so no key of the on-screen keyboard reaches the screen underneath. Who holds it is
// a separate thing from whether a hardware keyboard is connected: the search field after Cmd+K and the magnifier, and
// after a tap (the current tab, the siblings chip) only with a hardware keyboard; otherwise the window's invisible
// receiver.

/// A key of the window.
public enum SessionSearchKey: Sendable, Equatable {
  /// Down arrow, Ctrl+N (with or without Cmd).
  case down
  /// Up arrow, Ctrl+P (with or without Cmd).
  case up
  /// Return, Cmd+Return.
  case confirm
  /// Esc, Cmd+period: clears the field when it holds text, otherwise closes.
  case close
  /// Tab: scopes the window to the selected row's project and clears the field.
  case scope
  /// Backspace in a field that was already empty before the press: drops the scope. A Backspace that deletes text is
  /// a query change (``SessionSearchMachine/queryChanged(_:)``), not this key.
  case backspace
  /// Option+Return: a new terminal in the selected row's project, whatever kind of row it is.
  case terminal

  /// The arrows (and Ctrl+N, Ctrl+P) move on screen: when the rows are drawn bottom-up (the field at the bottom, the
  /// first row of ``SessionSearchMachine/items`` nearest it), down on screen is the previous row of that order.
  public func onScreen(rowsBottomUp: Bool) -> SessionSearchKey {
    guard rowsBottomUp else { return self }
    switch self {
    case .down: return .up
    case .up: return .down
    default: return self
    }
  }
}

/// Who holds the focus while the window stands.
public enum SessionSearchFocus: Sendable, Equatable {
  /// The search field: typing filters at once.
  case field
  /// The window's invisible key receiver: the on-screen keyboard hides, and its Return and Tab do not reach the
  /// screen under the window.
  case window
}

public struct SessionSearchMachine: Sendable {
  public enum Phase: Sendable, Equatable {
    case idle
    case open
  }

  /// Why the window closes WITHOUT a jump.
  public enum Cancel: Sendable, Equatable {
    /// Esc or Cmd+period on an empty field.
    case escapeKey
    /// A tap outside the window.
    case outside
    /// Another menu shortcut: the window closes and the shortcut does its own thing.
    case otherCommand
    case presentation
    case screenChange
    case sceneInactive
    case loggedOut
    /// Another responder took the focus from the window.
    case responderLost

    /// A human closed the window without picking a row: the focus goes back where it was.
    var restoresFocus: Bool { self == .escapeKey || self == .outside || self == .otherCommand }
  }

  public enum Effect: Sendable, Equatable {
    /// The window appeared (`true`) or closed: start or stop watching the presentation gate and the scene.
    case watch(Bool)
    /// The window takes the focus.
    case takeFocus(SessionSearchFocus)
    /// The window gives the focus up; `restore`: back to the responder from before the window.
    case releaseFocus(restore: Bool)
    /// Go to the tab. The window stays until the jump went (``SessionSearchMachine/jumped()``): a target that left
    /// meanwhile is no jump, and the window stands.
    case open(ProjectTabRef)
    /// Start something new in a project (a project row, its Terminal button, Option+Return). Like ``open(_:)`` the
    /// window stays until the start went (``SessionSearchMachine/jumped()``).
    case start(SessionSearchStart)
  }

  public private(set) var phase: Phase = .idle
  /// Opening number; grows with every opening.
  public private(set) var opening = 0
  /// A hardware keyboard is connected: the key hints show, and a tap gives the field the focus.
  public private(set) var keyboard = false
  /// Who holds the focus; `nil` = nobody (closed, or UIKit refused).
  public private(set) var focus: SessionSearchFocus?
  /// The text of the field.
  public private(set) var query = SessionSearchQuery("")
  /// The project directory the window is scoped to; `nil` = every project.
  public private(set) var scope: String?
  /// Where the window of this opening stands: under this rectangle in window coordinates (the tab bar, after a tap
  /// on the siblings chip), or `nil` = centred (Cmd+K, the magnifier, the current tab). It follows the bar while the
  /// window stands (``anchorMoved(_:)``); an opening never turns centred or anchored.
  public private(set) var anchor: CGRect?
  /// Every tab the window can show, live (``setChanged(_:)``).
  public private(set) var entries: [SessionSearchEntry] = []
  /// The rows on screen in their order, with the matched parts of their text.
  public private(set) var results: [SessionSearchMatch<ProjectTabRef>] = []
  /// The tabs of ``results``.
  public private(set) var rows: [ProjectTabRef] = []
  /// Every project the window can offer as a project row, in the order of the list (``projectsChanged(_:)``).
  public internal(set) var projects: [SessionSearchProject] = []
  /// The project rows on screen, best first (`SessionSearchMachine+Projects`).
  public internal(set) var projectRows: [SessionSearchProjectMatch<String>] = []
  /// The highlighted row: a tab or a project row.
  public internal(set) var selection: SessionSearchItem?
  /// The rows of this opening run up from a field at the bottom (the phone's centred window): the project rows stand
  /// nearest the field, so they come first in ``items``.
  public internal(set) var rowsBottomUp = false
  /// Tab scoped the window (not the siblings chip): the scoped project's row stands whatever the query.
  public internal(set) var scopedByTab = false
  /// The candidates of ``projects`` with their names folded; `nil` = to build at the next ranking.
  var projectCandidates: [SessionSearchProjectCandidate<String>]?

  /// The highlighted tab; `nil` when a project row or nothing is highlighted.
  public var selected: ProjectTabRef? {
    if case let .tab(tab)? = selection { return tab }
    return nil
  }
  /// The tab on screen at the opening; a screen change closes the window, so it holds while the window stands.
  public private(set) var current: ProjectTabRef?
  /// Number of the selection change in this opening — with the opening number it gives VoiceOver a separate event
  /// for every change.
  public private(set) var selectionSerial = 0
  /// The candidates of ``entries`` with their text folded; `nil` = to build at the next ranking. Built once per change
  /// of the set, never per keystroke.
  private var candidates: [SessionSearchCandidate<ProjectTabRef>]?

  public init() {}

  public var isOpen: Bool { phase != .idle }

  /// The window holds the focus (the field or its invisible receiver).
  public var holdsFocus: Bool { focus != nil }

  /// Esc and Cmd+period belong to the search window while the window is open. The Esc receivers underneath (turn
  /// interrupt, card, terminal) ask this as a safety net.
  public var absorbsEscape: Bool { isOpen }

  /// The entry of a row.
  public func entry(_ tab: ProjectTabRef) -> SessionSearchEntry? {
    entries.first { $0.tab == tab }
  }

  // MARK: - Opening

  /// Cmd+K, the magnifier and a tap on the current tab: the window over every project. A second call while the
  /// window stands closes it (the second Cmd+K) and gives the focus back. `keyboard`: a hardware keyboard is
  /// connected; `entries`: ``RarogNavigation/searchEntries(_:)``; `current`: the tab on screen
  /// (`RarogNavigation.currentTab`), which keeps its place in the rows and is the first selection; `focus`: who
  /// takes the focus (the field after Cmd+K and the magnifier; after a tap on the current tab the field only with a
  /// hardware keyboard, so the tap brings up no on-screen keyboard). `projects`: ``RarogNavigation/searchProjects(_:)``;
  /// `fieldAtBottom`: the device puts the field of a centred window at the bottom (the phone).
  public mutating func openGlobal(
    keyboard: Bool, entries: [SessionSearchEntry], current: ProjectTabRef?, focus: SessionSearchFocus = .field,
    projects: [SessionSearchProject] = [], fieldAtBottom: Bool = false
  ) -> [Effect] {
    if isOpen { return finish(restore: true) }
    return start(
      keyboard: keyboard, entries: entries, current: current, scope: nil, focus: focus,
      projects: projects, fieldAtBottom: fieldAtBottom)
  }

  /// A tap on the siblings chip: the window scoped to the project `scope` (the project on screen, from the caller)
  /// in the order of the bar, the selection on the current tab when it is a row of that project, otherwise none.
  /// Without `scope` the project is the current tab's. The field takes the focus only with a hardware keyboard.
  /// `anchor`: the rectangle in window coordinates the window stands under (the tab bar); `nil` = centred like the
  /// global window. When the window already stands, or there is neither a project nor a current tab that is an entry
  /// (a terminal being opened has no id yet), nothing happens.
  public mutating func openScoped(
    keyboard: Bool, entries: [SessionSearchEntry], current: ProjectTabRef?, scope cwd: String? = nil,
    anchor: CGRect? = nil, projects: [SessionSearchProject] = [], fieldAtBottom: Bool = false
  ) -> [Effect] {
    guard !isOpen else { return [] }
    let here = current.flatMap { tab in entries.first { $0.tab == tab } }
    guard let scope = cwd.map(ProjectPath.normalized) ?? here?.cwd else { return [] }
    return start(
      keyboard: keyboard, entries: entries, current: current, scope: scope, focus: keyboard ? .field : .window,
      select: .tab(here?.tab), anchor: anchor, projects: projects, fieldAtBottom: fieldAtBottom)
  }

  /// The tab bar the window stands under moved (the iPad window narrowed and the list column hid, the window grew):
  /// the window of this opening stands under the new rectangle, the same opening with its focus and rows. Nothing
  /// while the window is closed or centred.
  public mutating func anchorMoved(_ anchor: CGRect) {
    guard isOpen, self.anchor != nil, self.anchor != anchor else { return }
    self.anchor = anchor
  }

  /// The selection an opening starts with.
  private enum FirstSelection {
    /// The first row of the ranking (``firstSelection``).
    case first
    /// This tab when it is a row, otherwise none.
    case tab(ProjectTabRef?)
  }

  private mutating func start(
    keyboard: Bool, entries: [SessionSearchEntry], current: ProjectTabRef?, scope: String?,
    focus: SessionSearchFocus, select: FirstSelection = .first, anchor: CGRect? = nil,
    projects: [SessionSearchProject], fieldAtBottom: Bool
  ) -> [Effect] {
    opening += 1
    phase = .open
    self.keyboard = keyboard
    self.focus = focus
    self.entries = entries
    candidates = nil
    self.projects = projects
    projectCandidates = nil
    self.current = current
    self.scope = scope
    scopedByTab = false
    self.anchor = anchor
    rowsBottomUp = fieldAtBottom && anchor == nil
    query = SessionSearchQuery("")
    selectionSerial = 0
    selection = nil
    rank()
    switch select {
    case .first: selection = firstSelection
    case let .tab(tab): selection = tab.flatMap { rows.contains($0) ? .tab($0) : nil }
    }
    return [.watch(true), .takeFocus(focus)]
  }

  // MARK: - Query and keys

  /// The text of the field changed: the rows are ranked again and the selection starts over (`firstSelection`).
  public mutating func queryChanged(_ text: String) {
    guard isOpen, text != query.text else { return }
    query = SessionSearchQuery(text)
    rank()
    select(firstSelection)
  }

  public mutating func key(_ key: SessionSearchKey) -> [Effect] {
    guard isOpen else { return [] }
    switch key {
    case .down:
      move(1)
    case .up:
      move(-1)
    case .confirm:
      // Nothing selected (no match): the window stands.
      guard let selection, items.contains(selection) else { return [] }
      switch selection {
      case let .tab(tab): return go(tab)
      case let .project(cwd): return [.start(.session(cwd: cwd))]
      }
    case .terminal:
      guard let selection, items.contains(selection), let cwd = project(of: selection) else { return [] }
      return [.start(.terminal(cwd: cwd))]
    case .close:
      guard !query.text.isEmpty else { return finish(restore: true) }
      queryChanged("")
    case .scope:
      guard let selection, let cwd = project(of: selection) else { return [] }
      scope = cwd
      scopedByTab = true
      query = SessionSearchQuery("")
      rank()
      select(rows.first.map(SessionSearchItem.tab) ?? items.first)
    case .backspace:
      guard query.text.isEmpty, scope != nil else { return [] }
      scope = nil
      scopedByTab = false
      rank()
      select(firstSelection)
    }
    return []
  }

  /// The selection one row down or up, wrapping; down goes away from the field.
  private mutating func move(_ delta: Int) {
    let items = items
    guard !items.isEmpty else { return }
    let next: SessionSearchItem
    if let selection, let index = items.firstIndex(of: selection) {
      next = items[(index + delta + items.count) % items.count]
    } else {
      next = delta > 0 ? items[0] : items[items.count - 1]
    }
    select(next)
  }

  // MARK: - Focus

  /// A hardware keyboard connected while the window stands: the field takes the focus, once.
  public mutating func keyboardConnected() -> [Effect] {
    guard isOpen, !keyboard else { return [] }
    keyboard = true
    guard focus != .field else { return [] }
    focus = .field
    return [.takeFocus(.field)]
  }

  /// The focus moved inside the window: a tap on the search field gave it the focus, or the field gave it up to
  /// nobody (the on-screen keyboard hidden) and the invisible receiver holds it again.
  public mutating func focusMoved(_ target: SessionSearchFocus) {
    if isOpen { focus = target }
  }

  /// UIKit refused the focus (the view has no window): the window stays without it.
  public mutating func focusRefused() {
    if isOpen { focus = nil }
  }

  // MARK: - Tap, jump, cancel

  /// A tap or click on a row: the jump at once (the current tab — only the close).
  public mutating func tapRow(_ tab: ProjectTabRef) -> [Effect] {
    guard isOpen, rows.contains(tab) else { return [] }
    return go(tab)
  }

  /// The current row only closes, so the focus goes back where it was; another row asks for the jump.
  private mutating func go(_ tab: ProjectTabRef) -> [Effect] {
    tab == current ? finish(restore: true) : [.open(tab)]
  }

  /// The jump asked by ``Effect/open(_:)`` went: the window closes.
  public mutating func jumped() -> [Effect] {
    guard isOpen else { return [] }
    return finish(restore: false)
  }

  /// The close without a jump.
  public mutating func cancel(_ reason: Cancel) -> [Effect] {
    guard isOpen else { return [] }
    return finish(restore: reason.restoresFocus)
  }

  /// The close. The rows and the selection stay until the next opening.
  private mutating func finish(restore: Bool) -> [Effect] {
    let held = holdsFocus
    phase = .idle
    focus = nil
    return (held ? [.releaseFocus(restore: restore)] : []) + [.watch(false)]
  }

  // MARK: - Set changes

  /// The tabs changed while the window stands. A tab that came or left, or a changed text the rows are found by
  /// (a name, a project, a branch, a terminal's process), ranks the rows again; a change of attention or time alone
  /// keeps the order, so rows do not jump under the human's eyes. The selection stays on its tab; when its tab is no
  /// row any more it goes to the next row that is still there, from the last one to the previous one.
  public mutating func setChanged(_ entries: [SessionSearchEntry]) {
    guard isOpen, entries != self.entries else { return }
    let sameText =
      entries.count == self.entries.count && zip(entries, self.entries).allSatisfy { $0.sameText(as: $1) }
    self.entries = entries
    candidates = nil
    guard !sameText else { return }
    rankKeepingSelection()
  }

  /// Ranks again; the selection stays on its row, and when its row is gone it goes to the next row that is still
  /// there, from the last one to the previous one.
  mutating func rankKeepingSelection(projectsOnly: Bool = false) {
    let before = items
    if projectsOnly { rankProjects() } else { rank() }
    let after = items
    guard let gone = selection else { return select(firstSelection) }
    guard !after.contains(gone) else { return }
    var neighbour: SessionSearchItem?
    if let index = before.firstIndex(of: gone) {
      neighbour = before[(index + 1)...].first(where: after.contains) ?? before[..<index].last(where: after.contains)
    }
    select(neighbour ?? rows.first.map(SessionSearchItem.tab) ?? after.first)
  }

  // MARK: - Ranking and selection

  /// The rows of the scope for the query: ranked by the query, or in the empty-field order (the global window by
  /// the last visit, then attention; the scoped one in the order of the bar).
  mutating func rank() {
    let all = prepared()
    let scoped = scope.map { cwd in zip(entries, all).filter { $0.0.cwd == cwd }.map(\.1) } ?? all
    results =
      query.isEmpty
      ? SessionSearchRanking.ordered(scoped, by: scope == nil ? .recent : .bar)
      : SessionSearchRanking.rank(scoped, query: query)
    rows = results.map(\.id)
    rankProjects()
  }

  private mutating func prepared() -> [SessionSearchCandidate<ProjectTabRef>] {
    if let candidates { return candidates }
    let built = entries.enumerated().map { index, entry in
      SessionSearchCandidate(
        id: entry.tab, name: entry.name, project: entry.project, branch: entry.branch, attention: entry.attention,
        lastActivity: entry.lastActivity, barOrder: index, visit: entry.visit)
    }
    candidates = built
    return built
  }

  /// The first selection of a ranking: the first tab row, else the first project row; in the global window with an
  /// empty field the tab on screen when it is a row (it stands at its place in the order), so Return only closes and
  /// one arrow reaches its neighbour.
  var firstSelection: SessionSearchItem? {
    guard scope == nil, query.isEmpty, let current, rows.contains(current) else {
      return rows.first.map(SessionSearchItem.tab) ?? projectRows.first.map { .project($0.id) }
    }
    return .tab(current)
  }

  mutating func select(_ item: SessionSearchItem?) {
    guard item != selection else { return }
    selection = item
    selectionSerial += 1
  }
}

/// The search window for views and shortcuts: holds the machine and performs its effects.
@MainActor
@Observable
public final class SessionSearch {
  public private(set) var machine = SessionSearchMachine()

  /// The checked jump to a tab of any project (the presentation gate and `RarogNavigation.openSearchTab` on the
  /// caller's side); `false` = no jump, the window stands.
  @ObservationIgnored public var onOpen: ((ProjectTabRef) -> Bool)?
  /// The tabs now (`RarogNavigation.searchEntries`): read after a refused jump, so the window stands with the set
  /// that refused it.
  @ObservationIgnored public var entries: (() -> [SessionSearchEntry])?
  /// The checked start of a new session or terminal in a project (`SessionSearchHost.start`); `false` = nothing
  /// started, the window stands.
  @ObservationIgnored public var onStart: ((SessionSearchStart) -> Bool)?
  /// The projects now (`RarogNavigation.searchProjects`): read with ``entries`` after a refused jump or start.
  @ObservationIgnored public var projects: (() -> [SessionSearchProject])?
  /// Start and stop of watching the presentation gate and the scene.
  @ObservationIgnored public var onWatch: ((Bool) -> Void)?
  /// The window takes the focus; `false` = UIKit refused.
  @ObservationIgnored public var onTakeFocus: ((SessionSearchFocus) -> Bool)?
  /// The window gives the focus up; the flag: back to the responder from before the window.
  @ObservationIgnored public var onReleaseFocus: ((Bool) -> Void)?
  /// Calls off the give-back of the focus the window's close has under way and returns the responder it was for;
  /// `nil` = none under way.
  @ObservationIgnored var onHandOverFocus: (() -> AnyObject?)?
  /// The responder from before the window, handed to the drawer that the command closing the window opened over the
  /// screen (``handOverFocus()``), until that drawer takes it (``takeHandedOverFocus()``) or the window opens again.
  @ObservationIgnored private weak var handedOverFocus: AnyObject?
  /// The top edge of the message field on display, which the phone's global window stands over
  /// (`SessionSearchPromptEdge`); `nil` = no field on display. Observed: a standing window follows the field.
  var promptEdge: SessionSearchPromptEdge?

  public init() {}

  /// A command closed the window and opened a drawer over the screen (Cmd+I, Cmd+B): the responder the window was
  /// giving the focus back to stands covered and would refuse it. It does not get it now; the drawer takes it over as
  /// the responder it gives the keyboard back to when it closes.
  func handOverFocus() {
    handedOverFocus = onHandOverFocus?()
  }

  /// The responder handed over to the drawer that opened as the window closed, once.
  func takeHandedOverFocus() -> AnyObject? {
    defer { handedOverFocus = nil }
    return handedOverFocus
  }

  public var phase: SessionSearchMachine.Phase { machine.phase }
  public var windowShown: Bool { machine.isOpen }
  /// A hardware keyboard is connected while the window stands.
  public var hasKeyboard: Bool { machine.isOpen && machine.keyboard }
  public var holdsFocus: Bool { machine.holdsFocus }
  public var absorbsEscape: Bool { machine.absorbsEscape }

  /// Cmd+K, the magnifier and the current tab; a second call while the window stands closes it.
  public func openGlobal(
    keyboard: Bool, entries: [SessionSearchEntry], current: ProjectTabRef?, focus: SessionSearchFocus = .field,
    projects: [SessionSearchProject] = [], fieldAtBottom: Bool = false
  ) {
    run(machine.openGlobal(
      keyboard: keyboard, entries: entries, current: current, focus: focus, projects: projects,
      fieldAtBottom: fieldAtBottom))
  }

  /// A tap on the siblings chip: the window scoped to `scope`, standing under `anchor`.
  public func openScoped(
    keyboard: Bool, entries: [SessionSearchEntry], current: ProjectTabRef?, scope: String? = nil,
    anchor: CGRect? = nil, projects: [SessionSearchProject] = [], fieldAtBottom: Bool = false
  ) {
    run(machine.openScoped(
      keyboard: keyboard, entries: entries, current: current, scope: scope, anchor: anchor, projects: projects,
      fieldAtBottom: fieldAtBottom))
  }

  /// The tab bar moved while the window may stand under it. Only a move of a window that stands under the bar writes
  /// the machine: the bar reports every frame of a resize, and every write wakes the views that read the machine.
  public func anchorMoved(_ anchor: CGRect) {
    var moved = machine
    moved.anchorMoved(anchor)
    if moved.anchor != machine.anchor { machine = moved }
  }

  public func queryChanged(_ text: String) { machine.queryChanged(text) }
  public func key(_ key: SessionSearchKey) {
    // Option+Return starts in the highlighted row's own project: the set is read first, so a row that left before
    // the view caught up starts nothing, and the window stands with the rows read again and the selection moved on.
    if key == .terminal {
      let before = machine.selection
      refresh()
      guard machine.selection == before else { return }
    }
    run(machine.key(key))
  }

  /// A hardware keyboard connected while the window stands (`SessionSearchWatch`).
  public func keyboardConnected() { run(machine.keyboardConnected()) }
  /// The focus moved between the search field and the window's invisible receiver.
  public func focusMoved(_ target: SessionSearchFocus) { machine.focusMoved(target) }

  public func tapRow(_ tab: ProjectTabRef) { run(machine.tapRow(tab)) }
  /// A tap on a project row: a new session in that project.
  public func tapProject(_ cwd: String) { run(machine.tapProject(cwd)) }
  /// A tap on a project row's Terminal button: a new terminal in that project.
  public func tapProjectTerminal(_ cwd: String) { run(machine.tapProjectTerminal(cwd)) }
  public func cancel(_ reason: SessionSearchMachine.Cancel) { run(machine.cancel(reason)) }
  public func setChanged(_ entries: [SessionSearchEntry]) { machine.setChanged(entries) }
  public func projectsChanged(_ projects: [SessionSearchProject]) { machine.projectsChanged(projects) }

  /// The set now, after a refused jump or start: the window stands with the set that refused it.
  private func refresh() {
    if let entries { machine.setChanged(entries()) }
    if let projects { machine.projectsChanged(projects()) }
  }

  private func run(_ effects: [SessionSearchMachine.Effect]) {
    for effect in effects {
      switch effect {
      case let .watch(on):
        onWatch?(on)
      case let .takeFocus(target):
        // The window holds the focus again: a hand-over from an earlier close is void.
        handedOverFocus = nil
        if onTakeFocus?(target) != true { machine.focusRefused() }
      case let .releaseFocus(restore):
        onReleaseFocus?(restore)
      case let .open(tab):
        if onOpen?(tab) == true {
          run(machine.jumped())
        } else {
          refresh()
        }
      case let .start(start):
        if onStart?(start) == true {
          run(machine.jumped())
        } else {
          refresh()
        }
      }
    }
  }
}
