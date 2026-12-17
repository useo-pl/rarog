import Foundation
import RarogCore
@testable import RarogUI
import Testing

// The window's state as the swipe reads it (`RarogNavigation.panelSwipeInput`), with the decision the table gives for
// it: the list's place and whether it shows, the panel's drawer on a phone, its column at an iPad's regular width or
// none in a narrow iPad window, the room the window leaves for that column, and the route as the panel sees it. Then
// what a lift past the threshold does with the column (`RarogNavigation.commitPanelSwipe`).

@MainActor
@Suite("swipe on a phone: the navigation's state as the swipe's input")
struct PanelSwipeNavigationTests {
  /// A touch on the session, nothing in the way.
  private func touch(_ step: PanelSwipe.Step, start: PanelSwipe.StartZone = .session) -> PanelSwipe.Touch {
    PanelSwipe.Touch(
      start: start, startInEdgeStrip: false, startAtMotionOwner: false, indirectPointer: false, somethingOnTop: false,
      step: step, reduceMotion: false)
  }

  /// A phone with session `s1` (a Claude session) known to the state, the list where `placement` puts it.
  private func phone(_ placement: ListPlacement) -> (RarogNavigation, AppState) {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.noteListPlacement(placement)
    navigation.inspector.noteLayout(columnWidth: 669, eligible: false, phone: true)
    return (navigation, Sample.state(session: Sample.session(id: "s1")))
  }

  private func action(
    _ navigation: RarogNavigation, _ state: AppState, _ touch: PanelSwipe.Touch, phone: Bool = true,
    room: PanelSwipe.PanelRoom = .noRoom
  ) -> PanelSwipe.Action {
    PanelSwipe.decide(navigation.panelSwipeInput(state, touch: touch, phone: phone, room: room)).action
  }

  // Catches: the route read as a Claude session where the screen has no panel, or the empty window read as a screen.
  @Test("the route: a Claude session, another screen, none")
  func route() {
    let (navigation, state) = phone(.drawer)
    #expect(navigation.panelSwipeInput(state, touch: touch(.right), phone: true, room: .noRoom).route == .empty)
    #expect(action(navigation, state, touch(.right)) == .none, "no screen: the list fills the window")

    navigation.selectSession("s1")
    let session = navigation.panelSwipeInput(state, touch: touch(.right), phone: true, room: .noRoom)
    #expect(session.route == .claudeSession)
    #expect(action(navigation, state, touch(.right)) == .openList)
    #expect(action(navigation, state, touch(.left)) == .openPanel)

    navigation.detail = .project("/Users/demo/atlas")
    #expect(navigation.panelSwipeInput(state, touch: touch(.right), phone: true, room: .noRoom).route == .other)
    #expect(action(navigation, state, touch(.right)) == .openList)
    #expect(action(navigation, state, touch(.left)) == .none, "no panel on another screen")

    navigation.detail = .inbox
    #expect(navigation.panelSwipeInput(state, touch: touch(.left), phone: true, room: .noRoom).route == .other)
  }

  // Catches: an open drawer not counted, so a swipe on it would open the other drawer over it.
  @Test("an open drawer, the list's or the panel's, stops the swipe")
  func openDrawers() {
    let (list, state) = phone(.drawer)
    list.selectSession("s1")
    list.toggleList()
    #expect(list.panelSwipeInput(state, touch: touch(.left), phone: true, room: .noRoom).listVisible)
    #expect(action(list, state, touch(.left)) == .none)
    #expect(action(list, state, touch(.right)) == .none)

    let (panel, _) = phone(.drawer)
    panel.selectSession("s1")
    panel.pressInspectorButton(state, phone: true)
    #expect(panel.panelSwipeInput(state, touch: touch(.right), phone: true, room: .noRoom).panelOpen)
    #expect(action(panel, state, touch(.right)) == .none)
    #expect(action(panel, state, touch(.left)) == .none)
  }

  // Catches: a second swipe in the two frames between a lift that sends the panel's drawer open and its sheet being
  // set, read as over a closed panel, so it pulled the list's drawer over the opening panel or a second panel pull.
  @Test("the panel's drawer on its way open from a lift stops the swipe both ways")
  func panelOpening() {
    let (navigation, state) = phone(.drawer)
    navigation.selectSession("s1")
    navigation.noteInspectorDrawerOpening()
    #expect(navigation.inspectorSheetSession(state) == nil, "the sheet still waits for its flip")
    #expect(navigation.panelSwipeInput(state, touch: touch(.right), phone: true, room: .noRoom).panelOpen)
    #expect(action(navigation, state, touch(.right)) == .none)
    #expect(action(navigation, state, touch(.left)) == .none)
  }

  // Catches: the column read as a drawer (a hidden column never shown again by the swipe) or its stored hide ignored.
  @Test("the list's column: hidden it shows, shown it stays, the panel opens beside it")
  func column() {
    let (navigation, state) = phone(.column)
    navigation.selectSession("s1")
    let shown = navigation.panelSwipeInput(state, touch: touch(.right), phone: true, room: .noRoom)
    #expect(shown.list == .column && shown.listVisible && shown.panel == .drawer)
    #expect(action(navigation, state, touch(.right)) == .none)
    #expect(action(navigation, state, touch(.left)) == .openPanel)
    #expect(action(navigation, state, touch(.left, start: .list)) == .none, "a start in the column")

    navigation.setListCollapsed(true)
    #expect(!navigation.panelSwipeInput(state, touch: touch(.right), phone: true, room: .noRoom).listVisible)
    #expect(action(navigation, state, touch(.right)) == .openList)
  }

  // Catches: a narrow iPad window read as a phone, so a leftward swipe would look for a panel drawer it does not have.
  @Test("a narrow iPad window: the list's drawer comes, no panel")
  func narrowPad() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.noteListPlacement(.drawer)
    let state = Sample.state(session: Sample.session(id: "s1"))
    navigation.selectSession("s1")
    let input = navigation.panelSwipeInput(state, touch: touch(.left), phone: false, room: .noRoom)
    #expect(input.list == .drawer && input.panel == .absent && !input.panelOpen)
    #expect(action(navigation, state, touch(.right), phone: false) == .openList)
    #expect(action(navigation, state, touch(.left), phone: false) == .none)
  }

  // Catches: a field of the window's touch dropped on its way into the input.
  @Test("the window's touch reaches the input as it came")
  func touchPassesThrough() {
    let (navigation, state) = phone(.drawer)
    navigation.selectSession("s1")
    let touch = PanelSwipe.Touch(
      start: .scrim, startInEdgeStrip: true, startAtMotionOwner: true, indirectPointer: true, somethingOnTop: true,
      step: .left, reduceMotion: true)
    let input = navigation.panelSwipeInput(state, touch: touch, phone: true, room: .noRoom)
    #expect(input.start == .scrim && input.startInEdgeStrip && input.startAtMotionOwner && input.indirectPointer)
    #expect(input.somethingOnTop && input.step == .left && input.reduceMotion)
  }

  // Catches: the strip along the window's sides measured from one side only.
  @Test("the edge strip lies along both sides", arguments: [(5.0, true), (19.0, true), (200.0, false), (385.0, true)])
  func edgeStrip(x: Double, inStrip: Bool) {
    #expect(PanelSwipe.inEdgeStrip(x: x, width: 402) == inStrip)
  }

  // MARK: - An iPad at a regular width

  /// An iPad window at a regular width with session `s1` open: the list a shown column, the panel's column closed in a
  /// detail column `column` pt wide (the window less the list).
  private func pad(column: Double) -> (RarogNavigation, AppState, MemoryPreferences) {
    let prefs = MemoryPreferences()
    let navigation = RarogNavigation(prefs: prefs)
    navigation.noteListPlacement(.column)
    navigation.inspector.noteLayout(columnWidth: column, eligible: true, phone: false)
    let state = Sample.state(session: Sample.session(id: "s1"))
    navigation.selectSession("s1")
    return (navigation, state, prefs)
  }

  // Catches: the room read off by one side of the panel's 920 pt threshold, or from the list's width alone.
  @Test(
    "the window's room for the panel: with the list, only without it, none",
    arguments: [
      (1376.0, 320.0, PanelSwipe.PanelRoom.withList), (1240, 320, .withList), (1239, 320, .withoutList),
      (1210, 320, .withoutList), (1032, 320, .withoutList), (920, 320, .withoutList), (919, 320, .noRoom),
      (834, 320, .noRoom), (1376, 460, .withoutList),
    ])
  func room(window: Double, list: Double, room: PanelSwipe.PanelRoom) {
    #expect(PanelSwipe.room(window: window, list: list) == room)
  }

  // Catches: the iPad's panel read as absent (the swipe at a regular width doing nothing leftward) or its standing
  // column not read as open (a rightward swipe showing the list instead of closing the panel).
  @Test("an iPad at a regular width: the panel is a column, open while it stands")
  func padColumn() {
    let (navigation, state, _) = pad(column: 1056)
    let closed = navigation.panelSwipeInput(state, touch: touch(.left), phone: false, room: .withList)
    #expect(closed.panel == .column && !closed.panelOpen && closed.panelRoom == .withList)
    #expect(action(navigation, state, touch(.left), phone: false, room: .withList) == .openPanel)
    #expect(action(navigation, state, touch(.left), phone: false, room: .withoutList) == .hideListOpenPanel)
    #expect(action(navigation, state, touch(.left), phone: false, room: .noRoom) == .none)

    navigation.toggleInspector(state)
    #expect(navigation.panelSwipeInput(state, touch: touch(.right), phone: false, room: .withList).panelOpen)
    #expect(action(navigation, state, touch(.right), phone: false, room: .withList) == .closePanel)
  }

  // Catches: the swap waiting for the next column measurement (the panel stands one update late, or never when the
  // toggle then says there is no room), and a swap that cannot happen storing the list as hidden.
  @Test("the swap hides the list and the panel stands at once; one that cannot happen writes nothing")
  func swap() {
    let (navigation, state, prefs) = pad(column: 890)
    #expect(!navigation.inspector.canOpen, "no room beside the list")
    #expect(navigation.commitPanelSwipe(.hideListOpenPanel, state: state, window: 1210))
    #expect(navigation.inspectorVisible(state), "the panel stands before any new measurement")
    #expect(navigation.listCollapsed && prefs.bool(forKey: NavigationPreferences.listCollapsed), "the hide is stored")
    #expect(navigation.inspector.open && prefs.bool(forKey: NavigationPreferences.inspectorOpen))

    let (narrow, narrowState, narrowPrefs) = pad(column: 514)
    #expect(!narrow.commitPanelSwipe(.hideListOpenPanel, state: narrowState, window: 834))
    #expect(!narrow.listCollapsed && narrowPrefs.object(forKey: NavigationPreferences.listCollapsed) == nil)
    #expect(!narrow.inspector.open && !narrow.inspectorVisible(narrowState))
  }

  // Catches: a swap with the panel's preference already open (the panel hidden for lack of room) leaving it hidden,
  // since opening an open preference changes nothing.
  @Test("the swap stands a panel whose preference was already open")
  func swapWithOpenPreference() {
    let (navigation, state, _) = pad(column: 890)
    navigation.inspector.setOpen(true)
    #expect(!navigation.inspectorVisible(state), "open, but no room beside the list")
    #expect(navigation.commitPanelSwipe(.hideListOpenPanel, state: state, window: 1210))
    #expect(navigation.inspectorVisible(state))
  }

  // Catches: the open committed beside the list where the panel needs the list hidden, or the close bringing the
  // hidden list back (the list stays as the swap left it).
  @Test("open beside the list, then close: the list stays as it was")
  func openAndClose() {
    let (navigation, state, _) = pad(column: 1056)
    #expect(navigation.commitPanelSwipe(.openPanel, state: state, window: 1376))
    #expect(navigation.inspectorVisible(state) && !navigation.listCollapsed)
    #expect(navigation.commitPanelSwipe(.closePanel, state: state, window: 1376))
    #expect(!navigation.inspectorVisible(state) && !navigation.inspector.open)

    let (swapped, swappedState, _) = pad(column: 890)
    swapped.commitPanelSwipe(.hideListOpenPanel, state: swappedState, window: 1210)
    #expect(swapped.commitPanelSwipe(.closePanel, state: swappedState, window: 1210))
    #expect(!swapped.inspectorVisible(swappedState) && swapped.listCollapsed, "the list stays hidden")
    #expect(!swapped.commitPanelSwipe(.openList, state: swappedState, window: 1210), "not a panel's action")
  }
}
