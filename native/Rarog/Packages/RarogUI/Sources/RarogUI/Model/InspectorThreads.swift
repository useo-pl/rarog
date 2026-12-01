import Foundation
import RarogContract
import RarogCore

// The THREADS section of a coordinator's inspector: its open threads from their summaries on the list, then the
// closed threads of its project from `GET /api/sessions/<id>/closed-threads` (`ClosedThreadsStore`), each with its
// artifacts and pull requests in the rows of the session's own sections. Pure functions, tests on macOS. Owner: panel.

/// One thread of the section: a header line (name, state word, how long ago it closed) and its items under it.
public struct ThreadGroup: Sendable, Equatable, Identifiable {
  /// What an open thread's row shows of its session: the session's row on the list (``SessionRowModel``, built with
  /// the same `listStale`), whose tone, word, clock, freeze and spoken parts the line takes as they are.
  public struct Live: Sendable, Equatable {
    public let row: SessionRowModel
    public var status: RowStatus { row.status }
    /// No contact with the source (a `stale` session or a list from the cache): the line dims and its clock stands,
    /// as the list row's does.
    public var frozen: Bool { row.frozen }
    /// The moment the line's clock reads at: `now` while live, the moment it froze (`frozenAt`) while frozen.
    public func clockNow(_ now: Date, frozenAt: Date?) -> Date { row.clockNow(now, frozenAt: frozenAt) }
  }

  public enum Status: Sendable, Equatable {
    case open
    case merged
    case abandoned
  }

  /// `thread.open.<session id>` or `thread.closed.<name>`: unique in the section, the view identity, and the prefix
  /// of its rows' ids.
  public let id: String
  /// `thread.<name>`, `.2` and on for a repeated name: the key of the thread's unfolded items. The same thread has the
  /// same key from its session's card and from the closed list, so a merged thread whose session leaves the list keeps
  /// its items unfolded; `id` changes then.
  public let expansionKey: String
  public let name: String
  public let status: Status
  /// The moment the thread closed; `nil` for an open thread and when the server does not know it.
  public let closedAt: Date?
  /// The server has neither the thread's conversation nor its archive entry (`history: none`).
  public let noHistory: Bool
  public let artifacts: [ArtifactRow]
  public let pullRequests: [PullRequestRow]
  /// The session of an open thread (`status == .open`); `nil` for a closed one.
  public let live: Live?

  /// Nothing under the header: the thread is one quiet line.
  public var isQuiet: Bool { artifacts.isEmpty && pullRequests.isEmpty }

  public var stateWord: String { UICopy.threadState(status) }

  /// "2 h ago" since the close; `nil` without a known close.
  public func ago(now: Date) -> String? {
    closedAt.map { RelativeTime.ago(since: $0, now: now) }
  }

  /// The parts of the line under the name. An open thread: the list row's word and clock ("ready to merge · 3m"),
  /// read at ``Live/clockNow(_:frozenAt:)``. A closed one: the state word, how long ago, "no history".
  public func status(now: Date) -> [String] {
    if let live {
      let clock = live.row.clock(now: now)
      return clock.isEmpty ? [live.status.text] : [live.status.text, clock]
    }
    return [stateWord, ago(now: now), noHistory ? UICopy.threadNoHistory : nil].compactMap { $0 }
  }

  /// The count button of a closed thread with items: "2 artifacts · 1 PR".
  public var itemsLabel: String { UICopy.threadItems(artifacts: artifacts.count, pullRequests: pullRequests.count) }

  /// The count button on the ear: "Items of thread Report layout: 2 artifacts, 1 pull request".
  public var itemsSpoken: String {
    UICopy.threadItemsSpoken(name: name, artifacts: artifacts.count, pullRequests: pullRequests.count)
  }

  /// The line for VoiceOver. An open thread: the list row's word, its clock in full words and, without contact, the
  /// list row's frozen part ("Thread Report layout, ready to merge, for 3 minutes."), read at
  /// ``Live/clockNow(_:frozenAt:)``. A closed one: the state word, the close, "no history".
  public func spoken(now: Date) -> String {
    if let live {
      let clock = live.row.clockSpoken(now: now).map { [$0] } ?? []
      return UICopy.threadSpoken(
        name: name, state: live.status.text, live: clock + live.row.frozenSpoken, closed: nil, noHistory: false)
    }
    return UICopy.threadSpoken(
      name: name, state: stateWord, closed: closedAt.map { RelativeTime.spokenAgo(since: $0, now: now) },
      noHistory: noHistory)
  }
}

public enum InspectorThreads {
  /// The open threads (`status == .open`) and the closed ones (merged or abandoned, a merged twin too), each in the
  /// order of ``groups(coordinator:open:closed:timeZone:)``.
  public static func split(_ groups: [ThreadGroup]) -> (open: [ThreadGroup], closed: [ThreadGroup]) {
    (groups.filter { $0.status == .open }, groups.filter { $0.status != .open })
  }

  /// The counts beside the section title: "2 open · 5 closed", a part whose count is 0 left out.
  public static func header(_ groups: [ThreadGroup]) -> String {
    let split = split(groups)
    return UICopy.threadsCounts(open: split.open.count, closed: split.closed.count)
  }

  /// The parts after "Closed" in the disclosure row: the count and "last 12h ago" from the newest known close, which
  /// need not be the first row (a merged twin stands first and may close later or have no time).
  public static func closedSummary(_ closed: [ThreadGroup], now: Date) -> [String] {
    let last = closed.compactMap(\.closedAt).max()
    return ["\(closed.count)", last.map { UICopy.threadsClosedLast(RelativeTime.ago(since: $0, now: now)) }]
      .compactMap { $0 }
  }

  /// The disclosure row on the ear: "5 closed threads, the last closed 12 hours ago".
  public static func closedSpoken(_ closed: [ThreadGroup], now: Date) -> String {
    let last = closed.compactMap(\.closedAt).max()
    return UICopy.threadsClosedSpoken(
      count: closed.count, last: last.map { RelativeTime.spokenAgo(since: $0, now: now) })
  }

  /// The section of coordinator `coordinator`: `open` (``AppState/openThreads(ofCoordinator:)``) on top, then `closed`
  /// in server order (newest close first). `listStale` (``AppState/listStale``) freezes every open thread as it
  /// freezes the list rows. A closed thread whose name an open thread has is the same thread file,
  /// whose session is still on the list (a merged thread while its pane lives): it shows once, in the open thread's
  /// place with the live summary's items, but with the closed state and close time. Without such a twin a thread the
  /// list shows as merged reads as merged too. Empty (no section) when the session is not a coordinator or no thread
  /// has an artifact or a pull request.
  public static func groups(
    coordinator: SessionSummary?, open: [SessionSummary], closed: [ClosedThread], listStale: Bool = false,
    timeZone: TimeZone = .current
  ) -> [ThreadGroup] {
    guard coordinator?.isCoordinator == true else { return [] }
    var groups: [ThreadGroup] = []
    var openNames: Set<String> = []
    // One key space for both loops: the first thread of a name gets the bare key, whichever list it comes from, so a
    // merged thread's card and its first closed entry share it.
    var keys: Set<String> = []
    for session in open {
      guard let thread = session.coordinationThread else { continue }
      openNames.insert(thread.name)
      let twin = closed.first { $0.name == thread.name }
      let status: ThreadGroup.Status =
        switch twin?.state {
        case .merged?: .merged
        case .abandoned?: .abandoned
        case nil: session.threadMerge == .merged ? .merged : .open
        }
      let live = status == .open
        ? ThreadGroup.Live(row: SessionRowModel(session, ordinal: nil, listStale: listStale)) : nil
      groups.append(group(
        id: "thread.open.\(session.id)", key: unique("thread.\(thread.name)", in: &keys), name: thread.name,
        status: status,
        closedAt: twin?.closedAt.flatMap(ServerTime.parse), noHistory: false,
        artifacts: session.artifacts ?? [], pullRequests: session.pullRequests ?? [], live: live, timeZone: timeZone))
    }
    var used: Set<String> = []
    for thread in closed where !openNames.contains(thread.name) {
      groups.append(group(
        id: unique("thread.closed.\(thread.name)", in: &used), key: unique("thread.\(thread.name)", in: &keys),
        name: thread.name, status: thread.state == .merged ? .merged : .abandoned,
        closedAt: thread.closedAt.flatMap(ServerTime.parse), noHistory: thread.history == ClosedThreadHistory.none,
        artifacts: thread.artifacts, pullRequests: thread.pullRequests, live: nil, timeZone: timeZone))
    }
    return groups.contains { !$0.isQuiet } ? groups : []
  }

  /// `base`, or `base.2`, `base.3` and on when `used` has it already; the result joins `used`.
  private static func unique(_ base: String, in used: inout Set<String>) -> String {
    var value = base
    var copy = 1
    while used.contains(value) {
      copy += 1
      value = "\(base).\(copy)"
    }
    used.insert(value)
    return value
  }

  private static func group(
    id: String, key: String, name: String, status: ThreadGroup.Status, closedAt: Date?, noHistory: Bool,
    artifacts: [SessionArtifact], pullRequests: [SessionPullRequest], live: ThreadGroup.Live?, timeZone: TimeZone
  ) -> ThreadGroup {
    ThreadGroup(
      id: id, expansionKey: key, name: name, status: status, closedAt: closedAt, noHistory: noHistory,
      artifacts: ArtifactRows.rows(artifacts, timeZone: timeZone).map { $0.prefixed(id) },
      pullRequests: PullRequestRows.rows(pullRequests, timeZone: timeZone).map { $0.prefixed(id) }, live: live)
  }
}

extension ArtifactRow {
  /// The same row under a thread: the id gets the thread's prefix, so the same page under two threads, or also in the
  /// session's own Artifacts section, is two rows; the address stays as it is.
  func prefixed(_ prefix: String) -> ArtifactRow {
    ArtifactRow(id: "\(prefix)/\(id)", title: title, url: url, gone: gone, at: at, clock: clock, day: day)
  }
}

extension PullRequestRow {
  /// The same row under a thread, as ``ArtifactRow/prefixed(_:)``.
  func prefixed(_ prefix: String) -> PullRequestRow {
    PullRequestRow(
      id: "\(prefix)/\(id)", ref: ref, title: title, state: state, review: review, link: link, at: at, clock: clock,
      day: day)
  }
}
