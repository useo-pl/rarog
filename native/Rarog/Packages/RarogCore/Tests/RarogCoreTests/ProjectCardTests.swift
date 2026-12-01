import Foundation
import RarogContract
@testable import RarogCore
import Testing

// The project card of the list tree: the aggregate of state dots on its header, the rows a collapsed card keeps, a
// collapsed card under a filter segment. Owner: list and projects.

private let at = Date(timeIntervalSince1970: 1_790_000_000)
private let seen = #","seen":true"#
private let command = #","backgroundTasks":[{"id":"t1","kind":"command","command":"pnpm test"}]"#
private let monitor = #","backgroundTasks":[{"id":"m","kind":"monitor","description":"log"}]"#
private let coordinatorRole = #","coordination":{"role":"coordinator","threads":3}"#

/// The `coordination` field of a thread of coordinator `C` with a merge `state` (`nil` = none).
private func thread(_ name: String, merge: String?) -> String {
  let mergeField = merge.map {
    #","merge":{"state":"\#($0)","commits":3,"files":6,"since":"2026-10-03T08:00:00.000Z"}"#
  } ?? ""
  return #","coordination":{"role":"thread","name":"\#(name)","coordinatorId":"C"\#(mergeField)}"#
}

/// A session in `/Users/demo/<project>`; `minute` orders sessions by age inside a project.
private func agent(_ id: String, _ project: String = "p", state: String, minute: Int, extra: String = "") -> String {
  Frames.summary(
    id, state: state, title: project, createdAt: String(format: "2026-10-03T07:%02d:00.000Z", minute),
    lastActivityAt: "2026-10-03T08:00:00.000Z", stateSince: "2026-10-03T08:00:00.000Z", extra: extra)
}

private func listed(_ summaries: [String]) throws -> AppState {
  var state = AppState(clientBuild: 7)
  play(&state, [try Frames.snapshot(summaries)], at: at)
  return state
}

private func collapsed(_ projects: String...) -> CollapsedProjects {
  var memory = CollapsedProjects()
  memory.set(projects.map { "/Users/demo/\($0)" }, collapsed: true)
  return memory
}

private func sessionIds(_ nodes: [ProjectTreeNode]) -> [String] {
  nodes.compactMap {
    if case let .session(session) = $0.kind { return session.id }
    return nil
  }
}

private func header(_ nodes: [ProjectTreeNode], _ project: String = "p") -> ProjectTreeHeader? {
  nodes.lazy.compactMap {
    if case let .project(header) = $0.kind, header.group.cwd == "/Users/demo/\(project)" { return header }
    return nil
  }.first
}

private func counts(_ aggregate: ProjectCardAggregate) -> [ProjectCardDotGroup: Int] {
  Dictionary(uniqueKeysWithValues: aggregate.groups.map { ($0.group, $0.count) })
}

@Suite("project card: aggregate, collapsed card, filter membership")
struct ProjectCardTests {
  @Test("a collapsed project with 2 waiting and 1 failed: aggregate failed 1, waiting 2; no row but the selected one")
  func collapsedCardAggregate() throws {
    var state = try listed([
      agent("A", state: "waiting-permission", minute: 1),
      agent("B", state: "waiting-question", minute: 2),
      agent("E", state: "error", minute: 3),
    ])
    let nodes = state.projectTree(collapsed: collapsed("p"))
    #expect(nodes.map(\.id) == [.project("/Users/demo/p")], "a collapsed card hides its active agents too")
    let card = try #require(header(nodes))
    #expect(card.aggregate.groups == [
      ProjectCardDotCount(group: .failed, count: 1), ProjectCardDotCount(group: .waiting, count: 2),
    ])
    #expect(card.collapsed && card.shown == 0 && card.total == 3)

    state.apply(.list(.selected("B")), now: at)
    let selected = state.projectTree(collapsed: collapsed("p"))
    #expect(sessionIds(selected) == ["B"], "the selected row stays")
    #expect(try #require(header(selected)).aggregate == card.aggregate, "the selection does not change the aggregate")
  }

  @Test("every session counts once in the group of its dot, merged on its own after quiet, most urgent first")
  func groupsFollowTheDot() throws {
    let state = try listed([
      agent("F", state: "limit-reached", minute: 1, extra: seen),
      agent("W", state: "waiting-permission", minute: 2),
      agent("U", state: "waiting-input", minute: 3),
      agent("R", state: "running", minute: 4),
      agent("K", state: "done", minute: 5, extra: command),
      agent("M", state: "waiting-input", minute: 6, extra: seen + monitor),
      agent("Q", state: "waiting-input", minute: 7, extra: seen),
      agent("C", state: "running", minute: 8, extra: coordinatorRole),
      agent("T", state: "waiting-input", minute: 9, extra: thread("Fix login", merge: "merged") + seen),
      agent("G", state: "waiting-input", minute: 10, extra: thread("Add search", merge: "merging")),
    ])
    #expect(state.sessions["K"]?.statusTone == .working, "a background command keeps the row working")
    #expect(state.sessions["M"]?.statusTone == .backgroundWait, "a monitor alone is a wait on a background task")
    let card = try #require(header(state.projectTree(collapsed: CollapsedProjects())))
    #expect(card.aggregate.groups.map(\.group) == [.failed, .waiting, .unread, .working, .quiet, .merged])
    #expect(counts(card.aggregate) == [.failed: 1, .waiting: 1, .unread: 1, .working: 5, .quiet: 1, .merged: 1])
    #expect(card.aggregate.sessions == card.total)
  }

  @Test("the aggregate is the whole project's under any filter segment and fold")
  func aggregateIgnoresFilterAndFold() throws {
    let state = try listed([
      agent("A", state: "waiting-permission", minute: 1),
      agent("R", state: "running", minute: 2),
      agent("Q", state: "done", minute: 3),
    ])
    let whole = try #require(header(state.projectTree(collapsed: CollapsedProjects()))).aggregate
    #expect(counts(whole) == [.waiting: 1, .working: 1, .quiet: 1])
    for filter in [ListFilter.needsYou, .working] {
      for memory in [CollapsedProjects(), collapsed("p")] {
        let nodes = state.projectTree(collapsed: memory, filter: filter)
        #expect(header(nodes)?.aggregate == whole, "\(filter)")
      }
    }
  }

  @Test("Waiting over a collapsed project with waiting agents: the header stays, rows hidden, no empty-segment notice")
  func collapsedMemberUnderFilter() throws {
    let state = try listed([
      agent("A", state: "waiting-permission", minute: 1),
      agent("D", state: "waiting-input", minute: 2, extra: seen),
      agent("R", "q", state: "running", minute: 3),
    ])
    let nodes = state.projectTree(collapsed: collapsed("p", "q"), filter: .needsYou)
    #expect(nodes.map(\.id) == [.project("/Users/demo/p")], "q has no member, so no header")
    let card = try #require(header(nodes))
    #expect(card.collapsed && card.shown == 0 && card.total == 2)
    #expect(counts(card.aggregate) == [.waiting: 1, .quiet: 1])
    #expect(state.projectTree(collapsed: collapsed("p", "q"), filter: .unread).map(\.id) == [.emptyFilter],
            "a segment no session belongs to keeps its notice")
  }

  @Test("a selected coordinator thread in a collapsed card stands under its coordinator; every thread counts once")
  func selectedThreadInCollapsedCard() throws {
    var state = try listed([
      agent("C", state: "running", minute: 1, extra: coordinatorRole),
      agent("T", state: "waiting-input", minute: 2, extra: thread("Fix checkout", merge: "ready") + seen),
      agent("S", state: "running", minute: 3, extra: thread("Add search", merge: nil)),
      agent("Z", state: "waiting-input", minute: 4, extra: thread("Old work", merge: "merged") + seen),
    ])
    state.apply(.list(.selected("T")), now: at)
    var expanded = ExpandedCoordinators()
    expanded.set("/Users/demo/p", expanded: true)
    for coordinators in [ExpandedCoordinators(), expanded] {
      let nodes = state.projectTree(collapsed: collapsed("p"), expanded: coordinators)
      #expect(sessionIds(nodes) == ["C", "T"], "the thread stays with its coordinator as context")
      let card = try #require(header(nodes))
      #expect(counts(card.aggregate) == [.waiting: 1, .working: 2, .merged: 1])
      #expect(card.aggregate.sessions == card.total && card.total == 4, "the selected thread counts once")
    }
  }
}
