// REST responses of the coordinator: the branch diff of a thread, a mirror of `branchDiffFileListSchema` in
// `shared/src/rest.ts`, and the closed threads of a project (`closedThreadsResponseSchema`). The patch of one file is
// a ``DiffFilePatch``, as for the session diff.
// Owner: coordinator (native app).

/// The base branch a thread's branch is compared with: the branch of the project's main checkout.
public struct BranchDiffBase: Sendable, Equatable, Decodable {
  public var branch: String

  enum CodingKeys: String, CodingKey { case branch }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    branch = try c.nonEmpty(.branch)
  }
}

/// `GET /api/sessions/<id>/branch-diff/files` (200): what the thread's branch changes, compared from its merge base
/// with ``base``, in the shape of ``DiffFileList``; `commits` are the branch commits past that base, newest first, and
/// `head` the full SHA of the branch head the list shows.
public struct BranchDiffFileList: Sendable, Equatable, Decodable {
  public var files: [DiffListEntry]
  public var truncated: Bool
  public var commits: [GitCommit]
  public var base: BranchDiffBase
  public var head: String

  enum CodingKeys: String, CodingKey { case files, truncated, commits, base, head }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    files = try c.required(.files)
    truncated = try c.required(.truncated)
    commits = try c.required(.commits)
    base = try c.required(.base)
    head = try c.required(.head)
    guard WireFormat.isCommitSha(head) else {
      throw contractViolation(c.codingPath + [CodingKeys.head], "head is not a full commit SHA")
    }
  }
}

/// How a closed thread ended: its branch merged into the main checkout's branch, or given up.
public enum ClosedThreadState: String, Sendable, Equatable, Decodable {
  case merged, abandoned
}

/// What the server read of a closed thread's conversation: the whole file (or its archive entry once the file is
/// gone), a read cut short, or neither a file nor an archive entry.
public enum ClosedThreadHistory: String, Sendable, Equatable, Decodable {
  case full, partial, none
}

/// One closed thread of the project, a mirror of `closedThreadSchema` in `shared/src/rest.ts`. `closedAt` is the moment
/// it closed (ISO), `nil` when unknown; ``artifacts`` and ``pullRequests`` have the shape and order of the session's
/// lists.
public struct ClosedThread: Sendable, Equatable, Decodable {
  public var name: String
  public var state: ClosedThreadState
  public var closedAt: String?
  public var history: ClosedThreadHistory
  public var artifacts: [SessionArtifact]
  public var pullRequests: [SessionPullRequest]

  enum CodingKeys: String, CodingKey { case name, state, closedAt, history, artifacts, pullRequests }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    name = try c.nonEmpty(.name)
    state = try c.required(.state)
    closedAt = try c.optional(.closedAt)
    history = try c.required(.history)
    artifacts = try c.required(.artifacts)
    pullRequests = try c.required(.pullRequests)
  }
}

/// `GET /api/sessions/<id>/closed-threads` (200): the closed threads of the session's project, newest close first;
/// ``pullRequestsPending`` = a pull request may still join a list once GitHub answers (on the wire `true` or absent).
public struct ClosedThreadsResponse: Sendable, Equatable, Decodable {
  public var threads: [ClosedThread]
  public var pullRequestsPending: Bool

  enum CodingKeys: String, CodingKey { case threads, pullRequestsPending }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    threads = try c.required(.threads)
    let pending: Bool? = try c.optional(.pullRequestsPending)
    if pending == false {
      throw contractViolation(c.codingPath + [CodingKeys.pullRequestsPending], "pullRequestsPending is the literal true")
    }
    pullRequestsPending = pending == true
  }
}
