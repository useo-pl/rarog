import Foundation
import RarogContract

// The projects the server keeps open, read from the state: which keys are open or being closed, and what Close
// Project would end. The groups themselves: `projectGroups(pinned:)` in `Selectors+Projects`. Owner: open projects.

/// What closing a project ends, for the alert before it: agents, the working ones among them, and terminals.
public struct ProjectCloseImpact: Sendable, Equatable {
  /// Every agent of the project: Claude, Codex and other state-only agents, worktree threads, agents in a Rarog
  /// terminal.
  public let agents: Int
  /// The agents among ``agents`` that work now (the Working segment's rule).
  public let working: Int
  /// The project's terminals the app knows: shells and the Cmd+F and Cmd+G windows.
  public let terminals: Int
  /// ``terminals`` comes from a list the server gave for this count; `false` — the read failed and the count is the
  /// last known list, which may miss a terminal running now.
  public let terminalsConfirmed: Bool

  public init(agents: Int, working: Int, terminals: Int, terminalsConfirmed: Bool = true) {
    self.agents = agents
    self.working = working
    self.terminals = terminals
    self.terminalsConfirmed = terminalsConfirmed
  }

  /// Nothing to end as far as the app knows.
  public var isEmpty: Bool { agents == 0 && terminals == 0 }

  /// The project closes without the alert: nothing to end, and the terminal count is confirmed.
  public var closesAtOnce: Bool { isEmpty && terminalsConfirmed }
}

/// Which directories belong to one project, the way the server assigns a terminal by its directory: the key and what
/// lies under it (the server's key is the main checkout, so a worktree inside it belongs to it), minus a deeper
/// project the app knows (a repository inside a plain directory that is a project of its own), plus the own
/// directories of the project's listed sessions (a linked worktree elsewhere).
public struct ProjectDirectories: Sendable, Equatable {
  public let key: String
  let sessionDirectories: Set<String>
  let deeperKeys: Set<String>

  /// `cwd` (normalized here) belongs to the project.
  public func contains(_ cwd: String) -> Bool {
    let path = ProjectPath.normalized(cwd)
    if sessionDirectories.contains(path) { return true }
    guard ProjectPath.isWithin(path, key) else { return false }
    return !deeperKeys.contains { ProjectPath.isWithin(path, $0) }
  }
}

extension AppState {
  /// Keys of the projects whose close runs now (`closing`), without a trailing `/`: no group, and their terminals stop.
  public var closingProjectKeys: Set<String> {
    Set((openProjects ?? []).filter { $0.closing == true }.map { ProjectPath.normalized($0.key) })
  }

  /// Keys the project tree shows as open: on the server's list and not being closed. Empty when the server does not
  /// say.
  public var visibleOpenProjectKeys: Set<String> {
    Set((openProjects ?? []).filter { $0.closing != true }.map { ProjectPath.normalized($0.key) })
  }

  /// The projects whose pins, folds and expanded coordinators the device's memory keeps past its cap: every group of
  /// the tree, also one a filter segment hides, and every project being closed. A closing project has no group, and a
  /// partial close brings it back: without it here, the cap could drop its pin or fold in the meantime.
  public var projectMemoryKeys: Set<String> {
    Set(projectGroups().map(\.cwd)).union(closingProjectKeys)
  }

  /// The directories that belong to the project with key `key` as the app knows them (``ProjectDirectories``): the
  /// key and everything under it, so a worktree inside the project counts also with no listed session, except what
  /// lies in a deeper project the app knows; and the own directory of each listed session of the project (a session
  /// in a linked worktree stands in the worktree). A worktree outside the key directory with no listed session is
  /// unknown to the app.
  public func projectDirectories(_ key: String) -> ProjectDirectories {
    let key = ProjectPath.normalized(key)
    let known = Set(openProjectKeys).union(sessions.values.map(\.projectKey))
    let deeper = known.filter { $0 != key && ProjectPath.isWithin($0, key) }
    return ProjectDirectories(
      key: key, sessionDirectories: Set(projectSessions(key).map { ProjectPath.normalized($0.cwd) }),
      deeperKeys: deeper)
  }

  /// The counts for the close alert of the project with key `key`: every agent of the project (``projectSessions(_:)``,
  /// so Codex and worktree threads too), the working ones by the Working segment's rule, and the terminals of the
  /// project's directories (``projectDirectories(_:)``), shells and the Cmd+F and Cmd+G windows alike, only with the
  /// terminal on the server. The terminal list is fresh only on a project screen: read it first
  /// (`RarogStore.projectCloseImpact(_:)`).
  public func projectCloseImpact(_ key: String) -> ProjectCloseImpact {
    let members = projectSessions(key)
    let directories = projectDirectories(key)
    let shells = capabilities?.terminal == true ? terminals.entries.count { directories.contains($0.cwd) } : 0
    return ProjectCloseImpact(
      agents: members.count, working: members.count { listFilterContains(.working, $0) }, terminals: shells)
  }
}
