import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The coordinator element and its threads on the tree rows, and the role tag of the session header.
@Suite("coordinator element: chevron, folded dot and dots line, thread rows, header tag")
@MainActor
struct CoordinatorRowModelTests {
  static let project = "/Users/demo/Projects/willow"

  /// willow: coordinator C (idle, read) with a thread waiting on a permission (A) and a ready one (B), oldest first.
  static func state(threads: Bool = true, ready: Bool = true) -> AppState {
    var sessions = [
      Sample.session(
        id: "C", label: "Coordinator", state: "waiting-input",
        extra: #""seen":true,"coordination":{"role":"coordinator","threads":2}"#, createdAgo: 900, stateAgo: 240),
    ]
    if threads {
      sessions.append(Sample.session(
        id: "A", label: "Rate limits", state: "waiting-permission",
        extra: #""coordination":{"role":"thread","name":"Rate limits","coordinatorId":"C"}"#, worktree: "a",
        createdAgo: 800))
      let merge = ready ? #","merge":{"state":"ready","commits":3,"files":6,"since":"\#(Sample.iso(60))"}"# : ""
      sessions.append(Sample.session(
        id: "B", label: "Fix checkout", state: "waiting-input",
        extra: #""seen":true,"coordination":{"role":"thread","name":"Fix checkout","coordinatorId":"C"\#(merge)}"#,
        worktree: "b", createdAgo: 700, stateAgo: 360))
    }
    var state = AppState(clientBuild: 1)
    for session in sessions { state.sessions[session.id] = session }
    state.sessionsLoaded = true
    return state
  }

  static func rows(
    _ state: AppState, collapsed: Bool = false, expanded: Bool = false, filter: ListFilter = .all
  ) -> [ProjectTreeRow] {
    var collapsedProjects = CollapsedProjects()
    if collapsed { collapsedProjects.set([project], collapsed: true) }
    var coordinators = ExpandedCoordinators()
    if expanded { coordinators.set(project, expanded: true) }
    return state.projectTreeRows(
      collapsed: collapsedProjects, openCwd: nil, jumpCwd: nil, filter: filter, expanded: coordinators
    ).coordinated(state, expanded: coordinators)
  }

  static func row(_ rows: [ProjectTreeRow], _ id: String) -> SessionRowModel? {
    for row in rows { if case let .session(model) = row, model.id == id { return model } }
    return nil
  }

  @Test("a collapsed coordinator: chevron to show its threads, the group's dot and the line of state dots")
  func foldedCoordinator() throws {
    let rows = Self.rows(Self.state())
    #expect(rows.compactMap(\.sessionId) == ["C"], "the threads fold under the coordinator")
    let row = try #require(Self.row(rows, "C"))
    let coordinator = try #require(row.coordinator)
    let chevron = try #require(coordinator.chevron, "a coordinator with threads has a chevron")
    #expect(!chevron.expanded)
    #expect(chevron.label == UICopy.coordinationChevronShow(2))
    #expect(chevron.value == UICopy.disclosureCollapsed)
    #expect(coordinator.projectCwd == Self.project, "the chevron keeps the state for the project key")
    #expect(row.dotTone == .waiting, "the folded dot carries the most urgent state of the group")
    #expect(row.status.tone == .quiet, "the coordinator's own state stays its own")
    #expect(coordinator.groups == [CoordinationDotCount(group: .waiting, count: 2)])
    #expect(coordinator.dotsSpoken == UICopy.coordinationDotsWaiting(2), "the dots line is one label")
    let line = row.statusLine(now: Sample.now)
    #expect(line.hasSuffix(UICopy.list(["", UICopy.coordinationThreadCount(2)], .dot)), "\(line)")
    let spoken = row.spoken(now: Sample.now)
    #expect(spoken.contains(UICopy.coordinationThreadCount(2)) && spoken.contains(UICopy.coordinationDotsWaiting(2)))
  }

  @Test("an expanded coordinator: chevron to hide, its own dot, no dots line, threads on branches ├ └")
  func expandedCoordinator() throws {
    let rows = Self.rows(Self.state(), expanded: true)
    #expect(rows.compactMap(\.sessionId) == ["C", "A", "B"])
    let row = try #require(Self.row(rows, "C"))
    let chevron = try #require(row.coordinator?.chevron)
    #expect(chevron.expanded)
    #expect(chevron.label == UICopy.coordinationChevronHide)
    #expect(chevron.value == UICopy.disclosureExpanded)
    #expect(row.dotTone == row.status.tone)
    #expect(row.coordinator?.groups.isEmpty == true)
    #expect(Self.row(rows, "A")?.coordination == .thread(last: false))
    #expect(Self.row(rows, "B")?.coordination == .thread(last: true))
  }

  @Test("a coordinator without threads: no chevron, no dots line, no thread count")
  func coordinatorWithoutThreads() throws {
    let rows = Self.rows(Self.state(threads: false))
    let row = try #require(Self.row(rows, "C"))
    let coordinator = try #require(row.coordinator, "still the coordinator element (its role glyph)")
    #expect(coordinator.chevron == nil)
    #expect(coordinator.groups.isEmpty)
    #expect(row.dotTone == row.status.tone)
    #expect(!row.statusLine(now: Sample.now).contains(UICopy.coordinationThreadCount(0)))
  }

  @Test("a collapsed project: the selected coordinator row alone with the group's dot and the dots line, no chevron")
  func collapsedProject() throws {
    var state = Self.state()
    state.apply(.list(.selected("C")), now: Sample.now)
    let rows = Self.rows(state, collapsed: true, expanded: true)
    #expect(rows.compactMap(\.sessionId) == ["C"], "the threads fold also with the coordinator expanded")
    let coordinator = try #require(Self.row(rows, "C")?.coordinator)
    #expect(coordinator.chevron == nil, "the project's chevron unfolds them")
    #expect(coordinator.folded)
    #expect(coordinator.groups == [CoordinationDotCount(group: .waiting, count: 2)])
    #expect(Self.row(rows, "C")?.dotTone == .waiting)
  }

  @Test("a filter segment under a collapsed coordinator: the matching thread on the last branch")
  func filteredThread() throws {
    let rows = Self.rows(Self.state(ready: false), filter: .needsYou)
    #expect(rows.compactMap(\.sessionId) == ["C", "A"])
    #expect(Self.row(rows, "A")?.coordination == .thread(last: true))
    #expect(Self.row(rows, "C")?.coordinator?.chevron?.expanded == false, "the chevron says the preference")
  }

  @Test("a thread row: the state word alone, the merge state's word, no clock for the eye or the ear")
  func threadRow() throws {
    let rows = Self.rows(Self.state(), expanded: true)
    let ready = try #require(Self.row(rows, "B"))
    #expect(ready.status.text == UICopy.coordinationStateReadyToMerge)
    #expect(ready.dotTone == .waiting)
    #expect(ready.statusLine(now: Sample.now) == UICopy.coordinationStateReadyToMerge)
    #expect(ready.spoken(now: Sample.now)
      == UICopy.list([ready.project, ready.label, UICopy.coordinationStateReadyToMerge], .comma))
    let waiting = try #require(Self.row(rows, "A"))
    #expect(waiting.statusLine(now: Sample.now) == waiting.status.text)
    #expect(waiting.isThread)
  }

  @Test("merging and merged threads say their merge word")
  func mergeWords() {
    for (wire, word) in [("merging", UICopy.coordinationStateMerging), ("merged", UICopy.coordinationStateMerged)] {
      let merge = #"{"state":"\#(wire)","commits":1,"files":1,"since":"\#(Sample.iso(5))"}}"#
      let session = Sample.session(
        id: "T", state: "waiting-input",
        extra: #""coordination":{"role":"thread","name":"T","merge":"# + merge)
      #expect(RowStatus(session).text == word, "\(wire)")
    }
  }

  @Test("header tag: coordinator with its thread count, coordinator alone, thread, none for an ordinary session")
  func headerTag() {
    let state = Self.state()
    #expect(CoordinationHeaderTag.text(state, sessionId: "C")
      == UICopy.list([UICopy.coordinationTagCoordinator, UICopy.coordinationThreadCount(2)], .dot))
    #expect(CoordinationHeaderTag.text(Self.state(threads: false), sessionId: "C") == UICopy.coordinationTagCoordinator)
    #expect(CoordinationHeaderTag.text(state, sessionId: "A") == UICopy.coordinationTagThread)
    var plain = state
    plain.sessions["P"] = Sample.session(id: "P")
    #expect(CoordinationHeaderTag.text(plain, sessionId: "P") == nil)
    #expect(CoordinationHeaderTag.text(plain, sessionId: "missing") == nil)
  }
}
