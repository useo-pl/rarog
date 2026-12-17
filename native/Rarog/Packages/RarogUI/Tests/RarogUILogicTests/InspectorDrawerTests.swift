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

  // Catches: a push or a link to the session already on screen closing only the list's drawer, so the panel's drawer
  // stayed over the screen the push meant to show.
  @Test("the session already on screen picked again closes the drawer; a form stays")
  func samePickCloses() {
    let state = claudeState()
    for landscape in [false, true] {
      let navigation = unfolded(landscape: landscape)
      let open = {
        if navigation.inspectorSheetSession(state) == nil { navigation.pressInspectorButton(state, phone: true) }
        #expect(navigation.inspectorSheetSession(state) == "s1", "landscape \(landscape): the drawer stands")
      }
      open()
      navigation.openPushTarget(PushTarget(sessionId: "s1"), state: state)
      #expect(navigation.inspectorSheetSession(state) == nil, "landscape \(landscape): a push to the open session")
      #expect(navigation.detail == .session("s1"))

      open()
      navigation.selectSession("s1")
      #expect(navigation.inspectorSheetSession(state) == nil, "landscape \(landscape): its row picked again")

      open()
      navigation.openSheet(.newSession(NewSessionRequest(cwd: "/Users/demo/rarog")))
      navigation.selectSession("s1")
      #expect(navigation.inspectorSheetSession(state) == nil, "landscape \(landscape): under a form too")
      #expect(navigation.sheet?.isForm == true, "landscape \(landscape): the form stays")
    }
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
    // (669 pt, none), an iPhone 17 in landscape (874 pt, 62 pt of safe area at each side) and a 375 pt phone.
    for (screen, leading, trailing) in [(951.0, 0.0, 88.0), (669.0, 0.0, 0.0), (874.0, 62.0, 62.0), (375.0, 0.0, 0.0)] {
      let width = InspectorDrawerMotion.frameWidth(window: screen)
      let boxMinX = screen - trailing - width
      let end = boxMinX + InspectorDrawerMotion.travel(width: width, trailingSafeArea: trailing)
      let shadow = end - InspectorDrawerMotion.shadowReach
      #expect(boxMinX >= leading, "\(screen) pt: the box stands inside the safe area")
      #expect(shadow >= screen, "\(screen) pt: the box ends at \(end), its shadow at \(shadow)")
    }
  }

  // Catches: the drawer at its full default width on a narrow phone, which left less of the dimmed session to tap
  // than the list's drawer leaves.
  @Test("the drawer leaves 64 pt of the session beside it on a narrow phone, and keeps 320 pt where there is room")
  func widthLeavesAStrip() {
    #expect(InspectorDrawerMotion.frameWidth(window: 375) == 311, "a 375 pt phone")
    #expect(InspectorDrawerMotion.frameWidth(window: 384) == 320, "the narrowest window at the full width")
    #expect(InspectorDrawerMotion.frameWidth(window: 402) == 320, "an iPhone 17 in portrait")
    #expect(InspectorDrawerMotion.frameWidth(window: 874) == 320, "an iPhone 17 in landscape")
  }

  // Catches: a box that jumps to its place or off screen under the finger instead of following it from beyond the
  // trailing edge, and a dim that does not deepen with it.
  @Test("a swipe from the right edge brings the box in with the finger from beyond the trailing edge")
  func pullFollowsTheFinger() {
    let travel = CGFloat(InspectorDrawerMotion.travel(width: 320, trailingSafeArea: 88))
    #expect(InspectorDrawerMotion.pulled(inward: 0, travel: travel) == travel, "the swipe's start: off screen")
    #expect(InspectorDrawerMotion.pulled(inward: -15, travel: travel) == travel, "never back past the start")
    #expect(InspectorDrawerMotion.pulled(inward: travel / 2, travel: travel) == travel / 2, "halfway with the finger")
    #expect(InspectorDrawerMotion.pulled(inward: travel + 60, travel: travel) == 0, "never past its place")

    #expect(InspectorDrawerMotion.shade(offset: travel, travel: travel) == 0, "off screen: no dim")
    #expect(InspectorDrawerMotion.shade(offset: travel / 2, travel: travel) == 0.5, "halfway: half the dim")
    #expect(InspectorDrawerMotion.shade(offset: 0, travel: travel) == 1, "in place: the full dim")
    #expect(InspectorDrawerMotion.shade(offset: 0, travel: 0) == 1, "before the first measurement: the full dim")
  }

  // Catches: a gesture that takes the box from a slide still under way and moves it from its own start instead of
  // from where the box stands on screen: a pull would throw a box sliding out back to off screen, a drag a box
  // sliding in back to its place.
  @Test("a gesture that takes the box from a slide moves it on from where it stands on screen")
  func takenFromASlide() {
    let travel = CGFloat(InspectorDrawerMotion.travel(width: 320, trailingSafeArea: 0))
    let pull = InspectorDrawerMotion.taken(stands: 100, pull: true, travel: travel)
    #expect(pull == travel - 100, "a pull starts as far in as the box stands")
    #expect(InspectorDrawerMotion.pulled(inward: pull, travel: travel) == 100, "so the box stays where it stands")
    #expect(InspectorDrawerMotion.pulled(inward: pull + 30, travel: travel) == 70, "and comes in with the finger")
    #expect(InspectorDrawerMotion.taken(stands: travel + 50, pull: true, travel: travel) == 0, "no further than off")

    let push = InspectorDrawerMotion.taken(stands: 100, pull: false, travel: travel)
    #expect(push == 100, "a drag starts as far out as the box stands")
    let drag = InspectorDrawerPush(first: CGSize(width: 20, height: 0))
    #expect(drag.offset(CGSize(width: 20 + push, height: 0), travel: travel) == 100, "so the box stays where it stands")
    #expect(InspectorDrawerMotion.taken(stands: -8, pull: false, travel: travel) == 0, "never in past its place")
  }

  // Catches: a vertical scroll of the panel moving the drawer, a box that jumps by the drag's start distance when the
  // drag takes its direction, and a lift that closes on a finger brought back.
  @Test("a rightward drag on the open drawer pushes the box out with the finger; a vertical one leaves it")
  func pushFollowsTheFinger() {
    let travel = CGFloat(InspectorDrawerMotion.travel(width: 320, trailingSafeArea: 0))
    let opens = ListDrawerPull.opens

    let scroll = InspectorDrawerPush(first: CGSize(width: 6, height: 20))
    #expect(scroll.offset(CGSize(width: 200, height: 40), travel: travel) == nil, "a vertical drag scrolls the panel")
    #expect(!scroll.closes(CGSize(width: 200, height: 40)), "and never closes the drawer")

    let push = InspectorDrawerPush(first: CGSize(width: 20, height: 4))
    #expect(push.offset(CGSize(width: 20, height: 4), travel: travel) == 0, "no jump when the drag takes its direction")
    #expect(push.offset(CGSize(width: 80, height: 50), travel: travel) == 60, "the box follows the finger across")
    #expect(push.offset(CGSize(width: -40, height: 0), travel: travel) == 0, "never further in than its place")
    #expect(push.offset(CGSize(width: travel + 200, height: 0), travel: travel) == travel, "never past off screen")
    #expect(push.closes(CGSize(width: 20 + opens, height: 0)), "lifted at the threshold: it closes")
    #expect(!push.closes(CGSize(width: 20 + opens - 1, height: 0)), "shorter: it goes back")
    #expect(!push.closes(CGSize(width: 30, height: 0)), "a finger brought back: it goes back")

    let leftward = InspectorDrawerPush(first: CGSize(width: -20, height: 4))
    #expect(leftward.offset(CGSize(width: -60, height: 0), travel: travel) == 0, "a leftward drag holds the box")
  }

  // Catches: a flick that closes neither drawer because the main thread was busy as it began, so the drag's first step
  // came late, far across, and only the travel after that step counted toward the threshold.
  @Test(
    "a drag whose first step comes late still closes the drawer on a long lift; a short one goes back",
    arguments: ["panel", "list"])
  func pushWithALateFirstStep(drawer: String) {
    // The panel's drag closes rightward; the list's, the same rule mirrored, leftward.
    let side: CGFloat = drawer == "panel" ? 1 : -1
    let closes = { (first: CGFloat, lift: CGFloat) -> Bool in
      let first = CGSize(width: side * first, height: 4), lift = CGSize(width: side * lift, height: 0)
      return drawer == "panel"
        ? InspectorDrawerPush(first: first).closes(lift)
        : ListDrawerPush(first: first, onRows: false).closes(lift)
    }
    #expect(closes(150, 160), "a flick whose first step came 150 pt across closes the drawer")
    #expect(closes(100, 100), "lifted at the late first step: the travel before it counts too")
    #expect(!closes(20, 52), "a short drag whose first step came on time goes back")
    #expect(!closes(150, 30), "a finger brought back goes back")
    #expect(!closes(-80, 0), "a late first step the other way, lifted where it began, goes back")
  }

  // Catches: under Reduce Motion the drag needing the first step's distance on top of the 40 pt (some 60 pt), though
  // the box never moved by it.
  @Test("under Reduce Motion the whole horizontal travel of a drag on the open drawer counts toward closing it")
  func pushUnderReduceMotion() {
    let opens = ListDrawerPull.opens
    let push = InspectorDrawerPush(first: CGSize(width: 20, height: 4))
    #expect(push.closes(CGSize(width: opens, height: 0), reduceMotion: true), "40 pt across: it closes")
    #expect(!push.closes(CGSize(width: opens - 1, height: 0), reduceMotion: true), "shorter: it stays")
    #expect(!push.closes(CGSize(width: opens, height: 0)), "with motion the box's travel from the first step counts")

    let scroll = InspectorDrawerPush(first: CGSize(width: 6, height: 20))
    #expect(!scroll.closes(CGSize(width: 200, height: 40), reduceMotion: true), "a vertical drag never closes it")
    let leftward = InspectorDrawerPush(first: CGSize(width: -20, height: 4))
    #expect(!leftward.closes(CGSize(width: -80, height: 0), reduceMotion: true), "nor does a leftward one")
  }

  // Catches: a drag across a file row of the open drawer ending as that row's tap, which opened the file's diff on a
  // short drag and, on a long one, closed the drawer and opened the diff.
  @Test("a drag across the drawer holds the rows' taps until a moment after the lift; a plain tap passes")
  func tapGateHoldsDuringDrag() {
    let gate = InspectorDrawerTapGate()
    let lift = Date(timeIntervalSinceReferenceDate: 1000)
    #expect(gate.passes(at: lift), "no drag: a tap opens the row")
    gate.release(at: lift)
    #expect(gate.passes(at: lift), "a lift without a drag holds nothing")

    gate.hold()
    #expect(!gate.passes(at: lift), "during the drag")
    gate.release(at: lift)
    #expect(!gate.passes(at: lift), "the row's tap that comes with the lift")
    #expect(!gate.passes(at: lift.addingTimeInterval(InspectorDrawerTapGate.linger / 2)), "or just after it")
    #expect(gate.passes(at: lift.addingTimeInterval(InspectorDrawerTapGate.linger)), "the next tap opens the row")
    gate.release(at: lift.addingTimeInterval(5))
    #expect(gate.passes(at: lift.addingTimeInterval(5)), "a second report of the same lift holds nothing")
  }

  @Test("a flip with no lift slides the host from where the box stood; none under a finger or after a lift")
  func flipSlide() {
    let travel: CGFloat = 382, depth = 0.25
    let closed = InspectorDrawerDrawn(session: nil, held: false, place: travel, dim: 0)
    let open = InspectorDrawerDrawn(session: "s1", held: false, place: 0, dim: depth)
    let opening = closed.slide(to: open, reduceMotion: false)
    #expect(opening?.box == travel && opening?.out == 0, "the button opens: the host comes in from off screen")
    #expect(opening?.dim == -depth, "and the dim from none")
    let closing = open.slide(to: closed, reduceMotion: false)
    #expect(closing?.box == 0 && closing?.out == travel, "a tap closes: the host goes out and stays off screen")
    #expect(closing?.dim == depth, "and the dim from its depth")
    #expect(closed.slide(to: open, reduceMotion: true) == nil, "Reduce Motion: no slide")
    #expect(open.slide(to: open, reduceMotion: false) == nil, "no flip: no slide")

    // A lift's slides put the box at its rest before the sheet flips, so the flip lands where the box stands.
    let liftOpened = InspectorDrawerDrawn(session: nil, held: false, place: 0, dim: depth)
    #expect(liftOpened.slide(to: open, reduceMotion: false) == nil, "the lift's opening flip: no second slide")
    let liftClosed = InspectorDrawerDrawn(session: "s1", held: false, place: travel, dim: 0)
    #expect(liftClosed.slide(to: closed, reduceMotion: false) == nil, "the lift's closing flip: no second slide")

    // A finger holds the box, or a settle after one carries it: SwiftUI moves it, no slide.
    let pushed = InspectorDrawerDrawn(session: "s1", held: true, place: 120, dim: 0.17)
    let pushedClosed = InspectorDrawerDrawn(session: nil, held: true, place: 120, dim: 0.17)
    #expect(pushed.slide(to: pushedClosed, reduceMotion: false) == nil, "closed from elsewhere under the finger")
    let settling = InspectorDrawerDrawn(session: nil, held: true, place: travel, dim: 0)
    let reopened = InspectorDrawerDrawn(session: "s1", held: true, place: 0, dim: depth)
    #expect(settling.slide(to: reopened, reduceMotion: false) == nil, "opened again during a settle off screen")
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
