#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The session's right panel as a drawer over the session on every phone, at any width and in both orientations
// (`InspectorPresentation.drawer`), cut on a narrow phone as the list's drawer is. It slides in from beyond the
// screen's trailing edge over a dimmed session, which keeps its width, and leaves past that edge
// (`InspectorDrawerMotion`). The list stays as it is. It opens from the header's panel button, Cmd+I, the status line,
// the background pill and a leftward swipe on a Claude session (the window's swipe, `PanelSwipeHost`); a tap or a
// rightward drag on the dimmed session or the panel, the button, Cmd+I, Esc and VoiceOver's escape gesture close it.
// The leftward swipe and the rightward drag move the box under the finger,
// the dim following (`InspectorDrawerPush`), and on the lift it settles open or closed from where it stands. The open
// state is the phone's `inspector.sheet` (`Model/InspectorSheet.swift`), so another screen or the list's drawer takes
// it down. The open drawer holds the keyboard (`InspectorDrawerKeyResponder`): the covered session's message field and
// cards get no keys, and the field gets its focus back when the drawer closes. The swipe rests while anything is
// presented in the window or the session search window stands. Owner: panel.

struct InspectorDrawer: View {
  let store: RarogStore
  let navigation: RarogNavigation
  /// The window lays the panel out as this drawer (`inspectorPresentation(phone:) == .drawer`).
  let active: Bool
  /// The drawer's frame for the window (`InspectorDrawerMotion.frameWidth(window:)`).
  let width: CGFloat
  /// The window's swipe, which this drawer follows.
  let followers: PanelSwipeFollowers
  /// The panel's changes in the directory are the last known state (`inspectorGitStale`).
  let gitStale: (String) -> Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The session search window: an overlay in front of the session, not a presentation.
  @Environment(SessionSearch.self) private var search: SessionSearch?
  /// The window's safe area beside the trailing edge, which the box crosses on its way off screen.
  @State private var trailingSafeArea: CGFloat = 0
  /// The box held off its place by a finger, or settling off screen after one; `nil` = it stands where the open state
  /// puts it.
  @State private var hold: Hold?
  /// Counts the settles off screen, so a settle that finishes late does not let go of a newer hold or rest.
  @State private var settles = 0
  /// The direction of the drag on the open drawer under way.
  @State private var push: InspectorDrawerPush?
  /// A drag on the open drawer is under way; it goes back to `false` also when the system cancels the drag.
  @GestureState private var pushing = false
  /// The panel's rows wait while a drag on the drawer runs across them.
  @State private var tapGate = InspectorDrawerTapGate()
  /// The window's link opening, which the panel's link rows reach through ``tapGate``.
  @Environment(\.openURL) private var openURL
  /// The drawer's helper objects, made once per identity of the drawer (`InspectorDrawerParts`).
  @StateObject private var parts = InspectorDrawerParts()
  /// The box after a lift, at its place in the host while the host's slide carries it on screen: open until the sheet
  /// is set two frames later, closed until the host has carried it off screen. `nil` = where the open state and a
  /// finger put it.
  @State private var rest: Rest?
  /// The last slide, which the dim's update starts.
  @State private var slide: DrawerSlide.Slide?
  /// The session the drawer stood open for as last drawn; in the update that closes it, the box it keeps at its place
  /// while the host's slide carries it off screen.
  @State private var drawnSession: String?

  /// The box off its place: `sessionId` keeps it on screen while the drawer is closed (pulled by a swipe, or
  /// sliding out after a drag closed it), `offset` is how far out it stands, `finger` whether a finger holds it.
  private struct Hold: Equatable {
    let sessionId: String
    var offset: CGFloat
    var finger: Bool
  }

  /// The box of `sessionId` after a lift that sent the drawer `open` or closed.
  private struct Rest: Equatable {
    let sessionId: String
    let open: Bool
  }

  /// The dim over the session beside the open drawer, as deep as the list drawer's.
  private static var dim: Double { ListDrawer<EmptyView>.dim }

  var body: some View {
    let state = store.state
    let sessionId = active ? navigation.inspectorSheetSession(state) : nil
    let travel = self.travel
    // A close with no lift keeps the box at its place in the host from its own update on (`flipped(from:to:)`).
    let rest = self.rest ?? leaving(sessionId)
    // Over the open drawer only a finger holds the box: one opened again during a settle off screen stands in place.
    let held = sessionId == nil || hold?.finger == true ? hold : nil
    let shown = rest?.sessionId ?? sessionId ?? held?.sessionId
    // After a lift and on a flip the box stands at its place in the host, and the host's slide carries it
    // (`DrawerSlide`).
    let offset = rest == nil ? held?.offset ?? 0 : 0
    // Who takes touches from a lift or a flip on: the box and the dim from the lift that opens the drawer, the
    // uncovered session from the one that closes it, before the sheet flips, and from the close's own update.
    let covering = rest.map(\.open) ?? (sessionId != nil)
    let shade = dim(shown: shown, offset: offset, rest: rest)
    let drawn = InspectorDrawerDrawn(
      session: sessionId, held: hold != nil,
      place: rest.map { $0.open ? 0 : travel } ?? (shown == nil ? travel : offset), dim: shade)
    ZStack(alignment: .trailing) {
      DrawerDim(opacity: shade, slide: slide, motion: parts.motion, identifier: "inspector.drawer.dim")
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      // Always in the tree: clear while no box stands, taking touches only while the drawer covers the session. A view
      // that leaves with a transition keeps its last hit testing and tap until the transition ends, some 0.45 s after
      // the close, so a tap on the uncovered session in that time would close the closed drawer again.
      Color.clear
        .contentShape(Rectangle())
        .onTapGesture { navigation.closeInspectorSheet() }
        // Before the tap: a tap takes a touch that moved some 30 pt, so a short drag the box followed would close
        // the drawer on the lift instead of letting the box go back.
        .highPriorityGesture(pushGesture(minimumDistance: 12, travel: travel))
        // Last, so the gestures extend with the dim: a content shape taken after it covered only the safe area, and
        // a tap or swipe beside a landscape phone's sensor housing reached the session under the dim.
        .ignoresSafeArea()
        .allowsHitTesting(covering)
        .accessibilityHidden(true)
      if active {
        host(shown: shown, sessionId: sessionId, covering: covering, offset: offset, travel: travel)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingSafeArea = $0 }
    // A flip of the sheet moves the box by a slide outside the main thread (`flipped(from:to:)`), so SwiftUI animates
    // nothing of it, also under a caller's animation; under Reduce Motion the box fades by SwiftUI.
    .animation(sheetAnimation, value: sessionId)
    .onChange(of: pushing) { _, now in
      if !now { pushCancelled() }
    }
    // Initial too: the session of a drawer that appears open is the one a close keeps.
    .onChange(of: drawn, initial: true) { old, new in flipped(from: old, to: new, travel: travel) }
    // The drawer gone (another screen takes the window): a lift's opening ends first, so the flip still waiting for
    // its frames, run at once, leaves the drawer closed, and a close the lift asked for lands.
    .onDisappear {
      navigation.endInspectorDrawerOpening()
      parts.motion.finish()
    }
    .background {
      if active {
        PanelSwipeFollow(
          followers: followers, side: .panel, moved: { inward in swipeMoved(inward, travel: travel) },
          ended: { inward in swipeEnded(inward, travel: travel) }, began: { _ in swipeBegan() })
      }
    }
  }

  /// The drawer's host: a navigation stack that stands while the drawer is active, so a gesture never builds it, and
  /// whose view carries the whole box, its rim, its shadow and the screen inset beside it (the drawer's
  /// `DrawerSlide.box`). The panel stands in it only while a box is shown, so a closed drawer builds no panel and
  /// starts none of its reads. The stack takes no touches while the drawer does not cover the session, so the session
  /// under it keeps them.
  private func host(
    shown: String?, sessionId: String?, covering: Bool, offset: CGFloat, travel: CGFloat
  ) -> some View {
    let reach = CGFloat(InspectorDrawerMotion.shadowReach)
    return NavigationStack {
      ZStack(alignment: .trailing) {
        if let shown { panel(shown, sessionId: sessionId, covering: covering, offset: offset, travel: travel) }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
      // The box's coming and going animates inside the stack's own host too.
      .animation(sheetAnimation, value: sessionId)
      .toolbar(.hidden, for: .navigationBar)
      // The dimmed session shows around the box: beside it, in the screen inset and under its corners and shadow.
      .containerBackground(Color.clear, for: .navigation)
      .background { InspectorDrawerHost(outOfTree: sessionId == nil, motion: parts.motion) }
    }
    // As wide as the box's shadow reaches beside it: the navigation controller's view clips to its bounds.
    .frame(width: width + reach)
    // Only the box takes touches, where it stands under a finger: the strips beside it (its shadow, the screen inset,
    // the trailing safe area the stack's view extends into) stay the dim's. The stack itself stays in place: moved, its
    // view would cross into the trailing safe area and lay the box out narrower.
    .contentShape(InspectorDrawerBoxShape(leading: reach + offset, trailing: ControlMetrics.Box.screenInset - offset))
    .allowsHitTesting(covering)
    // On the stack as on the list's: the panel's own traits reach only the stack's host, and the session beside it
    // stands in another.
    .accessibilityHidden(sessionId == nil)
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(sessionId != nil ? .isModal : [])
    .accessibilityAction(.escape) { navigation.closeInspectorSheet() }
  }

  /// The panel in its box for session `shown`, `offset` out of its place.
  private func panel(
    _ shown: String, sessionId: String?, covering: Bool, offset: CGFloat, travel: CGFloat
  ) -> some View {
    let state = store.state
    return InspectorPanel(
      store: store, sessionId: shown, gitStale: gitStale(shown), placement: .drawer(width: Double(width)))
      .padding(.trailing, ControlMetrics.Box.screenInset)
      .modifier(DetailChrome())
      // The panel measures the keyboard itself (`KeyboardProbe`); SwiftUI does not shrink it a second time.
      .ignoresSafeArea(.keyboard)
      // The rows' taps (a file's diff or preview, a folder, a link) wait while a drag runs across them.
      .environment(\.inspectorDrawerTapGate, tapGate)
      .environment(\.openURL, OpenURLAction { [tapGate, openURL] url in
        if tapGate.passes() { openURL(url) }
        return .handled
      })
      // A rightward drag over the panel pushes it out too; the panel's own vertical scroll keeps working.
      .simultaneousGesture(pushGesture(minimumDistance: 20, travel: travel))
      // The app's toast at the bottom of the drawer: the session screen shows none while the panel is open.
      .modifier(ToastOverlay(
        navigation: navigation, placement: ToastPlacement.resolve(navigation: navigation, state: state),
        slot: .inspectorSheet))
      // The open drawer takes the keyboard from the covered session (a box only pulled by a swipe does not);
      // Esc closes it. The panel's own field (the files search) passes an empty field's Esc on to the shortcut
      // below.
      // It leaves with the drawer's motion, not at the flip: handing the keys back is main-thread work that would
      // otherwise fall in the closing flip's update and hold back the slide's first frame.
      .background {
        if sessionId != nil {
          InspectorDrawerKeys { navigation.closeInspectorSheet() }
            .transition(AnyTransition.opacity.animation(surface))
        }
      }
      .dismissOnEscape { navigation.closeInspectorSheet() }
      .allowsHitTesting(covering)
      .accessibilityHidden(sessionId == nil)
      .accessibilityAddTraits(sessionId != nil ? .isModal : [])
      .accessibilityAction(.escape) { navigation.closeInspectorSheet() }
      .offset(x: offset)
      .id(shown)
      .transition(reduceMotion ? .opacity : .offset(x: travel))
  }

  /// The swipe opens the panel only over a Claude session with nothing else in front of it: no list drawer, no window
  /// or form of the app.
  private func opensFromSwipe(_ state: AppState) -> Bool {
    navigation.inspectorSession(state) != nil && !navigation.drawerOpen && navigation.sheet == nil
      && navigation.popup == nil
  }

  /// What the navigation does not know stands in front of the session: a controller presented in `window` (the model
  /// pill's popover, the usage sheet, a confirmation, by the root or any child) or the session search window. The
  /// window's swipe neither begins nor goes on then, and the open drawer does not take the keyboard back.
  @MainActor
  static func edgeBlocked(window: UIWindow?, search: SessionSearch?) -> Bool {
    search?.windowShown == true || SessionSearchPresentationGate.isBlocked(window)
  }

  private var surface: Animation? { Motion.animation(for: .surface, reduceMotion: reduceMotion) }

  /// The SwiftUI animation of the box and the dim as the sheet is set or cleared: only under Reduce Motion, where the
  /// box fades, and for a box a settle off screen still moves; elsewhere a slide moves them (`flipped(from:to:)`) and
  /// a finger holds the box (a gesture that takes the box over from a lift runs that lift's flip first, and the finger
  /// moves the box on from there).
  private var sheetAnimation: Animation? { reduceMotion || hold?.finger == false ? surface : nil }

  /// How far the box travels off its place to be off screen.
  private var travel: CGFloat {
    CGFloat(InspectorDrawerMotion.travel(width: Double(width), trailingSafeArea: Double(trailingSafeArea)))
  }

  /// The open drawer's session, as the body reads it.
  private var openSession: String? {
    active ? navigation.inspectorSheetSession(store.state) : nil
  }

  /// The dim's opacity: at the rest after a lift, deepening with the box a finger brings in and lifting as it pushes
  /// the box out. A gesture that took the box from a slide carries how far the dim on screen stood from its own then
  /// (`InspectorDrawerParts.dimTaken`), so the dim goes on from there instead of jumping.
  private func dim(shown: String?, offset: CGFloat, rest: Rest?) -> Double {
    guard shown != nil else { return 0 }
    if let rest { return rest.open ? Self.dim : 0 }
    return hold?.finger == true ? heldDim(offset) : ownDim(offset)
  }

  /// The dim's opacity with a finger holding the box `offset` out, from where a take-over left it.
  private func heldDim(_ offset: CGFloat) -> Double {
    min(max(ownDim(offset) + parts.dimTaken, 0), Self.dim)
  }

  /// The dim's opacity by the box's place alone.
  private func ownDim(_ offset: CGFloat) -> Double {
    Self.dim * InspectorDrawerMotion.shade(offset: offset, travel: travel)
  }

  // MARK: - The leftward swipe on the session

  /// The window's swipe took the closed drawer, maybe while the host still carries a box off screen after a lift: the
  /// pull goes on from where the box stands on screen (`DrawerSlide.takeOver()`), not from off screen, and the dim from
  /// how dark it is there.
  private func swipeBegan() {
    guard !reduceMotion else { return }
    let leaving = rest.flatMap { $0.open ? nil : $0.sessionId }
    let left = takeOver()
    guard let leaving else { return }
    let stands = min(max(0, left.box), travel)
    let same = leaving == navigation.inspectorSession(store.state)
    withoutAnimation {
      rest = nil
      // The box stays built under the finger, where it stands: the same session's box goes on.
      if same { hold = Hold(sessionId: leaving, offset: stands, finger: true) }
    }
    guard same else { return }
    parts.taken = InspectorDrawerMotion.taken(stands: stands, pull: true, travel: travel)
    parts.dimTaken = left.dim - ownDim(stands)
  }

  /// The finger moved `inward` from where it went down: the box follows it in. Under Reduce Motion nothing moves and
  /// nothing opens until the lift, so a cancel or a finger brought back short of the threshold leaves it closed.
  private func swipeMoved(_ inward: CGFloat, travel: CGFloat) {
    let state = store.state
    guard !reduceMotion, openSession == nil, opensFromSwipe(state), let id = navigation.inspectorSession(state)
    else { return }
    let offset = InspectorDrawerMotion.pulled(inward: inward + parts.taken, travel: travel)
    hold = Hold(sessionId: id, offset: offset, finger: true)
  }

  /// The finger lifted after `inward` (`nil` = the swipe was cancelled): past the threshold the drawer opens and the
  /// box slides in place from where it stands (``settleOpen(_:from:dim:)``); shorter, it goes back off screen. Under
  /// Reduce Motion no box follows: only a lift past the threshold opens the drawer. The finger's own travel decides,
  /// also for a pull that took the box from a slide.
  private func swipeEnded(_ inward: CGFloat?, travel: CGFloat) {
    parts.taken = 0
    defer { parts.dimTaken = 0 }
    let state = store.state
    if reduceMotion {
      guard let inward, ListDrawerPull.opensOnRelease(translation: inward), openSession == nil, opensFromSwipe(state)
      else { return }
      return navigation.toggleInspectorSheet(state)
    }
    guard let pulled = hold, pulled.finger else { return }
    let opens = inward.map(ListDrawerPull.opensOnRelease(translation:)) ?? false
    if opens, openSession == nil, opensFromSwipe(state), navigation.inspectorSession(state) == pulled.sessionId {
      settleOpen(pulled.sessionId, from: pulled.offset, dim: heldDim(pulled.offset))
    } else {
      settleOut(pulled.sessionId, travel: travel)
    }
  }

  // MARK: - The drag on the open drawer

  private func pushGesture(minimumDistance: CGFloat, travel: CGFloat) -> some Gesture {
    // The window's space: the box moves under the finger, so its own space would shift with every step.
    DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
      .updating($pushing) { _, pushing, _ in pushing = true }
      .onChanged { drag in pushMoved(drag.translation, travel: travel) }
      .onEnded { drag in pushEnded(drag.translation, travel: travel) }
  }

  /// The drag on the open drawer, or on one on its way open from a lift, moved: a horizontal one holds the rows' taps
  /// and moves the box under the finger (not under Reduce Motion).
  private func pushMoved(_ translation: CGSize, travel: CGFloat) {
    guard openSession != nil || navigation.inspectorDrawerOpens else { return }
    let fresh = self.push == nil
    let push = self.push ?? InspectorDrawerPush(first: translation)
    self.push = push
    guard push.start != nil else { return }
    if fresh { pushBegan() }
    tapGate.hold()
    guard !reduceMotion, let id = openSession else { return }
    // From where the box stood when the drag took it over.
    let moved = CGSize(width: translation.width + parts.taken, height: translation.height)
    guard let offset = push.offset(moved, travel: travel) else { return }
    hold = Hold(sessionId: id, offset: offset, finger: true)
  }

  /// A drag took the open drawer, maybe while the host's slide still carries the box in (and a flip still waiting runs
  /// first): the drag goes on from where the box stands on screen (`DrawerSlide.takeOver()`), not from its place, and
  /// the dim from how dark it is there.
  private func pushBegan() {
    guard !reduceMotion else { return }
    let left = takeOver()
    parts.taken = InspectorDrawerMotion.taken(stands: left.box, pull: false, travel: travel)
    parts.dimTaken = Self.dim + left.dim - ownDim(parts.taken)
  }

  /// The finger lifted: far enough out, the drawer closes and the box goes on off screen from where it stands
  /// (``settleClosed(_:from:dim:travel:)``); shorter, it goes back in place. The finger's own travel decides, also for
  /// a drag that took the box from a slide.
  private func pushEnded(_ translation: CGSize, travel: CGFloat) {
    parts.taken = 0
    defer { parts.dimTaken = 0 }
    let push = self.push
    self.push = nil
    tapGate.release()
    guard let push else { return }
    guard let id = openSession else { return letGoAfterClose() }
    if push.closes(translation, reduceMotion: reduceMotion) {
      if reduceMotion { return navigation.closeInspectorSheet() }
      let pushed = hold?.finger == true ? hold?.offset ?? 0 : 0
      settleClosed(id, from: pushed, dim: heldDim(pushed), travel: travel)
    } else if hold?.finger == true {
      withAnimation(surface) { hold = nil }
    }
  }

  /// The system cancelled the drag on the open drawer (no lift): the box goes back in place. It also runs after every
  /// lift, when the drag is over already.
  private func pushCancelled() {
    parts.taken = 0
    parts.dimTaken = 0
    let push = self.push
    self.push = nil
    tapGate.release()
    guard push != nil else { return }
    guard openSession != nil else { return letGoAfterClose() }
    guard hold?.finger == true else { return }
    withAnimation(surface) { hold = nil }
  }

  /// The drawer closed from elsewhere during the drag: a box the finger still holds goes on off screen.
  private func letGoAfterClose() {
    guard let held = hold, held.finger else { return }
    settleOut(held.sessionId, travel: travel)
  }

  /// Slides the box of `id` off screen from where it stands, with `change` in the same animation, then lets it go.
  private func settleOut(_ id: String, travel: CGFloat, with change: () -> Void = {}) {
    settles += 1
    let settle = settles
    withAnimation(surface) {
      change()
      hold = Hold(sessionId: id, offset: travel, finger: false)
    } completion: {
      if settles == settle, hold?.finger == false { hold = nil }
    }
  }

  // MARK: - The slide after a lift

  /// A swipe's lift sent the drawer open: the box stands at its place and the dim at its depth at once, and
  /// `DrawerSlide` brings the host in on screen from where the finger left the box (`from`, out of its place) and the
  /// dim from `dim`, outside the main thread. The sheet is set two frames later, so the main thread's work for it no
  /// longer holds the slide. Meanwhile the screen reads the cover (`RarogNavigation.noteInspectorDrawerOpening()`); the
  /// button, Cmd+I, Esc, a tap, the list's drawer or a new screen in those frames end that opening, and the drawer then
  /// stays closed.
  private func settleOpen(_ id: String, from: CGFloat, dim: Double) {
    withoutAnimation {
      slide = parts.motion.slide(box: from, dim: dim - Self.dim)
      rest = Rest(sessionId: id, open: true)
      hold = nil
    }
    parts.motion.after {
      let state = store.state
      // Something now in front of the session (the search window, a presentation) refuses it too.
      let opens = navigation.inspectorDrawerOpens && openSession == nil && opensFromSwipe(state)
        && navigation.inspectorSession(state) == id
        && !Self.edgeBlocked(window: parts.motion.box?.window, search: search)
      // A gesture that takes the box over runs this flip first and moves the box on itself, with no animation.
      var transaction = Transaction(animation: parts.fingerTakes ? nil : surface)
      transaction.disablesAnimations = parts.fingerTakes
      withTransaction(transaction) {
        if opens { navigation.openInspectorSheet(sessionId: id, anchor: InspectorModel.backgroundAnchor) }
        navigation.endInspectorDrawerOpening()
        rest = nil
      }
    }
    // After the wait starts: a wait still under way runs its flip first, and that flip ends any opening.
    navigation.noteInspectorDrawerOpening()
  }

  /// A drag's lift closed the drawer: the box stays at its place in the host, the dim goes to none at once, and
  /// `DrawerSlide` carries the host out from where the finger left the box (`from`) to off screen and holds it there,
  /// and the dim from `dim`, outside the main thread. The host clips the box to its bounds, so the box cannot wait off
  /// screen inside it. The sheet is cleared two frames later; the box leaves once the host has carried it out.
  private func settleClosed(_ id: String, from: CGFloat, dim: Double, travel: CGFloat) {
    settles += 1
    let settle = settles
    withoutAnimation {
      slide = parts.motion.slide(box: from, dim: dim, out: travel)
      rest = Rest(sessionId: id, open: false)
      hold = nil
    }
    parts.motion.after {
      if navigation.inspector.sheet == id { navigation.closeInspectorSheet() }
    }
    endSlideOutAfterSlide(settle)
  }

  /// Lets the box carried off screen leave a little after the slide's end, so it leaves where nobody sees it, unless
  /// a newer settle, slide or gesture took the box since (`settle`).
  private func endSlideOutAfterSlide(_ settle: Int) {
    let duration = Motion.timing(for: .surface, reduceMotion: false)?.duration ?? 0
    DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) {
      guard settles == settle, rest?.open == false else { return }
      parts.motion.finish()
      endSlideOut()
    }
  }

  /// The box carried off screen after a lift leaves the drawer, and the host comes back to its place with nothing in
  /// it; opened again before that, the box stands in place.
  private func endSlideOut() {
    withoutAnimation { rest = nil }
    parts.motion.stop()
  }

  // MARK: - The slide on a flip without a lift

  /// The box that a close with no lift keeps at its place in the host, in the close's own update, before
  /// ``flipped(from:to:travel:)`` sets ``rest``: the session the drawer stood open for. None while a finger or a settle
  /// holds the box, under Reduce Motion and while the window does not lay the panel out as this drawer.
  private func leaving(_ sessionId: String?) -> Rest? {
    guard active, sessionId == nil, hold == nil, !reduceMotion, let id = drawnSession else { return nil }
    return Rest(sessionId: id, open: false)
  }

  /// The sheet was set or cleared: the header's panel button, Cmd+I, the status line, the background pill, a tap or Esc
  /// on the open drawer, VoiceOver's escape, the list's drawer, another screen, or the flip a lift asked for. With no
  /// lift, the box and the dim already stand at their rest in this update, and `DrawerSlide` carries the host there
  /// on screen from where it stood, outside the main thread: the work the flip starts there holds the box at its old
  /// place before the first frame of the slide instead of in mid-travel. Opening, the box stands at its place and the
  /// host comes in; closing, the box stays at its place and the host goes out and holds it off screen until it leaves,
  /// as after a lift. A close while the opening slide runs adds to it; an opening while the host holds a closed box out
  /// takes that slide off and goes on from where the host stands. The flip a lift asked for lands where its own slide
  /// put the box, so it moves nothing.
  private func flipped(from old: InspectorDrawerDrawn, to new: InspectorDrawerDrawn, travel: CGFloat) {
    if drawnSession != new.session { drawnSession = new.session }
    guard old.session != new.session else { return }
    // Closed from elsewhere while a finger held the box (Cmd+I, Cmd+B, another session): the box goes on off screen
    // rather than stand half out over a dim that nothing takes down. A drag's own close let go of the box already.
    if let id = old.session, new.session == nil, hold?.finger == true { return settleOut(id, travel: travel) }
    if old.session == nil, new.session != nil, rest?.open == false { return slideBackIn() }
    guard let flip = old.slide(to: new, reduceMotion: reduceMotion) else { return }
    guard let id = old.session, new.session == nil else {
      return withoutAnimation { slide = parts.motion.slide(box: flip.box, dim: flip.dim) }
    }
    settles += 1
    let settle = settles
    withoutAnimation {
      slide = parts.motion.slide(box: flip.box, dim: flip.dim, out: flip.out)
      rest = Rest(sessionId: id, open: false)
    }
    endSlideOutAfterSlide(settle)
  }

  /// Opened again while the host still carries a closed box off screen (after a lift or a flip): that slide comes off
  /// the host and the dim, and a new one brings the host in from where it stands on screen and the dim from how dark
  /// it is there.
  private func slideBackIn() {
    let left = parts.motion.takeOver()
    withoutAnimation {
      rest = nil
      slide = parts.motion.slide(box: left.box, dim: left.dim - Self.dim)
    }
  }

  /// A take-over of the box from the slides under way (`DrawerSlide.takeOver()`): the flip still waiting runs first,
  /// with no animation, as the finger moves the box on.
  private func takeOver() -> DrawerSlide.Remainder {
    parts.fingerTakes = true
    defer { parts.fingerTakes = false }
    return parts.motion.takeOver()
  }

  private func withoutAnimation(_ change: () -> Void) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, change)
  }
}

extension Notification.Name {
  /// An open drawer's key responder left its window (`object`) and gave the keyboard back to whoever had it before
  /// the drawer, if anyone.
  static let rarogDrawerKeysReleased = Notification.Name("pl.useo.rarog.drawerKeysReleased")
}
#endif
