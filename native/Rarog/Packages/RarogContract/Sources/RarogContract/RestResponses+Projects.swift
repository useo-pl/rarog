// REST response of closing an open project, a mirror of `projectCloseResponseSchema` in `shared/src/rest.ts`. The
// refusals (`herdr-send-off`, `herdr-launch-off`, `herdr-unavailable`, `project-closing`, `project-restarting`,
// `terms-not-ready`) come as an ``APIErrorBody`` with a `project.*` sentence.
// Owner: open projects (contract).

/// What the close ended: the project's sessions and terminals (a session that ran in a closed terminal counts once).
public struct ProjectCloseCounts: Sendable, Equatable, Decodable {
  public var sessions: Int
  public var terminals: Int

  enum CodingKeys: String, CodingKey { case sessions, terminals }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    sessions = try c.required(.sessions)
    terminals = try c.required(.terminals)
    for (key, value) in [(CodingKeys.sessions, sessions), (.terminals, terminals)] where value < 0 {
      throw contractViolation(c.codingPath + [key], "negative count")
    }
  }
}

/// `PROJECT_CLOSE_LEFT_REASONS`: the server tried and the item is still there.
public enum ProjectCloseLeftReason: String, ContractEnum {
  case failed
}

/// A session or terminal of the project still alive after the close.
public struct ProjectCloseLeft: Sendable, Equatable, Decodable {
  public var id: String
  public var reason: ProjectCloseLeftReason

  enum CodingKeys: String, CodingKey { case id, reason }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    id = try c.nonEmpty(.id)
    reason = try c.strict(.reason)
  }
}

/// `POST /api/projects/close` (200): ``closed`` counts what the close ended; an empty ``left`` = the project left the
/// list of open projects, otherwise it stays open.
public struct ProjectCloseResponse: Sendable, Equatable, Decodable {
  public var closed: ProjectCloseCounts
  public var left: [ProjectCloseLeft]

  enum CodingKeys: String, CodingKey { case closed, left }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    closed = try c.required(.closed)
    left = try c.required(.left)
  }
}
