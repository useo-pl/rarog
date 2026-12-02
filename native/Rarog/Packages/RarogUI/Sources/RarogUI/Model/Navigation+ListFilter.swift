import Foundation
import RarogCore

// The list filter's state on this device: the chosen segment and its held rows, and the one function that turns
// them into tree rows for the list, for the anchor's announcement on collapse and for the rows a fold hides first.
// Owner: list.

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
    state.projectTreeRows(
      collapsed: collapsedProjects, pinned: pinnedProjects, openCwd: openCwd, jumpCwd: jumpCwd, filter: listFilter,
      held: listFilterHeld, expanded: expandedCoordinators, terminalMenu: terminalMenu)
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
    let kept = Set(folded.projectTreeRows(
      collapsed: collapsed, pinned: pinnedProjects, openCwd: nil, jumpCwd: nil, filter: listFilter,
      held: listFilterHeld, expanded: expandedCoordinators
    ).coordinated(folded, expanded: expandedCoordinators).map(\.id))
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
      if case let .header(header) = row {
        closeCard()
        if folding.contains(header.row.cwd) { card = [] }
      } else {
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

  /// The segment's current sessions as the held rows: a new segment choice, a refresh, the app going to the
  /// background. All holds nothing.
  public func releaseListFilterHeld(_ state: AppState) {
    let next = listFilter == .all ? [] : state.listFilterMembers(listFilter)
    if next != listFilterHeld { listFilterHeld = next }
  }

  /// Whether Option+Cmd+1…4 choose a segment: the list is on screen (beside a screen in a window that is not compact,
  /// unless folded with Cmd+B; alone on the stack of a compact window) and its segments take taps. A hidden list stays
  /// as it is, so a key never hides sessions where the human cannot see it happen.
  public func listFilterKeysWork(_ state: AppState) -> Bool {
    let listOnScreen = detail == nil || (listBesideDetail && !listCollapsed)
    return listOnScreen && state.listFilterReady
  }

  /// The root view's word on the window's width class (``listBesideDetail``). Writes only on a change.
  public func noteListBesideDetail(_ beside: Bool) {
    if listBesideDetail != beside { listBesideDetail = beside }
  }

  /// Sessions of the segment the list just showed: they stay when they leave it (an agent finishes its work,
  /// a permission gets its answer) until the next release. Writes only on a change, so the list is not redrawn.
  public func noteListFilterShown(_ members: Set<String>) {
    guard listFilter != .all, !members.isSubset(of: listFilterHeld) else { return }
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
