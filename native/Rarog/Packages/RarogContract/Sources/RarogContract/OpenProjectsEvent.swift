// The projects the server keeps open: the `open-projects` frame of the global stream, a mirror of
// `shared/src/protocol/projects.ts`. The server sends the full list right after `sessions-snapshot`, also empty, and
// again on every change; a server without the `open-projects` capability never sends it.
// Golden frames: `open-projects.*.json` in `shared/fixtures/sse/`.
// Owner: open projects (contract).

/// One open project. ``key`` is the string the app groups sessions by (`projectRoot ?? cwd` of a summary without a
/// trailing `/`); ``closing`` is `true` while a close of the project runs (on the wire `true` or absent).
public struct OpenProject: Sendable, Equatable, Codable {
  public var key: String
  public var closing: Bool?

  enum CodingKeys: String, CodingKey { case key, closing }

  public init(key: String, closing: Bool? = nil) {
    self.key = key
    self.closing = closing
  }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    key = try c.nonEmpty(.key)
    let closing: Bool? = try c.optional(.closing)
    if closing == false {
      throw contractViolation(c.codingPath + [CodingKeys.closing], "closing is the literal true")
    }
    self.closing = closing
  }
}

/// Every open project, sorted by `key`; an empty list means no project is open.
public struct OpenProjectsEvent: Sendable, Equatable, Codable {
  public var projects: [OpenProject]

  enum CodingKeys: String, CodingKey { case projects }

  public init(projects: [OpenProject]) {
    self.projects = projects
  }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    projects = try c.required(.projects)
  }
}
