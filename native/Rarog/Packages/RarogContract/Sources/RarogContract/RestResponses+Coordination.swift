// REST responses of the coordinator: the branch diff of a thread, a mirror of `branchDiffFileListSchema` in
// `shared/src/rest.ts`. The patch of one file is a ``DiffFilePatch``, as for the session diff.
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
