import CoreGraphics
import Foundation
import Observation
import RarogCore
@testable import RarogUI
import Testing

// Where the list stands for the window (`ListPlacement`), the drawer's state on the navigation and the badge on the
// list toggle. The widths are inputs: no device size stands in the rule. Owner: app shell.

@Suite("list placement: column or drawer")
struct ListPlacementTests {
  struct Case: Sendable, CustomTestStringConvertible {
    let label: String
    let phone: Bool
    let compactWidth: Bool
    let compactHeight: Bool
    let width: CGFloat
    let placement: ListPlacement
    var testDescription: String { label }
  }

  // Catches: a drawer on an iPad or a phone in landscape at a regular width, a column too narrow for the transcript on
  // an unfolded phone in portrait, a narrow width that is not a drawer, and the threshold moved off the transcript's
  // and the list's minimums.
  @Test(arguments: [
    Case(label: "phone, both regular, narrow (unfolded portrait)", phone: true, compactWidth: false,
         compactHeight: false, width: 669, placement: .drawer),
    Case(label: "phone, both regular, just under the threshold", phone: true, compactWidth: false,
         compactHeight: false, width: ListPlacement.drawerBelowWidth - 1, placement: .drawer),
    Case(label: "phone, both regular, at the threshold", phone: true, compactWidth: false, compactHeight: false,
         width: ListPlacement.drawerBelowWidth, placement: .column),
    Case(label: "phone, both regular, wide (unfolded landscape)", phone: true, compactWidth: false,
         compactHeight: false, width: 867, placement: .column),
    Case(label: "phone, compact height (a large phone in landscape)", phone: true, compactWidth: false,
         compactHeight: true, width: 600, placement: .column),
    Case(label: "phone, compact width (folded, an ordinary phone)", phone: true, compactWidth: true,
         compactHeight: false, width: 402, placement: .drawer),
    Case(label: "phone, compact width and height (an ordinary phone in landscape)", phone: true, compactWidth: true,
         compactHeight: true, width: 874, placement: .drawer),
    Case(label: "phone, compact width, not measured yet", phone: true, compactWidth: true, compactHeight: false,
         width: 0, placement: .drawer),
    Case(label: "phone, not measured yet", phone: true, compactWidth: false, compactHeight: false, width: 0,
         placement: .column),
    Case(label: "iPad, regular, narrow", phone: false, compactWidth: false, compactHeight: false, width: 700,
         placement: .column),
    Case(label: "iPad, compact width (Split View)", phone: false, compactWidth: true, compactHeight: false,
         width: 320, placement: .drawer),
  ])
  func placement(_ item: Case) {
    #expect(
      ListPlacement.of(
        phone: item.phone, compactWidth: item.compactWidth, compactHeight: item.compactHeight, width: item.width)
        == item.placement)
  }

  @Test("the threshold is the narrowest transcript plus the narrowest list column")
  func threshold() {
    #expect(ListPlacement.drawerBelowWidth == CGFloat(InspectorModel.transcriptMinWidth) + ListPlacement.listMinWidth)
  }

  @Test("the drawer keeps a strip of the session to tap it closed")
  func drawerWidth() {
    #expect(ListDrawerMetrics.width(window: 669, ideal: 320) == 320)
    let narrow: CGFloat = 340
    #expect(ListDrawerMetrics.width(window: narrow, ideal: 320) == narrow - ListDrawerMetrics.sessionStrip)
    #expect(ListDrawerMetrics.width(window: 10, ideal: 320) == 0)
  }

  /// A drawer that faded as it slid lost its box's ground in the first frame of a close, and only its rows slid out,
  /// translucent over the session.
  @Test("the drawer slides out whole and fades only under Reduce Motion")
  func closingDrawerStaysOpaque() {
    #expect(ListDrawerMetrics.opacity(shown: false, pulled: false, reduceMotion: false) == 1)
    #expect(ListDrawerMetrics.opacity(shown: true, pulled: false, reduceMotion: false) == 1)
    #expect(ListDrawerMetrics.opacity(shown: false, pulled: true, reduceMotion: false) == 1)
    #expect(ListDrawerMetrics.opacity(shown: true, pulled: false, reduceMotion: true) == 1)
    #expect(ListDrawerMetrics.opacity(shown: false, pulled: false, reduceMotion: true) == 0)
  }

  @Test("the opaque closed drawer waits with its shadow past the leading edge")
  func closedDrawerOffScreen() {
    for width: CGFloat in [0, 276, 320, 460] {
      let trailingEdge = ListDrawerMetrics.hiddenOffset(width: width) + width + ControlMetrics.Box.screenInset
      #expect(trailingEdge + CGFloat(PaletteTokens.BoxRim.shadowBlur) <= 0)
    }
  }
}

@MainActor
@Suite("list placement: the drawer on the navigation")
struct ListDrawerNavigationTests {
  @MainActor
  final class Recorder {
    var changes: [NavigationChange] = []
  }

  private func rig(collapsed: Bool = false, placement: ListPlacement = .drawer)
    -> (RarogNavigation, MemoryPreferences, Recorder)
  {
    let prefs = MemoryPreferences()
    prefs.set(collapsed, forKey: NavigationPreferences.listCollapsed)
    let navigation = RarogNavigation(prefs: prefs)
    navigation.noteListPlacement(placement)
    let recorder = Recorder()
    navigation.changeTrace = { recorder.changes.append($0) }
    return (navigation, prefs, recorder)
  }

  @Test("with no screen open the list stands alone, whatever the drawer: launch, a link, the last screen closed")
  func drawerWithoutScreen() {
    let (navigation, _, _) = rig()
    #expect(!navigation.listHidden && navigation.listOnScreen && !navigation.listLooksBeside, "launch")
    navigation.toggleList()
    #expect(!navigation.drawerOpen, "no drawer without a screen")

    navigation.selectSession("s1")
    navigation.toggleList()
    navigation.openList()
    #expect(navigation.detail == nil && !navigation.drawerOpen, "a link")
    #expect(navigation.listOnScreen && !navigation.listLooksBeside)

    navigation.selectSession("s1")
    navigation.toggleList()
    navigation.leaveUnknownRoute()
    #expect(!navigation.drawerOpen && navigation.listOnScreen, "the screen went away")
  }

  @Test("a screen opens with the drawer closed; the toggle opens and closes it without the column's stored choice")
  func toggle() {
    let (navigation, prefs, recorder) = rig(collapsed: false)
    navigation.selectSession("s1")
    #expect(navigation.listHidden && !navigation.listOnScreen, "collapsed by default over a screen")
    #expect(navigation.listLooksBeside && !navigation.listBeside, "the drawer looks like the column, takes no width")

    navigation.toggleList()
    #expect(navigation.drawerOpen && !navigation.listHidden && navigation.listOnScreen)
    navigation.toggleList()
    #expect(!navigation.drawerOpen)
    #expect(!navigation.listCollapsed && !prefs.bool(forKey: NavigationPreferences.listCollapsed), "untouched")
    #expect(recorder.changes == [.drawer(true, cause: .toggle), .drawer(false, cause: .toggle)])
  }

  // Catches: the session already on screen picked again in the drawer (or reached by a link) leaving it open.
  @Test("picking the session already on screen closes the drawer too")
  func samePickCloses() {
    let (navigation, _, _) = rig()
    navigation.selectSession("s1")
    navigation.toggleList()
    navigation.selectSession("s1")
    #expect(!navigation.drawerOpen, "the same row")
    navigation.toggleList()
    navigation.detail = .session("s1")
    #expect(!navigation.drawerOpen, "a link to the open session")
  }

  @Test("a screen picked in the drawer, or opened from anywhere, closes it; so does a tap beside it")
  func closes() {
    let (navigation, _, recorder) = rig()
    navigation.selectSession("s1")
    navigation.toggleList()
    navigation.selectSession("s2")
    #expect(!navigation.drawerOpen, "picking a session")

    navigation.toggleList()
    navigation.closeDrawerFromOutside()
    #expect(!navigation.drawerOpen, "a tap or swipe on the session")
    #expect(recorder.changes.contains(.drawer(false, cause: .route)))
    #expect(recorder.changes.last == .drawer(false, cause: .outside))
  }

  /// Whether `terminalMenu`'s observers heard of a change during `body`.
  @MainActor
  private func terminalMenuNotified(_ navigation: RarogNavigation, during body: () -> Void) -> Bool {
    final class Flag: @unchecked Sendable { var raised = false }
    let flag = Flag()
    withObservationTracking { _ = navigation.terminalMenu } onChange: { flag.raised = true }
    body()
    return flag.raised
  }

  // Catches: every close of the drawer telling the readers of `terminalMenu` (the whole list) that it changed when no
  // terminal's rename field was there to end, which redraws the list at each close; and a close that leaves a running
  // rename field open.
  @Test("closing the drawer ends a terminal's rename field and touches the terminal menu only then")
  func closeEndsOnlyARunningRename() {
    let (navigation, _, _) = rig()
    navigation.selectSession("s1")

    navigation.toggleList()
    #expect(!terminalMenuNotified(navigation) { navigation.toggleList() }, "no terminals unfolded")

    navigation.terminalMenu = TerminalMenuState(cwd: "/p")
    navigation.toggleList()
    #expect(!terminalMenuNotified(navigation) { navigation.toggleList() }, "terminals unfolded, no rename")
    #expect(navigation.terminalMenu == TerminalMenuState(cwd: "/p"))

    navigation.terminalMenu?.beginRename("t1")
    navigation.toggleList()
    #expect(terminalMenuNotified(navigation) { navigation.toggleList() }, "a rename running")
    #expect(navigation.terminalMenu?.renaming == nil && navigation.terminalMenu?.cwd == "/p", "the field ended")
  }

  @Test("leaving the drawer closes it, and the column takes the owner's stored choice back")
  func placementChange() {
    let (navigation, _, recorder) = rig(collapsed: true)
    navigation.selectSession("s1")
    navigation.toggleList()
    navigation.noteListPlacement(.column)
    #expect(!navigation.drawerOpen)
    #expect(navigation.listHidden && !navigation.listBeside, "the column the owner hid stays hidden")
    #expect(recorder.changes.last == .drawer(false, cause: .placement))
    navigation.noteListPlacement(.drawer)
    #expect(navigation.listHidden, "a new drawer starts closed")
  }

  @Test("the split view's writes over the drawer change neither the drawer nor the stored choice")
  func splitWritesIgnored() {
    let (navigation, prefs, recorder) = rig(collapsed: false)
    navigation.selectSession("s1")
    let owner = SplitWriteMoment(appActive: true, compactWidth: false)
    navigation.splitWroteVisibility(hidesList: true, name: "detail only", at: owner)
    navigation.splitWroteVisibility(hidesList: false, name: "all", at: owner)
    #expect(!navigation.drawerOpen && !navigation.listCollapsed)
    #expect(!prefs.bool(forKey: NavigationPreferences.listCollapsed))
    #expect(recorder.changes == [.splitWriteIgnored("split visibility all", .drawer)])
  }

  @Test("the column keeps its answers")
  func column() {
    let (column, _, _) = rig(placement: .column)
    column.selectSession("s1")
    #expect(column.listBeside && column.listOnScreen && column.listLooksBeside)
    column.toggleList()
    #expect(column.listCollapsed && !column.listBeside && !column.listOnScreen)
  }
}

@Suite("list placement: the badge on the list toggle")
struct ListToggleBadgeTests {
  // Catches: the counts in another order than the dots' (blue, amber, green), a zero standing as a dot and "0", a
  // capsule over the toggle with nothing to count, and a long number crowding the capsule.
  @Test("finished, waiting, working in order; zeros hidden; 99+ above 99", arguments: [
    ((1, 2, 3), [(ListToggleBadge.Kind.finished, "1"), (.waiting, "2"), (.working, "3")]),
    ((0, 0, 4), [(.working, "4")]),
    ((12, 1, 0), [(.finished, "12"), (.waiting, "1")]),
    ((0, 0, 0), []),
    ((100, 0, 0), [(.finished, "99+")]),
  ] as [((Int, Int, Int), [(ListToggleBadge.Kind, String)])])
  func badge(counts: (Int, Int, Int), shown: [(ListToggleBadge.Kind, String)]) {
    let parts = ListToggleBadge.parts(
      .init(finished: counts.0, waiting: counts.1, working: counts.2), placement: .drawer, listHidden: true)
    #expect(parts.map(\.kind) == shown.map(\.0))
    #expect(parts.map(\.text) == shown.map(\.1))
  }

  @Test("no badge on the column or over the open drawer")
  func onlyClosedDrawer() {
    let counts = ListToggleBadge.Counts(finished: 1, waiting: 2, working: 3)
    #expect(ListToggleBadge.parts(counts, placement: .column, listHidden: true).isEmpty)
    #expect(ListToggleBadge.parts(counts, placement: .drawer, listHidden: false).isEmpty)
  }

  // Catches: a wide capsule growing leftward over the glyph, and a title that does not move aside by the overhang.
  @Test("a narrow capsule ends just past the circle; a wide one keeps clear of the glyph and grows to the right")
  func hanging() {
    let circle: CGFloat = 44
    let narrow = ListToggleBadge.overhang(width: 20, circle: circle)
    #expect(narrow == ListToggleBadge.reach)
    for width: CGFloat in [20, 40, 80, 140] {
      #expect(ListToggleBadge.leading(width: width, circle: circle) >= ListToggleBadge.leadingLimit)
      let overhang = ListToggleBadge.overhang(width: width, circle: circle)
      #expect(ListToggleBadge.leading(width: width, circle: circle) + width == circle + overhang)
    }
    #expect(ListToggleBadge.overhang(width: 140, circle: circle) > ListToggleBadge.overhang(width: 80, circle: circle))
    #expect(ListToggleBadge.overhang(width: 0, circle: circle) == 0, "no capsule, no overhang")
  }

  // Catches: VoiceOver reading the counts in another order than the capsule shows, or reading a zero.
  @Test("VoiceOver reads the shown counts in the capsule's order, joined by the catalog's comma")
  func spoken() {
    let parts = ListToggleBadge.parts(.init(finished: 2, waiting: 0, working: 5), placement: .drawer, listHidden: true)
    let expected = UICopy.list(
      [
        UICopy.listToggleBadgePartSpoken(parts[0], language: .pl),
        UICopy.listToggleBadgePartSpoken(parts[1], language: .pl),
      ], .comma, language: .pl)
    #expect(UICopy.listToggleBadgeSpoken(parts, language: .pl) == expected)
    #expect(parts.map(\.kind) == [.finished, .working])
    #expect(UICopy.listToggleBadgeSpoken([], language: .pl) == "", "no badge, no value")
  }
}

@Suite("list drawer: the pull from the left edge")
struct ListDrawerPullTests {
  // Catches: a short accidental swipe that opens the drawer, a swipe just past the threshold that springs back, and a
  // drawer pulled past its own width or back past the edge.
  @Test("opens from 40 pt when the finger lifts; shorter springs back", arguments: [
    (0, false), (20, false), (39.5, false), (40, true), (120, true),
  ] as [(CGFloat, Bool)])
  func release(travel: CGFloat, opens: Bool) {
    #expect(ListDrawerPull.opensOnRelease(translation: travel) == opens)
  }

  @Test("the drawer follows the finger within its width")
  func reveal() {
    #expect(ListDrawerPull.reveal(translation: -10, width: 320) == 0)
    #expect(ListDrawerPull.reveal(translation: 90, width: 320) == 90)
    #expect(ListDrawerPull.reveal(translation: 500, width: 320) == 320)
  }
}

@Suite("list drawer: the leftward drag that closes it")
struct ListDrawerPushTests {
  // Catches: a vertical scroll of the list or a row's own leftward swipe moving the drawer, a drawer that jumps by the
  // drag's start distance when the drag takes its direction, a rightward drag pulling it past its place, and a lift
  // that closes on a finger brought back.
  @Test("a leftward drag off the rows takes the drawer out with the finger; a vertical one or one on a row leaves it")
  func pushFollowsTheFinger() {
    let travel: CGFloat = 340
    let opens = ListDrawerPull.opens

    let scroll = ListDrawerPush(first: CGSize(width: -6, height: 20), onRows: false)
    #expect(!scroll.moves && scroll.offset(CGSize(width: -200, height: 40), travel: travel) == nil, "a vertical drag")
    #expect(!scroll.closes(CGSize(width: -200, height: 40)), "never closes the drawer")

    let row = ListDrawerPush(first: CGSize(width: -20, height: 2), onRows: true)
    #expect(!row.moves && row.offset(CGSize(width: -120, height: 0), travel: travel) == nil, "a row's own swipe")
    #expect(!row.closes(CGSize(width: -200, height: 0)), "and the row's swipe never closes the drawer")

    let push = ListDrawerPush(first: CGSize(width: -20, height: 4), onRows: false)
    #expect(push.moves)
    #expect(push.offset(CGSize(width: -20, height: 4), travel: travel) == 0, "no jump as the drag takes its direction")
    #expect(push.offset(CGSize(width: -80, height: 50), travel: travel) == 60, "the drawer follows the finger out")
    #expect(push.offset(CGSize(width: 40, height: 0), travel: travel) == 0, "never further in than its place")
    #expect(push.offset(CGSize(width: -travel - 200, height: 0), travel: travel) == travel, "never past off screen")
    #expect(push.closes(CGSize(width: -20 - opens, height: 0)), "lifted at the threshold: it closes")
    #expect(!push.closes(CGSize(width: -20 - opens + 1, height: 0)), "shorter: it goes back")
    #expect(!push.closes(CGSize(width: -30, height: 0)), "a finger brought back: it goes back")

    let rightward = ListDrawerPush(first: CGSize(width: 20, height: 4), onRows: false)
    #expect(rightward.offset(CGSize(width: 80, height: 0), travel: travel) == 0, "a rightward drag holds the drawer")
    #expect(!rightward.closes(CGSize(width: 80, height: 0)), "and never closes it")
  }

  // Catches: under Reduce Motion the drag needing the first step's distance on top of the 40 pt, though the drawer
  // never moved by it.
  @Test("under Reduce Motion the whole leftward travel counts toward closing the drawer")
  func pushUnderReduceMotion() {
    let opens = ListDrawerPull.opens
    let push = ListDrawerPush(first: CGSize(width: -20, height: 4), onRows: false)
    #expect(push.closes(CGSize(width: -opens, height: 0), reduceMotion: true), "40 pt across: it closes")
    #expect(!push.closes(CGSize(width: -opens + 1, height: 0), reduceMotion: true), "shorter: it stays")
    let row = ListDrawerPush(first: CGSize(width: -20, height: 4), onRows: true)
    #expect(!row.closes(CGSize(width: -200, height: 0), reduceMotion: true), "a row's swipe never closes it")
  }
}

@MainActor
@Suite("a drawer covers the screen: the list's or the right panel's")
struct DrawerCoversScreenTests {
  /// `drawerCoversScreen` read before every write of the list's drawer (`drawerOpen`) and of the right panel's drawer
  /// (`inspector.sheet`). Observation calls back before the write lands, so each sample is the state the previous write
  /// left; the tracking is armed again on every call.
  @MainActor
  final class Samples {
    var covered: [Bool] = []

    func watch(_ navigation: RarogNavigation, _ state: AppState) {
      withObservationTracking {
        _ = navigation.drawerOpen
        _ = navigation.inspector.sheet
      } onChange: { [weak self, weak navigation] in
        MainActor.assumeIsolated {
          guard let self, let navigation else { return }
          self.covered.append(navigation.drawerCoversScreen(state))
          self.watch(navigation, state)
        }
      }
    }
  }

  /// A phone on session `s1` with the list as a drawer, `width` its detail column, at a regular width (an unfolded
  /// phone) or a compact one (an ordinary phone).
  private func phone(width: Double = 669, regular: Bool = true) -> (RarogNavigation, AppState) {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.noteListPlacement(.drawer)
    navigation.inspector.noteLayout(columnWidth: width, eligible: regular, phone: true)
    navigation.selectSession("s1")
    return (navigation, Sample.state(session: Sample.session(id: "s1")))
  }

  // Catches: the right panel's drawer left out of the rule (its covered field took the caret from a queue take-back).
  @Test("nothing open, the list's drawer, the panel's drawer")
  func cases() {
    let (bare, state) = phone()
    #expect(!bare.drawerCoversScreen(state), "nothing open")

    let (list, _) = phone()
    list.toggleList()
    #expect(list.drawerOpen)
    #expect(list.drawerCoversScreen(state), "the list's drawer")

    let (panel, _) = phone()
    panel.pressInspectorButton(state, phone: true)
    #expect(panel.inspectorSheetSession(state) == "s1")
    #expect(panel.drawerCoversScreen(state), "the panel's drawer")
  }

  // Catches: the panel's drawer on an ordinary phone, in portrait or in landscape, not counted as covering, so the
  // covered field took the keys from code under it.
  @Test(
    "the panel's drawer covers the screen at every phone width, in portrait and in landscape",
    arguments: [(402.0, false), (874.0, false), (956.0, true)])
  func everyPhoneWidth(width: Double, regular: Bool) {
    let (panel, state) = phone(width: width, regular: regular)
    panel.pressInspectorButton(state, phone: true)
    #expect(panel.inspectorSheetSession(state) == "s1")
    #expect(panel.drawerCoversScreen(state), "\(width) pt")
  }

  // Catches: the cover a lift's opening gives outliving it. With no drawer over it the screen stayed covered: its
  // message field took no caret and its keys did nothing until the next drawer closed. And the toggle (Cmd+B, the
  // header, the menu) in those frames opening the drawer it should close, as it closes the drawer the user sees.
  @Test(
    "a lift's opening covers the screen until a word on the drawer, a new screen or the column ends it",
    arguments: ["Esc or a tap", "the toggle", "another screen", "the same screen picked again", "the column"])
  func liftOpeningEnds(end: String) {
    let (navigation, state) = phone()
    navigation.noteListDrawerOpening()
    #expect(!navigation.drawerOpen, "the open state waits for its flip")
    #expect(navigation.drawerCoversScreen(state), "covered from the lift")
    switch end {
    case "Esc or a tap": navigation.closeDrawerFromOutside()
    case "the toggle": navigation.toggleList()
    case "another screen": navigation.selectSession("s2")
    case "the same screen picked again": navigation.selectSession("s1")
    default: navigation.noteListPlacement(.column)
    }
    #expect(!navigation.drawerOpen, "no drawer over the screen")
    #expect(!navigation.drawerCoversScreen(state), "uncovered")
    // The column leaves the opening to the drawer's view, which ends it as it goes.
    if end != "the column" {
      #expect(navigation.screenUncovers == 1, "a screen that held a receipt back under it looks again")
    }
  }

  // Catches: the screen uncovered for a moment between the lift and the flip that opens the drawer, also for an
  // observer called as the open state is written (it reads the state before the write lands, so an opening ended
  // before the write left it both closed and not opening).
  @Test("a lift's opening hands the cover to the open drawer at the flip")
  func liftOpeningFlips() {
    let (navigation, state) = phone()
    navigation.noteListDrawerOpening()
    #expect(navigation.listDrawerOpens)
    let samples = Samples()
    samples.watch(navigation, state)
    navigation.setDrawerOpen(true, cause: .swipe)
    navigation.endListDrawerOpening()
    #expect(navigation.drawerOpen)
    #expect(navigation.drawerCoversScreen(state), "covered by the open drawer")
    #expect(!samples.covered.isEmpty, "the flip observed: \(samples.covered)")
    #expect(samples.covered.allSatisfy { $0 }, "covered at every write of the flip: \(samples.covered)")
    #expect(navigation.screenUncovers == 0, "an opening that flips open uncovers nothing")
  }

  // Catches, for the right panel's drawer: the cover a lift's opening gives outliving it, so the screen's field took
  // no caret and its keys did nothing with no drawer over it; and the button or Cmd+I in those frames opening the
  // drawer they should close, as they close the drawer the user sees.
  @Test(
    "a lift's opening of the panel covers the screen until a word on the drawer, the list's drawer or a new screen ends it",
    arguments: ["Esc or a tap", "the button", "Cmd+I", "the list's drawer", "another screen", "the same screen picked again"])
  func panelLiftOpeningEnds(end: String) {
    let (navigation, state) = phone()
    navigation.noteInspectorDrawerOpening()
    #expect(navigation.inspectorSheetSession(state) == nil, "the sheet waits for its flip")
    #expect(navigation.drawerCoversScreen(state), "covered from the lift")
    switch end {
    case "Esc or a tap": navigation.closeInspectorSheet()
    case "the button": navigation.pressInspectorButton(state, phone: true)
    case "Cmd+I": #expect(navigation.toggleInspector(state) == .closed)
    case "the list's drawer": navigation.toggleList()
    case "another screen": navigation.selectSession("s2")
    default: navigation.selectSession("s1")
    }
    #expect(navigation.inspectorSheetSession(state) == nil, "the panel's drawer stays closed")
    #expect(navigation.screenUncovers == 1, "a screen that held a receipt back under it looks again")
    if end == "the list's drawer" {
      #expect(navigation.drawerOpen && navigation.drawerCoversScreen(state), "the list's drawer took its place")
    } else {
      #expect(!navigation.drawerCoversScreen(state), "uncovered")
    }
  }

  // Catches: the screen uncovered for a moment between the lift and the flip that opens the panel's drawer, also for
  // an observer called as the sheet is written.
  @Test("a lift's opening of the panel hands the cover to the open drawer at the flip")
  func panelLiftOpeningFlips() {
    let (navigation, state) = phone()
    navigation.noteInspectorDrawerOpening()
    #expect(navigation.inspectorDrawerOpens)
    let samples = Samples()
    samples.watch(navigation, state)
    navigation.openInspectorSheet(sessionId: "s1", anchor: InspectorModel.backgroundAnchor)
    #expect(!navigation.inspectorDrawerOpens, "the flip ends the opening")
    #expect(navigation.drawerCoversScreen(state), "covered by the open drawer")
    #expect(!samples.covered.isEmpty, "the flip observed: \(samples.covered)")
    #expect(samples.covered.allSatisfy { $0 }, "covered at every write of the flip: \(samples.covered)")
    #expect(navigation.screenUncovers == 0, "an opening that flips open uncovers nothing")
  }

  // Catches: a screen that held a result's receipt or a message's reading back under a drawer not looking again when
  // the drawer leaves it, and so waiting for the next frame from the server; and a drawer's opening counted as an end.
  @Test("the screen comes out from under a drawer once for each drawer that closes over it")
  func uncovers() {
    let (navigation, state) = phone()
    navigation.toggleList()
    navigation.pressInspectorButton(state, phone: true)
    #expect(navigation.inspectorSheetSession(state) == "s1", "the panel's drawer took the list's place")
    let before = navigation.screenUncovers
    navigation.closeInspectorSheet()
    #expect(navigation.screenUncovers == before + 1, "the panel's drawer closed")
    navigation.closeInspectorSheet()
    navigation.closeDrawerFromOutside()
    #expect(navigation.screenUncovers == before + 1, "a close with no drawer open uncovers nothing more")
    navigation.toggleList()
    #expect(navigation.screenUncovers == before + 1, "an opening is no end")
    navigation.toggleList()
    #expect(navigation.screenUncovers == before + 2, "the list's drawer closed")
    navigation.pressInspectorButton(state, phone: true)
    navigation.selectSession("s2")
    #expect(navigation.screenUncovers == before + 3, "another screen took the panel's drawer down")
  }

  // Catches: one drawer opened over the other letting the screen go uncovered for a moment, in which the covered
  // field or screen would take the keys back from the drawer that opens: the second drawer's opening closing the first
  // before it sets itself. The navigation's change trace comes only at the end of the list's change and the panel's
  // sheet writes none, so the samples come from observing both writes.
  @Test("one drawer opened over the other keeps the screen covered at every step", arguments: [true, false])
  func handover(listFirst: Bool) {
    let (navigation, state) = phone()
    let openList = { navigation.toggleList() }
    let openPanel = { navigation.pressInspectorButton(state, phone: true) }
    (listFirst ? openList : openPanel)()
    let samples = Samples()
    samples.watch(navigation, state)
    // The change trace and the end are checked apart from the observer's samples, so they cannot make up its count.
    var checks: [Bool] = []
    navigation.changeTrace = { [weak navigation] _ in checks.append(navigation?.drawerCoversScreen(state) ?? false) }
    (listFirst ? openPanel : openList)()
    checks.append(navigation.drawerCoversScreen(state))
    #expect(navigation.drawerOpen != listFirst, "the second drawer is the one open")
    #expect((navigation.inspectorSheetSession(state) != nil) == listFirst)
    // The observer samples before each of the two writes: fewer means a write went unseen.
    #expect(samples.covered.count >= 2, "both writes observed: \(samples.covered)")
    #expect(samples.covered.allSatisfy { $0 }, "covered before every write: \(samples.covered)")
    #expect(checks.allSatisfy { $0 }, "covered after the list's change and at the end: \(checks)")
  }
}

@Suite("list drawer: the slide of a flip without a lift")
struct ListDrawerFlipSlideTests {
  // Catches: a drag that took the drawer over in the two frames before a lift's flip got a slide for that flip, which
  // the drag's own first step made look like a move. The slide carried the drawer back to its place and out again
  // under a finger that stood still.
  @Test("a flip slides the drawer from where it stood, but not while a finger holds it")
  func flipUnderAFinger() {
    let closed = ListDrawerDrawn(open: false, full: false, held: false, offset: -364, dim: 0)
    let open = ListDrawerDrawn(open: true, full: false, held: false, offset: 0, dim: 0.25)
    #expect(closed.slide(to: open, reduceMotion: false)?.box == -364, "the toggle opens: the drawer slides in")

    // A lift's opening stands at its rest; the drag's take-over runs its flip with the drag's first step.
    let rest = ListDrawerDrawn(open: false, full: false, held: false, offset: 0, dim: 0.25)
    let pushed = ListDrawerDrawn(open: true, full: false, held: true, offset: -100, dim: 0.18)
    #expect(rest.slide(to: pushed, reduceMotion: false) == nil, "the drag moves the drawer, no slide")
    // A lift's close, taken over by a swipe that pulls the drawer.
    let pulled = ListDrawerDrawn(open: false, full: false, held: true, offset: -250, dim: 0.06)
    #expect(open.slide(to: pulled, reduceMotion: false) == nil, "the swipe moves the drawer, no slide")
  }
}
