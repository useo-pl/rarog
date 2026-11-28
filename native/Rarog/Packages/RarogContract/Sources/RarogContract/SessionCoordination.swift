// The coordination role of a session: a mirror of `sessionCoordinationSchema` in `shared/src/protocol/coordination.ts`,
// the field `SessionSummary.coordination`. An unknown role, or an unknown merge `state` or `outcome` of a thread, drops
// the whole field (degradation `coordination`); any other broken value rejects the frame, as in `shared/src/decode.ts`.
// Owner: coordinator (native app).

/// `THREAD_MERGE_STATES`: checks passed and the thread waits for Merge, the coordinator merges it, or it is merged.
public enum ThreadMergeState: String, ContractEnum {
  case ready, merging, merged
}

/// `THREAD_MERGE_OUTCOMES`: `ready` again after a Merge that ended without a merge.
public enum ThreadMergeOutcome: String, ContractEnum {
  case notMerged = "not-merged"
}

/// The merge state of a thread; the server sends it only when it wins over the session state.
public struct ThreadMerge: Sendable, Equatable, Codable {
  public var state: ThreadMergeState
  /// Commits of the thread branch past its base.
  public var commits: Int
  /// Files the branch changes against its base.
  public var files: Int
  /// ISO moment the thread entered `state`.
  public var since: String
  public var outcome: ThreadMergeOutcome?

  enum CodingKeys: String, CodingKey { case state, commits, files, since, outcome }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    state = try c.strict(.state)
    commits = try c.required(.commits)
    files = try c.required(.files)
    since = try c.required(.since)
    outcome = try c.strictOptional(.outcome)
    guard commits >= 0, files >= 0 else { throw contractViolation(c.codingPath, "negative commit or file count") }
  }
}

/// A session the coordinator started. `name` is the exact name from the thread file: the Merge prompt is built from it,
/// not from the label. `coordinatorId` is the summary id of the live coordinator; `nil` = no live coordinator.
public struct CoordinationThread: Sendable, Equatable {
  public var name: String
  public var coordinatorId: String?
  public var merge: ThreadMerge?

  public init(name: String, coordinatorId: String? = nil, merge: ThreadMerge? = nil) {
    self.name = name
    self.coordinatorId = coordinatorId
    self.merge = merge
  }
}

/// The role of a session in its project's coordination; no field = an ordinary session.
public enum SessionCoordination: Sendable, Equatable, Codable, TolerantDecodable {
  /// The session the owner launched as the project's coordinator, with the number of its open threads.
  case coordinator(threads: Int)
  case thread(CoordinationThread)

  enum CodingKeys: String, CodingKey { case role, threads, name, coordinatorId, merge }
  private enum MergeKeys: String, CodingKey { case state, outcome }

  enum Role: String, ContractEnum {
    case coordinator, thread
  }

  /// `nil` = an unknown role, or a thread whose `merge` has an unknown `state` or `outcome` (each recorded as a
  /// degradation). The other fields of a known role are checked first, so a broken value still rejects the frame.
  static func decodeTolerant(from decoder: any Decoder) throws -> SessionCoordination? {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    guard try c.known(.role, as: Role.self) else { return nil }
    let role: Role = try c.strict(.role)
    guard role == .thread, c.contains(.merge) else { return try Self(from: decoder) }
    if try c.base.decodeNil(forKey: .merge) {
      throw contractViolation(c.codingPath + [CodingKeys.merge], "null instead of the merge object")
    }
    let merge = try ContractContainer(c.base.superDecoder(forKey: .merge), keyedBy: MergeKeys.self)
    let readable = [
      try merge.known(.state, as: ThreadMergeState.self),
      try merge.knownOptional(.outcome, as: ThreadMergeOutcome.self),
    ]
    guard readable.allSatisfy({ $0 }) else {
      try checkThread(c)
      return nil
    }
    return try Self(from: decoder)
  }

  /// The checks of a thread whose merge state is unknown: every field but the unknown values, as `decode.ts` does.
  private static func checkThread(_ c: ContractContainer<CodingKeys>) throws {
    _ = try c.nonEmpty(.name)
    if c.contains(.coordinatorId) { _ = try c.nonEmpty(.coordinatorId) }
    let merge = try c.base.nestedContainer(keyedBy: ThreadMerge.CodingKeys.self, forKey: .merge)
    let commits = try merge.decode(Int.self, forKey: .commits)
    let files = try merge.decode(Int.self, forKey: .files)
    _ = try merge.decode(String.self, forKey: .since)
    guard commits >= 0, files >= 0 else {
      throw contractViolation(c.codingPath + [CodingKeys.merge], "negative commit or file count")
    }
  }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    let role: Role = try c.strict(.role)
    switch role {
    case .coordinator:
      let threads: Int = try c.required(.threads)
      guard threads >= 0 else { throw contractViolation(c.codingPath + [CodingKeys.threads], "negative thread count") }
      self = .coordinator(threads: threads)
    case .thread:
      var coordinatorId: String?
      if c.contains(.coordinatorId) { coordinatorId = try c.nonEmpty(.coordinatorId) }
      self = .thread(CoordinationThread(name: try c.nonEmpty(.name), coordinatorId: coordinatorId,
        merge: try c.optional(.merge)))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case let .coordinator(threads):
      try c.encode(Role.coordinator, forKey: .role)
      try c.encode(threads, forKey: .threads)
    case let .thread(thread):
      try c.encode(Role.thread, forKey: .role)
      try c.encode(thread.name, forKey: .name)
      try c.encodeIfPresent(thread.coordinatorId, forKey: .coordinatorId)
      try c.encodeIfPresent(thread.merge, forKey: .merge)
    }
  }
}
