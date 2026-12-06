import Foundation
import RarogContract
import RarogCore

// Close Project from the project header's "⋯" menu: the count and the alert before the close, the request, and the
// route and the message after its answer. What the close ends and the alert's text: `ProjectClose`. Owner: list and
// projects.

/// A close under way: what belongs to the project, which grows with a route of the project opened during the request,
/// and the state the app holds now (`nil` once the store is gone).
struct ProjectCloseRun {
  var scope: ProjectCloseScope
  let state: @MainActor () -> AppState?
}

extension RarogNavigation {
  /// Close Project of the project with key `key`: one fresh terminal list read and the counts
  /// (`RarogStore.projectCloseImpact(_:)`), then the alert (``projectCloseAlert``) when the close ends agents or
  /// terminals or the read failed, else the close at once. One count runs at a time: a second request meanwhile, for
  /// any project, does nothing, and so does a request while the alert stands or the project's close runs.
  public func requestProjectClose(_ key: String, name: String, store: RarogStore) async {
    let key = ProjectPath.normalized(key)
    guard beginProjectCloseCount(key) else { return }
    let impact = await store.projectCloseImpact(key)
    // Read after the count: the terminal list it fetched is the freshest the app has.
    guard let scope = endProjectCloseCount(key: key, name: name, impact: impact, state: store.state) else { return }
    await runProjectClose(scope, store: store)
  }

  /// Takes the one count slot before the terminal read; `false` — another count, the alert or this project's close
  /// holds it.
  func beginProjectCloseCount(_ key: String) -> Bool {
    guard projectCloseCount == nil, projectCloseAlert == nil, !closingProjects.contains(key) else { return false }
    projectCloseCount = key
    return true
  }

  /// After the read: the alert, or the scope of a project confirmed empty that closes at once. Frees the count slot.
  /// A read that ended the login (401) leaves nothing: an alert set then would stand after the next login.
  func endProjectCloseCount(
    key: String, name: String, impact: ProjectCloseImpact, state: AppState
  ) -> ProjectCloseScope? {
    if projectCloseCount == key { projectCloseCount = nil }
    if case .loggedOut = state.auth { return nil }
    let scope = ProjectCloseScope(key: key, name: name, state: state)
    if let alert = ProjectCloseAlert(scope: scope, impact: impact) {
      projectCloseAlert = alert
      return nil
    }
    guard !closingProjects.contains(key) else { return nil }
    closingProjects.insert(key)
    return scope
  }

  /// The alert's destructive button: the close of the project the alert counted. The alert comes as a parameter, not
  /// from ``projectCloseAlert``, because the system may clear the presentation before the button's action runs.
  public func confirmProjectClose(_ alert: ProjectCloseAlert, store: RarogStore) async {
    guard let scope = beginConfirmedProjectClose(alert, state: store.state) else { return }
    await runProjectClose(scope, store: store)
  }

  /// The scope of a confirmed close: the one read for the alert merged with the project as `state` knows it now, so a
  /// session that started while the alert stood belongs too. `nil` — the project's close already runs.
  func beginConfirmedProjectClose(_ alert: ProjectCloseAlert, state: AppState) -> ProjectCloseScope? {
    if projectCloseAlert == alert { projectCloseAlert = nil }
    let key = alert.scope.key
    guard !closingProjects.contains(key) else { return nil }
    closingProjects.insert(key)
    return alert.scope.merged(with: state)
  }

  /// Cancel, or the alert went away by itself.
  public func cancelProjectClose() {
    projectCloseAlert = nil
  }

  private func runProjectClose(_ scope: ProjectCloseScope, store: RarogStore) async {
    startProjectCloseRun(scope, state: { [weak store] in store?.state })
    let outcome = await store.closeProject(scope.key)
    finishProjectClose(outcome, scope: scope, state: store.state)
  }

  /// The request goes: from now until the answer, a route opened in the project joins its scope
  /// (``noteProjectCloseRoute()``), so the route after the answer still knows it when the list lost it first.
  func startProjectCloseRun(_ scope: ProjectCloseScope, state: @escaping @MainActor () -> AppState?) {
    closingProjects.insert(scope.key)
    projectCloseRuns[scope.key] = ProjectCloseRun(scope: scope, state: state)
    noteProjectCloseRoute()
  }

  /// A route change during a close: a session or terminal of a project being closed joins that close's scope while
  /// the state still lists it.
  func noteProjectCloseRoute() {
    guard !projectCloseRuns.isEmpty else { return }
    for (key, run) in projectCloseRuns {
      guard let state = run.state() else { continue }
      var scope = run.scope
      switch detail {
      case let .session(id) where scope.contains(session: id, state: state):
        scope.note(session: id)
      case let .terminal(id) where scope.contains(terminal: id, cwd: terminalCwd(id, state: state)):
        scope.note(terminal: id)
      default:
        continue
      }
      projectCloseRuns[key]?.scope = scope
    }
  }

  /// After the answer, judged on the route and the state at that moment. The project's pop-up terminal window closes
  /// with a full close. A route of the project whose target the close ended leaves it: a full close empties the right
  /// column (the phone's stack goes back to the list); a partial close, whose project stays open, opens the project's
  /// screen. What the close ended is read from the answer (`left` lists what outlived a partial close), so the list
  /// catching up before or after the answer moves the same way. After a refusal or a failure the target counts as
  /// ended only when the list no longer has it. A route elsewhere moves nothing. Any outcome but a full close says
  /// what happened under the tab bar: a partial close how much is left, a refusal the server's sentence.
  func finishProjectClose(_ outcome: ProjectCloseOutcome, scope: ProjectCloseScope, state: AppState) {
    let scope = projectCloseRuns.removeValue(forKey: scope.key)?.scope ?? scope
    closingProjects.remove(scope.key)
    if case .closed = outcome, let popup, scope.contains(directory: popup.cwd) { closePopup() }
    if let detail, standsIn(scope, state: state) {
      switch outcome {
      case .closed:
        routeCause = .projectClosed
        self.detail = nil
      case .loggedOut:
        break
      case let .partial(_, _, left):
        if Self.ended(detail, outliving: Set(left), state: state) { self.detail = .project(scope.key) }
      case .notAllowed, .refused, .offline, .timedOut, .failed:
        if Self.gone(detail, state: state) {
          routeCause = .projectClosed
          self.detail = state.visibleOpenProjectKeys.contains(scope.key) ? .project(scope.key) : nil
        }
      }
    }
    if let message = UICopy.closeProjectMessage(outcome) { post(message) }
  }

  /// The route's target was ended by a partial close: a session or terminal not among the survivors, a terminal still
  /// being opened (its session stopped when the close began and has no id to come back on). An agent in a Rarog
  /// terminal and its terminal survive together, whichever of the two ids the answer names.
  private static func ended(_ detail: Detail, outliving left: Set<String>, state: AppState) -> Bool {
    switch detail {
    case let .session(id):
      !left.contains(id) && !(state.hostTerminal(ofSession: id).map(left.contains) ?? false)
    case let .terminal(id):
      !left.contains(id) && !state.sessions.values.contains { $0.termId == id && left.contains($0.id) }
    case .openingTerminal: true
    case .project, .inbox: false
    }
  }

  /// The route's target is no longer on the list: a session off the session list, a terminal off a terminal list the
  /// app has read.
  private static func gone(_ detail: Detail, state: AppState) -> Bool {
    switch detail {
    case let .session(id): state.sessions[id] == nil
    case let .terminal(id): state.terminals.loadedAt != nil && state.terminals.entry(id: id) == nil
    case .openingTerminal, .project, .inbox: false
    }
  }

  /// The route on screen belongs to the project of `scope`.
  private func standsIn(_ scope: ProjectCloseScope, state: AppState) -> Bool {
    switch detail {
    case let .session(id): scope.contains(session: id, state: state)
    case let .project(cwd): scope.contains(directory: cwd)
    case let .terminal(id): scope.contains(terminal: id, cwd: terminalCwd(id, state: state))
    case let .openingTerminal(opening): scope.contains(directory: opening.cwd)
    case .inbox, nil: false
    }
  }
}
