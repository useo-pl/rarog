import Foundation
import RarogContract
import RarogCore

// The set of the session search: every tab of the bars of all projects, with the text it is found by, how much it
// needs the owner and its place in the visit order. One definition feeds the rows of the window, its scoped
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
  /// The place of the row in the visit order: the server's (``AppState/serverVisitOrder``), shared by every device, or
  /// this device's history of sessions (`RarogNavigation.sessionHistory`) when the server keeps none. A terminal with
  /// an agent inside takes the newer of its own visit and the agent's. Smaller = more recently visited, `nil` = not
  /// visited.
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
  /// terminals). The projects are those of the list, projects where only a terminal stands (the list builds projects
  /// from sessions only) and the project on screen if it has neither, ordered by their paths alone: no pins and no app
  /// language, so the rows the ranking leaves tied stand the same on every device. The tab on screen is
  /// passed only to the bar of the project that owns it: `projectTabModels` adds a current terminal the list does not
  /// know yet, so it would otherwise stand in every project. A listed terminal belongs to its own directory even when
  /// the agent inside works in another one, so the tab stays one entry. The terminal invite and a terminal being
  /// opened are no entries. Each entry carries its visit (``SessionSearchEntry/visit``).
  public func searchEntries(_ state: AppState) -> [SessionSearchEntry] {
    let current = currentTab(state)
    var currentCwd = currentProjectCwd(state).map(ProjectPath.normalized)
    if case let .terminal(id)? = current, let listed = state.projectCwd(ofTerminal: id) { currentCwd = listed }
    var projects = Set(state.projectGroups(pinned: PinnedProjects()).map(\.cwd))
    projects.formUnion(state.terminals.entries.filter { !$0.role.isPopup }.map { ProjectPath.normalized($0.cwd) })
    if let currentCwd { projects.insert(currentCwd) }
    let cwds = projects.sorted()
    let order = state.serverVisitOrder
      ?? sessionHistory.recent(limit: SessionHistory.capacity) { state.sessions[$0] != nil }.map { .session($0) }
    let visits = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
    return cwds.flatMap { cwd in
      state.projectTabModels(cwd: cwd, current: cwd == currentCwd ? current : nil)
        .compactMap { Self.searchEntry($0, cwd: cwd, state: state, visits: visits) }
    }
  }

  /// The projects the window offers as project rows: the projects of the session list in its order (pins first, then
  /// by name; a project the server keeps open without sessions too), then the projects where only a terminal stands
  /// and the project on screen if it has neither, by path, since the list has no card for them. Each with its name as
  /// the list shows it. A project being closed has no group, and a terminal of it still on the list does not bring it
  /// back.
  public func searchProjects(_ state: AppState) -> [SessionSearchProject] {
    let groups = state.projectGroups(pinned: pinnedProjects)
    var rest = Set(state.terminals.entries.filter { !$0.role.isPopup }.map { ProjectPath.normalized($0.cwd) })
    if let current = currentProjectCwd(state).map(ProjectPath.normalized) { rest.insert(current) }
    rest.subtract(groups.map(\.cwd))
    let closing = state.closingProjectKeys.map(state.projectDirectories)
    rest = rest.filter { cwd in !closing.contains { $0.contains(cwd) } }
    return groups.map { SessionSearchProject(cwd: $0.cwd, name: $0.name) }
      + rest.sorted().map { SessionSearchProject(cwd: $0, name: ProjectPath.name($0)) }
  }

  /// A start from the window (a new session or terminal) may go to `cwd`: the project is still one of
  /// ``searchProjects(_:)`` now, so neither gone from the state nor being closed since the window last read it.
  public func searchCanStart(in cwd: String, state: AppState) -> Bool {
    let cwd = ProjectPath.normalized(cwd)
    return searchProjects(state).contains { $0.cwd == cwd }
  }

  /// The entry of a bar tab; `nil` for a tab without a target. A Rarog terminal with an agent inside carries that
  /// session's name, branch, attention and time: the bar tab itself has the process label and a quiet tone.
  private static func searchEntry(
    _ tab: ProjectTabModel, cwd: String, state: AppState, visits: [ProjectTabRef: Int]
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
        attention: SessionSearchRanking.terminalAttention, lastActivity: nil, session: nil, visit: visits[target])
    }
    let branch = session.branch.flatMap { $0.isEmpty ? nil : $0 }
    return SessionSearchEntry(
      tab: target, key: tab.id, cwd: cwd, name: UICopy.tabLabel(session), project: project, branch: branch,
      attention: SessionSearchRanking.attention(session.statusTone),
      lastActivity: ServerTime.parse(session.lastActivityAt), session: session.id,
      visit: [visits[target], visits[.session(session.id)]].compactMap(\.self).min())
  }
}
