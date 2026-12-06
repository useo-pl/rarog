import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// Tree rows of the list under a filter segment: the header's spoken value, the empty segment's row, and the held rows
// kept by the navigation. Owner: list.

private let willow = "/Users/demo/Projects/willow"

/// willow: waiting for a permission, done, a read result; rarog works.
@MainActor
private func state() -> AppState {
  var state = AppState(clientBuild: 1)
  let sessions = [
    Sample.session(id: "v-ask", title: "willow", label: "zapis", state: "waiting-permission", createdAgo: 9000),
    Sample.session(id: "v-done", title: "willow", label: "parser dat", state: "done", createdAgo: 6000),
    Sample.session(id: "v-read", title: "willow", label: "testy", state: "waiting-input", extra: #""seen":true"#,
                   createdAgo: 3000),
    Sample.session(id: "p1", title: "rarog", label: "resync", state: "running", createdAgo: 600),
  ]
  for session in sessions { state.sessions[session.id] = session }
  state.sessionsLoaded = true
  return state
}

@MainActor
private func rows(_ state: AppState, _ navigation: RarogNavigation) -> [ProjectTreeRow] {
  navigation.treeRows(state, openCwd: nil, jumpCwd: nil)
}

@MainActor
@Suite("project tree rows: filter segments")
struct ProjectTreeRowsFilterTests {
  @Test("a collapsed project with mixed states under a filter speaks the filtered rows")
  func spokenValueUnderFilter() throws {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.setProjectsCollapsed([willow], collapsed: true)
    var state = state()
    navigation.selectListFilter(.needsYou, state: state)
    #expect(rows(state, navigation).map(\.id) == [.project(willow)], "the card stands for its waiting agent")
    state.apply(.list(.selected("v-ask")), now: Sample.now)
    let tree = rows(state, navigation)
    #expect(tree.map(\.id) == [.project(willow), .session("v-ask")])
    let header = try #require(tree.header(willow))
    #expect(header.spokenValue == "zwinięty, widać 1 z 3, 1\u{00A0}czeka, 2\u{00A0}bezczynne",
            "every group, not only the segment")
    navigation.setProjectsCollapsed([willow], collapsed: false)
    #expect(try #require(rows(state, navigation).header(willow)).spokenValue == UICopy.treeExpandedValue)
  }

  @Test("an empty segment starts with its sentence row; the row has no guide and the header under it its breath")
  func emptySegmentRow() throws {
    var state = state()
    state.sessions["p1"] = nil
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.selectListFilter(.working, state: state)
    #expect(rows(state, navigation).map(\.id) == [.emptyFilter])
    state.apply(.list(.selected("v-read")), now: Sample.now)
    let tree = rows(state, navigation)
    #expect(tree.map(\.id) == [.emptyFilter, .project(willow), .session("v-read")])
    let layout = ProjectTreeRowLayout.layout(tree)
    #expect(layout[0] == ProjectTreeRowLayout())
    #expect(layout[1].gapAbove == SessionListMetrics.projectGap)
    #expect(UICopy.listFilterEmpty(.working) != nil)
  }

  @Test("All gives the same rows as before the filter existed")
  func allUnchanged() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let state = state()
    #expect(navigation.listFilter == .all)
    #expect(rows(state, navigation) == state.projectTreeRows(collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil))
  }

  @Test("a row that leaves the segment stands until another segment, a tap on the active one or the background")
  func heldRows() {
    var state = state()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.selectListFilter(.working, state: state)
    #expect(navigation.listFilterHeld == ["p1"])
    func finish() {
      state.sessions["p1"] = Sample.session(
        id: "p1", title: "rarog", label: "resync", state: "waiting-input", createdAgo: 600)
    }
    func work() {
      state.sessions["p1"] = Sample.session(id: "p1", title: "rarog", label: "resync", state: "running", createdAgo: 600)
    }
    finish()
    #expect(rows(state, navigation).contains { $0.id == .session("p1") }, "the finished agent stays under the finger")

    navigation.selectListFilter(.needsYou, state: state)
    navigation.selectListFilter(.working, state: state)
    #expect(rows(state, navigation).map(\.id) == [.emptyFilter], "a new segment choice lets it go")

    work()
    navigation.noteListFilterShown(state.listFilterMembers(.working))
    finish()
    navigation.selectListFilter(.working, state: state)
    #expect(!rows(state, navigation).contains { $0.id == .session("p1") }, "a tap on the active segment refreshes")

    work()
    navigation.noteListFilterShown(state.listFilterMembers(.working))
    finish()
    navigation.releaseListFilterHeld(state)
    #expect(!rows(state, navigation).contains { $0.id == .session("p1") }, "the background lets it go")
  }

  @Test("All holds nothing")
  func allHoldsNothing() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let state = state()
    navigation.noteListFilterShown(["p1"])
    navigation.selectListFilter(.all, state: state)
    #expect(navigation.listFilterHeld.isEmpty)
  }
}

private let rarogProject = "/Users/demo/Projects/rarog"

/// The state of `state()` with the terminal on and one shell terminal in rarog.
@MainActor
private func withTerminal(_ base: AppState) -> AppState {
  var state = base
  state.capabilities = Capabilities(Sample.decode(
    VersionInfo.self, #"{"version":"1","protocolVersion":3,"serverStartId":"s","termEnabled":true}"#))
  let entry = Sample.decode(TerminalListEntry.self, #"""
    {"id":"00000000000000a1","cwd":"\#(rarogProject)","live":true,"slot":1,"proc":"zsh","role":"shell"}
    """#)
  _ = state.apply(.terminals(.loaded([entry], at: Sample.now)), now: Sample.now)
  return state
}

@MainActor
@Suite("project tree rows: the Active only mode")
struct ProjectTreeRowsActiveOnlyTests {
  @Test("the mode survives a new navigation on the same preferences; it starts off")
  func remembered() {
    let prefs = MemoryPreferences()
    let state = state()
    #expect(!RarogNavigation(prefs: prefs).listHidesIdle)
    RarogNavigation(prefs: prefs).setListHidesIdle(true, state: state)
    #expect(RarogNavigation(prefs: prefs).listHidesIdle)
    RarogNavigation(prefs: prefs).setListHidesIdle(false, state: state)
    #expect(!RarogNavigation(prefs: prefs).listHidesIdle)
  }

  @Test("under All the mode drops idle rows and ends with the count of idle sessions")
  func idleHiddenRow() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let state = state()
    navigation.setListHidesIdle(true, state: state)
    let tree = rows(state, navigation)
    #expect(tree.map(\.id)
      == [.project(rarogProject), .session("p1"), .project(willow), .session("v-ask"), .idleHidden])
    #expect(tree.last == .idleHidden(state.listIdleCount) && state.listIdleCount == 2)
    let layout = ProjectTreeRowLayout.layout(tree)
    #expect(layout[layout.count - 2].card == .bottom, "the card above the row closes")
    #expect(
      layout.last == ProjectTreeRowLayout(gapAbove: SessionListMetrics.projectGap + SessionListMetrics.cardBottomPadding),
      "the row's plate starts under the card's gap, as a header's does")
  }

  @Test("the count row stands only under All with idle sessions hidden")
  func idleHiddenOnlyUnderAll() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var state = state()
    #expect(!rows(state, navigation).contains { $0.id == .idleHidden }, "the mode off")
    navigation.setListHidesIdle(true, state: state)
    for filter in ListFilter.allCases where filter != .all {
      navigation.selectListFilter(filter, state: state)
      let off = RarogNavigation(prefs: MemoryPreferences())
      off.selectListFilter(filter, state: state)
      #expect(rows(state, navigation) == rows(state, off), "\(filter) as today")
    }
    navigation.selectListFilter(.all, state: state)
    state.sessions["v-done"] = nil
    state.sessions["v-read"] = nil
    #expect(!rows(state, navigation).contains { $0.id == .idleHidden }, "nothing hidden")
  }

  @Test("a project with idle sessions only keeps its header and terminals row when it has terminals; count row last")
  func terminalsStand() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var state = withTerminal(state())
    state.sessions["p1"] = Sample.session(
      id: "p1", title: "rarog", label: "resync", state: "done", createdAgo: 600)
    navigation.setListHidesIdle(true, state: state)
    #expect(rows(state, navigation).map(\.id)
      == [.project(rarogProject), .terminals(rarogProject), .project(willow), .session("v-ask"), .idleHidden])
  }

  @Test("no active session and no card: the mode's sentence, then the count row")
  func emptyMode() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var state = state()
    state.sessions["v-ask"] = nil
    state.sessions["p1"] = nil
    navigation.setListHidesIdle(true, state: state)
    #expect(rows(state, navigation) == [.emptyFilter(.all), .idleHidden(2)])
    #expect(
      ProjectTreeRowLayout.layout(rows(state, navigation)).last
        == ProjectTreeRowLayout(gapAbove: SessionListMetrics.projectGap), "no card above: the plain gap")
    #expect(UICopy.listFilterEmpty(.all) != nil, "the row says why the list is empty")
  }

  @Test("the header says AGENTS (all) by default and ACTIVE (kept) in the mode; VoiceOver hears kept of all")
  func headerTitle() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let state = state()
    #expect(navigation.listHeaderTitle(state)
      == ListHeaderTitleText(shown: "Agenci (4)", spoken: "Agenci (4)", sizing: "Agenci (4)"))
    navigation.setListHidesIdle(true, state: state)
    #expect(navigation.listHeaderTitle(state)
      == ListHeaderTitleText(shown: "Aktywne (2)", spoken: "Aktywne, 2 z 4", sizing: "Aktywne (2)"),
      "the bar sizes its circles by the wider title")
    navigation.selectListFilter(.needsYou, state: state)
    #expect(navigation.listHeaderTitle(state).shown == "Aktywne (2)", "the mode stays on under another segment")
  }

  @Test("Option+Cmd+0 turns the mode on and off while the filter keys work; silent before the first list")
  func toggleKey() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var state = state()
    navigation.toggleListHidesIdle(state)
    #expect(navigation.listHidesIdle)
    navigation.toggleListHidesIdle(state)
    #expect(!navigation.listHidesIdle)
    state.sessionsLoaded = false
    navigation.toggleListHidesIdle(state)
    #expect(!navigation.listHidesIdle, "no list yet: the key changes nothing")
  }

  @Test("the count row's words: one form per plural, English and Polish")
  func idleHiddenCopy() {
    #expect(L("list.idleHidden.count", language: .en, 1) == "1 idle hidden")
    #expect(L("list.idleHidden.count", language: .en, 12) == "12 idle hidden")
    #expect(L("list.idleHidden.count", language: .pl, 1) == "1 bezczynna ukryta")
    #expect(L("list.idleHidden.count", language: .pl, 2) == "2 bezczynne ukryte")
    #expect(L("list.idleHidden.count", language: .pl, 5) == "5 bezczynnych ukrytych")
    #expect(L("list.idleHidden.count", language: .pl, 12) == "12 bezczynnych ukrytych")
    #expect(L("list.idleHidden.count", language: .pl, 22) == "22 bezczynne ukryte")
  }

  @Test("All's count in the mode is the active sessions; the other counts stay")
  func segmentCounts() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let state = state()
    #expect(navigation.listFilterCount(.all, state: state) == 4)
    navigation.setListHidesIdle(true, state: state)
    #expect(navigation.listFilterCount(.all, state: state) == 2)
    for filter in ListFilter.allCases where filter != .all {
      #expect(navigation.listFilterCount(filter, state: state) == state.listFilterCount(filter))
    }
  }

  @Test("under the mode a row that goes idle stands until a mode switch, a tap on All or the background")
  func heldRows() {
    var state = state()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.setListHidesIdle(true, state: state)
    #expect(navigation.listFilterHeld == ["v-ask", "p1"])
    func finish() {
      state.sessions["p1"] = Sample.session(
        id: "p1", title: "rarog", label: "resync", state: "waiting-input", extra: #""seen":true"#, createdAgo: 600)
    }
    func work() {
      state.sessions["p1"] = Sample.session(
        id: "p1", title: "rarog", label: "resync", state: "running", createdAgo: 600)
    }
    let shown = { rows(state, navigation).contains { $0.id == .session("p1") } }
    finish()
    #expect(shown(), "the finished agent stays under the finger")
    #expect(navigation.listHeldMembers(state) == ["v-ask"])

    navigation.setListHidesIdle(false, state: state)
    #expect(navigation.listFilterHeld.isEmpty, "All without the mode holds nothing")
    navigation.setListHidesIdle(true, state: state)
    #expect(!shown(), "a mode switch lets it go")

    for release in [
      { navigation.selectListFilter(.all, state: state) }, { navigation.releaseListFilterHeld(state) },
    ] {
      work()
      navigation.noteListFilterShown(navigation.listHeldMembers(state))
      finish()
      #expect(shown())
      release()
      #expect(!shown())
    }
  }

  @Test("a fold in the mode announces the rows the list shows")
  func foldMatchesList() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var state = state()
    state.sessions["v-new"] = Sample.session(
      id: "v-new", title: "willow", label: "nowy", state: "running", createdAgo: 1000)
    navigation.setListHidesIdle(true, state: state)
    let before = rows(state, navigation).map(\.id)
    #expect(before.contains(.session("v-new")) && !before.contains(.session("v-done")))
    let away = navigation.rowsFoldingAway([willow], state: state, present: [])
    #expect(away == [.session("v-new"), .session("v-ask")])
  }
}
