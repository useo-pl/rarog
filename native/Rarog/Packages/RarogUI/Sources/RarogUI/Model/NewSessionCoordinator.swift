import Foundation
import RarogContract
import RarogCore

// The coordinator in the "New Session" sheet: the Coordinator switch for a project without a coordinator on a server
// that knows coordinators, and for a project that has one the line that this session works directly on main and how
// to turn the coordinator off. Whether the directory is a git project the server checks at Launch and refuses with
// its sentence. Logic without UIKit; the sheet (`Views/NewSession`) draws it. Owner: coordination.

public enum NewSessionCoordinator {
  /// The Coordinator switch stands for directory `cwd`: the server has the capability `coordination` and the project
  /// has no live coordinator on the list.
  public static func offered(state: AppState, cwd: String) -> Bool {
    state.coordinationAvailable && coordinator(state: state, cwd: cwd) == nil
  }

  /// The line for a project with a live coordinator: this session works directly on main, and closing the
  /// coordinator's tab turns it off; `nil` for any other project.
  public static func existingLine(state: AppState, cwd: String) -> String? {
    guard coordinator(state: state, cwd: cwd) != nil else { return nil }
    return UICopy.coordinationNewSessionExisting(ProjectPath.name(ProjectPath.normalized(cwd)))
  }

  /// The settings Launch sends and the footer sums up: the switch counts only where it stands, so a switch turned on
  /// before the directory changed to a project with a coordinator (or the capability went) sends no `coordinator`.
  public static func launching(_ settings: StartSettings, state: AppState, cwd: String?) -> StartSettings {
    var settings = settings
    if settings.coordinator, cwd.map({ offered(state: state, cwd: $0) }) != true { settings.coordinator = false }
    return settings
  }

  /// The project's live coordinator: a coordinator session of the project's group that is not finished.
  private static func coordinator(state: AppState, cwd: String) -> SessionSummary? {
    state.projectSessions(cwd).first { $0.isCoordinator && $0.state != .done && $0.state != .resumable }
  }
}
