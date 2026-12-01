import Foundation
import RarogContract
import RarogCore

// Close Project from the project header's "⋯" menu: what belonged to the project when the human chose it, and the
// alert before the close. The action and the route after it: `Navigation+ProjectClose`. Owner: list and projects.

/// The project as the app knew it when the human chose Close Project, and again when the human confirmed it: read
/// before the request, because the close takes the project's sessions and terminals off the list before its answer
/// comes, and the route after it must still know that the screen on show was one of them. A route opened during the
/// request joins it then (`RarogNavigation.noteProjectCloseRoute()`).
public struct ProjectCloseScope: Sendable, Equatable {
  /// The project's key, without a trailing `/`.
  public let key: String
  /// The name the list shows.
  public let name: String
  /// The project's sessions on the list.
  private(set) var sessions: Set<String>
  /// The project's terminals on the terminal list.
  private(set) var terminals: Set<String>
  /// The directories that belong to the project (worktrees inside it, the own directories of its sessions), one set
  /// per moment the scope was read.
  private var directories: [ProjectDirectories]

  public init(key: String, name: String, state: AppState) {
    let key = ProjectPath.normalized(key)
    self.key = key
    self.name = name
    let directories = state.projectDirectories(key)
    sessions = Set(state.projectSessions(key).map(\.id))
    terminals = Set(state.terminals.entries.filter { directories.contains($0.cwd) }.map(\.id))
    self.directories = [directories]
  }

  /// This scope together with the project as `state` knows it now: what belonged to it at either moment belongs.
  func merged(with state: AppState) -> ProjectCloseScope {
    let now = ProjectCloseScope(key: key, name: name, state: state)
    var merged = self
    merged.sessions.formUnion(now.sessions)
    merged.terminals.formUnion(now.terminals)
    merged.directories += now.directories
    return merged
  }

  /// The directory belongs to the project.
  func contains(directory cwd: String) -> Bool {
    directories.contains { $0.contains(cwd) }
  }

  /// The session belongs to the project: in the scope, or listed in the project now (a session that started
  /// meanwhile).
  func contains(session id: String, state: AppState) -> Bool {
    sessions.contains(id) || state.projectKey(ofSession: id) == key
  }

  /// The terminal belongs to the project: in the scope, or its directory (`cwd`, from the list or the route's hint)
  /// does.
  func contains(terminal id: String, cwd: String?) -> Bool {
    terminals.contains(id) || cwd.map { contains(directory: $0) } ?? false
  }

  mutating func note(session id: String) { sessions.insert(id) }
  mutating func note(terminal id: String) { terminals.insert(id) }
}

/// The alert before Close Project: what the close ends, counted after a fresh terminal list
/// (`RarogStore.projectCloseImpact(_:)`). A project with nothing to end has none and closes at once, but only when
/// the terminal read confirmed it (``ProjectCloseImpact/closesAtOnce``): after a failed read the alert stands.
public struct ProjectCloseAlert: Sendable, Equatable, Identifiable {
  public let scope: ProjectCloseScope
  public let impact: ProjectCloseImpact

  public init?(scope: ProjectCloseScope, impact: ProjectCloseImpact) {
    guard !impact.closesAtOnce else { return nil }
    self.scope = scope
    self.impact = impact
  }

  public var id: String { scope.key }

  /// "Close Project willow?"
  public func title(language: CopyLanguage = .current) -> String {
    UICopy.closeProjectTitle(scope.name, language: language)
  }

  /// What the close ends, every agent (Codex too), how many of them work and the terminals, then that the project
  /// leaves the list.
  public func message(language: CopyLanguage = .current) -> String {
    UICopy.closeProjectMessage(impact, language: language)
  }

  /// The destructive button.
  public func confirm(language: CopyLanguage = .current) -> String {
    UICopy.closeProjectConfirm(language: language)
  }
}
