import Foundation
import RarogCore

// The list filter's state on this device: the chosen segment, the Active only mode and their held rows, and the one
// function that turns them into tree rows for the list, for the anchor's announcement on collapse and for the rows a
// fold hides first. Owner: list.

extension RarogNavigation {
  /// The tree rows the list shows (`SessionListView`), and the same rows `ProjectTreeRows.toggle` announces to the
  /// anchor: one function, so the announcement always matches the list under a filter. The card whose terminals
  /// stand unfolded (``terminalMenu``) has their rows under its terminals row.
  public func treeRows(_ state: AppState, openCwd: String?, jumpCwd: String?) -> [ProjectTreeRow] {
    treeRows(state, openCwd: openCwd, jumpCwd: jumpCwd, terminalMenu: terminalMenu)
  }

  /// The tree rows with the terminals of `terminalMenu` unfolded instead of the navigation's.
  func treeRows(
    _ state: AppState, openCwd: String?, jumpCwd: String?, terminalMenu: TerminalMenuState?
  ) -> [ProjectTreeRow] {
    treeRows(state, collapsed: collapsedProjects, openCwd: openCwd, jumpCwd: jumpCwd, terminalMenu: terminalMenu)
  }

  /// The tree rows with `collapsed` as the folded projects: every reading of the list's rows goes through here, so
  /// the segment, its held rows and the Active only mode apply alike to the list and to what a fold announces.
  private func treeRows(
    _ state: AppState, collapsed: CollapsedProjects, openCwd: String?, jumpCwd: String?,
    terminalMenu: TerminalMenuState?
  ) -> [ProjectTreeRow] {
    state.projectTreeRows(
      collapsed: collapsed, pinned: pinnedProjects, openCwd: openCwd, jumpCwd: jumpCwd, filter: listFilter,
      held: listFilterHeld, expanded: expandedCoordinators, terminalMenu: terminalMenu, hidesIdle: listHidesIdle)
  }

  /// The rows a change of the unfolded terminals to `next` takes from the list: the terminals and the two actions of
  /// the card that folds them (`TerminalMenuState.toggled`). Empty when the change only unfolds.
  func rowsFoldingAway(terminals next: TerminalMenuState?, state: AppState) -> Set<ProjectTreeID> {
    let now = treeRows(state, openCwd: nil, jumpCwd: nil).map(\.id)
    let after = Set(treeRows(state, openCwd: nil, jumpCwd: nil, terminalMenu: next).map(\.id))
    return Set(now.filter { !after.contains($0) })
  }

  /// The rows a fold of projects `cwds` takes from under their folded cards: every row of those cards after the last
  /// row the fold keeps (the selected session, a selected thread's coordinator), as the list shows them. Rows above a
  /// kept row are left out: the kept row slides up over them, and the card's underlay keeps the card whole under them.
  /// Empty when the projects are folded already.
  func rowsFoldingAway(_ cwds: [String], state: AppState, present: Set<String>) -> Set<ProjectTreeID> {
    var collapsed = collapsedProjects
    guard collapsed.set(cwds, collapsed: true, present: present) else { return [] }
    var folded = state
    _ = folded.apply(.list(.projectsToggled(cwds)), now: Date())
    let kept = Set(treeRows(folded, collapsed: collapsed, openCwd: nil, jumpCwd: nil, terminalMenu: nil)
      .coordinated(folded, expanded: expandedCoordinators).map(\.id))
    let folding = Set(cwds)
    var away: Set<ProjectTreeID> = []
    var card: [ProjectTreeID]?
    func closeCard() {
      guard let rows = card else { return }
      let after = rows.lastIndex { kept.contains($0) }.map { $0 + 1 } ?? 0
      away.formUnion(rows[after...])
      card = nil
    }
    for row in treeRows(state, openCwd: nil, jumpCwd: nil).coordinated(state, expanded: expandedCoordinators) {
      switch row {
      case let .header(header):
        closeCard()
        if folding.contains(header.row.cwd) { card = [] }
      case .idleHidden:
        // The Active only mode's last row belongs to no card: it ends the last one.
        closeCard()
      case .session, .emptyFilter, .terminals, .terminal, .terminalWindow, .newTerminal:
        card?.append(row.id)
      }
    }
    closeCard()
    return away
  }

  /// A tap on a segment. Another segment is chosen; a tap on the active one refreshes it. Either way the held rows
  /// start again from the segment's current sessions, so rows that left it go away now, at the human's gesture.
  public func selectListFilter(_ filter: ListFilter, state: AppState) {
    if listFilter != filter { listFilter = filter }
    releaseListFilterHeld(state)
  }

  /// Turns the Active only mode on or off and keeps the choice on this device. The held rows start again, so a
  /// switch never keeps rows the human did not see under the mode.
  public func setListHidesIdle(_ hides: Bool, state: AppState) {
    if listHidesIdle != hides {
      listHidesIdle = hides
      prefs.set(hides, forKey: NavigationPreferences.listHidesIdle)
    }
    releaseListFilterHeld(state)
  }

  /// The number beside segment `filter`: under the Active only mode All counts the sessions the mode keeps
  /// (`AppState.listActiveCount`); every other segment counts as without it.
  public func listFilterCount(_ filter: ListFilter, state: AppState) -> Int {
    filter == .all && listHidesIdle ? state.listActiveCount : state.listFilterCount(filter)
  }

  /// The sessions of the current choice, which stand when they leave it once the list has shown them: the segment's
  /// members, under All in the Active only mode the sessions that are not idle, under plain All none (it hides
  /// nothing).
  public func listHeldMembers(_ state: AppState) -> Set<String> {
    if listFilter != .all { return state.listFilterMembers(listFilter) }
    return listHidesIdle ? state.listActiveMembers : []
  }

  /// The current choice's sessions as the held rows (``listHeldMembers(_:)``): a new segment choice, a refresh, a
  /// switch of the Active only mode, the app going to the background. Plain All holds nothing.
  public func releaseListFilterHeld(_ state: AppState) {
    let next = listHeldMembers(state)
    if next != listFilterHeld { listFilterHeld = next }
  }

  /// Option+Cmd+0: the Active only mode on or off while the filter keys work (``listFilterKeysWork(_:)``); the menu
  /// draws less often than the state changes, so the key checks again.
  public func toggleListHidesIdle(_ state: AppState) {
    guard listFilterKeysWork(state) else { return }
    setListHidesIdle(!listHidesIdle, state: state)
  }

  /// What the list bar's title says (`ListHeaderLine`): "AGENTS (all)" by default, "ACTIVE (kept)" while the Active
  /// only mode is on, under any segment, since the mode stays on. The bar sizes its circles by "AGENTS (all)" in both
  /// (`NewSessionListButton`), so a switch of the mode never moves a button.
  public func listHeaderTitle(_ state: AppState) -> ListHeaderTitleText {
    let total = state.sessions.count
    let agents = UICopy.listTitle(count: total)
    guard listHidesIdle else { return ListHeaderTitleText(shown: agents, spoken: agents, sizing: agents) }
    let active = state.listActiveCount
    let shown = UICopy.listActiveTitle(count: active)
    // The eyebrow face is monospaced: the title with more characters is the wider one.
    return ListHeaderTitleText(
      shown: shown, spoken: UICopy.listActiveTitleSpoken(active: active, total: total),
      sizing: shown.count > agents.count ? shown : agents)
  }

  /// Whether Option+Cmd+1…4 choose a segment: the list is on screen (beside a screen in a window that is not compact,
  /// unless folded with Cmd+B; alone on the stack of a compact window) and its segments take taps. A hidden list stays
  /// as it is, so a key never hides sessions where the human cannot see it happen.
  public func listFilterKeysWork(_ state: AppState) -> Bool {
    listOnScreen && state.listFilterReady
  }

  /// Sessions of the segment (or of the Active only mode) the list just showed: they stay when they leave it (an
  /// agent finishes its work, a permission gets its answer) until the next release. Writes only on a change, so the
  /// list is not redrawn.
  public func noteListFilterShown(_ members: Set<String>) {
    guard listFilter != .all || listHidesIdle, !members.isSubset(of: listFilterHeld) else { return }
    listFilterHeld.formUnion(members)
  }
}

extension AppState {
  /// The filter segments take taps: after the first list, while a session is listed or an open project has a card.
  /// A card without sessions stands under All only, so a segment chosen before the last session closed must stay
  /// tappable, or the way back to All, and to the card, would be gone.
  public var listFilterReady: Bool {
    sessionsLoaded && (!sessions.isEmpty || !visibleOpenProjectKeys.isEmpty)
  }
}

/// The list bar's title: the text drawn in capitals and the VoiceOver label (``RarogNavigation/listHeaderTitle(_:)``).
public struct ListHeaderTitleText: Sendable, Equatable {
  public let shown: String
  public let spoken: String
  /// The title the bar sizes its circles and margins by (`SessionListMetrics.headerBar`): "AGENTS (all)", in the
  /// Active only mode the wider of it and ``shown``. Where the mode's title is no wider, switching the mode moves no
  /// button; where it is wider (Polish "AKTYWNE (12)"), the bar gives it room as it would give "AGENTS (N)".
  public let sizing: String
}
