import Foundation
import RarogCore

// Which openings of a session or a terminal go to the server as visits, so that every device orders its session search the same
// way (`RarogStore.reportSessionVisit`, `RarogStore.reportTerminalVisit`, `AppState.serverVisitOrder`). The device's own history is
// `RarogNavigation.noteSessionVisit`. Owner: shortcuts.

extension RarogNavigation {
  /// The session to report as visited, or `nil`: the list selection (``listSelection(_:)``) names a session, and the
  /// screen (``screenRevision``) or the session changed since the last visit handed out; the call records it. So the
  /// first opening after a cold start counts, by a tap, a push or a Live Activity tile, and so does a terminal screen
  /// where an agent appears. The agent of the watched terminal leaving the list and coming back after a resync is the
  /// same screen and session, and a drawer closing or the open screen picked again changes no screen; neither counts.
  /// The app coming back to the foreground changes no selection, so the caller is not asked.
  public func takeServerVisit(_ state: AppState) -> String? {
    guard let id = listSelection(state) else { return nil }
    if let last = serverVisit, last.screen == screenRevision, last.session == id { return nil }
    serverVisit = (screenRevision, id)
    return id
  }

  /// The terminal to report as visited, or `nil`: a terminal with a known id is on screen, and the screen or the
  /// terminal changed since the last one handed out; the call records it. A terminal with an agent inside counts here
  /// and as that agent's session (``takeServerVisit(_:)``), so its row keeps its place after the agent leaves the
  /// shell. A new terminal counts once the server names it.
  public func takeTerminalVisit() -> String? {
    guard let id = currentTerminalId else { return nil }
    if let last = serverTerminalVisit, last.screen == screenRevision, last.terminal == id { return nil }
    serverTerminalVisit = (screenRevision, id)
    return id
  }

  /// The session's screen takes its terminal's route (``settleHostedRoute(_:)``). When the screen right before this one
  /// was already visited with the same session, the person picked the open agent again: the list selection stood still,
  /// so no visit was asked for, and the recorded visit follows the screen so that a later resync does not report one.
  /// The recorded visit of the terminal follows it the same way.
  func noteHostedRoute(ofSession id: String, terminal: String) {
    if let last = serverTerminalVisit, last.terminal == terminal, last.screen == screenRevision - 1 {
      serverTerminalVisit = (screenRevision, terminal)
    }
    guard let last = serverVisit, last.session == id, last.screen == screenRevision - 1 else { return }
    serverVisit = (screenRevision, id)
  }
}
