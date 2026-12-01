// Body of `POST /api/projects/close`, a mirror of `projectCloseBodySchema` in `shared/src/rest.ts`. Golden body:
// `shared/fixtures/requests/projects.close.json`. Owner: open projects (contract).

/// The key of the open project to close, as the `open-projects` frame carries it.
public struct ProjectCloseBody: Sendable, Equatable, Encodable {
  public var key: String

  public init(key: String) {
    self.key = key
  }
}
