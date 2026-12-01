import Foundation
import RarogContract
@testable import RarogCore
import RarogTransport
import Testing

// The projects the server keeps open: the `open-projects` frame in the state, the tree's groups without sessions, the
// note bits of those groups, the list cache and the counts the close alert shows.

private let now = Date(timeIntervalSince1970: 1_790_000_000)
private let atlas = "/Users/demo/atlas"
private let birch = "/Users/demo/birch"

private func openProjects(_ keys: [String], closing: Set<String> = []) throws -> ServerEvent {
  let items = keys.map { key in
    closing.contains(key) ? #"{"key":"\#(key)","closing":true}"# : #"{"key":"\#(key)"}"#
  }
  return try Frames.decode(#"{"type":"open-projects","projects":[\#(items.joined(separator: ","))]}"#)
}

private func snapshot(_ summaries: [String], notes: [String]? = nil) throws -> ServerEvent {
  let extra = notes.map { cwds in #","notesCwds":[\#(cwds.map { "\"\($0)\"" }.joined(separator: ","))]"# } ?? ""
  return try Frames.snapshot(summaries, extra: extra)
}

private func version(_ capabilities: [String], term: Bool = false) throws -> VersionInfo {
  let list = capabilities.map { "\"\($0)\"" }.joined(separator: ",")
  let json = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"s","termEnabled":\#(term),"capabilities":[\#(list)]}"#
  return try JSONDecoder().decode(VersionInfo.self, from: Data(json.utf8))
}

private func terminal(_ id: String, cwd: String, slot: Int, role: String = "shell") throws -> TerminalListEntry {
  let json = #"{"id":"\#(id)","cwd":"\#(cwd)","live":true,"slot":\#(slot),"proc":"zsh","role":"\#(role)"}"#
  return try JSONDecoder().decode(TerminalListEntry.self, from: Data(json.utf8))
}

private func loggedIn(_ frames: [ServerEvent]) -> AppState {
  var state = AppState(clientBuild: 7)
  state.apply(.loggedIn, now: now)
  play(&state, frames, at: now)
  return state
}

@Suite("open projects: the frame, the tree's groups, note bits and the close counts")
struct OpenProjectsTests {
  @Test("an open project without sessions is a group without sessions, named after its directory")
  func emptyGroup() throws {
    let state = loggedIn([try Frames.hello(), try snapshot([]), try openProjects([atlas])])
    let groups = state.projectGroups()
    #expect(groups.map(\.cwd) == [atlas])
    #expect(groups.first?.sessions.isEmpty == true)
    #expect(groups.first?.name == "atlas")
  }

  @Test("a session in an open project and the list's key make one group")
  func oneGroupWithSessions() throws {
    let state = loggedIn([
      try Frames.hello(), try snapshot([Frames.summary("s1", title: "atlas")]), try openProjects([atlas, birch]),
    ])
    #expect(state.projectGroups().map(\.cwd) == [atlas, birch])
    #expect(state.projectGroups().first?.sessions.map(\.id) == ["s1"])
  }

  @Test("a server that does not say keeps today's rule: a project leaves with its last session")
  func serverWithoutList() throws {
    var state = loggedIn([try Frames.hello(), try snapshot([Frames.summary("s1", title: "atlas")])])
    #expect(state.openProjects == nil)
    #expect(state.projectGroups().map(\.cwd) == [atlas])
    play(&state, [try snapshot([])], at: now)
    #expect(state.projectGroups().isEmpty)
  }

  @Test("a project being closed is hidden, also while its sessions are still listed")
  func closingHidden() throws {
    let state = loggedIn([
      try Frames.hello(), try snapshot([Frames.summary("s1", title: "atlas")]),
      try openProjects([atlas, birch], closing: [atlas]),
    ])
    #expect(state.projectGroups().map(\.cwd) == [birch])
    #expect(state.projectTree(collapsed: CollapsedProjects()).map(\.id) == [.project(birch)])
  }

  @Test("hello keeps the list: a new global connection and a session stream's hello alike")
  func helloKeepsList() throws {
    var state = loggedIn([try Frames.hello(), try snapshot([]), try openProjects([atlas])])
    play(&state, [try Frames.hello()], source: .session("s1"), at: now)
    #expect(state.openProjects == [OpenProject(key: atlas)])
    play(&state, [try Frames.hello()], at: now)
    #expect(state.openProjects == [OpenProject(key: atlas)])
    #expect(state.projectGroups().map(\.cwd) == [atlas])
  }

  @Test("a filter other than all hides a project without sessions; all shows it with an expanded header")
  func filterHidesEmpty() throws {
    let state = loggedIn([
      try Frames.hello(), try snapshot([Frames.summary("s1", state: "running", title: "birch")]),
      try openProjects([atlas, birch]),
    ])
    var folded = CollapsedProjects()
    folded.set([atlas], collapsed: true)
    let all = state.projectTree(collapsed: folded)
    let expected: [ProjectTreeID] = [.project(atlas), .project(birch), .session("s1")]
    #expect(all.map(\.id) == expected)
    guard case let .project(header) = all.first?.kind else {
      Issue.record("the first node is not a header")
      return
    }
    #expect(!header.collapsed && header.total == 0 && header.shown == 0)
    for filter in [ListFilter.needsYou, .working, .unread] {
      let ids = state.projectTree(collapsed: CollapsedProjects(), filter: filter).map(\.id)
      #expect(!ids.contains(.project(atlas)), "\(filter)")
    }
  }

  @Test("losing the capability clears the list; a frame that comes before the next probe says yes is kept")
  func capabilityLoss() throws {
    var state = loggedIn([try Frames.hello(), try snapshot([]), try openProjects([atlas])])
    state.apply(.versionProbed(try version(["open-projects"])), now: now)
    #expect(state.capabilities?.openProjects == true)
    #expect(state.openProjects == [OpenProject(key: atlas)])
    state.apply(.versionProbed(try version([])), now: now)
    #expect(state.capabilities?.openProjects == false)
    #expect(state.openProjects == nil)
    #expect(state.projectGroups().isEmpty)
    // The server gains the capability: its frame after the new connection's snapshot comes before the probe answers.
    play(&state, [try Frames.hello(), try snapshot([]), try openProjects([atlas])], at: now)
    #expect(state.openProjects == [OpenProject(key: atlas)])
    state.apply(.versionProbed(try version(["open-projects"])), now: now)
    #expect(state.openProjects == [OpenProject(key: atlas)])
  }

  @Test("logging out or switching servers drops the old server's list")
  func reset() throws {
    var state = loggedIn([try Frames.hello(), try snapshot([]), try openProjects([atlas])])
    state.apply(.switchingServer, now: now)
    #expect(state.openProjects == nil)
  }

  @Test("a note deleted while the stream was down: the open project's bit says no note after the reconnect")
  func noteDeletedWhileDisconnected() throws {
    var state = loggedIn([try Frames.hello(), try snapshot([], notes: [atlas]), try openProjects([atlas])])
    #expect(state.hasNote(atlas) == true)
    play(&state, [try Frames.hello(), try snapshot([], notes: []), try openProjects([atlas])], at: now)
    #expect(state.hasNote(atlas) == false)
  }

  @Test("a project back on the list after a reconnect takes the snapshot's notes over its old bit; a later event wins")
  func projectBackTakesSnapshotNotes() throws {
    var state = loggedIn([try Frames.hello(), try snapshot([], notes: [atlas]), try openProjects([atlas])])
    #expect(state.hasNote(atlas) == true)
    play(&state, [try openProjects([])], at: now)
    play(&state, [try Frames.hello(), try snapshot([], notes: []), try openProjects([atlas])], at: now)
    #expect(state.hasNote(atlas) == false)

    var later = loggedIn([try Frames.hello(), try snapshot([], notes: [atlas]), try openProjects([atlas])])
    play(&later, [try openProjects([])], at: now)
    let note = try Frames.decode(#"{"type":"notes","cwd":"\#(atlas)","empty":false}"#)
    play(&later, [try Frames.hello(), try snapshot([], notes: []), note, try openProjects([atlas])], at: now)
    #expect(later.hasNote(atlas) == true, "the notes event after the snapshot is newer")
  }

  @Test("first connection: an open project the snapshot's notes do not list has no note; without notes, no bit")
  func firstConnectionBits() throws {
    let listed = loggedIn([try Frames.hello(), try snapshot([], notes: [birch]), try openProjects([atlas, birch])])
    #expect(listed.hasNote(atlas) == false)
    #expect(listed.hasNote(birch) == true)
    let silent = loggedIn([try Frames.hello(), try snapshot([]), try openProjects([atlas])])
    #expect(silent.hasNote(atlas) == nil, "a server without notes says nothing about the note")
  }

  @Test("a frame with a new list asks for the cache write; the same list again does not")
  func frameWritesCache() throws {
    var state = loggedIn([try Frames.hello(), try snapshot([])])
    let first = state.apply(.frame(try openProjects([atlas]), source: .global, cursor: nil), now: now)
    #expect(first.contains(.persistListCache))
    let again = state.apply(.frame(try openProjects([atlas]), source: .global, cursor: nil), now: now)
    #expect(!again.contains(.persistListCache))
  }

  @Test("close counts: every agent of the project with Codex and worktree threads, the working ones, all terminals")
  func closeImpact() throws {
    let codex = #","engine":"codex""#
    var state = loggedIn([
      try Frames.hello(),
      try snapshot([
        Frames.summary("s1", state: "running", title: "atlas"),
        Frames.summary("s2", state: "waiting-input", title: "atlas", extra: codex),
        Frames.worktreeSummary("s3", project: "atlas", worktree: "fix", state: "running"),
        Frames.summary("s4", state: "running", title: "birch"),
      ]),
      try openProjects([atlas, birch]),
    ])
    #expect(state.projectCloseImpact(atlas) == ProjectCloseImpact(agents: 3, working: 2, terminals: 0))
    state.apply(.versionProbed(try version(["open-projects"], term: true)), now: now)
    state.apply(.terminals(.loaded([
      try terminal("0000000000000001", cwd: atlas, slot: 1),
      try terminal("0000000000000002", cwd: "\(atlas)/", slot: 2),
      try terminal("0000000000000003", cwd: atlas, slot: 0, role: "popup"),
      try terminal("0000000000000004", cwd: atlas, slot: 0, role: "lazygit"),
      try terminal("0000000000000005", cwd: "\(atlas)/.claude/worktrees/fix", slot: 1),
      try terminal("0000000000000006", cwd: birch, slot: 1),
    ], at: now)), now: now)
    #expect(state.projectCloseImpact(atlas) == ProjectCloseImpact(agents: 3, working: 2, terminals: 5))
    #expect(state.projectCloseImpact(birch) == ProjectCloseImpact(agents: 1, working: 1, terminals: 1))
    let empty = loggedIn([try Frames.hello(), try snapshot([]), try openProjects([atlas])])
    #expect(empty.projectCloseImpact(atlas).isEmpty)
  }

  @Test("close counts: a terminal under the key counts without a session there; a sibling and a deeper project do not")
  func closeImpactUnderKey() throws {
    let kit = "\(atlas)/packages/kit"
    var state = loggedIn([try Frames.hello(), try snapshot([]), try openProjects([atlas, kit])])
    state.apply(.versionProbed(try version(["open-projects"], term: true)), now: now)
    state.apply(.terminals(.loaded([
      try terminal("0000000000000001", cwd: "\(atlas)/.claude/worktrees/spare", slot: 1),
      try terminal("0000000000000002", cwd: "\(atlas)/src/", slot: 1),
      try terminal("0000000000000003", cwd: "\(atlas)-2", slot: 1),
      try terminal("0000000000000004", cwd: kit, slot: 1),
      try terminal("0000000000000005", cwd: "\(kit)/lib", slot: 1),
    ], at: now)), now: now)
    #expect(state.projectCloseImpact(atlas).terminals == 2)
    #expect(state.projectCloseImpact(kit).terminals == 2)
    #expect(state.projectCloseImpact("\(atlas)-2").terminals == 1)
  }
}

@Suite("open projects: the list cache")
struct OpenProjectsCacheTests {
  @Test("the file carries the open projects; a file without them restores none")
  func fileRoundTrip() throws {
    let session = try JSONDecoder().decode(SessionSummary.self, from: Data(Frames.summary("s1", title: "atlas").utf8))
    let projects = [OpenProject(key: atlas), OpenProject(key: birch, closing: true)]
    let data = try #require(SnapshotCacheFile.encode([session], openProjects: projects, savedAt: now))
    #expect(SnapshotCacheFile.decode(data, now: now)?.openProjects == projects)
    let plain = try #require(SnapshotCacheFile.encode([session], savedAt: now))
    #expect(SnapshotCacheFile.decode(plain, now: now)?.openProjects == nil)
    #expect(SnapshotCacheFile.decode(plain, now: now)?.sessions.map(\.id) == ["s1"])
  }

  @Test("a cached list with open projects and no session restores; with neither it stays unknown")
  func restoreWithoutSessions() throws {
    var state = AppState(clientBuild: 7)
    state.apply(.loggedIn, now: now)
    state.apply(.listCache(.restored(CachedList(sessions: [], openProjects: [OpenProject(key: atlas)], savedAt: now))),
                now: now)
    #expect(state.sessionsLoaded && state.listStale)
    #expect(state.projectGroups().map(\.cwd) == [atlas])

    var unknown = AppState(clientBuild: 7)
    unknown.apply(.loggedIn, now: now)
    unknown.apply(.listCache(.restored(CachedList(sessions: [], openProjects: [], savedAt: now))), now: now)
    #expect(!unknown.sessionsLoaded)
  }

  @Test("the device's pins and folds keep a project being closed: a partial close brings it back with them")
  func memoryKeepsClosingProject() throws {
    let state = loggedIn([
      try Frames.hello(), try snapshot([Frames.summary("s1", title: "atlas")]),
      try openProjects([atlas, birch], closing: [birch]),
    ])
    #expect(!state.projectGroups().map(\.cwd).contains(birch))
    #expect(state.projectMemoryKeys == [atlas, birch])
  }
}
