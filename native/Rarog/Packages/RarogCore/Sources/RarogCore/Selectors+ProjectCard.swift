import Foundation
import RarogContract

// The project card of the list tree: the aggregate of state dots its header carries, counted over every session of
// the project, so a collapsed card that hides all its rows still says what waits for the owner. The tree that holds
// the header lives in `Selectors+ProjectTree.swift`; the dots and their copy are drawn in RarogUI.
// Owner: list and projects.

/// A group of the line of state dots on a project card's header. The group of a session is its dot's tone
/// (``SessionSummary/statusTone``), except a merged thread, which has a hollow dot of its own. The cases stand in the
/// order of ``ProjectGroup/urgency(_:)``, merged last, and the line follows that order.
public enum ProjectCardDotGroup: Sendable, Equatable, Hashable, CaseIterable {
  /// An error or a plan limit.
  case failed
  /// A permission, a question, an interrupted turn, a thread ready to merge, a stuck wait on a background task.
  case waiting
  /// An unread result.
  case unread
  /// Work, a thread being merged, a wait on a background task.
  case working
  /// A read result, idle, done.
  case quiet
  /// A thread its coordinator merged: the hollow dot after the quiet one.
  case merged

  init(_ session: SessionSummary) {
    if session.threadMerge == .merged {
      self = .merged
      return
    }
    switch session.statusTone {
    case .failed: self = .failed
    case .waiting: self = .waiting
    case .unread: self = .unread
    // The smoky green of a wait on a background task reads as work on the line, as on a coordinator's line.
    case .working, .backgroundWait: self = .working
    case .quiet: self = .quiet
    }
  }
}

/// One dot of a project card's line: a group and how many sessions stand in it (at least one).
public struct ProjectCardDotCount: Sendable, Equatable {
  public let group: ProjectCardDotGroup
  public let count: Int

  public init(group: ProjectCardDotGroup, count: Int) {
    self.group = group
    self.count = count
  }
}

/// The aggregate of a project card: one dot per group with at least one session, most urgent first. Every session of
/// the project counts once, in the group of its own dot: a coordinator and each of its threads apart, a shown row
/// (the selected one in a collapsed card) as well as a hidden one. The filter segment and the fold do not change it.
public struct ProjectCardAggregate: Sendable, Equatable {
  public let groups: [ProjectCardDotCount]

  /// All sessions counted, the same number as the header's ``ProjectTreeHeader/total``.
  public var sessions: Int { groups.reduce(0) { $0 + $1.count } }

  /// The aggregate of `sessions`, one project's.
  public init(_ sessions: [SessionSummary]) {
    var counts: [ProjectCardDotGroup: Int] = [:]
    for session in sessions { counts[ProjectCardDotGroup(session), default: 0] += 1 }
    groups = ProjectCardDotGroup.allCases.compactMap { group in
      counts[group].map { ProjectCardDotCount(group: group, count: $0) }
    }
  }
}
