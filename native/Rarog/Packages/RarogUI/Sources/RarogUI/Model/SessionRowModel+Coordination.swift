import Foundation
import RarogContract
import RarogCore

// The project coordinator and its threads on the list and in the session header: the coordinator element (its
// chevron, the dot and the line of state dots while its threads are folded), the thread row (its name and state word,
// its branch connector) and the role tag after the header path. Which rows stand and in what order is the core's
// (`AppState.projectTree`); here is only what those rows show. Owner: coordination.

/// The place of a list row under a project coordinator in the tree; `nil` on ``SessionRowModel/coordination`` = an
/// ordinary row.
public enum CoordinationRow: Sendable, Equatable {
  case coordinator(CoordinatorRowModel)
  /// A thread nested under its coordinator row. `last`: no thread of the same coordinator stands under it, so its
  /// branch connector ends at its own branch (└); otherwise the vertical runs on to the next thread (├).
  case thread(last: Bool)
}

/// The coordinator element: the coordinator's row with the chevron that folds its threads, and while they are folded
/// the dot of the most urgent state of the group and the line of state dots.
public struct CoordinatorRowModel: Sendable, Equatable {
  /// The project key the coordinator's expansion is kept for (`RarogNavigation.setCoordinatorExpanded`).
  public let projectCwd: String
  /// The threads the tree nests under the coordinator (``AppState/coordinatorAggregate(_:)``), also the folded ones.
  public let threads: Int
  /// The threads are folded under the row: the coordinator is not expanded, or its project is collapsed.
  public let folded: Bool
  /// The chevron; `nil` without threads to show (nothing to fold) and in a collapsed project, where the coordinator
  /// folds its threads whatever its chevron says, so the project's own chevron is the one that unfolds them.
  public let chevron: CoordinatorChevron?
  /// The dot of the folded row: the most urgent tone of the coordinator and its threads.
  let aggregateTone: StatusTone
  /// The line of state dots of the folded row, the most urgent group first; empty when the threads stand or there
  /// are none.
  public let groups: [CoordinationDotCount]

  /// The coordinator `session` at the head of project `projectCwd` (collapsed or not) with the expanded coordinators
  /// of this device; `nil` when the list does not know it as a coordinator.
  init?(_ session: SessionSummary, state: AppState, projectCwd: String, projectCollapsed: Bool,
        expanded: ExpandedCoordinators) {
    guard let aggregate = state.coordinatorAggregate(session.id) else { return nil }
    self.projectCwd = projectCwd
    threads = aggregate.threads
    folded = threads > 0 && (projectCollapsed || !expanded.contains(projectCwd))
    chevron = threads > 0 && !projectCollapsed ? CoordinatorChevron(expanded: !folded, threads: threads) : nil
    aggregateTone = aggregate.tone
    groups = folded ? aggregate.groups : []
  }

  /// The line of state dots read as one label: "3 waiting, 1 working, 1 done"; `nil` without the line.
  public var dotsSpoken: String? {
    groups.isEmpty ? nil : UICopy.list(groups.map(Self.text), .comma)
  }

  /// A group whose count takes its state colour and a heavier weight on the row: what needs the owner.
  public static func isHot(_ group: CoordinationDotGroup) -> Bool {
    group == .failed || group == .waiting
  }

  /// The text beside one dot of the line: "3 waiting".
  public static func text(_ group: CoordinationDotCount) -> String {
    switch group.group {
    case .failed: UICopy.coordinationDotsFailed(group.count)
    case .waiting: UICopy.coordinationDotsWaiting(group.count)
    case .unread: UICopy.coordinationDotsDone(group.count)
    case .working: UICopy.coordinationDotsWorking(group.count)
    case .quiet: UICopy.coordinationDotsIdle(group.count)
    }
  }
}

/// The chevron at the end of the coordinator's row: a 44 pt button that folds and unfolds its threads without opening
/// it.
public struct CoordinatorChevron: Sendable, Equatable {
  /// The threads stand under the coordinator.
  public let expanded: Bool
  public let threads: Int

  /// What VoiceOver hears: what the tap does ("Show 6 threads", "Hide threads").
  public var label: String {
    expanded ? UICopy.coordinationChevronHide : UICopy.coordinationChevronShow(threads)
  }

  /// The disclosure state VoiceOver hears after the label.
  public var value: String { expanded ? UICopy.disclosureExpanded : UICopy.disclosureCollapsed }
}

extension SessionRowModel {
  /// The row's dot: a folded coordinator carries the most urgent state of its group, any other row its own.
  public var dotTone: StatusTone {
    if case let .coordinator(coordinator)? = coordination, coordinator.folded { return coordinator.aggregateTone }
    return status.tone
  }

  /// The dot pulses for the row's own fresh result, never under the tone of a folded coordinator's thread.
  public var dotPulses: Bool { freshResult && dotTone == status.tone }

  /// A thread row is its name and its state word: no waiting line, no stage line, no clock.
  public var isThread: Bool {
    if case .thread? = coordination { return true }
    return false
  }

  /// The coordinator element of this row; `nil` for any other row.
  public var coordinator: CoordinatorRowModel? {
    if case let .coordinator(coordinator)? = coordination { return coordinator }
    return nil
  }
}

extension Array where Element == ProjectTreeRow {
  /// The same rows with each session row's place under a coordinator (``SessionRowModel/coordination``). A thread is a
  /// row whose coordinator's row stands above it in the same project, which the core keeps right above its threads;
  /// which threads stand (a folded coordinator, a filter segment, the selected or the last opened thread) the core has
  /// decided already, so the connectors follow the rows on screen, not the preference. `expanded`: the expanded
  /// coordinators of this device (`RarogNavigation.expandedCoordinators`).
  public func coordinated(_ state: AppState, expanded: ExpandedCoordinators) -> [ProjectTreeRow] {
    var out = self
    var projectCwd = ""
    var projectCollapsed = false
    var coordinators: Set<String> = []
    for index in indices {
      switch self[index] {
      case let .header(header):
        projectCwd = header.row.cwd
        projectCollapsed = header.collapsed
        coordinators = []
      case let .session(row):
        guard let session = state.sessions[row.id] else { continue }
        var model = row
        if session.isCoordinator, let coordinator = CoordinatorRowModel(
          session, state: state, projectCwd: projectCwd, projectCollapsed: projectCollapsed, expanded: expanded) {
          coordinators.insert(session.id)
          model.coordination = .coordinator(coordinator)
        } else if let parent = session.coordinationThread?.coordinatorId, coordinators.contains(parent) {
          model.coordination = .thread(last: !thread(at: index + 1, of: parent, state))
        } else {
          continue
        }
        out[index] = .session(model)
      case .emptyFilter, .terminals, .terminal, .terminalWindow, .newTerminal, .idleHidden:
        continue
      }
    }
    return out
  }

  /// Row `index` is a session nested under coordinator `parent`.
  private func thread(at index: Int, of parent: String, _ state: AppState) -> Bool {
    guard indices.contains(index), let id = self[index].sessionId else { return false }
    return state.sessions[id]?.coordinationThread?.coordinatorId == parent
  }
}

/// The quiet role tag after the path in the session header: "coordinator · 6 threads" ("coordinator" without
/// threads) or "thread"; `nil` for an ordinary session. The count is the one the coordinator's list row shows (the
/// threads nested under it), so the header and the list beside it never say two numbers.
public enum CoordinationHeaderTag {
  public static func text(_ state: AppState, sessionId: String) -> String? {
    guard let session = state.sessions[sessionId] else { return nil }
    if session.isCoordinator {
      let threads = state.coordinatorAggregate(sessionId)?.threads ?? 0
      return threads > 0
        ? UICopy.list([UICopy.coordinationTagCoordinator, UICopy.coordinationThreadCount(threads)], .dot)
        : UICopy.coordinationTagCoordinator
    }
    return session.coordinationThread == nil ? nil : UICopy.coordinationTagThread
  }
}
