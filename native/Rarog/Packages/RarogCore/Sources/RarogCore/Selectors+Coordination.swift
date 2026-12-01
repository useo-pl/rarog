import Foundation
import RarogContract

// The project coordinator and its threads, read from `SessionSummary.coordination`: the role of a session, the merge
// state that sets a thread's dot, rank, filter segment and tile counter, the coordinator above its threads in the
// project tree, the Merge prompt and the server's `coordination` capability. The server computes a thread's state
// once; the app only reads it. Copy and views live in RarogUI. Owner: coordination.

extension SessionSummary {
  /// The thread fields when the session is a coordinator's thread; `nil` for the coordinator and any other session.
  public var coordinationThread: CoordinationThread? {
    if case let .thread(thread) = coordination { return thread }
    return nil
  }

  /// The session is a project's coordinator.
  public var isCoordinator: Bool {
    if case .coordinator = coordination { return true }
    return false
  }

  /// The merge state of a thread. The server sends it only when it wins over the session state (a dialog, an
  /// interrupted turn and work win over it), so where it stands it decides the dot, the rank, the segment and the tile
  /// counter alone.
  public var threadMerge: ThreadMergeState? { coordinationThread?.merge?.state }
}

extension ThreadMergeState {
  /// The dot of a thread in this state: `ready` waits for the owner's Merge, `merging` is the coordinator's work, and
  /// `merged` is quiet (a fresh merge is no unread result).
  var tone: StatusTone {
    switch self {
    case .ready: .waiting
    case .merging: .working
    case .merged: .quiet
    }
  }

  /// The list rank of a thread in this state, on the scale of ``SessionSummary/listRank``: a decision, work, a read
  /// result.
  var listRank: Int {
    switch self {
    case .ready: 0
    case .merging: 2
    case .merged: 3
    }
  }
}

// MARK: - Coordinator and threads

extension AppState {
  /// The live coordinator of thread `threadId`: the session its `coordinatorId` names, when the list has it.
  public func coordinator(ofThread threadId: String) -> SessionSummary? {
    guard let id = sessions[threadId]?.coordinationThread?.coordinatorId, let coordinator = sessions[id],
      coordinator.isCoordinator
    else { return nil }
    return coordinator
  }

  /// The project tree order of one project's sessions (`list` from the oldest): every coordinator in its own place,
  /// its threads right under it from the oldest; a thread whose coordinator is not in `list` keeps its own place.
  func coordinationOrder(_ list: [SessionSummary]) -> [SessionSummary] {
    let parents = coordinationParents(list)
    guard !parents.isEmpty else { return list }
    var out: [SessionSummary] = []
    for session in list where parents[session.id] == nil {
      out.append(session)
      if session.isCoordinator { out += list.filter { parents[$0.id] == session.id } }
    }
    return out
  }

  /// The threads of `list` (one project's sessions) that the tree nests under a coordinator, by thread id: each one's
  /// coordinator is in `list`. The tree order, the folding and the coordinator's aggregate all read this one map.
  func coordinationParents(_ list: [SessionSummary]) -> [String: String] {
    let coordinators = Set(list.lazy.filter(\.isCoordinator).map(\.id))
    guard !coordinators.isEmpty else { return [:] }
    var parents: [String: String] = [:]
    for session in list {
      if let parent = session.coordinationThread?.coordinatorId, coordinators.contains(parent) {
        parents[session.id] = parent
      }
    }
    return parents
  }
}

// MARK: - Merge

/// The Merge of a ready thread: the owner's prompt `prompt` to the coordinator `coordinatorId`, sent through the
/// message route as a typed prompt goes.
public struct ThreadMergeRequest: Sendable, Equatable {
  public let coordinatorId: String
  public let prompt: String

  /// The prompt the coordinator merges on: `Merge: <name>` in English whatever the app's language, with the exact
  /// thread name from the thread file, never the session's label.
  public init(coordinatorId: String, name: String) {
    self.coordinatorId = coordinatorId
    prompt = Self.prompt(name: name)
  }

  static func prompt(name: String) -> String { "Merge: \(name)" }
}

extension AppState {
  /// The Merge of thread `threadId`: only a `ready` thread with a live coordinator in the list. Whether the coordinator
  /// takes a message now (a permission, a question, an interrupted turn) says ``sendBlock(for:)`` of
  /// ``ThreadMergeRequest/coordinatorId``.
  public func mergeRequest(forThread threadId: String) -> ThreadMergeRequest? {
    guard let thread = sessions[threadId]?.coordinationThread, thread.merge?.state == .ready,
      let coordinator = coordinator(ofThread: threadId)
    else { return nil }
    return ThreadMergeRequest(coordinatorId: coordinator.id, name: thread.name)
  }

  /// The ready thread whose Merge `request` is, on the list now; `nil` = no such thread.
  func mergeThreadId(for request: ThreadMergeRequest) -> String? {
    sessions.keys.sorted().first { mergeRequest(forThread: $0) == request }
  }

  /// The key of the one Merge prompt of thread `threadId` in the guard of one message (`WaitCheckState`): the thread
  /// and the moment it became ready, so each ready card sends at most one prompt, and a thread ready again (a Merge
  /// that ended without a merge, a new checked commit) is a new card. `nil` = the thread is not ready.
  func mergeGuardKey(forThread threadId: String) -> String? {
    guard let merge = sessions[threadId]?.coordinationThread?.merge, merge.state == .ready else { return nil }
    return "merge\u{0}\(threadId)\u{0}\(merge.since)"
  }

  /// Thread `threadId`'s merge closes its message field, on the thread screen and on its Inbox card: while the
  /// coordinator merges it (with the coordinator on the list; without it the merging card goes and the field comes
  /// back) and once it is merged. A decision of the thread itself wins over `merging` (the server then sends no merge
  /// state anyway). The list alone decides, not the thread's transcript: after a start from the cache the Inbox reads
  /// no transcript of a result card's session. A closed field takes no text, no dictation and no send, and its draft
  /// stays (the thread screen's `ComposerModel`, the Inbox's ``inboxReplyTarget(_:)``).
  public func mergeClosesField(_ threadId: String) -> Bool {
    switch sessions[threadId]?.threadMerge {
    case .merged?:
      true
    case .merging?:
      coordinator(ofThread: threadId) != nil && sendBlock(for: threadId) != .decisionPending
    case .ready?, nil:
      false
    }
  }

  /// The Merge prompt of thread `threadId`'s ready card is being written, is on its way or the server took it: Merge
  /// sends nothing now. A Not confirmed or refused prompt with Retry is not in flight: the next Merge sends that same
  /// entry again (``RarogStore/merge(_:)``).
  public func mergeInFlight(forThread threadId: String) -> Bool {
    guard let key = mergeGuardKey(forThread: threadId) else { return false }
    switch guardedSend(key) {
    case .sending, .sent: return true
    case .ready, .retry: return false
    }
  }
}

// MARK: - Capability

extension AppState {
  /// The server knows the coordinator (the capability `coordination`): New Session shows the coordinator switch and a
  /// thread offers its branch changes. A server without it shows neither.
  public var coordinationAvailable: Bool { capabilities?.coordination == true }

  /// Session `sessionId` is a thread whose branch changes the server can show.
  public func branchDiffAvailable(_ sessionId: String) -> Bool {
    coordinationAvailable && sessions[sessionId]?.coordinationThread != nil
  }

  /// Session `sessionId` is a coordinator and the server lists its project's closed threads (`closed-threads`): only
  /// then does the inspector ask for them.
  public func closedThreadsAvailable(_ sessionId: String) -> Bool {
    capabilities?.closedThreads == true && sessions[sessionId]?.isCoordinator == true
  }

  /// The open threads of coordinator `coordinatorId`: the sessions on the list whose `coordinatorId` names it, from
  /// the oldest, as the project tree nests them. Empty when the session is not a coordinator on the list.
  public func openThreads(ofCoordinator coordinatorId: String) -> [SessionSummary] {
    guard sessions[coordinatorId]?.isCoordinator == true else { return [] }
    return Self.byAge(sessions.values.filter { $0.coordinationThread?.coordinatorId == coordinatorId })
  }
}

// MARK: - Collapsed coordinator

/// A group of the line of state dots under a collapsed coordinator: one dot with the number of threads in it. The
/// group of a thread is its dot's tone (``SessionSummary/statusTone``, which already maps `ready` to waiting,
/// `merging` to working and `merged` to quiet).
public enum CoordinationDotGroup: Sendable, Equatable, CaseIterable {
  /// An error or a plan limit.
  case failed
  /// A permission, a question, an interrupted turn, `ready`, a stuck wait on a background task.
  case waiting
  /// An unread result.
  case unread
  /// Work, `merging`, a wait on a background task.
  case working
  /// A read result, idle, `merged`.
  case quiet

  init(_ tone: StatusTone) {
    switch tone {
    case .failed: self = .failed
    case .waiting: self = .waiting
    case .unread: self = .unread
    // The smoky green of a wait on a background task reads as work on the line: its dot is green, not grey.
    case .working, .backgroundWait: self = .working
    case .quiet: self = .quiet
    }
  }

  /// The tone of the group's dot.
  public var tone: StatusTone {
    switch self {
    case .failed: .failed
    case .waiting: .waiting
    case .unread: .unread
    case .working: .working
    case .quiet: .quiet
    }
  }
}

/// One dot of the line: a group and how many threads stand in it (at least one).
public struct CoordinationDotCount: Sendable, Equatable {
  public let group: CoordinationDotGroup
  public let count: Int

  public init(group: CoordinationDotGroup, count: Int) {
    self.group = group
    self.count = count
  }
}

/// What the row of a collapsed coordinator shows for its folded threads: its dot and the line of state dots.
public struct CoordinatorAggregate: Sendable, Equatable {
  /// The coordinator's dot: the most urgent tone of the coordinator and its threads.
  public let tone: StatusTone
  /// The line: one dot per group with at least one thread, the most urgent group first. The coordinator itself is not
  /// on the line.
  public let groups: [CoordinationDotCount]

  /// All threads of the coordinator.
  public var threads: Int { groups.reduce(0) { $0 + $1.count } }
}

extension AppState {
  /// The aggregate of coordinator `coordinatorId` over the threads the project tree nests under it; `nil` when the
  /// session is not a coordinator in the list.
  public func coordinatorAggregate(_ coordinatorId: String) -> CoordinatorAggregate? {
    guard let coordinator = sessions[coordinatorId], coordinator.isCoordinator else { return nil }
    let project = projectSessions(coordinator.projectKey)
    let parents = coordinationParents(project)
    let threads = project.filter { parents[$0.id] == coordinatorId }
    var counts: [CoordinationDotGroup: Int] = [:]
    for thread in threads { counts[CoordinationDotGroup(thread.statusTone), default: 0] += 1 }
    let groups = CoordinationDotGroup.allCases.sorted { ProjectGroup.urgency($0.tone) < ProjectGroup.urgency($1.tone) }
      .compactMap { group in counts[group].map { CoordinationDotCount(group: group, count: $0) } }
    let tone = ([coordinator] + threads).map(\.statusTone).min { ProjectGroup.urgency($0) < ProjectGroup.urgency($1) }
    return CoordinatorAggregate(tone: tone ?? coordinator.statusTone, groups: groups)
  }
}
