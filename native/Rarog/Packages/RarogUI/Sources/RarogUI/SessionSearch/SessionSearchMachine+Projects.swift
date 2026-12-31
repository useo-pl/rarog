import Foundation
import RarogCore

// The project rows of the session search window: "New Session · project" with a Terminal button. A query of at least
// three characters that names projects by their name adds at most two such rows (RarogCore
// `SessionSearchRanking.projects`); after Tab scoped the window, the scoped project's row stands whatever the query.
// The rows stand after the session rows, and nearest the field when the rows run up from a field at the bottom (the
// phone), with a hairline on the side that faces the session rows (`SessionSearchRows.projectsLine`). Return on a project row asks for a new session there, its Terminal button and Option+Return on any row for
// a new terminal in the row's project. No UIKit: the tests run on macOS. Owner: shortcuts.

/// A project the window can offer: its directory (normalized, as the window scopes by it) and its name as the list
/// shows it.
public struct SessionSearchProject: Sendable, Equatable {
  public let cwd: String
  public let name: String

  public init(cwd: String, name: String) {
    self.cwd = cwd
    self.name = name
  }
}

/// A row of the window: a tab, or a project row by its directory.
public enum SessionSearchItem: Sendable, Hashable {
  case tab(ProjectTabRef)
  case project(String)
}

/// What a project row, its Terminal button or Option+Return starts.
public enum SessionSearchStart: Sendable, Equatable {
  /// A new session in the project, at once, with the remembered settings.
  case session(cwd: String)
  /// A new terminal in the project, at once.
  case terminal(cwd: String)
}

extension SessionSearchMachine {
  /// Every row in the order away from the field: the arrows walk it (down = the next one) and the window draws it
  /// from the field outward. With the field on top the session rows come first; with the field at the bottom the
  /// project rows do, so they stand nearest the field.
  public var items: [SessionSearchItem] {
    let tabs = rows.map(SessionSearchItem.tab)
    let projects = projectRows.map { SessionSearchItem.project($0.id) }
    return rowsBottomUp ? projects + tabs : tabs + projects
  }

  /// A tap on a project row: a new session in that project.
  public mutating func tapProject(_ cwd: String) -> [Effect] {
    guard isOpen, projectRows.contains(where: { $0.id == cwd }) else { return [] }
    return [.start(.session(cwd: cwd))]
  }

  /// A tap on a project row's Terminal button: a new terminal in that project.
  public mutating func tapProjectTerminal(_ cwd: String) -> [Effect] {
    guard isOpen, projectRows.contains(where: { $0.id == cwd }) else { return [] }
    return [.start(.terminal(cwd: cwd))]
  }

  /// The projects changed while the window stands (a project opened, closed or renamed): only the project rows rank
  /// again, so the session rows do not move, and the selection stays on its row, or goes to its neighbour when its row
  /// left.
  public mutating func projectsChanged(_ projects: [SessionSearchProject]) {
    guard isOpen, projects != self.projects else { return }
    self.projects = projects
    projectCandidates = nil
    rankKeepingSelection(projectsOnly: true)
  }

  /// The project of a row: a tab's project directory, a project row's own.
  func project(of item: SessionSearchItem) -> String? {
    switch item {
    case let .tab(tab): entry(tab)?.cwd
    case let .project(cwd): cwd
    }
  }

  /// The project rows for the query and the scope: the projects the query names (within the scope, if any); after
  /// Tab the scoped project, matched or not.
  mutating func rankProjects() {
    let candidates = preparedProjects()
    let pool = scope.map { cwd in candidates.filter { $0.id == cwd } } ?? candidates
    var found = SessionSearchRanking.projects(pool, query: query)
    if scopedByTab, found.isEmpty, let here = pool.first {
      found = [SessionSearchProjectMatch(candidate: here, level: .exact, highlights: [])]
    }
    projectRows = found
  }

  private mutating func preparedProjects() -> [SessionSearchProjectCandidate<String>] {
    if let projectCandidates { return projectCandidates }
    let built = projects.enumerated().map { index, project in
      SessionSearchProjectCandidate(id: project.cwd, name: project.name, listOrder: index)
    }
    projectCandidates = built
    return built
  }
}
