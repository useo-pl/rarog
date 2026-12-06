import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The right panel on a phone at a regular width and height (an unfolded foldable), in both orientations: a drawer over
// the session from the trailing edge. It never stands beside the transcript there, the list stays as it was, and the
// list's drawer and the panel's drawer never stand together. Owner: panel.

/// An unfolded phone on Claude session `s1`: portrait (669 pt, the list a drawer) or landscape (951 pt, the list a
/// column).
@MainActor
private func unfolded(
  landscape: Bool, listCollapsed: Bool = false, panelOpen: Bool = false, prefs: MemoryPreferences = MemoryPreferences()
) -> RarogNavigation {
  if listCollapsed { prefs.set(true, forKey: NavigationPreferences.listCollapsed) }
  if panelOpen { prefs.set(true, forKey: NavigationPreferences.inspectorOpen) }
  let navigation = RarogNavigation(prefs: prefs)
  navigation.detail = .session("s1")
  navigation.noteListPlacement(landscape ? .column : .drawer)
  navigation.inspector.noteLayout(columnWidth: landscape ? 951 : 669, eligible: true, phone: true)
  return navigation
}

@MainActor
private func claudeState() -> AppState {
  var state = Sample.state(session: Sample.session(id: "s1", title: "rarog"))
  state.sessions["s2"] = Sample.session(id: "s2", title: "rarog")
  return state
}

@MainActor
@Suite("right panel on an unfolded phone: a drawer over the session")
struct InspectorDrawerTests {
  @Test("the button in both orientations opens the drawer, never the column; the list stays as it was")
  func buttonOpensDrawer() {
    let state = claudeState()
    for landscape in [false, true] {
      let prefs = MemoryPreferences()
      let navigation = unfolded(landscape: landscape, prefs: prefs)
      let listHidden = navigation.listHidden, listBeside = navigation.listBeside

      navigation.pressInspectorButton(state, phone: true)

      #expect(navigation.inspectorSheetSession(state) == "s1", "landscape \(landscape): the drawer stands")
      #expect(!navigation.inspector.standing && !navigation.inspectorVisible(state), "no column")
      #expect(navigation.inspectorButtonSelected(state, phone: true))
      #expect(navigation.listHidden == listHidden && navigation.listBeside == listBeside, "the list untouched")
      #expect(!navigation.listCollapsed && prefs.object(forKey: NavigationPreferences.listCollapsed) == nil)

      navigation.pressInspectorButton(state, phone: true)
      #expect(navigation.inspectorSheetSession(state) == nil, "landscape \(landscape): the button closes it")
      #expect(navigation.listHidden == listHidden && navigation.listBeside == listBeside)
    }
  }

  @Test("Cmd+I shares the button's rule: it opens and closes the drawer and never says there is no room")
  func shortcutSharesRule() {
    let state = claudeState()
    for landscape in [false, true] {
      let navigation = unfolded(landscape: landscape)
      #expect(navigation.toggleInspector(state) == .opened)
      #expect(navigation.inspectorSheetSession(state) == "s1" && !navigation.inspectorVisible(state))
      #expect(navigation.toggleInspector(state) == .closed)
      #expect(navigation.inspectorSheetSession(state) == nil)
      #expect(!navigation.inspector.open, "the iPad's open preference stays off")
    }
  }

  // Catches: a phone that stored the panel open beside the list relaunching into a column.
  @Test("a panel stored open on a phone: nothing stands and nothing opens by itself after a relaunch")
  func storedOpenPanel() {
    let state = claudeState()
    for landscape in [false, true] {
      let navigation = unfolded(landscape: landscape, panelOpen: true)
      #expect(!navigation.inspectorVisible(state))
      #expect(navigation.inspectorSheetSession(state) == nil)
      #expect(!navigation.listHidden || !landscape, "landscape: the list stands beside the session")
    }
  }

  @Test("Cmd+B and the list's toggle keep their own rule while the drawer stands")
  func listToggleUnchanged() {
    let state = claudeState()
    let navigation = unfolded(landscape: true)
    navigation.pressInspectorButton(state, phone: true)
    navigation.toggleList()
    #expect(navigation.listCollapsed, "the column hides as Cmd+B hides it")
    navigation.toggleList()
    #expect(!navigation.listCollapsed && navigation.listBeside)
  }

  @Test("opening the list's drawer closes the panel's drawer, and opening the panel closes the list's drawer")
  func oneDrawerAtATime() {
    let state = claudeState()
    let navigation = unfolded(landscape: false)
    navigation.pressInspectorButton(state, phone: true)
    navigation.toggleList()
    #expect(navigation.drawerOpen)
    #expect(navigation.inspectorSheetSession(state) == nil, "the list's drawer takes the panel down")

    navigation.toggleInspector(state)
    #expect(navigation.inspectorSheetSession(state) == "s1")
    #expect(!navigation.drawerOpen, "the panel takes the list's drawer down")
  }

  @Test("another session closes the drawer, and coming back does not reopen it")
  func sessionSwitchCloses() {
    let state = claudeState()
    let navigation = unfolded(landscape: true)
    navigation.pressInspectorButton(state, phone: true)
    navigation.selectSession("s2")
    #expect(navigation.inspectorSheetSession(state) == nil)
    navigation.selectSession("s1")
    #expect(navigation.inspectorSheetSession(state) == nil)
  }

  @Test("the split view's writes count as before: the drawer does not hold the list")
  func splitWrites() {
    let state = claudeState()
    let owner = SplitWriteMoment(appActive: true, compactWidth: false)
    let navigation = unfolded(landscape: true)
    navigation.pressInspectorButton(state, phone: true)
    navigation.splitWroteVisibility(hidesList: true, name: "detail only", at: owner)
    #expect(navigation.listCollapsed, "the edge gesture's hide is the owner's")
    navigation.splitWroteVisibility(hidesList: false, name: "all", at: owner)
    #expect(!navigation.listCollapsed)
    #expect(navigation.inspectorSheetSession(state) == "s1", "the panel's drawer stays")
  }

  // Catches: the box stopping at the safe area's trailing edge (a move to the container's edge), where the slow end
  // of the curve stood on screen beside the strip of an unfolded phone in landscape.
  @Test("the box's travel takes it and its shadow past the screen's trailing edge, with and without a strip")
  func travelClearsScreen() {
    // An unfolded Duo in landscape (951 pt, the system strip in about 88 pt of trailing safe area) and in portrait
    // (669 pt, none).
    for (screen, leading, trailing) in [(951.0, 0.0, 88.0), (669.0, 0.0, 0.0)] {
      let boxMinX = screen - trailing - InspectorDrawerMotion.frameWidth
      let end = boxMinX + InspectorDrawerMotion.travel(trailingSafeArea: trailing)
      let shadow = end - InspectorDrawerMotion.shadowReach
      #expect(boxMinX >= leading, "\(screen) pt: the box stands inside the safe area")
      #expect(shadow >= screen, "\(screen) pt: the box ends at \(end), its shadow at \(shadow)")
    }
  }

  @Test("the iPad keeps its column and never opens the drawer")
  func padKeepsColumn() {
    let state = claudeState()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("s1")
    navigation.noteListPlacement(.column)
    navigation.inspector.noteLayout(columnWidth: 1056, eligible: true, phone: false)
    #expect(navigation.toggleInspector(state) == .opened)
    #expect(navigation.inspectorVisible(state) && navigation.inspectorSheetSession(state) == nil)
    #expect(navigation.listBeside)
  }
}
