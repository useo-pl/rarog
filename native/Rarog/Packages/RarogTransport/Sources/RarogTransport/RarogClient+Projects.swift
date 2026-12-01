import Foundation
import RarogContract

// Closing an open project: every agent, terminal and terminal window of the project in one request. A mutation
// through `perform`, so through `MutationGate` (compatibility and the fresh list). Owner: open projects.
extension RarogClient {
  /// Limit of one project close: the server closes the project's sessions and terminals one after another, waits for
  /// each terminal pane to die and then looks again for what started meanwhile, so the close lasts far longer than an
  /// ordinary request.
  public static let projectCloseTimeout: Duration = .seconds(60)

  /// `POST /api/projects/close {key}` → 200 `{closed, left}`: an empty `left` = the project left the open list.
  /// Refusals before any change (`herdr-send-off`, `herdr-launch-off`, `herdr-unavailable`, `project-closing`,
  /// `project-restarting`, `terms-not-ready`) come as `.http` with the server's sentence; 404 means a server without
  /// the route.
  public func closeProject(key: String) async throws(TransportError) -> ProjectCloseResponse {
    let path = "/api/projects/close"
    let response = try await perform(.post(path, json: ProjectCloseBody(key: key), timeout: Self.projectCloseTimeout))
    return try decode(ProjectCloseResponse.self, from: response.body, path: path)
  }
}
