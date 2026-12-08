import Foundation
import RarogContract
import RarogCore

// The set of the session search: every tab of the bars of all projects, with the text it is found by, how much it
// needs the owner and when this device last visited it. One definition feeds the rows of the window, its scoped
// subset and the check right before a jump (`RarogNavigation.openSearchTab`). Owner: shortcuts.

/// A tab of a project's bar as the search window sees it.
public struct SessionSearchEntry: Sendable, Equatable, Identifiable {
  /// Where the row leads.
  public let tab: ProjectTabRef
  /// The tab's identity on the bar (`ProjectTabModel.id`): the session id, `term.<id>` for a terminal.
  public let key: String
  /// The project's directory, normalized: the window is scoped by it, never by the name (two projects can share one).
  public let cwd: String
  /// The tab label; for a Rarog terminal with an agent inside, the agent's session name.
  public let name: String
  /// The project's name (`ProjectPath.name`).
  public let project: String
  public let branch: String?
  /// ``SessionSearchRanking/attention(_:)`` of the session, ``SessionSearchRanking/terminalAttention`` of a bare
  /// terminal.
  public let attention: Int
  /// The session's last activity; a bare terminal has none.
  public let lastActivity: Date?
  /// The session the row speaks for: the tab's own, or the agent standing in a Rarog terminal; `nil` for a bare
  /// terminal.
  public let session: String?
  /// The place of ``session`` in this device's visit history (`RarogNavigation.sessionHistory`): 0 = the most
  /// recently visited, `nil` = not visited or a bare terminal.
  public let visit: Int?

  public var id: ProjectTabRef { tab }

  /// The same tab with the same searchable text in the same directory: a change of attention, time or visit alone
  /// keeps the order of the rows. The directory counts because the scoped window filters by it, and two projects can
  /// share a name.
  func sameText(as other: SessionSearchEntry) -> Bool {
    tab == other.tab && cwd == other.cwd && name == other.name && project == other.project && branch == other.branch
  }
}

extension RarogNavigation {
  /// Every tab of the bars of all projects, project after project, each in the order of its bar (sessions, then
  /// terminals). The projects are those of the list in its order, then projects where only a terminal stands (the
  /// list builds projects from sessions only), then the project on screen if it has neither. The tab on screen is
  /// passed only to the bar of the project that owns it: `projectTabModels` adds a current terminal the list does not
  /// know yet, so it would otherwise stand in every project. A listed terminal belongs to its own directory even when
  /// the agent inside works in another one, so the tab stays one entry. The terminal invite and a terminal being
  /// opened are no entries. Each entry carries the visit of its session from this device's history.
  public func searchEntries(_ state: AppState) -> [SessionSearchEntry] {
    let current = currentTab(state)
    var currentCwd = currentProjectCwd(state).map(ProjectPath.normalized)
    if case let .terminal(id)? = current, let listed = state.projectCwd(ofTerminal: id) { currentCwd = listed }
    var cwds = state.projectGroups(pinned: pinnedProjects).map(\.cwd)
    var known = Set(cwds)
    let terminalOnly = Set(
      state.terminals.entries.filter { !$0.role.isPopup }.map { ProjectPath.normalized($0.cwd) }
    ).subtracting(known)
    let locale = CopyLocale.current
    cwds += terminalOnly.sorted { a, b in
      let byName = ProjectPath.name(a).compare(ProjectPath.name(b), options: [.numeric], range: nil, locale: locale)
      return byName == .orderedSame ? a < b : byName == .orderedAscending
    }
    known.formUnion(terminalOnly)
    if let currentCwd, !known.contains(currentCwd) { cwds.append(currentCwd) }
    let recent = sessionHistory.recent(limit: SessionHistory.capacity) { state.sessions[$0] != nil }
    let visits = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
    return cwds.flatMap { cwd in
      state.projectTabModels(cwd: cwd, current: cwd == currentCwd ? current : nil)
        .compactMap { Self.searchEntry($0, cwd: cwd, state: state, visits: visits) }
    }
  }

  /// The entry of a bar tab; `nil` for a tab without a target. A Rarog terminal with an agent inside carries that
  /// session's name, branch, attention and time: the bar tab itself has the process label and a quiet tone.
  private static func searchEntry(
    _ tab: ProjectTabModel, cwd: String, state: AppState, visits: [String: Int]
  ) -> SessionSearchEntry? {
    guard let target = tab.target else { return nil }
    let project = ProjectPath.name(cwd)
    let session: SessionSummary?
    switch target {
    case let .session(id): session = state.sessions[id]
    case let .terminal(id): session = state.hostedSession(inTerminal: id).flatMap { state.sessions[$0] }
    }
    guard let session else {
      if case .session = target { return nil }
      return SessionSearchEntry(
        tab: target, key: tab.id, cwd: cwd, name: tab.label, project: project, branch: nil,
        attention: SessionSearchRanking.terminalAttention, lastActivity: nil, session: nil, visit: nil)
    }
    let branch = session.branch.flatMap { $0.isEmpty ? nil : $0 }
    return SessionSearchEntry(
      tab: target, key: tab.id, cwd: cwd, name: UICopy.tabLabel(session), project: project, branch: branch,
      attention: SessionSearchRanking.attention(session.statusTone),
      lastActivity: ServerTime.parse(session.lastActivityAt), session: session.id, visit: visits[session.id])
  }
}
