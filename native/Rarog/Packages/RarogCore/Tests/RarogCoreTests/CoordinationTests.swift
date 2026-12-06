import Foundation
import RarogContract
@testable import RarogCore
import RarogTransport
import Testing

// A coordinator's threads in the core: the merge state of a thread sets its dot, list rank, filter segment and tile
// counters; the coordinator row stands above its threads in the project tree. Owner: coordination.

private let at = Date(timeIntervalSince1970: 1_790_000_000)
private let seen = #","seen":true"#

/// The `coordination` field of a thread of coordinator `C` (`nil` = no live coordinator) with a merge `state`.
private func thread(
  _ name: String = "Fix checkout", merge: String?, coordinator: String? = "C",
  since: String = "2026-10-03T08:00:00.000Z"
) -> String {
  let coordinatorField = coordinator.map { #","coordinatorId":"\#($0)""# } ?? ""
  let mergeField = merge.map { #","merge":{"state":"\#($0)","commits":3,"files":6,"since":"\#(since)"}"# } ?? ""
  return #","coordination":{"role":"thread","name":"\#(name)"\#(coordinatorField)\#(mergeField)}"#
}

private let coordinatorRole = #","coordination":{"role":"coordinator","threads":2}"#

/// A session in `/Users/demo/<project>`; `minute` orders sessions by age inside a project.
private func agent(_ id: String, _ project: String = "atlas", state: String, minute: Int, extra: String = "") -> String {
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

/// The suites of this file, under one name for the test filter.
enum CoordinationTests {}

private func sessionIds(_ nodes: [ProjectTreeNode]) -> [String] {
  nodes.compactMap {
    if case let .session(session) = $0.kind { return session.id }
    return nil
  }
}

extension CoordinationTests {
  @Suite("coordination: a thread's merge state in the dot, the rank and the filter segments")
  struct Tone {
    @Test("ready waits for the owner: amber dot, decision rank, Needs You, also on a read or an unread result")
    func ready() throws {
      let state = try listed([
        agent("R", state: "waiting-input", minute: 1, extra: thread(merge: "ready") + seen),
        agent("U", state: "waiting-input", minute: 2, extra: thread("Add search", merge: "ready")),
      ])
      for id in ["R", "U"] {
        let session = try #require(state.sessions[id])
        #expect(session.statusTone == .waiting, "\(id)")
        #expect(session.listRank == 0, "\(id)")
        #expect(state.listFilterContains(.needsYou, session), "\(id)")
        #expect(!state.listFilterContains(.unread, session) && !state.listFilterContains(.working, session), "\(id)")
      }
    }

    @Test("merging is the coordinator's work: green dot, work rank, Working")
    func merging() throws {
      let state = try listed([agent("M", state: "waiting-input", minute: 1, extra: thread(merge: "merging") + seen)])
      let session = try #require(state.sessions["M"])
      #expect(session.statusTone == .working)
      #expect(session.listRank == 2)
      #expect(state.listFilterMembers(.working) == ["M"])
      #expect(state.listFilterMembers(.needsYou).isEmpty)
    }

    @Test("merged is quiet: a fresh merge is no unread result, so the thread is in All only")
    func merged() throws {
      let state = try listed([agent("D", state: "waiting-input", minute: 1, extra: thread(merge: "merged"))])
      let session = try #require(state.sessions["D"])
      #expect(session.statusTone == .quiet)
      #expect(session.listRank > 2)
      #expect(!state.freshResult(session))
      for filter in [ListFilter.needsYou, .working, .unread] {
        #expect(!state.listFilterContains(filter, session), "\(filter)")
      }
      #expect(state.listFilterContains(.all, session))
    }

    @Test("a thread without a merge state keeps the session's own tone")
    func noMerge() throws {
      let state = try listed([agent("T", state: "waiting-input", minute: 1, extra: thread(merge: nil))])
      #expect(state.sessions["T"]?.statusTone == .unread)
      #expect(state.listFilterMembers(.unread) == ["T"])
    }

    @Test("a collapsed project hides a ready thread; under Needs You its header stands for it, not for a merged one")
    func collapsedProject() throws {
      let ready = agent("R", state: "waiting-input", minute: 1, extra: thread(merge: "ready") + seen)
      let merged = agent("D", state: "waiting-input", minute: 2, extra: thread("Add search", merge: "merged"))
      var collapsed = CollapsedProjects()
      collapsed.set(["/Users/demo/atlas"], collapsed: true)
      let state = try listed([ready, merged])
      #expect(state.projectTree(collapsed: collapsed, filter: .needsYou).map(\.id) == [.project("/Users/demo/atlas")])
      #expect(sessionIds(state.projectTree(collapsed: collapsed)).isEmpty)
      #expect(try listed([merged]).projectTree(collapsed: collapsed, filter: .needsYou).map(\.id) == [.emptyFilter])
    }

    @Test("a merged thread read later stays hidden in a collapsed project: its unread result is not held")
    func mergedReadStaysHidden() throws {
      var state = try listed([
        agent("D", state: "waiting-input", minute: 1, extra: thread("Add search", merge: "merged")),
      ])
      play(&state, [try Frames.sessionChanged(
        agent("D", state: "waiting-input", minute: 1, extra: thread("Add search", merge: "merged") + seen))])
      var collapsed = CollapsedProjects()
      collapsed.set(["/Users/demo/atlas"], collapsed: true)
      #expect(sessionIds(state.projectTree(collapsed: collapsed)).isEmpty)
    }
  }
}

extension CoordinationTests {
  @Suite("coordination: the coordinator row above its threads in the project tree")
  struct Tree {
    /// Thread T (oldest), an ordinary session O, coordinator C (younger than its thread), thread S of C, and thread X
    /// whose coordinator is gone.
    private func project() throws -> AppState {
      try listed([
        agent("T", state: "waiting-input", minute: 1, extra: thread(merge: "ready") + seen),
        agent("O", state: "waiting-input", minute: 2, extra: seen),
        agent("C", state: "waiting-input", minute: 3, extra: coordinatorRole + seen),
        agent("S", state: "running", minute: 4, extra: thread("Add search", merge: nil)),
        agent("X", state: "waiting-input", minute: 5, extra: thread("Old work", merge: nil, coordinator: nil) + seen),
      ])
    }

    @Test("unfiltered: the coordinator at its own age, its threads right under it; other rows keep their age order")
    func allOrder() throws {
      var expanded = ExpandedCoordinators()
      expanded.set("/Users/demo/atlas", expanded: true)
      let nodes = try project().projectTree(collapsed: CollapsedProjects(), expanded: expanded)
      #expect(sessionIds(nodes) == ["O", "C", "T", "S", "X"])
    }

    @Test("Needs You with a ready thread: the coordinator row stands above it although it is not in the segment")
    func needsYouContext() throws {
      let state = try project()
      let nodes = state.projectTree(collapsed: CollapsedProjects(), filter: .needsYou)
      #expect(sessionIds(nodes) == ["C", "T"])
      guard case let .project(header) = nodes.first?.kind else {
        Issue.record("the tree does not start with the project header")
        return
      }
      #expect(header.shown == 2)
    }

    @Test("Working: the running thread keeps its coordinator above it")
    func workingContext() throws {
      #expect(sessionIds(try project().projectTree(collapsed: CollapsedProjects(), filter: .working)) == ["C", "S"])
    }

    @Test("a context row is no member: a thread held after it left the segment still gets the empty-segment notice")
    func contextIsNoMember() throws {
      let state = try project()
      let nodes = state.projectTree(collapsed: CollapsedProjects(), filter: .unread, held: ["S"])
      #expect(nodes.first?.id == .emptyFilter)
      #expect(sessionIds(nodes) == ["C", "S"])
    }
  }
}

extension CoordinationTests {
  @Suite("coordination: threads folded under a collapsed coordinator")
  struct Fold {
    private static let atlas = "/Users/demo/atlas"

    /// Idle coordinator C (oldest), its threads T (ready on a read result), S (running), U (unread result) and Z
    /// (merged), then an ordinary idle session O.
    private func project(coordinator: Bool = true) throws -> AppState {
      try listed((coordinator ? [agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen)] : []) + [
        agent("T", state: "waiting-input", minute: 2, extra: thread(merge: "ready") + seen),
        agent("S", state: "running", minute: 3, extra: thread("Add search", merge: nil)),
        agent("U", state: "waiting-input", minute: 4, extra: thread("Fix login", merge: nil)),
        agent("Z", state: "waiting-input", minute: 5, extra: thread("Old work", merge: "merged") + seen),
        agent("O", state: "waiting-input", minute: 6, extra: seen),
      ])
    }

    private func expanded(_ on: Bool = true) -> ExpandedCoordinators {
      var expanded = ExpandedCoordinators()
      expanded.set(Self.atlas, expanded: on)
      return expanded
    }

    private func collapsedProject() -> CollapsedProjects {
      var collapsed = CollapsedProjects()
      collapsed.set([Self.atlas], collapsed: true)
      return collapsed
    }

    @Test("a coordinator outside the expanded set stands collapsed: its threads fold under its row, the tabs keep them")
    func collapsedByDefault() throws {
      let state = try project()
      #expect(sessionIds(state.projectTree(collapsed: CollapsedProjects())) == ["C", "O"])
      #expect(sessionIds(state.projectTree(collapsed: CollapsedProjects(), expanded: expanded()))
        == ["C", "T", "S", "U", "Z", "O"])
      #expect(state.projectTabs(Self.atlas).map(\.id) == ["C", "T", "S", "U", "Z", "O"])
    }

    @Test("collapsed under Needs You, Working and Unread: the segment's threads stand under the coordinator row")
    func segmentsShowFoldedThreads() throws {
      let state = try project()
      #expect(sessionIds(state.projectTree(collapsed: CollapsedProjects())) == ["C", "O"])
      #expect(sessionIds(state.projectTree(collapsed: CollapsedProjects(), filter: .needsYou)) == ["C", "T"])
      #expect(sessionIds(state.projectTree(collapsed: CollapsedProjects(), filter: .working)) == ["C", "S"])
      #expect(sessionIds(state.projectTree(collapsed: CollapsedProjects(), filter: .unread)) == ["C", "U"])
    }

    @Test("a thread opened from a push or the Inbox, then held open, stands under the collapsed coordinator")
    func selectedAndHeldThread() throws {
      var state = try project()
      state.apply(.list(.selected("Z")), now: at)
      #expect(sessionIds(state.projectTree(collapsed: CollapsedProjects())) == ["C", "Z", "O"])
      state.apply(.list(.selected("O")), now: at)
      #expect(sessionIds(state.projectTree(collapsed: CollapsedProjects())) == ["C", "Z", "O"], "held open")
    }

    @Test("a collapsed project hides the coordinator with its threads, whatever the expansion")
    func collapsedProjectFoldsThreads() throws {
      let state = try project()
      for coordinator in [expanded(), expanded(false)] {
        #expect(sessionIds(state.projectTree(collapsed: collapsedProject(), expanded: coordinator)).isEmpty)
      }
    }

    @Test("in a collapsed project a selected thread keeps its idle coordinator row above it, under any segment")
    func collapsedProjectKeepsContext() throws {
      var state = try project()
      state.apply(.list(.selected("Z")), now: at)
      for filter in ListFilter.allCases {
        for coordinator in [expanded(), expanded(false)] {
          let nodes = state.projectTree(collapsed: collapsedProject(), filter: filter, expanded: coordinator)
          #expect(sessionIds(nodes) == ["C", "Z"], "\(filter)")
        }
      }
    }

    @Test("a closed coordinator: its threads stand as ordinary rows in their own places")
    func closedCoordinator() throws {
      let state = try project(coordinator: false)
      #expect(sessionIds(state.projectTree(collapsed: CollapsedProjects())) == ["T", "S", "U", "Z", "O"])
    }
  }

  @Suite("coordination: the coordinator and its threads in the Active only mode")
  struct ActiveOnly {
    private static let atlas = "/Users/demo/atlas"

    private func expanded() -> ExpandedCoordinators {
      var expanded = ExpandedCoordinators()
      expanded.set(Self.atlas, expanded: true)
      return expanded
    }

    private func tree(
      _ state: AppState, held: Set<String> = [], expanded: ExpandedCoordinators = ExpandedCoordinators()
    ) -> [String] {
      sessionIds(state.projectTree(collapsed: CollapsedProjects(), held: held, expanded: expanded, hidesIdle: true))
    }

    @Test("collapsed, the coordinator is one row while it or a thread is active; expanded, a merged thread goes")
    func activeThread() throws {
      // Idle coordinator C; threads T (ready), S (running), Z (merged), Y (read result); an idle session O.
      let state = try listed([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen),
        agent("T", state: "waiting-input", minute: 2, extra: thread(merge: "ready") + seen),
        agent("S", state: "running", minute: 3, extra: thread("Add search", merge: nil)),
        agent("Z", state: "waiting-input", minute: 4, extra: thread("Old work", merge: "merged") + seen),
        agent("Y", state: "waiting-input", minute: 5, extra: thread("Docs", merge: nil) + seen),
        agent("O", state: "waiting-input", minute: 6, extra: seen),
      ])
      #expect(try #require(state.sessions["Z"]).isListIdle, "a merged thread is idle")
      #expect(tree(state) == ["C"])
      #expect(tree(state, expanded: expanded()) == ["C", "T", "S"], "the idle coordinator stands as context")
    }

    @Test("a coordinator and threads all idle go with the project; a held thread keeps its coordinator")
    func allIdle() throws {
      let state = try listed([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen),
        agent("Z", state: "waiting-input", minute: 2, extra: thread("Old work", merge: "merged") + seen),
        agent("Y", state: "waiting-input", minute: 3, extra: thread("Docs", merge: nil) + seen),
      ])
      #expect(tree(state).isEmpty)
      #expect(tree(state, held: ["Y"]) == ["C"], "collapsed, the held thread stays folded under its coordinator")
      #expect(tree(state, held: ["Y"], expanded: expanded()) == ["C", "Y"])
    }

    @Test("an active coordinator with idle threads stands alone, collapsed or expanded")
    func activeCoordinator() throws {
      let state = try listed([
        agent("C", state: "running", minute: 1, extra: coordinatorRole),
        agent("Y", state: "waiting-input", minute: 2, extra: thread("Docs", merge: nil) + seen),
      ])
      #expect(tree(state) == ["C"])
      #expect(tree(state, expanded: expanded()) == ["C"])
    }
  }

  @Suite("coordination: the dot and the line of state dots of a collapsed coordinator")
  struct Aggregate {
    @Test("1 error, 2 dialogs, 1 ready, 1 merging, 1 merged: failed 1, waiting 3, working 1, idle 1; the dot is failed")
    func groups() throws {
      let state = try listed([
        agent("C", state: "running", minute: 1, extra: coordinatorRole),
        agent("E", state: "error", minute: 2, extra: thread("a", merge: nil)),
        agent("P", state: "waiting-permission", minute: 3, extra: thread("b", merge: nil)),
        agent("Q", state: "waiting-question", minute: 4, extra: thread("c", merge: nil)),
        agent("R", state: "waiting-input", minute: 5, extra: thread("d", merge: "ready") + seen),
        agent("M", state: "waiting-input", minute: 6, extra: thread("e", merge: "merging") + seen),
        agent("D", state: "waiting-input", minute: 7, extra: thread("f", merge: "merged") + seen),
        agent("O", state: "error", minute: 8),
      ])
      let aggregate = try #require(state.coordinatorAggregate("C"))
      #expect(aggregate.groups == [
        CoordinationDotCount(group: .failed, count: 1), CoordinationDotCount(group: .waiting, count: 3),
        CoordinationDotCount(group: .working, count: 1), CoordinationDotCount(group: .quiet, count: 1),
      ])
      #expect(aggregate.tone == .failed)
      #expect(aggregate.threads == 6)
    }

    @Test("the coordinator's own tone sets the dot but stands on no line; a thread elsewhere is not counted")
    func coordinatorTone() throws {
      let state = try listed([
        agent("C", state: "waiting-permission", minute: 1, extra: coordinatorRole),
        agent("T", state: "waiting-input", minute: 2, extra: thread(merge: nil) + seen),
        agent("W", "willow", state: "error", minute: 3, extra: thread("Elsewhere", merge: nil)),
      ])
      let aggregate = try #require(state.coordinatorAggregate("C"))
      #expect(aggregate.tone == .waiting)
      #expect(aggregate.groups == [CoordinationDotCount(group: .quiet, count: 1)])
      #expect(state.coordinatorAggregate("T") == nil)
    }

    @Test("groups stand in the order of the project tone's urgency; a wait on a background task counts as work")
    func groupOrder() {
      let urgency = CoordinationDotGroup.allCases.map { ProjectGroup.urgency($0.tone) }
      #expect(urgency == urgency.sorted())
      #expect(CoordinationDotGroup(.backgroundWait) == .working)
    }
  }
}

extension CoordinationTests {
  @Suite("coordination: tile counters and tap target by the thread's merge state")
  struct Tile {
    @Test("ready on an unread result counts as waiting, not finished, and is the waiting tap target")
    func readyWaits() throws {
      let state = try listed([
        agent("A", state: "running", minute: 1),
        agent("R", state: "waiting-input", minute: 2, extra: thread(merge: "ready")),
      ])
      let tile = LiveActivityInput.aggregate(Array(state.sessions.values), now: at)
      #expect(tile.waiting == 1 && tile.working == 1 && tile.finished == 0)
      #expect(state.firstSession(.waiting)?.id == "R")
      #expect(state.firstSession(.finished) == nil)
    }

    @Test("merging counts as working only; merged counts nowhere")
    func mergingAndMerged() throws {
      let state = try listed([
        agent("M", state: "waiting-input", minute: 1, extra: thread(merge: "merging")),
        agent("D", state: "waiting-input", minute: 2, extra: thread("Add search", merge: "merged")),
      ])
      let tile = LiveActivityInput.aggregate(Array(state.sessions.values), now: at)
      #expect(tile.waiting == 0 && tile.working == 1 && tile.finished == 0)
      #expect(state.firstSession(.working)?.id == "M")
    }

    @Test("a frame that changes only `coordination` recounts the app's tile write, stamped by the merge moment")
    func coordinationOnlyChange() throws {
      var app = AppState(clientBuild: 1)
      app.apply(.loggedIn, now: at)
      let plain = agent("R", state: "waiting-input", minute: 1)
      play(&app, [try Frames.snapshot([plain])])
      let before = try #require(app.liveActivityWrite(now: at))
      #expect(before.counts == LiveActivityCounts(
        LiveActivityContentState(waiting: 0, working: 0, finished: 1, updatedEpoch: 0)))

      let ready = agent("R", state: "waiting-input", minute: 1, extra: thread(merge: "ready", since: "2026-10-03T08:04:00.000Z"))
      play(&app, [try Frames.sessionChanged(ready)])
      let after = try #require(app.liveActivityWrite(now: at))
      #expect(after.counts == LiveActivityCounts(
        LiveActivityContentState(waiting: 1, working: 0, finished: 0, updatedEpoch: 0)))
      #expect(after.asOf == ISOTime.parse("2026-10-03T08:03:59.000Z"), "the write is newer than the push for the old state")
    }
  }
}

extension CoordinationTests {
  @Suite("coordination: the Merge prompt and the server capability")
  struct MergeAndCapability {
    @Test("Merge of a ready thread: `Merge: <name>` to its coordinator, from the thread name, not the label")
    func mergeRequest() throws {
      let state = try listed([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen),
        Frames.summary(
          "R", state: "waiting-input", title: "atlas", label: "[A] Checkout bug", extra: thread(merge: "ready")),
      ])
      #expect(state.mergeRequest(forThread: "R") == ThreadMergeRequest(coordinatorId: "C", name: "Fix checkout"))
      #expect(state.mergeRequest(forThread: "R")?.prompt == "Merge: Fix checkout")
    }

    @Test("no Merge for a thread that is not ready, has no live coordinator, or for an ordinary session")
    func noMergeRequest() throws {
      let state = try listed([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen),
        agent("M", state: "waiting-input", minute: 2, extra: thread("A", merge: "merging")),
        agent("D", state: "waiting-input", minute: 3, extra: thread("B", merge: "merged")),
        agent("G", state: "waiting-input", minute: 4, extra: thread("E", merge: "ready", coordinator: "gone")),
        agent("N", state: "waiting-input", minute: 5, extra: thread("F", merge: "ready", coordinator: nil)),
        agent("O", state: "waiting-input", minute: 6),
      ])
      for id in ["M", "D", "G", "N", "O", "C"] {
        #expect(state.mergeRequest(forThread: id) == nil, "\(id)")
      }
    }

    @Test("a server without `coordination`: no coordinator switch and no branch changes; with it only a thread has them")
    func capability() throws {
      var state = try listed([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen),
        agent("T", state: "running", minute: 2, extra: thread(merge: nil)),
      ])
      #expect(!state.coordinationAvailable && !state.branchDiffAvailable("T"), "no version probe yet")
      state.apply(.versionProbed(try serverVersion(["inbox", "files"])), now: at)
      #expect(!state.coordinationAvailable && !state.branchDiffAvailable("T"))
      state.apply(.versionProbed(try serverVersion(["coordination"])), now: at)
      #expect(state.coordinationAvailable && state.branchDiffAvailable("T"))
      #expect(!state.branchDiffAvailable("C") && !state.branchDiffAvailable("unknown"))
    }
  }
}

extension CoordinationTests {
  @MainActor
  @Suite("coordination: store actions for Merge and the branch diff")
  struct Store {
    private func loggedIn(_ sessions: [String]) async -> (RarogStore, FakeTransport) {
      let (store, transport) = makeStore()
      await store.start()
      await until("online") { store.state.global == .online }
      transport.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s"}"#)
      transport.push(.global, json: #"""
        {"type":"sessions-snapshot","sessions":[\#(sessions.joined(separator: ","))],
        "herdrStatus":{"available":true,"agentCount":2,"readOnly":false,"canLaunch":true}}
        """#)
      await until("list") { store.state.sessionsLoaded && store.state.compat == .ok }
      return (store, transport)
    }

    private func readyThread() -> String {
      Frames.summary(
        "R", state: "waiting-input", title: "atlas", label: "[A] Checkout bug", extra: thread(merge: "ready"))
    }

    @Test("Merge sends `Merge: <name>` to the coordinator, also when the thread's label differs from its name")
    func merge() async throws {
      let (store, transport) = await loggedIn([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen), readyThread(),
      ])
      guard case .accepted = try #require(await store.mergeThread("R")) else {
        Issue.record("the Merge prompt was not accepted")
        return
      }
      let sent = transport.read(\.messages).map { "\($0.sessionId): \($0.body.text)" }
      #expect(sent == ["C: Merge: Fix checkout"])
    }

    @Test("a coordinator on a permission refuses Merge like its message field; a thread without Merge sends nothing")
    func blocked() async throws {
      let (store, transport) = await loggedIn([
        agent("C", state: "waiting-permission", minute: 1, extra: coordinatorRole),
        readyThread(),
        agent("M", state: "waiting-input", minute: 3, extra: thread("Add search", merge: "merging")),
      ])
      #expect(await store.mergeThread("R") == .blocked(.decisionPending))
      #expect(await store.mergeThread("M") == nil)
      #expect(transport.read(\.messages).isEmpty)
    }

    /// Catches a second Merge prompt after a lost reply: the coordinator's CLI queue took the first one, the reply never
    /// came back, and the next tap made a new message with a new `clientMessageId`, so the server ran both.
    @Test("a Merge whose reply was lost goes again as the same entry; while the server holds it Merge sends nothing")
    func unconfirmedMergeGoesAgainAsTheSameEntry() async throws {
      let (store, transport) = await loggedIn([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen), readyThread(),
      ])
      transport.set { $0.sendResult = .timedOut }
      guard case let .unconfirmed(id)? = await store.mergeThread("R") else {
        Issue.record("a lost reply leaves the Merge Not confirmed")
        return
      }
      transport.set {
        $0.sendResult = nil
        $0.replyQueued = true
      }
      guard case .accepted(id)? = await store.mergeThread("R") else {
        Issue.record("the second tap sends the same entry again")
        return
      }
      #expect(await store.mergeThread("R") == .ignored, "the server holds the prompt: nothing more goes out")
      let ids = transport.read(\.messages).map(\.body.clientMessageId)
      #expect(ids == [id.uuidString.lowercased(), id.uuidString.lowercased()])
      #expect(store.state.outbox.map(\.id) == [id])
    }

    /// Catches a Merge bound past its card: the coordinator's stream is closed, so the accepted prompt waits for an
    /// echo that cannot come, and a thread ready again (the coordinator stopped without merging) would stay blocked.
    @Test("the server took the Merge: in flight until the thread is ready again, then Merge sends a new prompt")
    func newReadyCardSendsANewPrompt() async throws {
      let (store, transport) = await loggedIn([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen), readyThread(),
      ])
      guard case let .accepted(first)? = await store.mergeThread("R") else {
        Issue.record("the Merge prompt was not accepted")
        return
      }
      #expect(store.state.mergeInFlight(forThread: "R"))
      #expect(await store.mergeThread("R") == .ignored)
      let again = "2026-10-03T08:30:00.000Z"
      transport.push(.global, json: #"""
        {"type":"session-changed","session":\#(Frames.summary(
          "R", state: "waiting-input", title: "atlas", label: "[A] Checkout bug", stateSince: again,
          extra: thread(merge: "ready", since: again)))}
        """#)
      await until("ready again") { !store.state.mergeInFlight(forThread: "R") }
      guard case let .accepted(second)? = await store.mergeThread("R") else {
        Issue.record("the new card's Merge was not accepted")
        return
      }
      #expect(second != first)
      #expect(transport.read(\.messages).map(\.body.clientMessageId)
        == [first.uuidString.lowercased(), second.uuidString.lowercased()])
    }

    /// The transcript snapshot of session `id`, without messages.
    private func emptyTranscript(_ id: String) -> String {
      #"{"type":"transcript-snapshot","sessionId":"\#(id)","messages":[],"pendingPermissions":[],"pendingQuestions":[]}"#
    }

    /// A store started from the list cache with coordinator `C` and its ready thread `R`, after `hello` and the first
    /// fresh list, with `R` opened and its transcript in (`openThread`): `C`, never opened, still waits for its first
    /// transcript, and so does `R` without `openThread`.
    private func cachedCoordination(openThread: Bool = true) async throws -> (RarogStore, FakeTransport) {
      let rows = [agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen), readyThread()]
      let cache = temporaryOutbox()
      let saved = try rows.map { try JSONDecoder().decode(SessionSummary.self, from: Data($0.utf8)) }
      #expect(await SnapshotCache(directory: cache).save(saved, at: Date()))
      // The read of the coordinator's transcript waits as long as the gate: generous, so a slow test process does not
      // end it before the test answers.
      var timing = fastTiming
      timing.compatWait = .seconds(10)
      let transport = FakeTransport()
      let rules = MutationRules(timing: timing)
      transport.gate = MutationGate(policy: rules)
      let store = RarogStore(
        transport: transport, rules: rules, outboxDirectory: temporaryOutbox(), clientBuild: 7, timing: timing,
        listCacheDirectory: cache)
      await store.start()
      await until("online") { store.state.global == .online }
      transport.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s"}"#)
      transport.push(.global, json: #"{"type":"sessions-snapshot","sessions":[\#(rows.joined(separator: ","))]}"#)
      await until("fresh list") { !store.state.listStale && store.state.compat == .ok }
      guard openThread else {
        #expect(store.state.listCache.awaitingTranscripts == ["C", "R"])
        return (store, transport)
      }
      store.openSession("R")
      await until("thread stream") { transport.streamCalls.contains { $0.scope == .session(id: "R") } }
      transport.push(.session(id: "R"), json: emptyTranscript("R"))
      await until("thread transcript") { !store.state.sessionStale("R") }
      #expect(store.state.listCache.awaitingTranscripts == ["C"])
      return (store, transport)
    }

    /// The number of transcript reads of coordinator `C` so far.
    private func coordinatorReads(_ transport: FakeTransport) -> Int {
      transport.streamCalls.filter { $0.scope == .session(id: "C") && $0.lastEventId == nil }.count
    }

    /// Catches a Merge the message gate refused after a start from the cache: the list was fresh and the thread
    /// opened, but the coordinator never was, so it still waited for its first transcript and every Merge, also a
    /// retry, said there was no connection.
    @Test("after a start from the cache Merge reads the coordinator's transcript and reaches it through the gate")
    func mergeAfterCachedStart() async throws {
      let (store, transport) = try await cachedCoordination()
      defer { store.setScenePhase(.background) }
      let merge = Task { await store.mergeThread("R") }
      await until("coordinator's transcript read") { coordinatorReads(transport) == 1 }
      transport.push(.session(id: "C"), json: emptyTranscript("C"))
      guard case .accepted? = await merge.value else {
        Issue.record("the Merge did not reach the coordinator")
        return
      }
      #expect(transport.read(\.messages).map { "\($0.sessionId): \($0.body.text)" } == ["C: Merge: Fix checkout"])
      #expect(!store.state.sessionStale("C"))
    }

    /// Catches a Merge from an Inbox card that needs the thread's transcript on its way: after a start from the cache
    /// the Inbox reads no transcript of a result card's session, so the thread never opened waits for its first one,
    /// and only the coordinator's state may decide whether the prompt goes.
    @Test("after a start from the cache the Merge of a thread never opened reads the coordinator and reaches it")
    func mergeOfAThreadNeverOpened() async throws {
      let (store, transport) = try await cachedCoordination(openThread: false)
      defer { store.setScenePhase(.background) }
      let merge = Task { await store.merge(ThreadMergeRequest(coordinatorId: "C", name: "Fix checkout")) }
      await until("coordinator's transcript read") { coordinatorReads(transport) == 1 }
      transport.push(.session(id: "C"), json: emptyTranscript("C"))
      guard case .accepted = await merge.value else {
        Issue.record("the Merge did not reach the coordinator")
        return
      }
      #expect(transport.read(\.messages).map { "\($0.sessionId): \($0.body.text)" } == ["C: Merge: Fix checkout"])
      #expect(store.state.listCache.awaitingTranscripts == ["R"], "the thread's transcript was not needed")
    }

    /// Catches a retry that never refreshes the coordinator: the first read found no transcript, the gate refused the
    /// prompt, and the next Merge, which retries that entry, went to the gate again without a read.
    @Test("a Merge the gate refused for a coordinator not fresh reads again and goes as the same entry")
    func refusedMergeReadsAgainAndRetries() async throws {
      let (store, transport) = try await cachedCoordination()
      defer { store.setScenePhase(.background) }
      transport.set { $0.openFailures = [.http(APIFailure(status: 404, code: "not-found", message: "No stream."))] }
      guard case let .refused(id, _, _)? = await store.mergeThread("R") else {
        Issue.record("the gate refuses a Merge to a coordinator still waiting for its transcript")
        return
      }
      #expect(coordinatorReads(transport) == 1)
      #expect(transport.read(\.messages).isEmpty, "the gate stopped it before the request")
      let merge = Task { await store.mergeThread("R") }
      await until("second read") { coordinatorReads(transport) == 2 }
      transport.push(.session(id: "C"), json: emptyTranscript("C"))
      guard case .accepted(id)? = await merge.value else {
        Issue.record("the retry of the same entry did not reach the coordinator")
        return
      }
      #expect(transport.read(\.messages).map(\.body.clientMessageId) == [id.uuidString.lowercased()])
    }

    /// Catches a retry bound past its card: the next Merge after a refusal waited for the coordinator's transcript, the
    /// coordinator started merging the thread meanwhile, and the retry still sent the old prompt, because only the
    /// entry's guard was checked after the read, not the card.
    @Test("a retried Merge whose thread left ready while the coordinator's read waited sends nothing")
    func retryAfterTheThreadLeftReadySendsNothing() async throws {
      let (store, transport) = try await cachedCoordination()
      defer { store.setScenePhase(.background) }
      transport.set { $0.openFailures = [.http(APIFailure(status: 404, code: "not-found", message: "No stream."))] }
      guard case .refused? = await store.mergeThread("R") else {
        Issue.record("the gate refuses a Merge to a coordinator still waiting for its transcript")
        return
      }
      let merge = Task { await store.mergeThread("R") }
      await until("second read") { coordinatorReads(transport) == 2 }
      let merging = Frames.summary(
        "R", state: "waiting-input", title: "atlas", label: "[A] Checkout bug", extra: thread(merge: "merging"))
      transport.push(.global, json: #"{"type":"session-changed","session":\#(merging)}"#)
      await until("merging") { store.state.sessions["R"]?.threadMerge == .merging }
      transport.push(.session(id: "C"), json: emptyTranscript("C"))
      #expect(await merge.value == .ignored)
      try await Task.sleep(for: .milliseconds(50))
      #expect(transport.read(\.messages).isEmpty, "no prompt reached the coordinator")
    }

    @Test("a Not confirmed Merge to a coordinator now on a permission refuses like its field and sends nothing")
    func unconfirmedMergeRespectsTheCoordinatorsBlock() async throws {
      let (store, transport) = await loggedIn([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen), readyThread(),
      ])
      transport.set { $0.sendResult = .timedOut }
      guard case .unconfirmed? = await store.mergeThread("R") else {
        Issue.record("a lost reply leaves the Merge Not confirmed")
        return
      }
      transport.push(.global, json: #"""
        {"type":"session-changed","session":\#(agent(
          "C", state: "waiting-permission", minute: 1, extra: coordinatorRole))}
        """#)
      await until("permission") { store.state.sendBlock(for: "C") == .decisionPending }
      #expect(await store.mergeThread("R") == .blocked(.decisionPending))
      #expect(transport.read(\.messages).count == 1)
    }

    @Test("the branch diff goes out only for a thread on a server with `coordination`, refusals keep status and code")
    func branchDiff() async throws {
      let (store, transport) = await loggedIn([
        agent("C", state: "waiting-input", minute: 1, extra: coordinatorRole + seen), readyThread(),
      ])
      #expect(await store.branchDiffFiles("R") == nil)
      #expect(await store.branchDiffFile("R", path: "a.ts") == nil)
      store.dispatch(.versionProbed(try serverVersion(["files"])))
      #expect(await store.branchDiffFiles("R") == nil)
      #expect(transport.coordination.read(\.listCalls).isEmpty && transport.coordination.read(\.fileCalls).isEmpty)

      store.dispatch(.versionProbed(try serverVersion(["coordination"])))
      #expect(await store.branchDiffFiles("C") == nil, "the coordinator is no thread")
      transport.coordination.set {
        $0.fileResult = .failure(.http(APIFailure(status: 400, code: "bad-path", message: "Not on the list.")))
      }
      #expect(await store.branchDiffFile("R", path: "x.ts")
        == .refused(DiffRefusal(status: 400, code: "bad-path", message: "Not on the list.")))
      #expect(await store.branchDiffFiles("R") == .failed, "the fake has no list: an answer outside the contract")
      #expect(transport.coordination.read(\.listCalls) == ["R"])
      #expect(transport.coordination.read(\.fileCalls) == [.init(sessionId: "R", path: "x.ts")])
    }
  }
}

/// A `/api/version` answer with these capabilities.
private func serverVersion(_ capabilities: [String]) throws -> VersionInfo {
  let list = capabilities.map { #""\#($0)""# }.joined(separator: ",")
  let json = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"s","capabilities":[\#(list)]}"#
  return try JSONDecoder().decode(VersionInfo.self, from: Data(json.utf8))
}
