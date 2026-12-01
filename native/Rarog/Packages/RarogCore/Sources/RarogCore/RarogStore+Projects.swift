import Foundation
import RarogContract
import RarogTransport

// Closing an open project: the route `POST /api/projects/close`, the counts for the alert before it, and the terminal
// sessions of a project that leaves the visible list. The list itself comes only from the `open-projects` frame
// (`Reducer+OpenProjects`): the action changes no state of its own. Owner: open projects.

/// Outcome of closing a project.
public enum ProjectCloseOutcome: Sendable, Equatable {
  /// Everything closed and the project left the open list (the frame takes it off the tree).
  case closed(sessions: Int, terminals: Int)
  /// Some sessions or terminals outlived the close (`left`: their ids); the project stays open.
  case partial(sessions: Int, terminals: Int, left: [String])
  /// The server has no open projects (`Capabilities.openProjects`): nothing went out.
  case notAllowed
  /// The server's or the gate's sentence, before any change.
  case refused(String?)
  case loggedOut
  case offline
  /// The request outlived its limit: the close may still run on the server; the frame tells how it ended.
  case timedOut
  case failed
}

extension RarogStore {
  /// `POST /api/projects/close` for the project with key `key`. The project's terminal sessions stop when the frame
  /// marks it `closing` (``noteOpenProjects(_:leaving:)``), not before the request: a refusal changes nothing. After
  /// any answer the terminal list reads sent before it lose their worth and a fresh list goes at once, so a closed
  /// terminal's stale entry cannot re-create its shell. A result or failure from an ended login is `.loggedOut`, and a
  /// late 401 does not log out a newer login.
  public func closeProject(_ key: String) async -> ProjectCloseOutcome {
    guard state.capabilities?.openProjects == true else { return .notAllowed }
    let login = currentLogin
    let result: Result<ProjectCloseResponse, TransportError>
    do {
      result = .success(try await transport.closeProject(key: ProjectPath.normalized(key)))
    } catch {
      result = .failure(error)
    }
    guard isCurrentLogin(login) else { return .loggedOut }
    switch result {
    case let .success(answer):
      invalidateTerminalList()
      let (sessions, terminals) = (answer.closed.sessions, answer.closed.terminals)
      guard answer.left.isEmpty else {
        return .partial(sessions: sessions, terminals: terminals, left: answer.left.map(\.id))
      }
      return .closed(sessions: sessions, terminals: terminals)
    case let .failure(error):
      switch error {
      case let .refused(refusal): return .refused(refusal.message)
      case let .http(failure), let .forbidden(failure), let .rateLimited(failure): return .refused(failure.message)
      case .unauthorized:
        handleUnauthorized(since: login)
        return .loggedOut
      case .offline: return .offline
      case .timedOut: return .timedOut
      case .cancelled, .invalidResponse: return .failed
      }
    }
  }

  /// The counts for the close alert after one fresh read of `GET /api/term`: the list is polled only on a project
  /// screen, so it may miss a terminal opened elsewhere. A failed read leaves the last known list and marks the
  /// counts unconfirmed (``ProjectCloseImpact/terminalsConfirmed``).
  public func projectCloseImpact(_ key: String) async -> ProjectCloseImpact {
    let confirmed = await fetchTerminals()
    let impact = state.projectCloseImpact(key)
    return ProjectCloseImpact(
      agents: impact.agents, working: impact.working, terminals: impact.terminals, terminalsConfirmed: confirmed)
  }

  /// The directories of the projects this event takes off the visible list: shown open before it, marked `closing` or
  /// absent in the frame. Read before the event, while the project's sessions are still listed (their worktree
  /// directories count). Only a frame of the global stream does that; losing the list (logout, the capability gone)
  /// closes nothing.
  func projectsLeaving(_ event: CoreEvent) -> [ProjectDirectories] {
    guard case let .frame(.openProjects(frame), .global, _) = event else { return [] }
    let staying = Set(frame.projects.filter { $0.closing != true }.map { ProjectPath.normalized($0.key) })
    return state.visibleOpenProjectKeys.subtracting(staying).map { state.projectDirectories($0) }
  }

  /// After every event: stops the terminal sessions of the projects that left the visible list
  /// (``projectsLeaving(_:)``), because a live session would re-create its shell by `POST` on its retry while the
  /// server closes it, and leave a pane nobody sees; and keeps the gate on automatic `POST`s
  /// (``holdsTerminalRecreation``).
  func noteOpenProjects(_ event: CoreEvent, leaving projects: [ProjectDirectories]) {
    let closing = state.closingProjectKeys
    for project in projects {
      let stopped = stopTerminalSessions(in: [project])
      guard closing.contains(project.key), !stopped.isEmpty else { continue }
      terminalArea.stoppedByClosing[project.key, default: []] += stopped.map { WeakTerminalSession(session: $0) }
    }
    switch event {
    case .connecting(.global), .streamDropped(.global), .streamStopped(.global):
      terminalArea.openProjectsUnconfirmed = true
    case .frame(.openProjects, .global, _):
      terminalArea.openProjectsUnconfirmed = false
      noteProjectsBackFromClosing()
      releaseHeldTerminalOpens()
    case .versionProbed:
      if state.capabilities?.openProjects != true { releaseHeldTerminalOpens() }
    default:
      break
    }
  }

  /// An automatic `POST` of a terminal session waits: the server keeps open projects and the current global
  /// connection has not brought their list yet. A project closed on another device while the stream was down would
  /// otherwise get its shell back before the frame that says it is gone. A server without the capability keeps
  /// today's behaviour.
  var holdsTerminalRecreation: Bool {
    state.capabilities?.openProjects == true && terminalArea.openProjectsUnconfirmed
  }

  /// A project whose `closing` stopped terminal sessions and that is back on the list without the mark: the close
  /// ended partial (a panel outlived it), so the sessions it stopped may stand on terminals that still exist. They wait
  /// for a terminal list read after this frame (``resumeSurvivorsOfPartialClose()``). A project gone from the list
  /// closed fully: its sessions stay stopped.
  private func noteProjectsBackFromClosing() {
    let listed = Set(state.openProjectKeys)
    let visible = state.visibleOpenProjectKeys
    for key in terminalArea.stoppedByClosing.keys where !listed.contains(key) {
      terminalArea.stoppedByClosing[key] = nil
      terminalArea.resumeAfterList.remove(key)
    }
    let back = Set(terminalArea.stoppedByClosing.keys).intersection(visible)
    guard !back.isEmpty else { return }
    terminalArea.resumeAfterList.formUnion(back)
    invalidateTerminalList()
  }

  /// After an accepted terminal list read: the sessions stopped by a partial close start again only on a terminal
  /// the list still has, and only while nothing stopped or started them since (a view's stop stays). A closed
  /// terminal is never re-created, and a session without an id stays stopped (nothing says its terminal exists). In
  /// the background a started session suspends at once, as the background's own rule does.
  func resumeSurvivorsOfPartialClose() {
    guard !terminalArea.resumeAfterList.isEmpty else { return }
    let keys = terminalArea.resumeAfterList
    terminalArea.resumeAfterList.removeAll()
    for key in keys {
      // A project closing again before the list came keeps its record for its next return or its removal.
      guard state.visibleOpenProjectKeys.contains(key) else { continue }
      let sessions = terminalArea.stoppedByClosing.removeValue(forKey: key) ?? []
      for session in sessions.compactMap(\.session) where session.stoppedForProject {
        guard let id = session.terminalId, state.terminals.entry(id: id) != nil else { continue }
        session.start()
        if areaPhase == .background { session.suspend() }
      }
    }
  }

  /// The held `POST`s after a fresh list: a session in a project being closed stops without one (one in a project
  /// gone from the list already stopped with ``projectsLeaving(_:)``), the rest go.
  private func releaseHeldTerminalOpens() {
    let closing = state.closingProjectKeys.map { state.projectDirectories($0) }
    for session in liveTerminalSessions() where session.holdsOpen {
      let cwd = session.cwd ?? session.terminalId.flatMap { state.projectCwd(ofTerminal: $0) }
      if let cwd, closing.contains(where: { $0.contains(cwd) }) {
        session.stop()
      } else {
        session.releaseHeldOpen()
      }
    }
  }
}
