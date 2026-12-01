import Foundation
import RarogCore
@testable import RarogUI
import Testing

// Zwinięte projekty drzewa w nawigacji: preferencja TEGO urządzenia,
// zapis tylko przy zmianie, uszkodzony wpis = stan domyślny. Właściciel: projekty i zakładki.

private let willow = "/Users/demo/Projects/willow"

@MainActor
@Suite("nawigacja: zwinięte projekty drzewa")
struct ProjectTreePreferencesTests {
  @Test("zwinięte projekty przeżywają ponowne uruchomienie; bez zapisu nic nie jest zwinięte")
  func preferencesSurviveRestart() {
    let prefs = MemoryPreferences()
    let navigation = RarogNavigation(prefs: prefs)
    #expect(navigation.collapsedProjects.cwds.isEmpty, "nowy projekt rozwinięty")
    let collapsed = navigation.setProjectsCollapsed([willow + "/"], collapsed: true)
    let repeated = navigation.setProjectsCollapsed([willow], collapsed: true)
    #expect(collapsed && !repeated)

    let restarted = RarogNavigation(prefs: prefs)
    #expect(restarted.collapsedProjects.contains(willow))
    let expanded = restarted.setProjectsCollapsed([willow], collapsed: false)
    #expect(expanded)
    let again = RarogNavigation(prefs: prefs)
    #expect(again.collapsedProjects.cwds.isEmpty)
  }

  @Test("sufit pamięci nie rozwija projektu z drzewa; zbiór ponad sufit przeżywa ponowne uruchomienie")
  func capacitySparesTreeProjects() {
    let prefs = MemoryPreferences()
    let navigation = RarogNavigation(prefs: prefs)
    navigation.setProjectsCollapsed([willow] + (1...31).map { "/stary\($0)" }, collapsed: true)
    let tree: Set<String> = [willow, "/Users/demo/Projects/rarog"]
    navigation.setProjectsCollapsed(["/Users/demo/Projects/rarog"], collapsed: true, present: tree)
    #expect(navigation.collapsedProjects.contains(willow), "najdawniej zwinięty, ale stoi w drzewie")
    #expect(!navigation.collapsedProjects.contains("/stary1"))

    let many = (0..<40).map { "/Users/demo/Projects/p\($0)" }
    navigation.setProjectsCollapsed(many, collapsed: true, present: Set(many))
    let restarted = RarogNavigation(prefs: prefs)
    #expect(many.allSatisfy(restarted.collapsedProjects.contains), "po ponownym uruchomieniu nic nie rozwija się samo")
  }

  @Test("a pin survives a new navigation on the same preferences; setting the same state again saves nothing")
  func pinSurvivesRestart() {
    let prefs = MemoryPreferences()
    let navigation = RarogNavigation(prefs: prefs)
    #expect(navigation.pinnedProjects.cwds.isEmpty, "nothing is pinned without a record")
    let pinned = navigation.setProjectPinned(willow + "/", pinned: true)
    let repeated = navigation.setProjectPinned(willow, pinned: true)
    #expect(pinned && !repeated)

    let restarted = RarogNavigation(prefs: prefs)
    #expect(restarted.pinnedProjects.contains(willow))
    let unpinned = restarted.setProjectPinned(willow, pinned: false)
    #expect(unpinned)
    #expect(RarogNavigation(prefs: prefs).pinnedProjects.cwds.isEmpty)
  }

  @Test("a damaged pin record: nothing pinned")
  func brokenPinPreferences() {
    let prefs = MemoryPreferences()
    prefs.set(Data("not json".utf8), forKey: NavigationPreferences.pinnedProjects)
    #expect(RarogNavigation(prefs: prefs).pinnedProjects.cwds.isEmpty)
  }

  @Test("a new coordinator stands collapsed; a toggle is saved and a new navigation on the same preferences keeps it")
  func coordinatorToggleSurvivesRestart() {
    let prefs = MemoryPreferences()
    let navigation = RarogNavigation(prefs: prefs)
    let state = coordinatorState(coordinator: "C")
    #expect(rowIds(state, navigation) == ["C"], "a new coordinator folds its threads")
    let expanded = navigation.setCoordinatorExpanded(willow + "/", expanded: true)
    let repeated = navigation.setCoordinatorExpanded(willow, expanded: true)
    #expect(expanded && !repeated)
    #expect(rowIds(state, navigation) == ["C", "T"])

    let restarted = RarogNavigation(prefs: prefs)
    #expect(rowIds(state, restarted) == ["C", "T"])
    let collapsed = restarted.setCoordinatorExpanded(willow, expanded: false)
    #expect(collapsed)
    #expect(rowIds(state, RarogNavigation(prefs: prefs)) == ["C"])
  }

  @Test("a new coordinator of the same project takes the state the project had")
  func newCoordinatorInheritsState() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.setCoordinatorExpanded(willow, expanded: true)
    #expect(rowIds(coordinatorState(coordinator: "C2"), navigation) == ["C2", "T"])
  }

  @Test("the expanded coordinators are paths of one server: a new server space drops them")
  func expandedCoordinatorsServerScoped() {
    #expect(NavigationPreferences.serverScoped.contains(NavigationPreferences.expandedCoordinators))
  }

  @Test("a damaged record of expanded coordinators: every coordinator collapsed")
  func brokenCoordinatorPreferences() {
    let prefs = MemoryPreferences()
    prefs.set(Data("not json".utf8), forKey: NavigationPreferences.expandedCoordinators)
    #expect(RarogNavigation(prefs: prefs).expandedCoordinators.cwds.isEmpty)
  }

  /// willow: coordinator `coordinator` (idle) and its running thread T.
  private func coordinatorState(coordinator: String) -> AppState {
    var state = AppState(clientBuild: 1)
    let sessions = [
      Sample.session(
        id: coordinator, state: "waiting-input",
        extra: #""seen":true,"coordination":{"role":"coordinator","threads":1}"#, createdAgo: 900),
      Sample.session(
        id: "T", state: "running",
        extra: #""coordination":{"role":"thread","name":"Fix","coordinatorId":"\#(coordinator)"}"#, createdAgo: 600),
    ]
    for session in sessions { state.sessions[session.id] = session }
    state.sessionsLoaded = true
    return state
  }

  private func rowIds(_ state: AppState, _ navigation: RarogNavigation) -> [String] {
    navigation.treeRows(state, openCwd: nil, jumpCwd: nil).compactMap(\.sessionId)
  }

  @Test("a fold hides first the card's rows after its last kept row, not the rows above it; nothing when folded")
  func rowsFoldingAway() {
    var state = AppState(clientBuild: 1)
    for (id, age) in [("w-a", 900.0), ("w-b", 600.0), ("w-c", 300.0)] {
      let session = Sample.session(id: id, title: "willow", state: "done", createdAgo: age)
      state.sessions[session.id] = session
    }
    let other = Sample.session(id: "r-a", title: "rarog", state: "done", createdAgo: 100)
    state.sessions[other.id] = other
    state.sessionsLoaded = true
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    #expect(rowIds(state, navigation).filter { $0.hasPrefix("w-") } == ["w-a", "w-b", "w-c"], "willow's rows, oldest first")

    // The selected row stays under the folded header: the row above it slides away under it, the row after it goes.
    _ = state.apply(.list(.selected("w-b")), now: Date())
    #expect(navigation.rowsFoldingAway([willow], state: state, present: []) == [.session("w-c")])

    _ = state.apply(.list(.selected("r-a")), now: Date())
    #expect(navigation.rowsFoldingAway([willow], state: state, present: [])
      == [.session("w-a"), .session("w-b"), .session("w-c")])

    navigation.setProjectsCollapsed([willow], collapsed: true)
    #expect(navigation.rowsFoldingAway([willow], state: state, present: []).isEmpty, "folded already")
  }

  @Test("uszkodzony wpis preferencji: wszystkie projekty rozwinięte")
  func brokenPreferences() {
    let prefs = MemoryPreferences()
    prefs.set(Data("nie json".utf8), forKey: NavigationPreferences.collapsedProjects)
    let navigation = RarogNavigation(prefs: prefs)
    #expect(navigation.collapsedProjects.cwds.isEmpty)
  }
}
