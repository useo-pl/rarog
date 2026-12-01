import Foundation
import RarogContract
import RarogCore

// The THREADS section of a coordinator's inspector: its open threads from their summaries on the list, then the
// closed threads of its project from `GET /api/sessions/<id>/closed-threads` (`ClosedThreadsStore`), each with its
// artifacts and pull requests in the rows of the session's own sections. Pure functions, tests on macOS. Owner: panel.

/// One thread of the section: a header line (name, state word, how long ago it closed) and its items under it.
public struct ThreadGroup: Sendable, Equatable, Identifiable {
  public enum Status: Sendable, Equatable {
    case open
    case merged
    case abandoned
  }

  /// `thread.open.<session id>` or `thread.closed.<name>`: unique in the section, and the prefix of its rows' ids.
  public let id: String
  public let name: String
  public let status: Status
  /// The moment the thread closed; `nil` for an open thread and when the server does not know it.
  public let closedAt: Date?
  /// The server has neither the thread's conversation nor its archive entry (`history: none`).
  public let noHistory: Bool
  public let artifacts: [ArtifactRow]
  public let pullRequests: [PullRequestRow]

  /// Nothing under the header: the thread is one quiet line.
  public var isQuiet: Bool { artifacts.isEmpty && pullRequests.isEmpty }

  public var stateWord: String { UICopy.threadState(status) }

  /// "2 h ago" since the close; `nil` without a known close.
  public func ago(now: Date) -> String? {
    closedAt.map { RelativeTime.ago(since: $0, now: now) }
  }

  /// The parts of the line under the name (or after it, in a quiet line): the state word, how long ago, "no history".
  public func status(now: Date) -> [String] {
    [stateWord, ago(now: now), noHistory ? UICopy.threadNoHistory : nil].compactMap { $0 }
  }

  public func spoken(now: Date) -> String {
    UICopy.threadSpoken(
      name: name, state: stateWord, closed: closedAt.map { RelativeTime.spokenAgo(since: $0, now: now) },
      noHistory: noHistory)
  }
}

public enum InspectorThreads {
  /// The section of coordinator `coordinator`: `open` (``AppState/openThreads(ofCoordinator:)``) on top, then `closed`
  /// in server order (newest close first). A closed thread whose name an open thread has is the same thread file,
  /// whose session is still on the list (a merged thread while its pane lives): it shows once, in the open thread's
  /// place with the live summary's items, but with the closed state and close time. Without such a twin a thread the
  /// list shows as merged reads as merged too. Empty (no section) when the session is not a coordinator or no thread
  /// has an artifact or a pull request.
  public static func groups(
    coordinator: SessionSummary?, open: [SessionSummary], closed: [ClosedThread], timeZone: TimeZone = .current
  ) -> [ThreadGroup] {
    guard coordinator?.isCoordinator == true else { return [] }
    var groups: [ThreadGroup] = []
    var openNames: Set<String> = []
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
      groups.append(group(
        id: "thread.open.\(session.id)", name: thread.name, status: status,
        closedAt: twin?.closedAt.flatMap(ServerTime.parse), noHistory: false,
        artifacts: session.artifacts ?? [], pullRequests: session.pullRequests ?? [], timeZone: timeZone))
    }
    var used: Set<String> = []
    for thread in closed where !openNames.contains(thread.name) {
      var id = "thread.closed.\(thread.name)"
      var copy = 1
      while used.contains(id) {
        copy += 1
        id = "thread.closed.\(thread.name).\(copy)"
      }
      used.insert(id)
      groups.append(group(
        id: id, name: thread.name, status: thread.state == .merged ? .merged : .abandoned,
        closedAt: thread.closedAt.flatMap(ServerTime.parse), noHistory: thread.history == ClosedThreadHistory.none,
        artifacts: thread.artifacts, pullRequests: thread.pullRequests, timeZone: timeZone))
    }
    return groups.contains { !$0.isQuiet } ? groups : []
  }

  private static func group(
    id: String, name: String, status: ThreadGroup.Status, closedAt: Date?, noHistory: Bool,
    artifacts: [SessionArtifact], pullRequests: [SessionPullRequest], timeZone: TimeZone
  ) -> ThreadGroup {
    ThreadGroup(
      id: id, name: name, status: status, closedAt: closedAt, noHistory: noHistory,
      artifacts: ArtifactRows.rows(artifacts, timeZone: timeZone).map { $0.prefixed(id) },
      pullRequests: PullRequestRows.rows(pullRequests, timeZone: timeZone).map { $0.prefixed(id) })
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
