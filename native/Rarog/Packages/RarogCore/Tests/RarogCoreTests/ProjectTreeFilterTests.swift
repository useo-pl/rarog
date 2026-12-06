import Foundation
import RarogContract
@testable import RarogCore
import Testing

// The list filter as a parameter of the project tree: segment membership and counts, the rows a segment shows, the
// held rows and the selected row, empty segments. Owner: list.

private let at = Date(timeIntervalSince1970: 1_790_000_000)
private let seen = #","seen":true"#
private let background = #","backgroundTasks":[{"id":"t1","kind":"command","command":"pnpm test"}]"#

/// An agent in `/Users/demo/<project>`; `minute` orders agents by age inside a project.
private func agent(_ id: String, _ project: String, state: String, minute: Int, extra: String = "") -> String {
  let created = String(format: "2026-10-03T07:%02d:00.000Z", minute)
  return Frames.summary(
    id, state: state, title: project, createdAt: created, lastActivityAt: "2026-10-03T08:00:00.000Z",
    stateSince: "2026-10-03T08:00:00.000Z", extra: extra)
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

/// A waiting, B running, C unread result, D read result, E error, F done, G unread result with a working background
/// task — all in one project, oldest first.
private func sevenStates(project: String = "p") -> [String] {
  [
    agent("A", project, state: "waiting-permission", minute: 1),
    agent("B", project, state: "running", minute: 2),
    agent("C", project, state: "waiting-input", minute: 3),
    agent("D", project, state: "waiting-input", minute: 4, extra: seen),
    agent("E", project, state: "error", minute: 5),
    agent("F", project, state: "done", minute: 6),
    agent("G", project, state: "waiting-input", minute: 7, extra: background),
  ]
}

private func tree(
  _ state: AppState, _ filter: ListFilter, held: Set<String> = [], collapsed: CollapsedProjects = CollapsedProjects()
) -> [ProjectTreeNode] {
  state.projectTree(collapsed: collapsed, filter: filter, held: held)
}

private func sessionIds(_ nodes: [ProjectTreeNode]) -> [String] {
  nodes.compactMap {
    if case let .session(session) = $0.kind { return session.id }
    return nil
  }
}

@Suite("project tree filter: membership and counts")
struct ProjectTreeFilterCountTests {
  @Test("counts come from the dot's tone over every session")
  func counts() throws {
    let state = try listed(sevenStates())
    #expect(state.listFilterCount(.all) == 7)
    #expect(state.listFilterCount(.needsYou) == 2)
    #expect(state.listFilterCount(.working) == 2)
    #expect(state.listFilterCount(.unread) == 1)
    #expect(state.listFilterMembers(.needsYou) == ["A", "E"], "an unread result belongs to Unread only")
    #expect(state.listFilterMembers(.working) == ["B", "G"], "an unread result with a working task counts as work")
    #expect(state.listFilterMembers(.unread) == ["C"])
  }

  @Test("Unread holds only a fresh result (a pulsing dot): one marked unread by hand is in no segment but All")
  func unreadOnlyFresh() throws {
    let state = try listed([
      agent("C", "p", state: "waiting-input", minute: 1),
      agent("M", "p", state: "waiting-input", minute: 2, extra: #","markedUnseen":true"#),
    ])
    #expect(state.listFilterMembers(.unread) == ["C"])
    #expect(state.listFilterMembers(.needsYou).isEmpty)
    #expect(state.listFilterCount(.all) == 2)
  }

  @Test("a frozen result (the session's source is stale) has a still dot, so it is not in Unread")
  func unreadNotFrozen() throws {
    let state = try listed([
      agent("C", "p", state: "waiting-input", minute: 1),
      agent("S", "p", state: "waiting-input", minute: 2, extra: #","stale":true"#),
    ])
    #expect(state.listFilterMembers(.unread) == ["C"])
    #expect(!state.freshResult(try #require(state.sessions["S"])))
  }

  @Test("counts include sessions in collapsed projects")
  func countsIgnoreCollapse() throws {
    let state = try listed(sevenStates())
    #expect(tree(state, .needsYou, collapsed: collapsed("p")).map(\.id) == [.project("/Users/demo/p")])
    #expect(state.listFilterCount(.needsYou) == 2, "the collapsed card hides the rows, the count keeps them")
  }
}

@Suite("project tree filter: rows")
struct ProjectTreeFilterRowsTests {
  @Test("All gives the same rows as the tree without a filter")
  func allIsUnchanged() throws {
    var state = try listed(sevenStates() + [agent("Q", "q", state: "done", minute: 8, extra: seen)])
    state.apply(.list(.selected("D")), now: at)
    for memory in [CollapsedProjects(), collapsed("p"), collapsed("q"), collapsed("p", "q")] {
      let plain = state.projectTree(collapsed: memory)
      #expect(tree(state, .all, held: ["F", "Q"], collapsed: memory) == plain)
    }
  }

  @Test("a header stands only over a project with a visible row; the order stays")
  func headersOnlyOverShownRows() throws {
    let state = try listed(
      sevenStates()
        + [
          agent("quiet-read", "quiet", state: "waiting-input", minute: 8, extra: seen),
          agent("quiet-done", "quiet", state: "done", minute: 9),
        ])
    let all = state.projectTree(collapsed: CollapsedProjects()).map(\.id)
    let filtered = tree(state, .needsYou).map(\.id)
    #expect(filtered == [.project("/Users/demo/p"), .session("A"), .session("E")])
    #expect(all.filter(filtered.contains) == filtered, "the filter keeps the tree's order")
    let header = try #require(tree(state, .needsYou).first.flatMap {
      if case let .project(header) = $0.kind { return header }
      return nil
    })
    #expect(header.shown == 2 && header.total == 7 && !header.collapsed)
  }

  @Test("the selected row stands under the filter; recently opened rows do not")
  func selectionNotHeldOpen() throws {
    var state = try listed(
      sevenStates()
        + [
          agent("X", "q", state: "waiting-input", minute: 10, extra: seen),
          agent("Y", "q", state: "waiting-input", minute: 11, extra: seen),
          agent("Z", "q", state: "done", minute: 12),
        ])
    state.apply(.list(.selected("D")), now: at)
    #expect(sessionIds(tree(state, .working)) == ["B", "D", "G"])
    for id in ["X", "Y", "Z", "D"] { state.apply(.list(.selected(id)), now: at) }
    #expect(Set(state.heldOpen.keys).isSuperset(of: ["X", "Y", "Z"]))
    #expect(sessionIds(tree(state, .working)) == ["B", "D", "G"])
  }

  @Test("a row that left the segment stands while it is held")
  func heldRowStands() throws {
    var state = try listed(sevenStates())
    #expect(sessionIds(tree(state, .working)) == ["B", "G"])
    play(&state, [try Frames.sessionChanged(agent("B", "p", state: "waiting-input", minute: 2))], at: at)
    #expect(sessionIds(tree(state, .working, held: ["B", "G"])) == ["B", "G"])
    #expect(sessionIds(tree(state, .working)) == ["G"], "a new segment choice starts with an empty held set")
  }

  @Test("an empty segment gives its notice first, then the selected row")
  func emptySegment() throws {
    var state = try listed([
      agent("D", "p", state: "waiting-input", minute: 1, extra: seen),
      agent("F", "p", state: "done", minute: 2),
    ])
    state.apply(.list(.selected("D")), now: at)
    let nodes = tree(state, .unread)
    #expect(nodes.map(\.id) == [.emptyFilter, .project("/Users/demo/p"), .session("D")])
    #expect(nodes.first?.kind == .emptyFilter(.unread))
    state.apply(.list(.selected(nil)), now: at)
    #expect(tree(state, .unread).map(\.id) == [.emptyFilter])
    #expect(tree(state, .all).first?.id == .project("/Users/demo/p"), "All never shows the notice")
  }

  @Test("a held row alone does not fill the segment: the notice stands over it")
  func heldRowUnderNotice() throws {
    let state = try listed([agent("B", "p", state: "waiting-input", minute: 1)])
    #expect(tree(state, .working, held: ["B"]).map(\.id) == [.emptyFilter, .project("/Users/demo/p"), .session("B")])
  }

  @Test("a collapsed project under a segment shows only its selected row; shown counts it")
  func collapsedProject() throws {
    var state = try listed([
      agent("A", "p", state: "waiting-permission", minute: 1),
      agent("B", "p", state: "error", minute: 2),
      agent("D", "p", state: "waiting-input", minute: 3, extra: seen),
    ])
    state.apply(.list(.selected("A")), now: at)
    let nodes = tree(state, .needsYou, collapsed: collapsed("p"))
    #expect(sessionIds(nodes) == ["A"])
    guard case let .project(header) = nodes.first?.kind else {
      Issue.record("no header")
      return
    }
    #expect(header.collapsed && header.shown == 1 && header.total == 3)
  }

  @Test("a thread of a linked worktree that matches the segment stands under the header of its main checkout")
  func worktreeThreadUnderMainCheckout() throws {
    let state = try listed([
      agent("M", "atlas", state: "waiting-input", minute: 1, extra: seen),
      Frames.worktreeSummary("T", project: "atlas", worktree: "fix", state: "waiting-permission",
                             createdAt: "2026-10-03T07:02:00.000Z"),
    ])
    #expect(tree(state, .needsYou).map(\.id) == [.project("/Users/demo/atlas"), .session("T")])
    #expect(tree(state, .needsYou, collapsed: collapsed("atlas")).map(\.id) == [.project("/Users/demo/atlas")],
            "collapsed, the main checkout's header stands for its thread")
  }
}

// MARK: - Active only

private let monitor = #","backgroundTasks":[{"id":"m","kind":"monitor","description":"log"}]"#

private func active(
  _ state: AppState, held: Set<String> = [], collapsed: CollapsedProjects = CollapsedProjects(),
  filter: ListFilter = .all
) -> [ProjectTreeNode] {
  state.projectTree(collapsed: collapsed, filter: filter, held: held, hidesIdle: true)
}

private func openProjects(_ cwds: [String]) throws -> ServerEvent {
  let items = cwds.map { #"{"key":"\#($0)"}"# }.joined(separator: ",")
  return try Frames.decode(#"{"type":"open-projects","projects":[\#(items)]}"#)
}

/// The state with the terminal on and one shell terminal in `/Users/demo/<project>`.
private func withTerminal(_ state: inout AppState, project: String) throws {
  let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"s","termEnabled":true,"capabilities":[]}"#
  state.apply(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))), now: at)
  let entry = #"{"id":"0000000000000001","cwd":"/Users/demo/\#(project)","live":true,"slot":1,"proc":"zsh","#
    + #""role":"shell"}"#
  state.apply(.terminals(.loaded([try JSONDecoder().decode(TerminalListEntry.self, from: Data(entry.utf8))], at: at)),
              now: at)
}

@Suite("project tree: the Active only mode")
struct ProjectTreeActiveOnlyTests {
  @Test("idle is a read result or done without a wait on a background task; the counts cover every session")
  func idleAndCounts() throws {
    let state = try listed(
      sevenStates()
        + [
          agent("H", "p", state: "waiting-input", minute: 8, extra: seen + monitor),
          agent("J", "p", state: "done", minute: 9, extra: monitor),
          agent("M", "p", state: "waiting-input", minute: 10, extra: #","markedUnseen":true"#),
          agent("R", "q", state: "resumable", minute: 11),
        ])
    let idle = Set(state.sessions.values.filter(\.isListIdle).map(\.id))
    #expect(idle == ["D", "F"])
    let hourglass = try #require(state.sessions["H"])
    #expect(hourglass.statusTone == .backgroundWait && hourglass.listRank == 3, "a quiet row the mode keeps")
    #expect(try #require(state.sessions["J"]).listRank == 4)
    #expect(state.listIdleCount == 2)
    #expect(state.listActiveCount == 9)
    #expect(state.listActiveMembers == Set(state.sessions.keys).subtracting(["D", "F"]))
  }

  @Test("idle rows go; a wait on a background task, a hand mark, a result, work, a decision, a failure stay")
  func rows() throws {
    let state = try listed(
      sevenStates()
        + [
          agent("H", "p", state: "waiting-input", minute: 8, extra: seen + monitor),
          agent("J", "p", state: "done", minute: 9, extra: monitor),
          agent("M", "p", state: "waiting-input", minute: 10, extra: #","markedUnseen":true"#),
          agent("R", "p", state: "resumable", minute: 11),
        ])
    #expect(sessionIds(active(state)) == ["A", "B", "C", "E", "G", "H", "J", "M", "R"])
    let header = try #require(active(state).first.flatMap {
      if case let .project(header) = $0.kind { return header }
      return nil
    })
    #expect(header.shown == 9 && header.total == 11)
  }

  @Test("an idle row held or selected stands until the gesture")
  func heldAndSelected() throws {
    var state = try listed(sevenStates())
    #expect(sessionIds(active(state, held: ["D"])) == ["A", "B", "C", "D", "E", "G"])
    state.apply(.list(.selected("F")), now: at)
    #expect(sessionIds(active(state)) == ["A", "B", "C", "E", "F", "G"])
  }

  @Test("a project with idle sessions only goes with its header; a card without sessions stays")
  func idleProjectAndEmptyCard() throws {
    var state = try listed(
      sevenStates()
        + [
          agent("q1", "q", state: "waiting-input", minute: 8, extra: seen),
          agent("q2", "q", state: "done", minute: 9),
        ])
    play(&state, [try openProjects(["/Users/demo/empty"])], at: at)
    let ids = active(state).map(\.id)
    #expect(!ids.contains(.project("/Users/demo/q")))
    #expect(ids.contains(.project("/Users/demo/empty")), "a card without sessions stands as under All")
  }

  @Test("a project with a terminal keeps its header with idle sessions only")
  func terminalProject() throws {
    var state = try listed([
      agent("q1", "q", state: "waiting-input", minute: 1, extra: seen),
      agent("B", "p", state: "running", minute: 2),
    ])
    try withTerminal(&state, project: "q")
    #expect(active(state).map(\.id) == [.project("/Users/demo/p"), .session("B"), .project("/Users/demo/q")])
  }

  @Test("a collapsed project with an active session stands as its header with the aggregate of all its agents")
  func collapsedProject() throws {
    let state = try listed(sevenStates() + [agent("q1", "q", state: "done", minute: 8)])
    let nodes = active(state, collapsed: collapsed("p", "q"))
    #expect(nodes.map(\.id) == [.project("/Users/demo/p")])
    guard case let .project(header) = nodes.first?.kind else {
      Issue.record("no header")
      return
    }
    #expect(header.collapsed && header.shown == 0 && header.aggregate == ProjectCardAggregate(header.group.sessions))
  }

  @Test("no active session and no card: the mode's sentence alone")
  func emptyMode() throws {
    var state = try listed([
      agent("D", "p", state: "waiting-input", minute: 1, extra: seen),
      agent("F", "p", state: "done", minute: 2),
    ])
    let nodes = active(state)
    #expect(nodes.map(\.id) == [.emptyFilter])
    #expect(nodes.first?.kind == .emptyFilter(.all))
    state.apply(.list(.selected("D")), now: at)
    #expect(active(state).map(\.id) == [.project("/Users/demo/p"), .session("D")], "a standing row is a card")
    #expect(try listed([]).projectTree(collapsed: CollapsedProjects(), hidesIdle: true).isEmpty, "nothing hidden")
  }

  @Test("another segment and the mode off give the rows of today")
  func otherSegmentsUnchanged() throws {
    var state = try listed(sevenStates() + [agent("q1", "q", state: "done", minute: 8, extra: seen)])
    state.apply(.list(.selected("D")), now: at)
    for memory in [CollapsedProjects(), collapsed("p"), collapsed("q")] {
      for filter in ListFilter.allCases where filter != .all {
        #expect(active(state, held: ["F"], collapsed: memory, filter: filter) == tree(state, filter, held: ["F"],
                                                                                   collapsed: memory))
      }
      #expect(state.projectTree(collapsed: memory, held: ["F"]) == state.projectTree(collapsed: memory))
    }
  }
}
